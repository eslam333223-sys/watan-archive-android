import 'dart:convert';
import 'dart:io';
import 'package:archive/archive_io.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'security_and_license.dart';

/// توحيد وتطبيع الأسماء العربية (تجاوز الفراغات، الهمزات، التاء المربوطة، والياء)
String normalizeArabicName(String input) {
  var s = input.trim();
  s = s.replaceAll(RegExp(r'[\u064B-\u065F\u0670\u0640]'), '');
  s = s.replaceAll(RegExp(r'[أإآٱؤئء]'), 'ا');
  s = s.replaceAll('ة', 'ه');
  s = s.replaceAll('ي', 'ى');
  s = s.replaceAll(RegExp(r'\s+'), '');
  return s.toLowerCase();
}

/// تعبير SQL لتطبيع العمود داخل قاعدة البيانات أثناء الاستعلام الفوري
String sqlNormalizeColumn(String colName) {
  return "REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(TRIM(COALESCE($colName,'')), ' ', ''), 'أ', 'ا'), 'إ', 'ا'), 'آ', 'ا'), 'ؤ', 'ا'), 'ئ', 'ا'), 'ة', 'ه'), 'ي', 'ى'), 'ـ', '')";
}

/// حساب مسافة التشابه الإملائي (Levenshtein) لتجاوز أخطاء الحروف
int levenshteinDistance(String a, String b) {
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  final prev = List<int>.generate(b.length + 1, (i) => i);
  final curr = List<int>.filled(b.length + 1, 0);
  for (int i = 0; i < a.length; i++) {
    curr[0] = i + 1;
    for (int j = 0; j < b.length; j++) {
      final cost = a[i] == b[j] ? 0 : 1;
      final del = prev[j + 1] + 1;
      final ins = curr[j] + 1;
      final sub = prev[j] + cost;
      curr[j + 1] = del < ins ? (del < sub ? del : sub) : (ins < sub ? ins : sub);
    }
    for (int j = 0; j <= b.length; j++) {
      prev[j] = curr[j];
    }
  }
  return prev[b.length];
}

/// فحص تطابق الاسم مع السماح بأخطاء إملائية في الحروف
bool isFuzzyArabicMatch(String query, String target) {
  final nq = normalizeArabicName(query);
  final nt = normalizeArabicName(target);
  if (nq.isEmpty) return true;
  if (nt.contains(nq)) return true;

  final maxErrors = nq.length <= 4 ? 1 : (nq.length <= 8 ? 2 : 3);
  if (levenshteinDistance(nq, nt) <= maxErrors) return true;

  if (nt.length > nq.length) {
    final stepLen = nq.length;
    for (int i = 0; i <= nt.length - stepLen; i++) {
      final sub = nt.substring(i, i + stepLen);
      if (levenshteinDistance(nq, sub) <= maxErrors) return true;
    }
  }
  return false;
}

const List<String> kDefaultDepartments = [
  'المدير العام',
  'نائب المدير العام',
  'قسم الإدارة',
  'قسم المعلومات',
  'قسم العمليات',
  'قسم التحقيق',
  'قسم التحري والمرشدين',
  'قسم الشئون الإدارية والمالية',
  'قسم التموين',
  'قسم المؤسسات',
  'قسم الطبية',
  'قسم الجرائم الالكترونية',
  'قسم المرور',
  'قسم المعابر والموانئ',
  'قسم السياحة والايواء',
  'قسم معسكر جباليا',
  'قسم جباليا النزلة',
  'قسم بيت لاهيا',
  'قسم بيت حانون',
];

const List<String> kOperationsDefaultTasks = [
  'مهمة عمل',
  'بحث وتحري',
  'اعتقال مطلوبين',
  'متغيبين',
  'موقوفين',
  'استهدافات من العدو الاسرائيلي',
  'شهداء',
  'مصابين',
  'حالات خطف',
  'حالات اعتداء',
  'جرائم قتل',
  'جرائم انتحار',
  'ايذاء النفس',
  'جولات قسم التموين',
  'جولات معارض الجوالات ومكاتب الصرافة',
];

