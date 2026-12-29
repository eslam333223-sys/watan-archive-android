import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:excel/excel.dart' as xl;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

String sha256Text(String raw) {
  return sha256.convert(utf8.encode(raw)).toString();
}

const List<String> kDefaultDepartments = [
  'المدير العام',
  'نائب المدير العام',
  'قسم الإدارة',
  'قسم العمليات',
  'قسم التحقيق',
  'قسم المعلومات',
  'قسم التحري والمرشدين',
  'قسم الشؤون الإدارية والمالية',
  'قسم التموين',
  'قسم المؤسسات',
  'قسم الطبية',
  'قسم المرور',
  'قسم المعابر والموانئ',
  'قسم السياحة والإيواء',
  'قسم الجرائم الإلكترونية',
  'قسم معسكر جباليا',
  'قسم جباليا النزلة',
  'قسم بيت لاهيا',
  'قسم بيت حانون',
];

const List<String> kDefaultCriminalDepartments = [
  'المدير العام',
  'نائب المدير العام',
  'قسم الإدارة',
  'قسم المعلومات',
  'قسم التحقيق',
  'قسم الجرائم الإلكترونية',
  'قسم معسكر جباليا',
  'قسم جباليا النزلة',
  'قسم بيت لاهيا',
  'قسم بيت حانون',
];

const Map<String, List<String>> kDefaultCategories = {
  'جرائم سرقة واعتداء على المال': [
    'سرقة من منزل أو محل تجاري',
    'سرقة مركبة أو دراجة نارية',
    'نشل أو سرقة بالإكراه',
    'نصب واحتيال وخيانة أمانة',
    'إتلاف وتخريب ممتلكات عامة أو خاصة',
    'تعدٍ على أراضٍ وعقارات',
  ],
  'جرائم اعتداء على الأشخاص': [
    'قتل عمد أو شبه عمد',
    'شروع في القتل',
    'إيذاء بليغ أو عاهة مستديمة',
    'مشاجرة جماعية واعتداء بالضرب',
    'تهديد وابتزاز وتشهير',
    'خطف أو حجز حرية',
  ],
  'جرائم أمنية ومعلوماتية': [
    'ابتزاز إلكتروني وتهديد عبر الشبكة',
    'اختراق حسابات وأنظمة معلوماتية',
    'انتحال شخصية أو صفة رسمية',
    'نشر شائعات وتحريض يمس الأمن العام',
    'حيازة أسلحة أو ذخائر أو متفجرات بدون ترخيص',
    'معلومة أمنية واردة للمتابعة',
  ],
  'مخدرات ومؤثرات عقلية': [
    'حيازة مواد مخدرة بقصد التعاطي',
    'ترويج واتجار بالمواد المخدرة',
    'تهريب ونقل مؤثرات عقلية',
  ],
  'قضايا الآداب العامة والأسرة': [
    'قضايا أخلاقية وآداب عامة',
    'عنف أسري واعتداء على قاصر',
    'تغيب وهروب من المنزل',
  ],
  'مخالفات إدارية وتنظيمية': [
    'مخالفة أنظمة البلديات والأسواق',
    'مخالفة شروط الترخيص والمهن',
    'مخالفة أنظمة السير والمرور',
    'تنفيذ مذكرة قضائية أو إحضار',
  ],
  'حوادث وطوارئ': [
    'حريق أو تماس كهربائي',
    'حادث سقوط أو غرق أو وفاة طبيعية',
    'فقدان أوراق ثبوتية أو مقتنيات',
  ],
};

const List<String> kDefaultStatuses = [
  'قيد العمل',
  'منجز',
  'حفظ مؤقت',
  'تنازل',
  'تعهد',
  'نشاط منجز',
  'خارج الاختصاص',
];

class ArchiveDbService {
  ArchiveDbService._();
  static final ArchiveDbService instance = ArchiveDbService._();

  Database? db;
  Database? civilDb;
  String? connectedCivilPath;
  late Directory appRootDir;
  late Directory attachmentsDir;
  late Directory tempDecryptedDir;

  bool isStandardCriminalDepartment(String dept) {
    return kDefaultCriminalDepartments.contains(dept.trim());
  }

