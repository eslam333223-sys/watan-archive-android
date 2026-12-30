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

const List<String> kSignalActionStatuses = kDefaultStatuses;

const List<String> kClosedActionStatuses = [
  'منجز',
  'حفظ مؤقت',
  'تنازل',
  'تعهد',
  'نشاط منجز',
  'خارج الاختصاص',
];

const List<String> kExternalEntities = [
  'النيابة العامة',
  'الشرطة القضائية',
  'الأمن الداخلي',
  'المخابرات العامة',
  'المحكمة المختصة',
  'شكوى مواطن مباشرة',
  'معلومة ميدانية',
  'إدارة المباحث العامة',
  'أخرى',
];

const List<String> kExhibitTypes = [
  'لا يوجد مبرزات',
  'هاتف محمول / شريحة اتصال',
  'جهاز حاسوب / وحدة تخزين',
  'مبلغ مالي / مصوغات',
  'سلاح ناري / ذخيرة',
  'أداة حادة / أداة جريمة',
  'مواد مخدرة',
  'مركبة / دراجة نارية',
  'مستندات / أوراق رسمية',
  'مبرزات ومضبوطات أخرى',
];

bool isFuzzyArabicMatch(String query, String target) {
  String norm(String s) => s
      .replaceAll(RegExp(r'[أإآ]'), 'ا')
      .replaceAll('ة', 'ه')
      .replaceAll('ى', 'ي')
      .replaceAll(RegExp(r'[\u064B-\u065F]'), '')
      .trim()
      .toLowerCase();
  final nq = norm(query);
  final nt = norm(target);
  if (nq.isEmpty) return true;
  if (nt.contains(nq)) return true;
  final parts = nq.split(RegExp(r'\s+'));
  return parts.every((part) => nt.contains(part));
}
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

  Future<void> initDatabase() => initAll();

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
      version: 7,
      onCreate: (database, version) async {
        await _createAllTables(database);
        await _seedInitialData(database);
      },
      onUpgrade: (database, oldVersion, newVersion) async {
        if (oldVersion < 7) await _upgradeToV7(database);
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
      CREATE TABLE person_roles (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        role_name TEXT UNIQUE NOT NULL
      )
    ''');

    await database.execute('''
      CREATE TABLE officers (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        officer_id TEXT UNIQUE NOT NULL,
        id_number TEXT DEFAULT '',
        full_name TEXT NOT NULL,
        workplace TEXT DEFAULT ''
      )
    ''');

    await database.execute('''
      CREATE TABLE users (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        username TEXT UNIQUE NOT NULL,
        display_name TEXT DEFAULT '',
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
        task_type TEXT DEFAULT '',
        external_entity TEXT DEFAULT '',
        subject TEXT NOT NULL,
        details TEXT DEFAULT '',
        seized_items TEXT DEFAULT '',
        attached_exhibits TEXT DEFAULT '',
        custom_fields_json TEXT DEFAULT '{}',
        status TEXT NOT NULL,
        status_updated_at TEXT DEFAULT '',
        assignment_date TEXT NOT NULL,
        incident_date TEXT DEFAULT '',
        incident_location TEXT DEFAULT '',
        assigned_officer_name TEXT DEFAULT '',
        assigned_officer_id TEXT DEFAULT '',
        due_date TEXT DEFAULT '',
        notes TEXT DEFAULT '',
        folder_path TEXT DEFAULT '',
        created_by TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        record_hash TEXT DEFAULT ''
      )
    ''');

    await database.execute('''
      CREATE TABLE signal_persons (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        signal_id INTEGER DEFAULT 0,
        signal_uid TEXT DEFAULT '',
        person_id TEXT DEFAULT '',
        id_number TEXT DEFAULT '',
        full_name TEXT NOT NULL,
        governorate TEXT DEFAULT '',
        address TEXT DEFAULT '',
        mobile TEXT DEFAULT '',
        phone TEXT DEFAULT '',
        person_role TEXT DEFAULT '',
        role_type TEXT DEFAULT '',
        notes TEXT DEFAULT ''
      )
    ''');

    await database.execute('''
      CREATE TABLE signal_attachments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        signal_id INTEGER DEFAULT 0,
        signal_uid TEXT DEFAULT '',
        custom_name TEXT DEFAULT '',
        file_name TEXT DEFAULT '',
        file_path TEXT DEFAULT '',
        stored_rel_path TEXT DEFAULT '',
        file_type TEXT DEFAULT '',
        added_by TEXT DEFAULT '',
        created_at TEXT DEFAULT '',
        added_at TEXT DEFAULT ''
      )
    ''');

    await database.execute('''
      CREATE TABLE signal_status_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        signal_id INTEGER DEFAULT 0,
        signal_uid TEXT NOT NULL,
        status_name TEXT NOT NULL,
        performed_by TEXT NOT NULL,
        action_time TEXT NOT NULL,
        notes TEXT DEFAULT ''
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
      if (!isStandardCriminalDepartment(d)) {
        await database.insert(
          'dept_custom_categories',
          {'department': d, 'main_category': d, 'sub_name': 'مهمة / معاملة عامة'},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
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

    for (final role in ['مشتبه به', 'شاكي / مبلغ', 'شاهد', 'مطلوب', 'طرف ذو علاقة', 'مستفيد / مراجع']) {
      await database.insert('person_roles', {'role_name': role}, conflictAlgorithm: ConflictAlgorithm.ignore);
    }

    await database.insert('users', {
      'username': 'admin',
      'display_name': 'المدير العام',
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

  Future<void> _upgradeToV7(Database database) async {
    final alterStatements = [
      "ALTER TABLE users ADD COLUMN display_name TEXT DEFAULT ''",
      "ALTER TABLE users ADD COLUMN can_classify INTEGER DEFAULT 1",
      "ALTER TABLE officers ADD COLUMN officer_id TEXT DEFAULT ''",
      "ALTER TABLE officers ADD COLUMN id_number TEXT DEFAULT ''",
      "ALTER TABLE officers ADD COLUMN workplace TEXT DEFAULT ''",
      "ALTER TABLE signals ADD COLUMN task_type TEXT DEFAULT ''",
      "ALTER TABLE signals ADD COLUMN external_entity TEXT DEFAULT ''",
      "ALTER TABLE signals ADD COLUMN attached_exhibits TEXT DEFAULT ''",
      "ALTER TABLE signals ADD COLUMN custom_fields_json TEXT DEFAULT '{}'",
      "ALTER TABLE signals ADD COLUMN status_updated_at TEXT DEFAULT ''",
      "ALTER TABLE signals ADD COLUMN incident_date TEXT DEFAULT ''",
      "ALTER TABLE signals ADD COLUMN incident_location TEXT DEFAULT ''",
      "ALTER TABLE signals ADD COLUMN assigned_officer_name TEXT DEFAULT ''",
      "ALTER TABLE signals ADD COLUMN assigned_officer_id TEXT DEFAULT ''",
      "ALTER TABLE signals ADD COLUMN due_date TEXT DEFAULT ''",
      "ALTER TABLE signals ADD COLUMN notes TEXT DEFAULT ''",
      "ALTER TABLE signals ADD COLUMN folder_path TEXT DEFAULT ''",
      "ALTER TABLE signal_persons ADD COLUMN signal_uid TEXT DEFAULT ''",
      "ALTER TABLE signal_persons ADD COLUMN person_id TEXT DEFAULT ''",
      "ALTER TABLE signal_persons ADD COLUMN governorate TEXT DEFAULT ''",
      "ALTER TABLE signal_persons ADD COLUMN mobile TEXT DEFAULT ''",
      "ALTER TABLE signal_persons ADD COLUMN person_role TEXT DEFAULT ''",
      "ALTER TABLE signal_attachments ADD COLUMN signal_uid TEXT DEFAULT ''",
      "ALTER TABLE signal_attachments ADD COLUMN custom_name TEXT DEFAULT ''",
      "ALTER TABLE signal_attachments ADD COLUMN file_path TEXT DEFAULT ''",
      "ALTER TABLE signal_attachments ADD COLUMN created_at TEXT DEFAULT ''",
    ];
    for (final sql in alterStatements) {
      try {
        await database.execute(sql);
      } catch (_) {}
    }

    await database.execute(
      'CREATE TABLE IF NOT EXISTS person_roles (id INTEGER PRIMARY KEY AUTOINCREMENT, role_name TEXT UNIQUE NOT NULL)',
    );
    for (final role in ['مشتبه به', 'شاكي / مبلغ', 'شاهد', 'مطلوب', 'طرف ذو علاقة', 'مستفيد / مراجع']) {
      await database.insert('person_roles', {'role_name': role}, conflictAlgorithm: ConflictAlgorithm.ignore);
    }

    await database.execute(
      'CREATE TABLE IF NOT EXISTS dept_custom_categories (id INTEGER PRIMARY KEY AUTOINCREMENT, department TEXT NOT NULL, main_category TEXT NOT NULL, sub_name TEXT NOT NULL, UNIQUE(department, main_category, sub_name))',
    );
    await database.execute(
      'CREATE TABLE IF NOT EXISTS dept_custom_fields (id INTEGER PRIMARY KEY AUTOINCREMENT, department TEXT NOT NULL, field_label TEXT NOT NULL, UNIQUE(department, field_label))',
    );
    await database.execute(
      'CREATE TABLE IF NOT EXISTS signal_status_history (id INTEGER PRIMARY KEY AUTOINCREMENT, signal_id INTEGER DEFAULT 0, signal_uid TEXT NOT NULL, status_name TEXT NOT NULL, performed_by TEXT NOT NULL, action_time TEXT NOT NULL, notes TEXT DEFAULT \'\')',
    );

    for (final d in kDefaultDepartments) {
      if (!isStandardCriminalDepartment(d)) {
        await database.insert(
          'dept_custom_categories',
          {'department': d, 'main_category': d, 'sub_name': 'مهمة / معاملة عامة'},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    }
  }

  Future<Directory> createSignalArchiveFolder(String department, String folderLabel) async {
    final safeDept = department.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final safeLabel = folderLabel.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final dir = Directory(p.join(attachmentsDir.path, safeDept, '${DateTime.now().millisecondsSinceEpoch}_$safeLabel'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<void> recordSignalStatusAction({
    required String signalUid,
    required String statusName,
    required String performedBy,
    required String actionTime,
    String notes = '',
  }) async {
    if (db == null) return;
    await db!.insert('signal_status_history', {
      'signal_uid': signalUid,
      'status_name': statusName,
      'performed_by': performedBy,
      'action_time': actionTime,
      'notes': notes,
    });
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
            {'officer_id': idNum, 'id_number': idNum, 'full_name': fullName, 'workplace': workplace},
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

  Future<List<Map<String, dynamic>>> searchPersonsInCivilRegistry(String query) async {
    final out = <Map<String, dynamic>>[];
    final q = query.trim();
    if (q.isEmpty || civilDb == null || !civilDb!.isOpen) return out;

    final tables = await civilDb!.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' AND name NOT LIKE 'android_%'",
    );
    for (final t in tables) {
      final tName = t['name'].toString();
      final colsInfo = await civilDb!.rawQuery('PRAGMA table_info("$tName")');
      final colNames = colsInfo.map((c) => c['name'].toString()).toList();
      if (colNames.isEmpty) continue;

      final whereClause = colNames.map((c) => 'CAST("$c" AS TEXT) LIKE ?').join(' OR ');
      final args = List.filled(colNames.length, '%$q%');
      final rows = await civilDb!.rawQuery('SELECT * FROM "$tName" WHERE $whereClause LIMIT 20', args);

      for (final row in rows) {
        String idVal = '';
        String fullName = '';
        String govVal = '';
        String mobVal = '';
        String motherVal = '';

        for (final entry in row.entries) {
          final k = entry.key.toLowerCase();
          final v = (entry.value ?? '').toString().trim();
          if (v.isEmpty) continue;
          if (idVal.isEmpty && (k.contains('id') || k.contains('هوية') || RegExp(r'^\d{8,10}$').hasMatch(v))) {
            idVal = v;
          } else if (k.contains('mother') || k.contains('ام') || k.contains('الأم')) {
            motherVal = v;
          } else if (k.contains('mob') || k.contains('tel') || k.contains('phone') || k.contains('جوال') || k.contains('هاتف')) {
            mobVal = v;
          } else if (k.contains('gov') || k.contains('city') || k.contains('addr') || k.contains('محافظ') || k.contains('سكن') || k.contains('عنوان')) {
            govVal = govVal.isEmpty ? v : '$govVal - $v';
          } else if (k.contains('name') || k.contains('اسم') || k.contains('fname') || k.contains('full')) {
            fullName = fullName.isEmpty ? v : '$fullName $v';
          }
        }
        if (fullName.isEmpty) {
          fullName = row.values.map((e) => (e ?? '').toString().trim()).where((v) => v.isNotEmpty && v != idVal).take(4).join(' ');
        }
        out.add({
          'id': idVal.isEmpty ? q : idVal,
          'full_name': fullName,
          'governorate': govVal,
          'mobile': mobVal,
          'mother_name': motherVal,
        });
      }
    }
    return out;
  }

  Future<List<Map<String, dynamic>>> lookupCivilById(String query) async {
    final results = <Map<String, dynamic>>[];
    final q = query.trim();
    if (q.isEmpty) return results;

    if (db != null && db!.isOpen) {
      final offRows = await db!.query(
        'officers',
        where: 'id_number LIKE ? OR full_name LIKE ?',
        whereArgs: ['%$q%', '%$q%'],
        limit: 10,
      );
      for (final r in offRows) {
        results.add({
          'source': 'سجل الضباط (إكسل)',
          'id_number': r['id_number']?.toString() ?? '',
          'full_name': r['full_name']?.toString() ?? '',
          'workplace': r['workplace']?.toString() ?? '',
          'raw': r,
        });
      }
    }

    final civilMatches = await searchPersonsInCivilRegistry(q);
    for (final c in civilMatches) {
      results.add({
        'source': 'السجل المدني',
        'id_number': c['id']?.toString() ?? '',
        'full_name': c['full_name']?.toString() ?? '',
        'address': c['governorate']?.toString() ?? '',
        'raw': c,
      });
    }
    return results;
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

    final uids = signals.map((s) => s['signal_uid'].toString()).toList();
    final persons = <Map<String, dynamic>>[];
    final attachments = <Map<String, dynamic>>[];
    final actions = <Map<String, dynamic>>[];

    for (final uid in uids) {
      persons.addAll(await db!.query('signal_persons', where: 'signal_uid = ?', whereArgs: [uid]));
      attachments.addAll(await db!.query('signal_attachments', where: 'signal_uid = ?', whereArgs: [uid]));
      actions.addAll(await db!.query('signal_status_history', where: 'signal_uid = ?', whereArgs: [uid]));
    }

    final payload = <String, dynamic>{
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
      'signal_status_history': actions,
    };

    final jsonBytes = utf8.encode(jsonEncode(payload));
    archive.addFile(ArchiveFile('archive_data.json', jsonBytes.length, jsonBytes));

    for (final att in attachments) {
      final fPath = att['file_path'].toString();
      if (fPath.isNotEmpty) {
        final f = File(fPath);
        if (await f.exists()) {
          final fb = await f.readAsBytes();
          archive.addFile(ArchiveFile('attachments/${p.basename(fPath)}', fb.length, fb));
        }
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

    final restoredFilesMap = <String, String>{};
    ArchiveFile? jsonFile;
    for (final file in archive) {
      if (file.name == 'archive_data.json') {
        jsonFile = file;
      } else if (file.isFile && file.name.startsWith('attachments/')) {
        final fname = p.basename(file.name);
        final outF = File(p.join(attachmentsDir.path, fname));
        await outF.writeAsBytes(file.content as List<int>, flush: true);
        restoredFilesMap[fname] = outF.path;
      }
    }

    if (jsonFile == null) {
      return 'ملف النسخة الاحتياطية غير صالح (لا يحتوي على بيانات الأرشيف).';
    }

    final data = jsonDecode(utf8.decode(jsonFile.content as List<int>)) as Map<String, dynamic>;
    final sigList = (data['signals'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
    final perList = (data['signal_persons'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
    final attList = (data['signal_attachments'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
    final actList = (data['signal_status_history'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();

    int mergedCount = 0;

    await db!.transaction((txn) async {
      for (final d in (data['departments'] as List<dynamic>? ?? [])) {
        await txn.insert('departments', {'name': d['name']}, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      for (final c in (data['main_categories'] as List<dynamic>? ?? [])) {
        await txn.insert('main_categories', {'name': c['name']}, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      for (final sc in (data['sub_categories'] as List<dynamic>? ?? [])) {
        await txn.insert(
          'sub_categories',
          {'main_category': sc['main_category'], 'sub_name': sc['sub_name']},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      for (final dc in (data['dept_custom_categories'] as List<dynamic>? ?? [])) {
        await txn.insert(
          'dept_custom_categories',
          {'department': dc['department'], 'main_category': dc['main_category'], 'sub_name': dc['sub_name']},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      for (final df in (data['dept_custom_fields'] as List<dynamic>? ?? [])) {
        await txn.insert(
          'dept_custom_fields',
          {'department': df['department'], 'field_label': df['field_label']},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }

      for (final s in sigList) {
        final uid = s['signal_uid'].toString();
        final existing = await txn.query('signals', where: 'signal_uid = ?', whereArgs: [uid]);
        final rowMap = Map<String, dynamic>.from(s)..remove('id');
        rowMap.putIfAbsent('custom_fields_json', () => '{}');

        if (existing.isNotEmpty) {
          await txn.update('signals', rowMap, where: 'signal_uid = ?', whereArgs: [uid]);
          await txn.delete('signal_persons', where: 'signal_uid = ?', whereArgs: [uid]);
          await txn.delete('signal_attachments', where: 'signal_uid = ?', whereArgs: [uid]);
          await txn.delete('signal_status_history', where: 'signal_uid = ?', whereArgs: [uid]);
        } else {
          await txn.insert('signals', rowMap);
        }

        for (final pItem in perList.where((x) => x['signal_uid'] == uid)) {
          final pm = Map<String, dynamic>.from(pItem)..remove('id');
          await txn.insert('signal_persons', pm);
        }
        for (final aItem in attList.where((x) => x['signal_uid'] == uid)) {
          final am = Map<String, dynamic>.from(aItem)..remove('id');
          final base = p.basename(am['file_path'].toString());
          if (restoredFilesMap.containsKey(base)) {
            am['file_path'] = restoredFilesMap[base];
          }
          await txn.insert('signal_attachments', am);
        }
        for (final acItem in actList.where((x) => x['signal_uid'] == uid)) {
          final acm = Map<String, dynamic>.from(acItem)..remove('id');
          await txn.insert('signal_status_history', acm);
        }
        mergedCount++;
      }
    });

    final scope = data['department_scope'] ?? 'النسخة الاحتياطية';
    return 'تم دمج وتحديث ($mergedCount) ملف بنجاح من ($scope).';
  }
}