const List<String> kGeneralDefaultTasks = [
  'كتاب وارد',
  'كتاب صادر',
  'إشارة رسمية',
  'تقرير ميداني',
  'مذكرة داخلية',
  'متابعة وتدقيق',
];

const List<String> kDefaultPersonRoles = [
  'مطلوب',
  'موقوف',
  'مشتبه به',
  'متهم',
  'رهن التحقيق',
  'مشتكي',
  'مشكو ضده',
  'مُبلِّغ',
  'شاهد',
  'شهيد',
  'مصاب',
  'متغيب',
  'صاحب منشأة',
];
class ArchiveDbService {
  static final ArchiveDbService instance = ArchiveDbService._();
  ArchiveDbService._();

  Database? db;
  Database? civilDb;
  String rootDir = '/storage/emulated/0/WatanArchive';
  String dbPath = '';
  String civilDbPath = '';

  String get filesRootDir => p.join(rootDir, 'Archive_Files');

  Future<void> initDatabase() async {
    await Directory(rootDir).create(recursive: true);
    await Directory(filesRootDir).create(recursive: true);

    dbPath = p.join(rootDir, 'watan_archive.db');
    db = await openDatabase(
      dbPath,
      version: 1,
      onCreate: (database, version) async {
        await database.execute('''
          CREATE TABLE departments (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT UNIQUE NOT NULL
          )
        ''');

        await database.execute('''
          CREATE TABLE department_tasks (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            department_name TEXT NOT NULL,
            task_name TEXT NOT NULL,
            UNIQUE(department_name, task_name)
          )
        ''');

        await database.execute('''
          CREATE TABLE person_roles (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            role_name TEXT UNIQUE NOT NULL
          )
        ''');

        await database.execute('''
          CREATE TABLE users (
            username TEXT PRIMARY KEY,
            display_name TEXT NOT NULL,
            password_hash TEXT NOT NULL,
            pattern_hash TEXT DEFAULT '',
            biometric_enabled INTEGER DEFAULT 0,
            role_level TEXT NOT NULL,
            department TEXT NOT NULL,
            can_add INTEGER DEFAULT 1,
            can_edit INTEGER DEFAULT 1,
            can_delete INTEGER DEFAULT 0,
            can_transfer INTEGER DEFAULT 1,
            can_reports INTEGER DEFAULT 1,
            can_civil_lookup INTEGER DEFAULT 1
          )
        ''');

        await database.execute('''
          CREATE TABLE signals (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            signal_uid TEXT UNIQUE NOT NULL,
            signal_number TEXT NOT NULL,
            direction TEXT NOT NULL,
            department TEXT NOT NULL,
            task_type TEXT NOT NULL,
            external_entity TEXT NOT NULL,
            subject TEXT NOT NULL,
            status TEXT NOT NULL,
            due_date TEXT NOT NULL,
            notes TEXT DEFAULT '',
            folder_path TEXT NOT NULL,
            created_by TEXT NOT NULL,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
          )
        ''');

        await database.execute('''
          CREATE TABLE signal_persons (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            signal_uid TEXT NOT NULL,
            person_id TEXT NOT NULL,
            full_name TEXT NOT NULL,
            governorate TEXT DEFAULT '',
            mobile TEXT DEFAULT '',
            person_role TEXT NOT NULL
          )
        ''');

        await database.execute('''
          CREATE TABLE attachments (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            signal_uid TEXT NOT NULL,
            custom_name TEXT NOT NULL,
            file_path TEXT NOT NULL,
            created_at TEXT NOT NULL
          )
        ''');

        await database.execute('''
          CREATE TABLE audit_logs (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            username TEXT NOT NULL,
            department TEXT NOT NULL,
            action_type TEXT NOT NULL,
            details TEXT NOT NULL,
            created_at TEXT NOT NULL
          )
        ''');

        for (final d in kDefaultDepartments) {
          await database.insert('departments', {'name': d}, conflictAlgorithm: ConflictAlgorithm.ignore);
          final tasks = (d == 'قسم العمليات') ? kOperationsDefaultTasks : kGeneralDefaultTasks;
          for (final t in tasks) {
            await database.insert('department_tasks', {'department_name': d, 'task_name': t}, conflictAlgorithm: ConflictAlgorithm.ignore);
          }
        }

        for (final r in kDefaultPersonRoles) {
          await database.insert('person_roles', {'role_name': r}, conflictAlgorithm: ConflictAlgorithm.ignore);
        }

        await database.insert('users', {
          'username': 'admin',
          'display_name': 'المدير العام',
          'password_hash': sha256Text('8883277'),
          'pattern_hash': '',
          'biometric_enabled': 1,
          'role_level': 'admin',
          'department': 'المدير العام',
          'can_add': 1,
          'can_edit': 1,
          'can_delete': 1,
          'can_transfer': 1,
          'can_reports': 1,
          'can_civil_lookup': 1,
        });
      },
    );
  }

