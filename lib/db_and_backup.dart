import 'dart:convert';
import 'dart:io';
import 'package:archive/archive_io.dart';
import 'package:excel/excel.dart' as xl;
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'security_and_license.dart';

const String kAppVersion = 'v2.1';

String normalizeArabicName(String input) {
  var s = input.trim();
  s = s.replaceAll(RegExp(r'[\u064B-\u065F\u0670\u0640]'), '');
  s = s.replaceAll(RegExp(r'[أإآٱؤئء]'), 'ا');
  s = s.replaceAll('ة', 'ه');
  s = s.replaceAll('ي', 'ى');
  s = s.replaceAll(RegExp(r'\s+'), '');
  return s.toLowerCase();
}

String sqlNormalizeColumn(String colName) {
  return "REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(TRIM(COALESCE($colName,'')), ' ', ''), 'أ', 'ا'), 'إ', 'ا'), 'آ', 'ا'), 'ؤ', 'ا'), 'ئ', 'ا'), 'ة', 'ه'), 'ي', 'ى'), 'ـ', '')";
}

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

const List<String> kCriminalDepartments = [
  'المدير العام',
  'نائب المدير العام',
  'قسم المعلومات',
  'قسم معسكر جباليا',
  'قسم جباليا النزلة',
  'قسم بيت لاهيا',
  'قسم بيت حانون',
];

const List<String> kSignalActionStatuses = [
  'قيد العمل',
  'منجز',
  'حفظ مؤقت',
  'تنازل',
  'تعهد',
  'نشاط منجز',
  'خارج الاختصاص',
];

const List<String> kClosedActionStatuses = [
  'منجز',
  'تنازل',
  'تعهد',
  'نشاط منجز',
  'خارج الاختصاص',
];

const List<String> kExhibitTypes = [
  'لا يوجد مبرزات',
  'جوالات مسروقة / مضبوطة',
  'أسلحة وذخائر مضبوطة',
  'أموال مضبوطة',
  'مركبات مسروقة / مضبوطة',
  'دراجات مسروقة / مضبوطة',
  'أجهزة كهربائية وإلكترونية',
  'مواد مخدرة وممنوعات',
  'مستندات وأوراق رسمية',
  'مبرزات ومضبوطات أخرى',
];