  Future<void> initAll() async {
    appRootDir = await getApplicationDocumentsDirectory();
    attachmentsDir = Directory(p.join(appRootDir.path, 'watan_attachments'));
    tempDecryptedDir = Directory(p.join(appRootDir.path, 'watan_temp_view'));

    if (!await attachmentsDir.exists()) {
      await attachmentsDir.create(recursive: true);
    }
    if (!await tempDecryptedDir.exists()) {
      await tempDecryptedDir.create(recursive: true);
    }

    final dbPath = p.join(appRootDir.path, 'watan_archive.db');
    db = await openDatabase(
      dbPath,
      version: 6,
      onCreate: (database, version) async {
        await _createAllTables(database);
        await _seedInitialData(database);
      },
      onUpgrade: (database, oldVersion, newVersion) async {
        if (oldVersion < 2) await _upgradeToV2(database);
        if (oldVersion < 3) await _upgradeToV3(database);
        if (oldVersion < 4) await _upgradeToV4(database);
        if (oldVersion < 5) await _upgradeToV5(database);
        if (oldVersion < 6) await _upgradeToV6(database);
      },
    );
    await autoDiscoverAndConnectCivilRegistry();
  }

  Future<void> _createAllTables(Database database) async {
    await database.execute('''
      CREATE TABLE departments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT UNIQUE NOT NULL
      )
    ''');

    await database.execute('''
      CREATE TABLE main_categories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT UNIQUE NOT NULL
      )
    ''');

    await database.execute('''
      CREATE TABLE sub_categories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        main_category TEXT NOT NULL,
        sub_name TEXT NOT NULL,
        UNIQUE(main_category, sub_name)
      )
    ''');

    await database.execute('''
      CREATE TABLE dept_custom_categories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        department TEXT NOT NULL,
        main_category TEXT NOT NULL,
        sub_name TEXT NOT NULL,
        UNIQUE(department, main_category, sub_name)
      )
    ''');

    await database.execute('''
      CREATE TABLE dept_custom_fields (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        department TEXT NOT NULL,
        field_label TEXT NOT NULL,
        UNIQUE(department, field_label)
      )
    ''');

    await database.execute('''
      CREATE TABLE officers (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        id_number TEXT UNIQUE NOT NULL,
        full_name TEXT NOT NULL,
        workplace TEXT DEFAULT ''
      )
    ''');

    await database.execute('''
      CREATE TABLE users (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        username TEXT UNIQUE NOT NULL,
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
        can_civil_lookup INTEGER DEFAULT 1,
        can_classify INTEGER DEFAULT 1,
        is_active INTEGER DEFAULT 1
      )
    ''');

    await database.execute('''
      CREATE TABLE signals (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        signal_uid TEXT UNIQUE NOT NULL,
        signal_number TEXT NOT NULL,
        direction TEXT NOT NULL,
        department TEXT NOT NULL,
        main_category TEXT NOT NULL,
        sub_category TEXT NOT NULL,
        subject TEXT NOT NULL,
        details TEXT DEFAULT '',
        seized_items TEXT DEFAULT '',
        custom_fields_json TEXT DEFAULT '{}',
        status TEXT NOT NULL,
        assignment_date TEXT NOT NULL,
        created_by TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        record_hash TEXT NOT NULL
      )
    ''');

    await database.execute('''
      CREATE TABLE signal_persons (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        signal_id INTEGER NOT NULL,
        role_type TEXT NOT NULL,
        id_number TEXT NOT NULL,
        full_name TEXT NOT NULL,
        phone TEXT DEFAULT '',
        address TEXT DEFAULT '',
        notes TEXT DEFAULT '',
        FOREIGN KEY (signal_id) REFERENCES signals(id) ON DELETE CASCADE
      )
    ''');

    await database.execute('''
      CREATE TABLE signal_attachments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        signal_id INTEGER NOT NULL,
        file_name TEXT NOT NULL,
        stored_rel_path TEXT NOT NULL,
        file_type TEXT NOT NULL,
        added_by TEXT NOT NULL,
        added_at TEXT NOT NULL,
        FOREIGN KEY (signal_id) REFERENCES signals(id) ON DELETE CASCADE
      )
    ''');

    await database.execute('''
      CREATE TABLE signal_actions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        signal_id INTEGER NOT NULL,
        action_text TEXT NOT NULL,
        new_status TEXT NOT NULL,
        performed_by TEXT NOT NULL,
        performed_at TEXT NOT NULL,
        FOREIGN KEY (signal_id) REFERENCES signals(id) ON DELETE CASCADE
      )
    ''');

    await database.execute('''
      CREATE TABLE audit_logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        username TEXT NOT NULL,
        department TEXT NOT NULL,
        action_type TEXT NOT NULL,
        target_info TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');
  }

  Future<void> _seedInitialData(Database database) async {
    for (final d in kDefaultDepartments) {
      await database.insert('departments', {'name': d}, conflictAlgorithm: ConflictAlgorithm.ignore);
    }

    for (final entry in kDefaultCategories.entries) {
      await database.insert('main_categories', {'name': entry.key}, conflictAlgorithm: ConflictAlgorithm.ignore);
      for (final sub in entry.value) {
        await database.insert(
          'sub_categories',
          {'main_category': entry.key, 'sub_name': sub},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    }

    await database.insert('users', {
      'username': 'admin',
      'password_hash': sha256Text('123456'),
      'pattern_hash': '',
      'biometric_enabled': 0,
      'role_level': 'admin',
      'department': 'المدير العام',
      'can_add': 1,
      'can_edit': 1,
      'can_delete': 1,
      'can_transfer': 1,
      'can_reports': 1,
      'can_civil_lookup': 1,
      'can_classify': 1,
      'is_active': 1,
    });
  }

  Future<void> _upgradeToV2(Database database) async {
    try {
      await database.execute("ALTER TABLE signals ADD COLUMN seized_items TEXT DEFAULT ''");
    } catch (_) {}
  }

  Future<void> _upgradeToV3(Database database) async {
    try {
      await database.execute('''
        CREATE TABLE IF NOT EXISTS officers (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          id_number TEXT UNIQUE NOT NULL,
          full_name TEXT NOT NULL,
          workplace TEXT DEFAULT ''
        )
      ''');
    } catch (_) {}
  }

  Future<void> _upgradeToV4(Database database) async {
    try {
      await database.execute("ALTER TABLE officers ADD COLUMN workplace TEXT DEFAULT ''");
    } catch (_) {}
  }

  Future<void> _upgradeToV5(Database database) async {
    try {
      await database.execute('ALTER TABLE users ADD COLUMN can_classify INTEGER DEFAULT 1');
    } catch (_) {}
  }

  Future<void> _upgradeToV6(Database database) async {
    try {
      await database.execute('''
        CREATE TABLE IF NOT EXISTS dept_custom_categories (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          department TEXT NOT NULL,
          main_category TEXT NOT NULL,
          sub_name TEXT NOT NULL,
          UNIQUE(department, main_category, sub_name)
        )
      ''');
      await database.execute('''
        CREATE TABLE IF NOT EXISTS dept_custom_fields (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          department TEXT NOT NULL,
          field_label TEXT NOT NULL,
          UNIQUE(department, field_label)
        )
      ''');
      await database.execute("ALTER TABLE signals ADD COLUMN custom_fields_json TEXT DEFAULT '{}'");
    } catch (_) {}
  }

  Future<Map<String, dynamic>> importOfficersExcel(String excelPath) async {
    try {
      final bytes = await File(excelPath).readAsBytes();
      final excel = xl.Excel.decodeBytes(bytes);
      if (excel.tables.isEmpty) {
        return {'ok': false, 'message': 'ملف الإكسل فارغ ولا يحتوي على أي أوراق عمل!'};
      }

      final sheet = excel.tables[excel.tables.keys.first]!;
      int imported = 0;

      await db!.transaction((txn) async {
        for (int r = 0; r < sheet.maxRows; r++) {
          final row = sheet.rows[r];
          if (row.length < 2) continue;
          final col0 = (row[0]?.value?.toString() ?? '').trim();
          final col1 = (row[1]?.value?.toString() ?? '').trim();
          final col2 = row.length >= 3 ? (row[2]?.value?.toString() ?? '').trim() : '';

          String idNum = '';
          String fullName = '';
          String workplace = col2;

          if (RegExp(r'^\d{5,}$').hasMatch(col0)) {
            idNum = col0;
            fullName = col1;
          } else if (RegExp(r'^\d{5,}$').hasMatch(col1)) {
            idNum = col1;
            fullName = col0;
          } else {
            continue;
          }

          if (fullName.isEmpty) continue;
          await txn.insert(
            'officers',
            {'id_number': idNum, 'full_name': fullName, 'workplace': workplace},
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          imported++;
        }
      });

      return {
        'ok': imported > 0,
        'message': imported > 0
            ? 'تم استيراد وتحديث ($imported) ضابط بنجاح.'
            : 'لم يتم العثور على صفوف صالحة (تأكد أن العمود الأول أو الثاني يحتوي على رقم الهوية).',
      };
    } catch (e) {
      return {'ok': false, 'message': 'تعذر قراءة ملف الإكسل: $e'};
    }
  }

  Future<void> autoDiscoverAndConnectCivilRegistry() async {
    try {
      final candidates = <String>[
        '/storage/emulated/0/Download/aids.db',
        '/storage/emulated/0/Documents/aids.db',
        '/storage/emulated/0/aids.db',
        p.join(appRootDir.path, 'aids.db'),
      ];
      for (final path in candidates) {
        final f = File(path);
        if (await f.exists()) {
          final res = await connectCivilRegistry(path);
          if (res['ok'] == true) return;
        }
      }
    } catch (_) {}
  }

  Future<Map<String, dynamic>> connectCivilRegistry(String sourcePath) async {
    try {
      final srcFile = File(sourcePath);
      if (!await srcFile.exists()) {
        return {'ok': false, 'message': 'الملف غير موجود في المسار المحدد.'};
      }

      if (civilDb != null && civilDb!.isOpen) {
        await civilDb!.close();
        civilDb = null;
      }

      final testDb = await openReadOnlyDatabase(sourcePath);
      final tables = await testDb.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' AND name NOT LIKE 'android_%'",
      );

      if (tables.isEmpty) {
        await testDb.close();
        return {'ok': false, 'message': 'قاعدة البيانات المختارة فارغة ولا تحتوي على جداول.'};
      }

      civilDb = testDb;
      connectedCivilPath = sourcePath;
      return {
        'ok': true,
        'message': 'تم ربط قاعدة السجل المدني (aids.db) بنجاح (${tables.length} جدول متاح للاستعلام).',
      };
    } catch (e) {
      civilDb = null;
      connectedCivilPath = null;
      return {'ok': false, 'message': 'تعذر فتح قاعدة السجل المدني: $e'};
    }
  }

  Future<void> lockCivilRegistryOnExit() async {
    try {
      if (civilDb != null && civilDb!.isOpen) {
        await civilDb!.close();
      }
    } catch (_) {}
    civilDb = null;
    connectedCivilPath = null;
  }

  Future<List<Map<String, dynamic>>> lookupCivilById(String idNumber) async {
    final results = <Map<String, dynamic>>[];
    final q = idNumber.trim();
    if (q.isEmpty) return results;

    if (db != null && db!.isOpen) {
      final offRows = await db!.query('officers', where: 'id_number = ?', whereArgs: [q], limit: 5);
      for (final r in offRows) {
        results.add({
          'source': 'سجل الضباط (إكسل)',
          'id_number': r['id_number']?.toString() ?? q,
          'full_name': r['full_name']?.toString() ?? '',
          'workplace': r['workplace']?.toString() ?? '',
          'raw': r,
        });
      }
    }

    if (civilDb != null && civilDb!.isOpen) {
      final tables = await civilDb!.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' AND name NOT LIKE 'android_%'",
      );
      for (final t in tables) {
        final tName = t['name'].toString();
        final colsInfo = await civilDb!.rawQuery('PRAGMA table_info("$tName")');
        final colNames = colsInfo.map((c) => c['name'].toString()).toList();
        if (colNames.isEmpty) continue;

        final whereClause = colNames.map((c) => 'CAST("$c" AS TEXT) = ?').join(' OR ');
        final args = List.filled(colNames.length, q);
        final rows = await civilDb!.rawQuery('SELECT * FROM "$tName" WHERE $whereClause LIMIT 10', args);

        for (final row in rows) {
          String detectedName = '';
          String detectedAddress = '';
          for (final entry in row.entries) {
            final k = entry.key.toLowerCase();
            final v = (entry.value ?? '').toString().trim();
            if (v.isEmpty || v == q) continue;
            if (k.contains('name') || k.contains('اسم') || k.contains('fname') || k.contains('full')) {
              detectedName = detectedName.isEmpty ? v : '$detectedName $v';
            } else if (k.contains('addr') || k.contains('city') || k.contains('عنوان') || k.contains('سكن') || k.contains('منطقة')) {
              detectedAddress = detectedAddress.isEmpty ? v : '$detectedAddress - $v';
            }
          }
          if (detectedName.isEmpty) {
            final textVals = row.values
                .map((e) => (e ?? '').toString().trim())
                .where((v) => v.isNotEmpty && v != q && !RegExp(r'^\d+$').hasMatch(v))
                .toList();
            if (textVals.isNotEmpty) detectedName = textVals.take(4).join(' ');
          }

          results.add({
            'source': 'السجل المدني ($tName)',
            'id_number': q,
            'full_name': detectedName,
            'address': detectedAddress,
            'raw': row,
          });
        }
      }
    }

    return results;
  }

  Future<String> saveEncryptedAttachment(File sourceFile) async {
    final ext = p.extension(sourceFile.path);
    final uniqueName = '${DateTime.now().millisecondsSinceEpoch}_${sha256Text(sourceFile.path).substring(0, 8)}$ext.enc';
    final destFile = File(p.join(attachmentsDir.path, uniqueName));
    final bytes = await sourceFile.readAsBytes();
    final keyBytes = utf8.encode('WATAN_ARCHIVE_2026_KEY_991');
    final out = List<int>.generate(bytes.length, (i) => bytes[i] ^ keyBytes[i % keyBytes.length]);
    await destFile.writeAsBytes(out, flush: true);
    return uniqueName;
  }

  Future<File> openDecryptedAttachment(String storedRelPath, String originalName) async {
    final encFile = File(p.join(attachmentsDir.path, storedRelPath));
    final outFile = File(p.join(tempDecryptedDir.path, '${DateTime.now().millisecondsSinceEpoch}_$originalName'));
    if (!await encFile.exists()) return outFile;
    final bytes = await encFile.readAsBytes();
    final keyBytes = utf8.encode('WATAN_ARCHIVE_2026_KEY_991');
    final out = List<int>.generate(bytes.length, (i) => bytes[i] ^ keyBytes[i % keyBytes.length]);
    await outFile.writeAsBytes(out, flush: true);
    return outFile;
  }

  String computeSignalHash({
    required String signalNumber,
    required String department,
    required String mainCategory,
    required String subCategory,
    required String subject,
    required String status,
  }) {
    return sha256Text('$signalNumber|$department|$mainCategory|$subCategory|$subject|$status');
  }

  Future<void> logAudit(String username, String dept, String actionType, String targetInfo) async {
    if (db == null) return;
    await db!.insert('audit_logs', {
      'username': username,
      'department': dept,
      'action_type': actionType,
      'target_info': targetInfo,
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  Future<String> exportBackupZip({String specificDepartment = 'جميع الأقسام'}) async {
    final archive = Archive();
    final filterAll = specificDepartment == 'جميع الأقسام';

    final signals = filterAll
        ? await db!.query('signals')
        : await db!.query('signals', where: 'department = ?', whereArgs: [specificDepartment]);

    final signalIds = signals.map((s) => s['id'] as int).toList();
    final persons = <Map<String, dynamic>>[];
    final attachments = <Map<String, dynamic>>[];
    final actions = <Map<String, dynamic>>[];

    for (final sid in signalIds) {
      persons.addAll(await db!.query('signal_persons', where: 'signal_id = ?', whereArgs: [sid]));
      attachments.addAll(await db!.query('signal_attachments', where: 'signal_id = ?', whereArgs: [sid]));
      actions.addAll(await db!.query('signal_actions', where: 'signal_id = ?', whereArgs: [sid]));
    }

    final payload = {
      'exported_at': DateTime.now().toIso8601String(),
      'department_scope': specificDepartment,
      'departments': await db!.query('departments'),
      'main_categories': await db!.query('main_categories'),
      'sub_categories': await db!.query('sub_categories'),
      'dept_custom_categories': await db!.query('dept_custom_categories'),
      'dept_custom_fields': await db!.query('dept_custom_fields'),
      'officers': await db!.query('officers'),
      'signals': signals,
      'signal_persons': persons,
      'signal_attachments': attachments,
      'signal_actions': actions,
    };

    final jsonBytes = utf8.encode(jsonEncode(payload));
    archive.addFile(ArchiveFile('archive_data.json', jsonBytes.length, jsonBytes));

    for (final att in attachments) {
      final rel = att['stored_rel_path'].toString();
      final f = File(p.join(attachmentsDir.path, rel));
      if (await f.exists()) {
        final fb = await f.readAsBytes();
        archive.addFile(ArchiveFile('attachments/$rel', fb.length, fb));
      }
    }

    final zipData = ZipEncoder().encode(archive)!;
    final outPath = p.join(
      tempDecryptedDir.path,
      'Watan_Backup_${DateTime.now().millisecondsSinceEpoch}.zip',
    );
    await File(outPath).writeAsBytes(zipData, flush: true);
    return outPath;
  }

  Future<String> restoreBackupZip(String zipPath) async {
    final bytes = await File(zipPath).readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);

    ArchiveFile? jsonFile;
    for (final file in archive) {
      if (file.name == 'archive_data.json') {
        jsonFile = file;
      } else if (file.isFile && file.name.startsWith('attachments/')) {
        final fname = p.basename(file.name);
        final outF = File(p.join(attachmentsDir.path, fname));
        await outF.writeAsBytes(file.content as List<int>, flush: true);
      }
    }

    if (jsonFile == null) {
      return 'ملف النسخة الاحتياطية غير صالح (لا يحتوي على بيانات الأرشيف).';
    }

    final data = jsonDecode(utf8.decode(jsonFile.content as List<int>)) as Map<String, dynamic>;
    final sigList = (data['signals'] as List? ?? []).cast<Map<String, dynamic>>();
    final perList = (data['signal_persons'] as List? ?? []).cast<Map<String, dynamic>>();
    final attList = (data['signal_attachments'] as List? ?? []).cast<Map<String, dynamic>>();
    final actList = (data['signal_actions'] as List? ?? []).cast<Map<String, dynamic>>();

    int mergedCount = 0;

    await db!.transaction((txn) async {
      for (final d in (data['departments'] as List? ?? [])) {
        await txn.insert('departments', {'name': d['name']}, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      for (final c in (data['main_categories'] as List? ?? [])) {
        await txn.insert('main_categories', {'name': c['name']}, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      for (final sc in (data['sub_categories'] as List? ?? [])) {
        await txn.insert(
          'sub_categories',
          {'main_category': sc['main_category'], 'sub_name': sc['sub_name']},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      for (final dc in (data['dept_custom_categories'] as List? ?? [])) {
        await txn.insert(
          'dept_custom_categories',
          {'department': dc['department'], 'main_category': dc['main_category'], 'sub_name': dc['sub_name']},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      for (final df in (data['dept_custom_fields'] as List? ?? [])) {
        await txn.insert(
          'dept_custom_fields',
          {'department': df['department'], 'field_label': df['field_label']},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      for (final off in (data['officers'] as List? ?? [])) {
        await txn.insert(
          'officers',
          {
            'id_number': off['id_number'],
            'full_name': off['full_name'],
            'workplace': off['workplace'] ?? '',
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      for (final s in sigList) {
        final uid = s['signal_uid'].toString();
        final oldId = s['id'] as int;
        final existing = await txn.query('signals', where: 'signal_uid = ?', whereArgs: [uid]);
        final rowMap = Map<String, dynamic>.from(s)..remove('id');
        rowMap.putIfAbsent('custom_fields_json', () => '{}');

        int newSignalId;
        if (existing.isNotEmpty) {
          newSignalId = existing.first['id'] as int;
          await txn.update('signals', rowMap, where: 'id = ?', whereArgs: [newSignalId]);
          await txn.delete('signal_persons', where: 'signal_id = ?', whereArgs: [newSignalId]);
          await txn.delete('signal_attachments', where: 'signal_id = ?', whereArgs: [newSignalId]);
          await txn.delete('signal_actions', where: 'signal_id = ?', whereArgs: [newSignalId]);
        } else {
          newSignalId = await txn.insert('signals', rowMap);
        }

        for (final pItem in perList.where((x) => x['signal_id'] == oldId)) {
          final pm = Map<String, dynamic>.from(pItem)..remove('id');
          pm['signal_id'] = newSignalId;
          await txn.insert('signal_persons', pm);
        }
        for (final aItem in attList.where((x) => x['signal_id'] == oldId)) {
          final am = Map<String, dynamic>.from(aItem)..remove('id');
          am['signal_id'] = newSignalId;
          await txn.insert('signal_attachments', am);
        }
        for (final acItem in actList.where((x) => x['signal_id'] == oldId)) {
          final acm = Map<String, dynamic>.from(acItem)..remove('id');
          acm['signal_id'] = newSignalId;
          await txn.insert('signal_actions', acm);
        }
        mergedCount++;
      }
    });

    final scope = data['department_scope'] ?? 'النسخة الاحتياطية';
    return 'تم دمج وتحديث ($mergedCount) ملف بنجاح من ($scope).';
  }
}