  Future<void> logAudit(String username, String dept, String action, String details) async {
    if (db == null) return;
    await db!.insert('audit_logs', {
      'username': username,
      'department': dept,
      'action_type': action,
      'details': details,
      'created_at': DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now()),
    });
  }

  Future<Directory> createSignalArchiveFolder(String department, String fileTitleOrNumber) async {
    final safeDept = department.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    final safeTitle = fileTitleOrNumber.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    final stamp = DateFormat('yyyy-MM-dd_HH-mm-ss').format(DateTime.now());
    final folderName = '${safeTitle}_$stamp';
    final targetDir = Directory(p.join(filesRootDir, safeDept, folderName));
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }
    return targetDir;
  }

  /// ربط قاعدة السجل المدني بوضع القراءة فقط (Read-Only) لمنع أي تعديل أو تلف نهائياً
  Future<bool> connectCivilRegistry(String path) async {
    try {
      final f = File(path);
      if (!await f.exists() || await f.length() < 1024 * 1024) return false;

      // فحص الترويسة للقراءة فقط دون تعديل أي بايت في الملف
      final raf = await f.open(mode: FileMode.read);
      final header = await raf.read(16);
      await raf.close();
      final headerStr = String.fromCharCodes(header);
      if (!headerStr.startsWith('SQLite format 3')) {
        // الملف مقفل بتشفير خارجي: نرفض لمسه حتى لا يتلف
        return false;
      }

      if (civilDb != null && civilDb!.isOpen) {
        await civilDb!.close();
        civilDb = null;
      }

      final test = await openReadOnlyDatabase(path);
      final check = await test.rawQuery("SELECT name FROM sqlite_master WHERE type='table' AND name='users'");
      if (check.isEmpty) {
        await test.close();
        return false;
      }
      civilDb = test;
      civilDbPath = path;
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> lockCivilRegistryOnExit() async {
    try {
      if (civilDb != null && civilDb!.isOpen) {
        await civilDb!.close();
        civilDb = null;
      }
    } catch (_) {}
  }

  /// البحث الذكي في قاعدة السجل المدني (برقم الهوية أو الاسم بجميع احتمالاته وتجاوز الأخطاء)
  Future<List<Map<String, dynamic>>> searchPersonsInCivilRegistry(String queryInput) async {
    final q = queryInput.trim();
    if (civilDb == null || !civilDb!.isOpen || q.isEmpty) return [];

    try {
      if (RegExp(r'^\d+$').hasMatch(q)) {
        final rows = await civilDb!.rawQuery(
          'SELECT * FROM users WHERE id = ? OR CAST(id AS TEXT) LIKE ? LIMIT 15',
          [int.tryParse(q) ?? q, '%$q%'],
        );
        final out = <Map<String, dynamic>>[];
        for (final r in rows) {
          out.add(await _formatCivilUserRow(Map<String, dynamic>.from(r)));
        }
        return out;
      }

      final normQ = normalizeArabicName(q);
      final normExpr = sqlNormalizeColumn("TRIM(COALESCE(f_name,'') || COALESCE(sec_name,'') || COALESCE(third_name,'') || COALESCE(l_name,''))");

      var rows = await civilDb!.rawQuery(
        'SELECT * FROM users WHERE $normExpr LIKE ? LIMIT 25',
        ['%$normQ%'],
      );

      if (rows.isEmpty && normQ.length >= 3) {
        final prefix = normQ.substring(0, 2);
        final suffix = normQ.substring(normQ.length - 2);
        final candidates = await civilDb!.rawQuery(
          'SELECT * FROM users WHERE $normExpr LIKE ? OR $normExpr LIKE ? LIMIT 300',
          ['%$prefix%', '%$suffix%'],
        );
        final fuzzyMatched = <Map<String, dynamic>>[];
        for (final r in candidates) {
          final formatted = await _formatCivilUserRow(Map<String, dynamic>.from(r));
          if (isFuzzyArabicMatch(q, formatted['full_name'].toString())) {
            fuzzyMatched.add(formatted);
            if (fuzzyMatched.length >= 20) break;
          }
        }
        return fuzzyMatched;
      }

      final out = <Map<String, dynamic>>[];
      for (final r in rows) {
        out.add(await _formatCivilUserRow(Map<String, dynamic>.from(r)));
      }
      return out;
    } catch (_) {
      return [];
    }
  }

  Future<Map<String, dynamic>> _formatCivilUserRow(Map<String, dynamic> r) async {
    final idStr = (r['id'] ?? '').toString().trim();
    final fullName = '${r['f_name'] ?? ''} ${r['sec_name'] ?? ''} ${r['third_name'] ?? ''} ${r['l_name'] ?? ''}'.trim();
    String mobile = '';
    try {
      final mobTbl = await civilDb!.rawQuery("SELECT name FROM sqlite_master WHERE type='table' AND name='mobile_directory'");
      if (mobTbl.isNotEmpty && idStr.isNotEmpty) {
        final mRows = await civilDb!.rawQuery('SELECT mobile FROM mobile_directory WHERE id_num = ? LIMIT 1', [idStr]);
        if (mRows.isNotEmpty) mobile = (mRows.first['mobile'] ?? '').toString();
      }
    } catch (_) {}

    return {
      'id': idStr,
      'full_name': fullName,
      'governorate': (r['governorate'] ?? '').toString(),
      'birth_date': (r['birth_date'] ?? '').toString(),
      'mother_name': (r['CI_MOTHER_ARB'] ?? '').toString(),
      'mobile': mobile,
    };
  }

  Future<Map<String, dynamic>?> lookupPersonInCivilRegistry(String idNum) async {
    final list = await searchPersonsInCivilRegistry(idNum);
    return list.isNotEmpty ? list.first : null;
  }

  /// تصدير نسخة احتياطية (شاملة لكل الأقسام أو مخصصة لقسم واحد فقط)
  Future<String> exportBackupZip({String? specificDepartment}) async {
    final stamp = DateFormat('yyyy-MM-dd_HH-mm').format(DateTime.now());
    final isDept = specificDepartment != null && specificDepartment != 'جميع الأقسام';
    final safeTag = isDept ? specificDepartment.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_') : 'ALL';
    final zipPath = p.join(rootDir, 'WatanBackup_${safeTag}_$stamp.zip');

    final encoder = ZipFileEncoder();
    encoder.create(zipPath);

    final meta = {
      'type': isDept ? 'department' : 'full',
      'department': isDept ? specificDepartment : 'ALL',
      'exported_at': DateTime.now().toIso8601String(),
    };

    if (!isDept) {
      encoder.addFile(File(dbPath), 'watan_archive.db');
      final fDir = Directory(filesRootDir);
      if (await fDir.exists()) {
        await encoder.addDirectory(fDir, includeDirName: true);
      }
    } else {
      final signals = await db!.query('signals', where: 'department = ?', whereArgs: [specificDepartment]);
      final uids = signals.map((e) => e['signal_uid'].toString()).toList();
      final persons = <Map<String, dynamic>>[];
      final atts = <Map<String, dynamic>>[];
      for (final u in uids) {
        persons.addAll(await db!.query('signal_persons', where: 'signal_uid = ?', whereArgs: [u]));
        atts.addAll(await db!.query('attachments', where: 'signal_uid = ?', whereArgs: [u]));
      }
      final payloadFile = File(p.join(rootDir, 'dept_payload.json'));
      await payloadFile.writeAsString(jsonEncode({
        'department': specificDepartment,
        'signals': signals,
        'signal_persons': persons,
        'attachments': atts,
      }));
      encoder.addFile(payloadFile, 'dept_payload.json');
      await payloadFile.delete();

      final deptFolder = Directory(p.join(filesRootDir, safeTag));
      if (await deptFolder.exists()) {
        await encoder.addDirectory(deptFolder, includeDirName: true);
      }
    }

    final metaFile = File(p.join(rootDir, 'backup_meta.json'));
    await metaFile.writeAsString(jsonEncode(meta));
    encoder.addFile(metaFile, 'backup_meta.json');
    await metaFile.delete();

    encoder.close();
    return zipPath;
  }

  /// استعادة ذكية: إذا كانت نسخة قسم، تدمج في هذا القسم فقط دون المساس بباقي الأقسام عند المدير العام
  Future<String> restoreBackupZip(String zipFilePath) async {
    final bytes = await File(zipFilePath).readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);

    Map<String, dynamic> meta = {'type': 'full'};
    for (final file in archive) {
      if (file.name == 'backup_meta.json' && file.isFile) {
        meta = jsonDecode(utf8.decode(file.content as List<int>));
      }
    }

    if (meta['type'] == 'department') {
      final targetDept = meta['department'].toString();
      Map<String, dynamic>? payload;
      for (final file in archive) {
        if (file.name == 'dept_payload.json' && file.isFile) {
          payload = jsonDecode(utf8.decode(file.content as List<int>));
        } else if (file.isFile && file.name != 'backup_meta.json') {
          final outFile = File(p.join(filesRootDir, file.name));
          await outFile.parent.create(recursive: true);
          await outFile.writeAsBytes(file.content as List<int>);
        }
      }

      if (payload != null && db != null) {
        await db!.transaction((txn) async {
          final oldSignals = await txn.query('signals', where: 'department = ?', whereArgs: [targetDept]);
          for (final os in oldSignals) {
            final uid = os['signal_uid'].toString();
            await txn.delete('signal_persons', where: 'signal_uid = ?', whereArgs: [uid]);
            await txn.delete('attachments', where: 'signal_uid = ?', whereArgs: [uid]);
          }
          await txn.delete('signals', where: 'department = ?', whereArgs: [targetDept]);

          for (final s in (payload!['signals'] as List)) {
            final map = Map<String, dynamic>.from(s)..remove('id');
            await txn.insert('signals', map);
          }
          for (final sp in (payload!['signal_persons'] as List)) {
            final map = Map<String, dynamic>.from(sp)..remove('id');
            await txn.insert('signal_persons', map);
          }
          for (final at in (payload!['attachments'] as List)) {
            final map = Map<String, dynamic>.from(at)..remove('id');
            await txn.insert('attachments', map);
          }
        });
      }
      return 'تم دمج وتحديث بيانات ($targetDept) بنجاح دون التأثير على باقي الأقسام!';
    } else {
      if (db != null && db!.isOpen) {
        await db!.close();
        db = null;
      }
      for (final file in archive) {
        if (!file.isFile || file.name == 'backup_meta.json') continue;
        final outPath = file.name == 'watan_archive.db' ? dbPath : p.join(rootDir, file.name);
        final outFile = File(outPath);
        await outFile.parent.create(recursive: true);
        await outFile.writeAsBytes(file.content as List<int>);
      }
      await initDatabase();
      return 'تمت استعادة النسخة الاحتياطية الشاملة بالكامل بنجاح!';
    }
  }
}