const List<String> kExternalEntities = [
  'تحقيق معسكر جباليا',
  'تحقيق جباليا النزلة',
  'تحقيق بيت لاهيا',
  'تحقيق بيت حانون',
  'النيابة العامة',
  'مدير المركز',
  'مفتش التحقيق',
  'مدير الدائرة',
  'أخرى',
];
const Map<String, List<String>> kDefaultClassifications = {
  'الجرائم المتعلقة بالأموال': [
    'سرقة المساكن',
    'السطو على المساكن',
    'سرقة المتاجر او المحلات التجارية',
    'السطو على المتاجر او المحلات التجارية',
    'سرقة مؤسسات أو السطو عليها',
    'سرقة السيارات',
    'سرقة دراجات نارية',
    'سرقة جوالات',
    'سرقة المعادن ثمينة',
    'سرقة اجهزة إلكترونية',
    'سرقة محلات الصرافة أو البنوك أو السطو عليها',
    'السلب والنهب وإغتصاب المال بالإكراه بالطريق العام أو قطع الطرق',
    'النشل',
    'الشروع بالسرقة',
    'الشروع بالسطو',
    'الشروع بسلب أو نهب في الطريق العام',
    'سرقات أخرى مرتكبة بظروف متعددة',
    'حيازة أموال مسروقة أو استحصل عليها بصورة غير مشروعة',
    'النصب والإحتيال',
    'خيانة الأمانة أو سوء أو أسائة الأئتمان أو التبديد',
    'ادعاء السحر والشعوذة',
    'تزوير الأوراق والمستندات والوثائق الرسمية أو العرفية',
    'تزييف المسكوكات النقدية أو تزوير وتقليد الأوراق المالية وتداولها وترويجها',
    'اصدار أو تحرير شك بدون رصيد',
    'جرائم أخرى متعلقة بالأموال',
  ],
  'جرائم ضد افراد الناس': [
    'القتل العمد مع سبق الأصرار والترصد',
    'القتل شبه العمد أو الضرب المفضي للموت',
    'قتل الخطأ أو على وجه الخطأ',
    'الشروع بالقتل العمد',
    'القتل بالترك في الحوادث المرورية',
    'جرائم الترك الغير مشروع',
    'التهديد والتوعد',
    'الابتزاز',
    'الشروع بالانتحار "ايذاء النفس"',
    'الإنتحار "المفضي للموت"',
    'اللقيط أو اخفاء الولادة',
    'الايذاء أو الإعتداء الشديد أو الجسيم المفضي إلى عاهة',
    'الإيذاء الإعتيادي أو البسيط أو الخفيف أو الجروح أو الشج',
    'خرق حرمة المنازل والتعدي والدخول فيها بصورة غير مشروعة أو لإرتكاب جريمة',
    'خطف الذكور البالغين',
    'خطف الأناث البالغات',
    'خطف الأطفال أو القاصرين أو غير الباغين أو غير الراشدين',
    'الشروع بالخطف',
    'حجز حرية الأشخاص وأعتقالهم أو القبض عليهم أو حبسهم بصورة غير مشروعة',
    'السب والشتم والذم والقدح والتحقير والتشهير والنيل من سمعة الأشخاص',
    'انتحال شخصية مواطن',
    'ايذاء الاخرين بالخطأ',
    'ايذاء النفس بالخطأ',
    'تسم غذائي',
  ],
  'الجرائم المضرة بالنظام العام': [
    'نشر الأكاذيب بغرض التخويف "الاشاعات"',
    'التجمهر الغير مشروع',
    'الشغب',
    'دخول عنوة بقصد وضع اليد وأبقائها',
    'المشاجرة',
    'الجرائم المتعلقة بالأديان والمقامات',
    'تكدير صفو الطمأنينة العامة "إزعاج الناس"',
    'جرائم المرتكبة ضد قانون المخدرات',
    'استعمال المسكرات أو صناعتها أو جلبها أو حيازتها او ترويجها المخالف للشريعة الإسلامية أو القانون',
    'مخالفة قانون أو نظام جوازات السفر والإقامة والاجانب',
    'السفر عبر الانفاق لمصر',
    'التسول',
    'لعب القمار',
    'مخالفة قانون أو نظام الأسلحة النارية والمتفجرات وما إليها',
    'تداول عملات مزيفة أو مقلدة',
    'التفجيرات الميدانية',
    'التشيع',
    'المكرهة العامة',
    'الجرائم المرتكبة ضد قانون الأثار',
    'الانحراف الفكري',
    'جرائم أخرى ضد النظام العام',
    'حيازة آلة حادة',
  ],
  'الجرائم التي تقع على الآداب العامة': [
    'الاغتصاب الجنسي',
    'الزنا',
    'زنا المحارم',
    'تحرش جنسي',
    'تحرش جنسي محارم',
    'السحاق',
    'فعل قوم لوط',
    'أعمال منافية للحياء',
    'التلصص',
    'التعاطي بالبغاء أو الدعارة',
    'التوسط بالبغاء و التحريض على الفسق والفجور',
    'الخلوة الغير مشروعة',
    'الإجهاض أو المساعدة على الإجهاض',
    'اشتباه اخلاقي',
    'جرائم أخرى مخلة بالأداب العامة',
  ],
  'الجرائم الالكترونية': [
    'ذم أو سب أو قدح أو تحقير أو تشهير عبر الجوال او الانترنت',
    'سرقة أرصدة الكترونية',
    'فحص جوالات',
    'اختراق شبكات أو انظمة المعلومات',
    'فحص حسابات الكترونية',
    'تهديد ووعيد عبر الجوال او الانترنت',
    'تحليل فيديو',
    'تحليل صوت',
    'متابعة سرقة اجهزة الكترونية',
    'انتحال شخصية عبر الانترنت',
    'تحريض عبر الانترنت على اعمال غير مشروعة',
    'استقبال حوالات مالية مشبوهة أو بشكل مشبوه',
    'مواد مخلة على الحاسوب',
    'اختراق المواقع الالكترونية',
    'انتحال شخصية عبر الجوال',
    'نصب واحتيال وجرائم التعدى على الأموال بشكل الكتروني',
    'مواد مخلة على الهاتف',
    'معاكسة أو إزعاج مواطنين عبر الجوال او الانترنت',
    'الابتزاز الكتروني',
    'انتهاك حقوق ملكية وفكرية عبر الانترنت',
    'تسول الكتروني',
    'تزوير معلومات',
    'التقاط أو نسخ أو نشر صور لشخص بطريقة غير مشروعة',
    'فحص حاسوب',
    'فحص أجهزة تكنولوجية أخرى',
    'استقبال طرود بريدية غير مشروعة أو بشكل غير مشروع',
    'مواد مخلة على حسابات الكترونية شخصية',
    'سرقة الحسابات الالكترونية',
    'سرقة المعلومات والبيانات الالكترونية',
    'دخول حساب الكتروني بطريقة غير مشروعة',
    'سرقة حسابات بطاقات ائتمان',
  ],
  'جرائم الإخلال بحقوق الأبوة والأبناء': [
    'عقوق الوالدين',
    'اهمال أحد الوالدين لأبنائه أو لأسرته',
    'تشرد الابناء',
    'الإخلال بحقوق الوصايا أو التبني',
    'جرائم أخرى تتعلق بحقوق الأبوة أو الأسرة',
  ],
  'جرائم التعدي على الأملاك العامة أو الخاصة أو إتلاف المال': [
    'الحريق الجنائي أو العمد أو الإتلاف عمداً بواسطة النار أو اضرام الحرائق',
    'الحريق على وجه الخطأ أو الأهمال او الإتلاف بواسطة النار بأهمال',
    'جرائم أخرى ضد الأملاك العامة أو الخاصة أو إتلاف المال',
  ],
  'الجرائم التي تقع ضد ممارسة السلطة المشروعة': [
    'الرشوة وسوء استعمال الوظيفة',
    'الإهمال من قبل الموظفين',
    'الحريق الجنائي أو العمد أو الإتلاف عمداً بواسطة النار أو اضرام الحرائق',
    'مخالفة أوامر مشروعة',
    'انتحال شخصية موظف عام',
    'الأخبار أو الشهادة أو اليمين الكاذبة',
    'التستر على مجرم أو تهريب السجناء',
    'اهانة أو ذم أو قدح أو تحقير الموظفين العمومين أو التعدي عليهم',
    'الاعتداء على مأموري البوليس أو اعاقة عملهم',
    'جرائم أخرى ضد السلطة المشروعة',
  ],
  'الجرائم الأمنية': [
    'تخابر مع العدو الصهيوني',
    'تخابر مع دول أخرى',
    'تخابر مع رام الله',
    'اشتباه أمني',
  ],
  'الجرائم التي تمس الاقتصاد الوطني': [
    'الاحتكار',
    'تهريب البضائع',
    'بيع المواد الفاسدة أو الأطعمة الغير نظيفة',
    'اختلاس الوزن',
    'بيع تبغ غير مجمرك',
    'بضائع غير مطابقة للمواصفات',
    'عدم إعلان عن اسعار البضائع',
    'الغش التجاري',
    'جرائم أخرى تمس بالأقتصاد الوطني',
  ],
  'الجرائم الأخرى': [
    'تجاوزات المؤسسات والشركات والتجارية',
    'مطلوب للعدالة أو الانتربول الدولي',
    'تجاوزات كوادر الشرطة',
    'اشتباه جنائي',
    'جرائم أخرى عدا المذكورة أعلاه',
  ],
  'المحاضر': [
    'بحث وتحري',
    'اصابات و شهداء الانفاق التجارية',
    'اصابات اخرى',
    'شهداء واصابات من قبل العدو الصهيوني',
    'اصابات العمل',
    'وفيات مشته بها',
    'سقوط من علو',
    'اعتقال من قبل الاحتلال',
    'اصابات و شهداء انفاق المقاومة',
    'محضر تغيب',
    'محضر حريق',
    'محضر غريق',
  ],
};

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

  Database? primaryDb;
  Database? previewDb;
  String? previewDepartmentName;
  String? previewFileName;
  String? previewFilesDir;

  Database? get db => previewDb ?? primaryDb;
  bool get isPreviewMode => previewDb != null;

  Database? civilDb;
  String rootDir = '/storage/emulated/0/WatanArchive';
  String dbPath = '';
  String civilDbPath = '';
  int civilUsersCount = 0;

  String get filesRootDir => previewFilesDir ?? p.join(rootDir, 'Archive_Files');

  bool isCriminalDepartment(String dept) {
    return kCriminalDepartments.contains(dept.trim());
  }

  Future<void> initDatabase() async {
    await Directory(rootDir).create(recursive: true);
    await Directory(p.join(rootDir, 'Archive_Files')).create(recursive: true);

    dbPath = p.join(rootDir, 'watan_archive.db');
    primaryDb = await openDatabase(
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
    await primaryDb!.delete('dept_custom_categories', where: 'main_category LIKE ?', whereArgs: ['%المالية والإدارية%']);
    await primaryDb!.delete('main_categories', where: 'name LIKE ?', whereArgs: ['%المالية والإدارية%']);    
  }

  Future<void> closePreviewBackup() async {
    try {
      if (previewDb != null && previewDb!.isOpen) {
        await previewDb!.close();
      }
    } catch (_) {}
    previewDb = null;
    previewDepartmentName = null;
    previewFileName = null;
    previewFilesDir = null;
  }

  Future<void> _createAllTables(Database database) async {
    await database.execute(
      'CREATE TABLE departments (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT UNIQUE NOT NULL)',
    );
    await database.execute(
      'CREATE TABLE main_categories (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT UNIQUE NOT NULL)',
    );
    await database.execute(
      'CREATE TABLE sub_categories (id INTEGER PRIMARY KEY AUTOINCREMENT, main_category TEXT NOT NULL, sub_name TEXT NOT NULL, UNIQUE(main_category, sub_name))',
    );
    await database.execute(
      'CREATE TABLE dept_custom_categories (id INTEGER PRIMARY KEY AUTOINCREMENT, department TEXT NOT NULL, main_category TEXT NOT NULL, sub_name TEXT NOT NULL, UNIQUE(department, main_category, sub_name))',
    );
    await database.execute(
      'CREATE TABLE dept_custom_fields (id INTEGER PRIMARY KEY AUTOINCREMENT, department TEXT NOT NULL, field_label TEXT NOT NULL, UNIQUE(department, field_label))',
    );
    await database.execute(
      'CREATE TABLE department_tasks (id INTEGER PRIMARY KEY AUTOINCREMENT, department_name TEXT NOT NULL, task_name TEXT NOT NULL, UNIQUE(department_name, task_name))',
    );
    await database.execute(
      'CREATE TABLE person_roles (id INTEGER PRIMARY KEY AUTOINCREMENT, role_name TEXT UNIQUE NOT NULL)',
    );
    await database.execute(
      'CREATE TABLE officers (id INTEGER PRIMARY KEY AUTOINCREMENT, officer_id TEXT UNIQUE NOT NULL, full_name TEXT NOT NULL, workplace TEXT DEFAULT \'\')',
    );
    await database.execute('''
      CREATE TABLE users (
        username TEXT PRIMARY KEY,
        display_name TEXT NOT NULL,
        password_hash TEXT NOT NULL,
        pattern_hash TEXT DEFAULT '',
        biometric_enabled INTEGER DEFAULT 0,
        is_active INTEGER DEFAULT 1,
        role_level TEXT NOT NULL,
        department TEXT NOT NULL,
        can_add INTEGER DEFAULT 1,
        can_edit INTEGER DEFAULT 1,
        can_delete INTEGER DEFAULT 0,
        can_transfer INTEGER DEFAULT 1,
        can_reports INTEGER DEFAULT 1,
        can_civil_lookup INTEGER DEFAULT 1,
        can_classify INTEGER DEFAULT 1
      )
    ''');
    await database.execute('''
      CREATE TABLE signals (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        signal_uid TEXT UNIQUE NOT NULL,
        signal_number TEXT NOT NULL,
        direction TEXT NOT NULL,
        department TEXT NOT NULL,
        main_category TEXT DEFAULT '',
        sub_category TEXT DEFAULT '',
        task_type TEXT NOT NULL,
        external_entity TEXT NOT NULL,
        subject TEXT NOT NULL,
        custom_fields_json TEXT DEFAULT '{}',
        status TEXT NOT NULL,
        status_updated_at TEXT DEFAULT '',
        assignment_date TEXT DEFAULT '',
        incident_date TEXT DEFAULT '',
        incident_location TEXT DEFAULT '',
        attached_exhibits TEXT DEFAULT '',
        assigned_officer_name TEXT DEFAULT '',
        assigned_officer_id TEXT DEFAULT '',
        due_date TEXT NOT NULL,
        notes TEXT DEFAULT '',
        folder_path TEXT NOT NULL,
        created_by TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await database.execute('''
      CREATE TABLE signal_status_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        signal_uid TEXT NOT NULL,
        status_name TEXT NOT NULL,
        action_time TEXT NOT NULL,
        performed_by TEXT NOT NULL,
        notes TEXT DEFAULT ''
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
  }

  Future<void> _seedInitialData(Database database) async {
    for (final d in kDefaultDepartments) {
      await database.insert('departments', {'name': d}, conflictAlgorithm: ConflictAlgorithm.ignore);
      if (!isCriminalDepartment(d)) {
        await database.insert(
          'dept_custom_categories',
          {'department': d, 'main_category': d, 'sub_name': 'مهمة / معاملة عامة'},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    }

    for (final entry in kDefaultClassifications.entries) {
      await database.insert('main_categories', {'name': entry.key}, conflictAlgorithm: ConflictAlgorithm.ignore);
      for (final sub in entry.value) {
        await database.insert(
          'sub_categories',
          {'main_category': entry.key, 'sub_name': sub},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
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
      'is_active': 1,
      'role_level': 'admin',
      'department': 'المدير العام',
      'can_add': 1,
      'can_edit': 1,
      'can_delete': 1,
      'can_transfer': 1,
      'can_reports': 1,
      'can_civil_lookup': 1,
      'can_classify': 1,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<void> _upgradeToV2(Database database) async {
    await database.execute('CREATE TABLE IF NOT EXISTS main_categories (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT UNIQUE NOT NULL)');
    await database.execute('CREATE TABLE IF NOT EXISTS sub_categories (id INTEGER PRIMARY KEY AUTOINCREMENT, main_category TEXT NOT NULL, sub_name TEXT NOT NULL, UNIQUE(main_category, sub_name))');
    await database.execute('CREATE TABLE IF NOT EXISTS signal_status_history (id INTEGER PRIMARY KEY AUTOINCREMENT, signal_uid TEXT NOT NULL, status_name TEXT NOT NULL, action_time TEXT NOT NULL, performed_by TEXT NOT NULL, notes DEFAULT \'\')');
    try { await database.execute("ALTER TABLE users ADD COLUMN is_active INTEGER DEFAULT 1"); } catch (_) {}
    try { await database.execute("ALTER TABLE signals ADD COLUMN main_category TEXT DEFAULT ''"); } catch (_) {}
    try { await database.execute("ALTER TABLE signals ADD COLUMN sub_category TEXT DEFAULT ''"); } catch (_) {}
    try { await database.execute("ALTER TABLE signals ADD COLUMN status_updated_at TEXT DEFAULT ''"); } catch (_) {}
    for (final entry in kDefaultClassifications.entries) {
      await database.insert('main_categories', {'name': entry.key}, conflictAlgorithm: ConflictAlgorithm.ignore);
      for (final sub in entry.value) {
        await database.insert('sub_categories', {'main_category': entry.key, 'sub_name': sub}, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    }
  }

  Future<void> _upgradeToV3(Database database) async {
    await database.execute('CREATE TABLE IF NOT EXISTS officers (id INTEGER PRIMARY KEY AUTOINCREMENT, officer_id TEXT UNIQUE NOT NULL, full_name TEXT NOT NULL)');
    try { await database.execute("ALTER TABLE signals ADD COLUMN assignment_date TEXT DEFAULT ''"); } catch (_) {}
    try { await database.execute("ALTER TABLE signals ADD COLUMN incident_date TEXT DEFAULT ''"); } catch (_) {}
    try { await database.execute("ALTER TABLE signals ADD COLUMN incident_location TEXT DEFAULT ''"); } catch (_) {}
    try { await database.execute("ALTER TABLE signals ADD COLUMN attached_exhibits TEXT DEFAULT ''"); } catch (_) {}
    try { await database.execute("ALTER TABLE signals ADD COLUMN assigned_officer_name TEXT DEFAULT ''"); } catch (_) {}
    try { await database.execute("ALTER TABLE signals ADD COLUMN assigned_officer_id TEXT DEFAULT ''"); } catch (_) {}
  }

  Future<void> _upgradeToV4(Database database) async {
    try { await database.execute("ALTER TABLE officers ADD COLUMN workplace TEXT DEFAULT ''"); } catch (_) {}
  }

  Future<void> _upgradeToV5(Database database) async {
    try { await database.execute('ALTER TABLE users ADD COLUMN can_classify INTEGER DEFAULT 1'); } catch (_) {}
  }

  Future<void> _upgradeToV6(Database database) async {
    await database.execute(
      'CREATE TABLE IF NOT EXISTS dept_custom_categories (id INTEGER PRIMARY KEY AUTOINCREMENT, department TEXT NOT NULL, main_category TEXT NOT NULL, sub_name TEXT NOT NULL, UNIQUE(department, main_category, sub_name))',
    );
    await database.execute(
      'CREATE TABLE IF NOT EXISTS dept_custom_fields (id INTEGER PRIMARY KEY AUTOINCREMENT, department TEXT NOT NULL, field_label TEXT NOT NULL, UNIQUE(department, field_label))',
    );
    try { await database.execute("ALTER TABLE signals ADD COLUMN custom_fields_json TEXT DEFAULT '{}'"); } catch (_) {}
    for (final d in kDefaultDepartments) {
      if (!isCriminalDepartment(d)) {
        await database.insert(
          'dept_custom_categories',
          {'department': d, 'main_category': d, 'sub_name': 'مهمة / معاملة عامة'},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    }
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
          final row = sheet.row(r);
          if (row.length < 2) continue;
          final c0 = (row[0]?.value ?? '').toString().trim();
          final c1 = (row[1]?.value ?? '').toString().trim();
          final c2 = row.length >= 3 ? (row[2]?.value ?? '').toString().trim() : '';
          if (c0.isEmpty || c1.isEmpty) continue;

          String officerId = '';
          String fullName = '';
          if (RegExp(r'^\d{5,}$').hasMatch(c0)) {
            officerId = c0;
            fullName = c1;
          } else if (RegExp(r'^\d{5,}$').hasMatch(c1)) {
            officerId = c1;
            fullName = c0;
          } else {
            continue;
          }

          await txn.insert(
            'officers',
            {'officer_id': officerId, 'full_name': fullName, 'workplace': c2},
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          imported++;
        }
      });

      if (imported == 0) {
        return {
          'ok': false,
          'message': 'لم يتم العثور على بيانات ضباط صالحة! تأكد من أعمدة: رقم الهوية، الاسم الرباعي، مكان العمل.',
        };
      }
      return {'ok': true, 'message': 'تم ربط واستيراد ($imported) ضابط مع مكان العمل بنجاح!'};
    } catch (e) {
      return {'ok': false, 'message': 'فشل قراءة ملف الإكسل: $e'};
    }
  }

  Future<Map<String, dynamic>> unifiedQuickInquiry(String rawQuery) async {
    final q = rawQuery.trim();
    if (q.isEmpty || db == null) {
      return {'civil': <Map<String, dynamic>>[], 'cases': <Map<String, dynamic>>[]};
    }

    final civilMatches = await searchPersonsInCivilRegistry(q);
    final allSignals = await db!.query('signals', orderBy: 'created_at DESC');
    final matchedCases = <Map<String, dynamic>>[];

    for (final s in allSignals) {
      final uid = s['signal_uid'].toString();
      if (s['signal_number'].toString().contains(q) || isFuzzyArabicMatch(q, s['subject'].toString())) {
        matchedCases.add(Map<String, dynamic>.from(s));
        continue;
      }
      final persons = await db!.query('signal_persons', where: 'signal_uid = ?', whereArgs: [uid]);
      for (final pr in persons) {
        if (pr['person_id'].toString().contains(q) || isFuzzyArabicMatch(q, pr['full_name'].toString())) {
          final caseCopy = Map<String, dynamic>.from(s);
          caseCopy['_matched_person'] = '${pr['full_name']} (${pr['person_role']} - ${pr['person_id']})';
          matchedCases.add(caseCopy);
          break;
        }
      }
    }

    return {'civil': civilMatches, 'cases': matchedCases};
  }

  Future<void> recordSignalStatusAction({
    required String signalUid,
    required String statusName,
    required String performedBy,
    String actionTime = '',
    String notes = '',
  }) async {
    if (db == null) return;
    final stamp = actionTime.isNotEmpty
        ? actionTime
        : DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now());
    await db!.insert('signal_status_history', {
      'signal_uid': signalUid,
      'status_name': statusName,
      'action_time': stamp,
      'performed_by': performedBy,
      'notes': notes,
    });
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
  Future<Map<String, dynamic>> autoDiscoverAndConnectCivilRegistry() async {
    final savedPointer = File(p.join(rootDir, 'civil_db_path.txt'));
    final candidatePaths = <String>[];

    if (await savedPointer.exists()) {
      final pStr = (await savedPointer.readAsString()).trim();
      if (pStr.isNotEmpty) candidatePaths.add(pStr);
    }

    candidatePaths.add(p.join(rootDir, 'aids.db'));
    candidatePaths.add('/storage/emulated/0/aids.db');
    candidatePaths.add('/storage/emulated/0/Download/aids.db');
    candidatePaths.add('/storage/emulated/0/Downloads/aids.db');
    candidatePaths.add('/storage/emulated/0/Documents/aids.db');

    for (final cPath in candidatePaths) {
      if (await File(cPath).exists()) {
        final res = await connectCivilRegistry(cPath);
        if (res['ok'] == true) return res;
      }
    }

    final scanDirs = [
      Directory('/storage/emulated/0'),
      Directory('/storage/emulated/0/Download'),
      Directory('/storage/emulated/0/Documents'),
      Directory(rootDir),
    ];

    for (final dir in scanDirs) {
      try {
        if (!await dir.exists()) continue;
        await for (final entity in dir.list(recursive: false, followLinks: false)) {
          if (entity is File && entity.path.toLowerCase().endsWith('.db')) {
            if (p.basename(entity.path) == 'watan_archive.db') continue;
            final res = await connectCivilRegistry(entity.path);
            if (res['ok'] == true) return res;
          } else if (entity is Directory && !entity.path.contains('/Android')) {
            try {
              await for (final sub in entity.list(recursive: false, followLinks: false)) {
                if (sub is File && sub.path.toLowerCase().endsWith('.db')) {
                  if (p.basename(sub.path) == 'watan_archive.db') continue;
                  final res = await connectCivilRegistry(sub.path);
                  if (res['ok'] == true) return res;
                }
              }
            } catch (_) {}
          }
        }
      } catch (_) {}
    }

    return {'ok': false, 'message': 'لم يتم العثور على قاعدة السجل المدني تلقائياً؛ اخترها يدوياً.'};
  }

  Future<Map<String, dynamic>> connectCivilRegistry(String path) async {
    try {
      final f = File(path);
      if (!await f.exists()) {
        return {'ok': false, 'message': 'الملف غير موجود في المسار: $path'};
      }
      final fileSize = await f.length();
      if (fileSize < 1024 * 50) {
        return {'ok': false, 'message': 'حجم الملف صغير جداً (${fileSize} بايت) وليس قاعدة سجل مدني صالحة!'};
      }

      final raf = await f.open(mode: FileMode.read);
      final header = await raf.read(16);
      await raf.close();
      final headerStr = String.fromCharCodes(header);
      if (!headerStr.startsWith('SQLite format 3')) {
        return {'ok': false, 'message': 'الملف المختار ليس قاعدة بيانات SQLite صالحة!'};
      }

      if (civilDb != null && civilDb!.isOpen) {
        await civilDb!.close();
        civilDb = null;
      }

      final test = await openReadOnlyDatabase(path);
      final check = await test.rawQuery("SELECT name FROM sqlite_master WHERE type='table' AND name='users'");
      if (check.isEmpty) {
        await test.close();
        return {'ok': false, 'message': 'قاعدة البيانات لا تحتوي على جدول (users) الخاص بالسجل المدني!'};
      }

      final countRes = await test.rawQuery('SELECT COUNT(*) as cnt FROM users');
      final totalRows = (countRes.first['cnt'] as int?) ?? 0;

      civilDb = test;
      civilDbPath = path;
      civilUsersCount = totalRows;

      final savedPointer = File(p.join(rootDir, 'civil_db_path.txt'));
      await savedPointer.writeAsString(path);

      return {
        'ok': true,
        'message': 'تم ربط قاعدة السجل المدني بنجاح! (عدد السجلات: $totalRows مواطن)\nالمسار: ${p.basename(path)}',
      };
    } catch (e) {
      return {'ok': false, 'message': 'فشل ربط السجل المدني: $e'};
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

  Future<List<Map<String, dynamic>>> searchPersonsInCivilRegistry(String queryInput) async {
    final q = queryInput.trim();
    if (civilDb == null || !civilDb!.isOpen) {
      await autoDiscoverAndConnectCivilRegistry();
    }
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

  Future<String> exportBackupZip({String? specificDepartment}) async {
    final stamp = DateFormat('yyyy-MM-dd_HH-mm-ss').format(DateTime.now());
    final isDept = specificDepartment != null && specificDepartment != 'جميع الأقسام';
    final safeTag = isDept ? specificDepartment.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_') : 'ALL';
    final zipPath = p.join(rootDir, 'WatanBackup_${safeTag}_$stamp.zip');

    final encoder = ZipFileEncoder();
    encoder.create(zipPath);

    final meta = {
      'type': isDept ? 'department' : 'full',
      'department': isDept ? specificDepartment : 'ALL',
      'backup_serial': stamp,
      'exported_at': DateTime.now().toIso8601String(),
    };

    final activeDb = primaryDb!;
    final baseFilesDir = p.join(rootDir, 'Archive_Files');

    if (!isDept) {
      encoder.addFile(File(dbPath), 'watan_archive.db');
      final fDir = Directory(baseFilesDir);
      if (await fDir.exists()) {
        await encoder.addDirectory(fDir, includeDirName: true);
      }
    } else {
      final signals = await activeDb.query('signals', where: 'department = ?', whereArgs: [specificDepartment]);
      final uids = signals.map((e) => e['signal_uid'].toString()).toList();
      final persons = <Map<String, dynamic>>[];
      final atts = <Map<String, dynamic>>[];
      final history = <Map<String, dynamic>>[];
      for (final u in uids) {
        persons.addAll(await activeDb.query('signal_persons', where: 'signal_uid = ?', whereArgs: [u]));
        atts.addAll(await activeDb.query('attachments', where: 'signal_uid = ?', whereArgs: [u]));
        history.addAll(await activeDb.query('signal_status_history', where: 'signal_uid = ?', whereArgs: [u]));
      }
      final payloadFile = File(p.join(rootDir, 'dept_payload.json'));
      await payloadFile.writeAsString(jsonEncode({
        'department': specificDepartment,
        'signals': signals,
        'signal_persons': persons,
        'attachments': atts,
        'signal_status_history': history,
      }));
      encoder.addFile(payloadFile, 'dept_payload.json');
      await payloadFile.delete();

      final deptFolder = Directory(p.join(baseFilesDir, safeTag));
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

  Future<String> previewBackupZipIsolated(String zipFilePath) async {
    await closePreviewBackup();
    final bytes = await File(zipFilePath).readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);

    Map<String, dynamic> meta = {'type': 'full'};
    for (final file in archive) {
      if (file.name == 'backup_meta.json' && file.isFile) {
        meta = jsonDecode(utf8.decode(file.content as List<int>));
      }
    }

    final sandboxDir = Directory(p.join(rootDir, 'Preview_Sandbox_${DateTime.now().millisecondsSinceEpoch}'));
    await sandboxDir.create(recursive: true);
    final sandboxFiles = Directory(p.join(sandboxDir.path, 'Archive_Files'));
    await sandboxFiles.create(recursive: true);

    if (meta['type'] == 'department') {
      final targetDept = meta['department'].toString();
      Map<String, dynamic>? payload;
      for (final file in archive) {
        if (file.name == 'dept_payload.json' && file.isFile) {
          payload = jsonDecode(utf8.decode(file.content as List<int>));
        } else if (file.isFile && file.name != 'backup_meta.json') {
          final outFile = File(p.join(sandboxFiles.path, file.name));
          await outFile.parent.create(recursive: true);
          await outFile.writeAsBytes(file.content as List<int>);
        }
      }

      final tempDbPath = p.join(sandboxDir.path, 'preview_dept.db');
      final pDb = await openDatabase(
        tempDbPath,
        version: 6,
        onCreate: (database, version) async {
          await _createAllTables(database);
          await _seedInitialData(database);
        },
      );

      if (payload != null) {
        await pDb.transaction((txn) async {
          for (final s in (payload!['signals'] as List)) {
            final map = Map<String, dynamic>.from(s)..remove('id');
            final oldPath = (map['folder_path'] ?? '').toString();
            if (oldPath.contains('Archive_Files')) {
              final rel = oldPath.split('Archive_Files').last;
              map['folder_path'] = '${sandboxFiles.path}$rel';
            }
            await txn.insert('signals', map, conflictAlgorithm: ConflictAlgorithm.replace);
          }
          for (final sp in (payload!['signal_persons'] as List)) {
            final map = Map<String, dynamic>.from(sp)..remove('id');
            await txn.insert('signal_persons', map);
          }
          for (final at in (payload!['attachments'] as List)) {
            final map = Map<String, dynamic>.from(at)..remove('id');
            final oldFile = (map['file_path'] ?? '').toString();
            if (oldFile.contains('Archive_Files')) {
              final rel = oldFile.split('Archive_Files').last;
              map['file_path'] = '${sandboxFiles.path}$rel';
            }
            await txn.insert('attachments', map);
          }
          if (payload!['signal_status_history'] != null) {
            for (final hi in (payload!['signal_status_history'] as List)) {
              final map = Map<String, dynamic>.from(hi)..remove('id');
              await txn.insert('signal_status_history', map);
            }
          }
        });
      }

      previewDb = pDb;
      previewDepartmentName = targetDept;
      previewFileName = p.basename(zipFilePath);
      previewFilesDir = sandboxFiles.path;
      return 'تم فتح نسخة ($targetDept) في وضع المعاينة المستقلة بنجاح دون المساس بقاعدة بياناتك!';
    } else {
      String extractedDb = '';
      for (final file in archive) {
        if (!file.isFile || file.name == 'backup_meta.json') continue;
        final outPath = file.name == 'watan_archive.db'
            ? p.join(sandboxDir.path, 'preview_full.db')
            : p.join(sandboxDir.path, file.name);
        if (file.name == 'watan_archive.db') extractedDb = outPath;
        final outFile = File(outPath);
        await outFile.parent.create(recursive: true);
        await outFile.writeAsBytes(file.content as List<int>);
      }
      if (extractedDb.isNotEmpty) {
        previewDb = await openReadOnlyDatabase(extractedDb);
        previewDepartmentName = 'نسخة شاملة (معاينة)';
        previewFileName = p.basename(zipFilePath);
        previewFilesDir = sandboxFiles.path;
      }
      return 'تم فتح النسخة الاحتياطية في وضع المعاينة المستقلة دون المساس ببياناتك!';
    }
  }

  Future<String> restoreBackupZip(String zipFilePath) async {
    await closePreviewBackup();
    final bytes = await File(zipFilePath).readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);
    final baseFilesDir = p.join(rootDir, 'Archive_Files');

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
          final outFile = File(p.join(baseFilesDir, file.name));
          await outFile.parent.create(recursive: true);
          await outFile.writeAsBytes(file.content as List<int>);
        }
      }

      if (payload != null && primaryDb != null) {
        await primaryDb!.transaction((txn) async {
          final oldSignals = await txn.query('signals', where: 'department = ?', whereArgs: [targetDept]);
          for (final os in oldSignals) {
            final uid = os['signal_uid'].toString();
            await txn.delete('signal_persons', where: 'signal_uid = ?', whereArgs: [uid]);
            await txn.delete('attachments', where: 'signal_uid = ?', whereArgs: [uid]);
            await txn.delete('signal_status_history', where: 'signal_uid = ?', whereArgs: [uid]);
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
          if (payload!['signal_status_history'] != null) {
            for (final hi in (payload!['signal_status_history'] as List)) {
              final map = Map<String, dynamic>.from(hi)..remove('id');
              await txn.insert('signal_status_history', map);
            }
          }
        });
      }
      return 'تم دمج وتحديث بيانات ($targetDept) بنجاح دون التأثير على باقي الأقسام!';
    } else {
      if (primaryDb != null && primaryDb!.isOpen) {
        await primaryDb!.close();
        primaryDb = null;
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
