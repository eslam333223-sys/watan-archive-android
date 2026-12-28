import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'db_and_backup.dart';
import 'reports_and_admin.dart';
import 'security_and_license.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const WatanArchiveApp());
}

class WatanArchiveApp extends StatelessWidget {
  const WatanArchiveApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'وطن للأرشيف الإلكتروني',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0F172A),
        primaryColor: const Color(0xFF38BDF8),
        colorScheme: const ColorScheme.dark(primary: Color(0xFF38BDF8), secondary: Color(0xFF22C55E)),
      ),
      builder: (context, child) => Directionality(textDirection: TextDirection.rtl, child: child!),
      home: const LicenseActivationScreen(child: BootAndLoginScreen()),
    );
  }
}

class BootAndLoginScreen extends StatefulWidget {
  const BootAndLoginScreen({super.key});

  @override
  State<BootAndLoginScreen> createState() => _BootAndLoginScreenState();
}

class _BootAndLoginScreenState extends State<BootAndLoginScreen> {
  bool _initializing = true;
  final _userCtrl = TextEditingController(text: 'admin');
  final _passCtrl = TextEditingController();
  final List<int> _patternNodes = [];
  bool _showPatternPad = false;
  bool _rememberMe = true;
  String _errMsg = '';

  @override
  void initState() {
    super.initState();
    _initStorageAndDb();
  }

  Future<void> _initStorageAndDb() async {
    if (Platform.isAndroid) {
      if (!await Permission.manageExternalStorage.isGranted) {
        await Permission.manageExternalStorage.request();
      }
      await Permission.storage.request();
      await Permission.camera.request();
    }
    await ArchiveDbService.instance.initDatabase();
    await ArchiveDbService.instance.db!.update(
      'users',
      {'biometric_enabled': 1},
      where: 'username = ? AND biometric_enabled = 0',
      whereArgs: ['admin'],
    );

    final prefs = await SharedPreferences.getInstance();
    final savedUser = prefs.getString('last_logged_user');
    final savedPass = prefs.getString('last_logged_pass');
    if (savedUser != null && savedUser.isNotEmpty) {
      _userCtrl.text = savedUser;
    }
    if (savedPass != null && savedPass.isNotEmpty) {
      _passCtrl.text = savedPass;
      _rememberMe = true;
    }
    if (!mounted) return;
    setState(() => _initializing = false);
  }

  Future<void> _loginWithPassword() async {
    final u = _userCtrl.text.trim();
    final pw = _passCtrl.text;
    final rows = await ArchiveDbService.instance.db!.query('users', where: 'username = ?', whereArgs: [u]);
    if (rows.isEmpty) {
      setState(() => _errMsg = 'اسم المستخدم غير موجود.');
      return;
    }
    final userMap = Map<String, dynamic>.from(rows.first);
    if (userMap['password_hash'] != sha256Text(pw)) {
      setState(() => _errMsg = 'كلمة المرور غير صحيحة.');
      return;
    }
    await _proceedToHome(userMap);
  }

  Future<void> _loginWithPattern() async {
    if (_patternNodes.length < 4) {
      setState(() {
        _errMsg = 'يرجى سحب النمط على 4 نقاط على الأقل.';
        _patternNodes.clear();
      });
      return;
    }
    final u = _userCtrl.text.trim();
    final rows = await ArchiveDbService.instance.db!.query('users', where: 'username = ?', whereArgs: [u]);
    if (rows.isEmpty) {
      setState(() {
        _errMsg = 'اسم المستخدم غير موجود.';
        _patternNodes.clear();
      });
      return;
    }
    final userMap = Map<String, dynamic>.from(rows.first);
    final savedPattern = (userMap['pattern_hash'] ?? '').toString();
    if (savedPattern.isEmpty) {
      setState(() {
        _errMsg = 'لم يتم تعيين نمط لهذا الحساب بعد! ادخل بكلمة المرور أولاً وعيّن النمط من أيقونة القفل بالأعلى.';
        _patternNodes.clear();
      });
      return;
    }
    if (savedPattern != sha256Text(_patternNodes.join('-'))) {
      setState(() {
        _errMsg = 'النمط المرسوم غير صحيح!';
        _patternNodes.clear();
      });
      return;
    }
    await _proceedToHome(userMap);
  }

  Future<void> _loginWithBiometrics() async {
    final u = _userCtrl.text.trim();
    final rows = await ArchiveDbService.instance.db!.query('users', where: 'username = ?', whereArgs: [u]);
    if (rows.isEmpty) {
      setState(() => _errMsg = 'أدخل اسم المستخدم أولاً.');
      return;
    }
    final userMap = Map<String, dynamic>.from(rows.first);
    if ((userMap['biometric_enabled'] as int? ?? 0) != 1) {
      setState(() => _errMsg = 'الدخول بالبصمة غير مفعّل لهذا الحساب! فعّله من إعدادات الحساب بعد الدخول.');
      return;
    }

    try {
      const channel = MethodChannel('com.watan.archive/security');
      final String? authResult = await channel.invokeMethod<String>('authenticateBiometric');
      if (authResult == 'SUCCESS') {
        await _proceedToHome(userMap);
      } else if (authResult != null && authResult != 'CANCELLED') {
        setState(() => _errMsg = authResult);
      }
    } catch (e) {
      setState(() => _errMsg = 'تعذر تشغيل البصمة: تأكد من تسجيل بصمة الإصبع أو الوجه في إعدادات الهاتف.');
    }
  }

  Future<void> _proceedToHome(Map<String, dynamic> userMap) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('last_logged_user', userMap['username'].toString());
    if (_rememberMe && _passCtrl.text.isNotEmpty) {
      await prefs.setString('last_logged_pass', _passCtrl.text);
    } else if (!_rememberMe) {
      await prefs.remove('last_logged_pass');
    }
    await ArchiveDbService.instance.logAudit(
      userMap['username'].toString(),
      userMap['department'].toString(),
      'تسجيل دخول',
      'دخول المستخدم: ${userMap['display_name']}',
    );
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => DashboardHomeScreen(currentUser: userMap)),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_initializing) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Card(
            color: const Color(0xFF1E293B),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.shield, size: 50, color: Color(0xFFFBBF24)),
                  const SizedBox(height: 6),
                  const Text('إدارة المباحث العامة', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFFFBBF24))),
                  const Text('وطن للأرشيف الإلكتروني', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Color(0xFF38BDF8))),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _userCtrl,
                    decoration: InputDecoration(
                      labelText: 'اسم المستخدم',
                      prefixIcon: const Icon(Icons.person),
                      filled: true,
                      fillColor: const Color(0xFF0F172A),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text('كلمة المرور')),
                          selected: !_showPatternPad,
                          onSelected: (_) => setState(() {
                            _showPatternPad = false;
                            _errMsg = '';
                          }),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text('قفل النمط')),
                          selected: _showPatternPad,
                          onSelected: (_) => setState(() {
                            _showPatternPad = true;
                            _patternNodes.clear();
                            _errMsg = '';
                          }),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (!_showPatternPad) ...[
                    TextField(
                      controller: _passCtrl,
                      obscureText: true,
                      onSubmitted: (_) => _loginWithPassword(),
                      decoration: InputDecoration(
                        labelText: 'كلمة المرور',
                        prefixIcon: const Icon(Icons.lock),
                        filled: true,
                        fillColor: const Color(0xFF0F172A),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                    CheckboxListTile(
                      value: _rememberMe,
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      activeColor: const Color(0xFF22C55E),
                      title: const Text('حفظ بيانات الدخول (تذكرني)', style: TextStyle(fontSize: 13, color: Colors.white70)),
                      onChanged: (v) => setState(() => _rememberMe = v ?? true),
                    ),
                    const SizedBox(height: 4),
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: ElevatedButton(
                        onPressed: _loginWithPassword,
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white),
                        child: const Text('دخول بكلمة المرور', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                      ),
                    ),
                  ] else ...[
                    const Text('اسحب إصبعك لتوصيل نقاط النمط:', style: TextStyle(fontSize: 12.5, color: Colors.white70)),
                    const SizedBox(height: 10),
                    PatternLockPad(
                      size: 230,
                      selectedNodes: _patternNodes,
                      onChanged: (nodes) => setState(() {
                        _patternNodes
                          ..clear()
                          ..addAll(nodes);
                      }),
                      onComplete: _loginWithPattern,
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () => setState(() => _patternNodes.clear()),
                        icon: const Icon(Icons.refresh, size: 18),
                        label: const Text('إعادة رسم النمط'),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: OutlinedButton.icon(
                      onPressed: _loginWithBiometrics,
                      icon: const Icon(Icons.fingerprint, color: Color(0xFF22C55E)),
                      label: const Text('دخول ببصمة الإصبع / الوجه', style: TextStyle(color: Color(0xFF22C55E), fontWeight: FontWeight.bold)),
                    ),
                  ),
                  if (_errMsg.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(_errMsg, textAlign: TextAlign.center, style: const TextStyle(color: Colors.redAccent, fontSize: 12.5)),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class DashboardHomeScreen extends StatefulWidget {
  final Map<String, dynamic> currentUser;
  const DashboardHomeScreen({super.key, required this.currentUser});

  @override
  State<DashboardHomeScreen> createState() => _DashboardHomeScreenState();
}

class _DashboardHomeScreenState extends State<DashboardHomeScreen> with WidgetsBindingObserver {
  String _selectedDept = 'جميع الأقسام';
  List<String> _deptList = [];
  List<Map<String, dynamic>> _signals = [];
  List<Map<String, dynamic>> _overdueSignals = [];
  final _searchCtrl = TextEditingController();
  String _statusFilter = 'الكل';
  String _civilStatusLabel = 'قاعدة السجل المدني: جاري الفحص...';
  final List<String> _navDeptHistory = [];

  bool get isAdmin => widget.currentUser['role_level'] == 'admin';
  String get username => widget.currentUser['username'].toString();
  String get displayName => widget.currentUser['display_name'].toString();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _selectedDept = isAdmin ? 'جميع الأقسام' : widget.currentUser['department'].toString();
    _initDashboard();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ArchiveDbService.instance.lockCivilRegistryOnExit();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      ArchiveDbService.instance.lockCivilRegistryOnExit();
    }
  }

  Future<String?> _autoFindCivilDb() async {
    final searchRoots = <Directory>[
      Directory('/storage/emulated/0'),
      Directory('/storage/emulated/0/watn'),
      Directory('/storage/emulated/0/وطن'),
      Directory('/storage/emulated/0/مباحث'),
      Directory('/storage/emulated/0/Download'),
      Directory('/storage/emulated/0/Documents'),
      Directory('/storage/emulated/0/WatanArchive'),
      Directory('/storage/emulated/0/Telegram'),
      Directory('/storage/emulated/0/WhatsApp/Media/WhatsApp Documents'),
      Directory('/storage/emulated/0/Android/media/com.whatsapp/WhatsApp/Media/WhatsApp Documents'),
    ];

    try {
      final storageDir = Directory('/storage');
      if (await storageDir.exists()) {
        await for (final entity in storageDir.list()) {
          if (entity is Directory && !entity.path.contains('emulated') && !entity.path.contains('self')) {
            searchRoots.add(entity);
            searchRoots.add(Directory('${entity.path}/watn'));
            searchRoots.add(Directory('${entity.path}/وطن'));
            searchRoots.add(Directory('${entity.path}/Download'));
            searchRoots.add(Directory('${entity.path}/Documents'));
          }
        }
      }
    } catch (_) {}

    for (final dir in searchRoots) {
      try {
        if (!await dir.exists()) continue;
        final direct = File('${dir.path}/aids.db');
        if (await direct.exists() && await direct.length() > 1024 * 1024) return direct.path;
      } catch (_) {}
    }

    try {
      final root = Directory('/storage/emulated/0');
      if (await root.exists()) {
        await for (final sub1 in root.list(followLinks: false)) {
          if (sub1 is Directory && !p.basename(sub1.path).startsWith('.') && !sub1.path.endsWith('/Android')) {
            final f1 = File('${sub1.path}/aids.db');
            if (await f1.exists() && await f1.length() > 1024 * 1024) return f1.path;
            try {
              await for (final sub2 in sub1.list(followLinks: false)) {
                if (sub2 is Directory && !p.basename(sub2.path).startsWith('.')) {
                  final f2 = File('${sub2.path}/aids.db');
                  if (await f2.exists() && await f2.length() > 1024 * 1024) return f2.path;
                }
              }
            } catch (_) {}
          }
        }
      }
    } catch (_) {}

    return null;
  }

  Future<void> _initDashboard() async {
    final prefs = await SharedPreferences.getInstance();
    String targetPath = prefs.getString('civil_db_path') ?? '';
    if (targetPath.isEmpty || !await File(targetPath).exists() || await File(targetPath).length() < 1024 * 1024) {
      targetPath = await _autoFindCivilDb() ?? '';
    }
    if (targetPath.isNotEmpty && await File(targetPath).exists()) {
      final ok = await ArchiveDbService.instance.connectCivilRegistry(targetPath);
      if (ok) {
        await prefs.setString('civil_db_path', targetPath);
        if (mounted) {
          setState(() => _civilStatusLabel = 'السجل المدني: متصل للقراءة فقط (${p.basename(targetPath)})');
        }
      } else if (mounted) {
        setState(() => _civilStatusLabel = 'قاعدة السجل المدني: غير مربوطة أو مقفلة');
      }
    } else if (mounted) {
      setState(() => _civilStatusLabel = 'قاعدة السجل المدني: غير مربوطة');
    }
    await _refreshSignals();
  }
  Future<void> _refreshSignals() async {
    final db = ArchiveDbService.instance.db!;
    final dRows = await db.query('departments', orderBy: 'id ASC');
    final depts = <String>[if (isAdmin) 'جميع الأقسام', ...dRows.map((e) => e['name'].toString())];

    final whereClauses = <String>[];
    final whereArgs = <dynamic>[];

    if (_selectedDept != 'جميع الأقسام') {
      whereClauses.add('department = ?');
      whereArgs.add(_selectedDept);
    }
    if (_statusFilter != 'الكل') {
      whereClauses.add('status = ?');
      whereArgs.add(_statusFilter);
    }

    final rawRows = await db.query(
      'signals',
      where: whereClauses.isEmpty ? null : whereClauses.join(' AND '),
      whereArgs: whereArgs.isEmpty ? null : whereArgs,
      orderBy: 'id DESC',
    );

    final q = _searchCtrl.text.trim();
    List<Map<String, dynamic>> rows;
    if (q.isEmpty) {
      rows = rawRows.map((e) => Map<String, dynamic>.from(e)).toList();
    } else {
      final allPersons = await db.query('signal_persons');
      final personsBySignal = <String, List<Map<String, dynamic>>>{};
      for (final pr in allPersons) {
        final suid = pr['signal_uid'].toString();
        personsBySignal.putIfAbsent(suid, () => []).add(pr);
      }

      rows = [];
      for (final r in rawRows) {
        final suid = r['signal_uid'].toString();
        final combinedText = '${r['signal_number']} ${r['subject']} ${r['external_entity']} ${r['task_type']}';
        bool matched = isFuzzyArabicMatch(q, combinedText);
        if (!matched && personsBySignal.containsKey(suid)) {
          for (final pr in personsBySignal[suid]!) {
            if (isFuzzyArabicMatch(q, '${pr['person_id']} ${pr['full_name']}')) {
              matched = true;
              break;
            }
          }
        }
        if (matched) {
          rows.add(Map<String, dynamic>.from(r));
        }
      }
    }

    final now = DateTime.now();
    final overdue = <Map<String, dynamic>>[];
    for (final r in rows) {
      final st = r['status'].toString();
      if (st != 'منجز ومغلق') {
        final due = DateTime.tryParse(r['due_date'].toString());
        if (due != null && now.isAfter(due)) {
          overdue.add(Map<String, dynamic>.from(r));
        }
      }
    }

    if (!mounted) return;
    setState(() {
      _deptList = depts;
      _signals = rows;
      _overdueSignals = overdue;
    });
  }

  Future<void> _linkCivilDbFile() async {
    if (Platform.isAndroid && !await Permission.manageExternalStorage.isGranted) {
      await Permission.manageExternalStorage.request();
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(duration: Duration(seconds: 1), content: Text('جاري البحث التلقائي في جميع مجلدات الهاتف...')),
    );

    final detectedPath = await _autoFindCivilDb();
    if (!mounted) return;

    if (detectedPath != null) {
      final ok = await ArchiveDbService.instance.connectCivilRegistry(detectedPath);
      if (!mounted) return;
      if (ok) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('civil_db_path', detectedPath);
        setState(() => _civilStatusLabel = 'السجل المدني: متصل للقراءة فقط (${p.basename(detectedPath)})');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: const Color(0xFF16A34A), content: Text('تم العثور على القاعدة وربطها بأمان:\n$detectedPath')),
        );
        return;
      }
    }

    final pathCtrl = TextEditingController(text: detectedPath ?? '/storage/emulated/0/watn/aids.db');
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: const Text('ربط قاعدة السجل المدني (aids.db)', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 15)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'ملاحظة: يجب أن تكون القاعدة غير مقفلة بتشفير خارجي وتبدأ بـ /storage/emulated/0/',
              style: TextStyle(fontSize: 12, color: Colors.amber),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: pathCtrl,
              textDirection: TextDirection.ltr,
              decoration: const InputDecoration(labelText: 'مسار ملف قاعدة البيانات', border: OutlineInputBorder()),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          OutlinedButton(
            onPressed: () async {
              final res = await FilePicker.platform.pickFiles(type: FileType.any, withData: false);
              if (res != null && res.files.single.path != null) {
                pathCtrl.text = res.files.single.path!;
              }
            },
            child: const Text('تصفح'),
          ),
          ElevatedButton(
            onPressed: () async {
              final targetPath = pathCtrl.text.trim();
              final ok = await ArchiveDbService.instance.connectCivilRegistry(targetPath);
              if (!mounted) return;
              if (ok) {
                final prefs = await SharedPreferences.getInstance();
                await prefs.setString('civil_db_path', targetPath);
                setState(() => _civilStatusLabel = 'السجل المدني: متصل للقراءة فقط (${p.basename(targetPath)})');
                if (ctx.mounted) Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(backgroundColor: Color(0xFF16A34A), content: Text('تم ربط قاعدة السجل المدني بأمان للقراءة فقط!')),
                );
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(backgroundColor: Colors.redAccent, content: Text('تعذر الفتح! تأكد من المسار وأن القاعدة مفكوكة التشفير وحجمها سليم.')),
                );
              }
            },
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white),
            child: const Text('ربط مباشر'),
          ),
        ],
      ),
    );
  }

  Future<void> _openSecuritySettingsDialog() async {
    final newPassCtrl = TextEditingController();
    final List<int> newPattern = [];
    bool bioEnabled = (widget.currentUser['biometric_enabled'] as int? ?? 0) == 1;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          title: const Text('إعدادات الأمان والدخول', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 16)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: newPassCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'تغيير كلمة المرور (اتركه فارغاً للإبقاء)'),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  value: bioEnabled,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('تفعيل الدخول ببصمة الإصبع / الوجه', style: TextStyle(fontSize: 13)),
                  onChanged: (v) => setSt(() => bioEnabled = v),
                ),
                const Divider(),
                const Text('اسحب إصبعك لتعيين / تحديث قفل النمط (4 نقاط فأكثر):', style: TextStyle(fontSize: 12, color: Colors.amber)),
                const SizedBox(height: 8),
                PatternLockPad(
                  size: 200,
                  selectedNodes: newPattern,
                  onChanged: (nodes) => setSt(() {
                    newPattern
                      ..clear()
                      ..addAll(nodes);
                  }),
                ),
                TextButton(
                  onPressed: () => setSt(() => newPattern.clear()),
                  child: const Text('مسح النمط المرسوم', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: () async {
                final updates = <String, dynamic>{'biometric_enabled': bioEnabled ? 1 : 0};
                if (newPassCtrl.text.isNotEmpty) {
                  updates['password_hash'] = sha256Text(newPassCtrl.text);
                }
                if (newPattern.length >= 4) {
                  updates['pattern_hash'] = sha256Text(newPattern.join('-'));
                }
                await ArchiveDbService.instance.db!.update('users', updates, where: 'username = ?', whereArgs: [username]);
                widget.currentUser.addAll(updates);
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(backgroundColor: Color(0xFF16A34A), content: Text('تم تحديث إعدادات الحماية بنجاح!')));
                }
              },
              child: const Text('حفظ التغييرات'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _handleBackupAction({required bool isExport}) async {
    try {
      if (isExport) {
        final deptScope = _selectedDept == 'جميع الأقسام' ? null : _selectedDept;
        final zipPath = await ArchiveDbService.instance.exportBackupZip(specificDepartment: deptScope);
        await Share.shareXFiles([XFile(zipPath)], text: 'نسخة احتياطية - وطن للأرشيف الإلكتروني');
      } else {
        final res = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['zip']);
        if (res == null || res.files.single.path == null) return;
        final msg = await ArchiveDbService.instance.restoreBackupZip(res.files.single.path!);
        await _refreshSignals();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor: const Color(0xFF16A34A), content: Text(msg)));
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor: Colors.redAccent, content: Text('خطأ: $e')));
      }
    }
  }

  Future<void> _openSignalDetails(Map<String, dynamic> sig) async {
    final db = ArchiveDbService.instance.db!;
    final uid = sig['signal_uid'].toString();
    final persons = await db.query('signal_persons', where: 'signal_uid = ?', whereArgs: [uid]);
    final atts = await db.query('attachments', where: 'signal_uid = ?', whereArgs: [uid]);
    String curStatus = sig['status'].toString();
    String curDept = sig['department'].toString();
    final canEdit = isAdmin || (widget.currentUser['can_edit'] as int? ?? 0) == 1;
    final canTransfer = isAdmin || (widget.currentUser['can_transfer'] as int? ?? 0) == 1;

    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          title: Row(
            children: [
              IconButton(
                tooltip: 'رجوع للخلف',
                icon: const Icon(Icons.arrow_back, color: Color(0xFFFBBF24)),
                onPressed: () => Navigator.pop(ctx),
              ),
              Expanded(child: Text('إشارة رقم: ${sig['signal_number']}', style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 16))),
            ],
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('القسم: ${sig['department']} | المهمة: ${sig['task_type']}', style: const TextStyle(color: Colors.amber, fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 6),
                  Text('الجهة: ${sig['external_entity']} (${sig['direction']})'),
                  Text('الموضوع: ${sig['subject']}'),
                  Text('تاريخ الإدخال: ${sig['created_at']}'),
                  Text('موعد الاستحقاق (72 ساعة): ${sig['due_date']}'),
                  if ((sig['notes'] ?? '').toString().isNotEmpty) Text('ملاحظات: ${sig['notes']}'),
                  const Divider(),
                  if (canEdit)
                    DropdownButtonFormField<String>(
                      value: curStatus,
                      decoration: const InputDecoration(labelText: 'تحديث حالة المعاملة', isDense: true),
                      items: const [
                        DropdownMenuItem(value: 'قيد العمل', child: Text('قيد العمل')),
                        DropdownMenuItem(value: 'عالق / متأخر', child: Text('عالق / متأخر')),
                        DropdownMenuItem(value: 'منجز ومغلق', child: Text('منجز ومغلق')),
                      ],
                      onChanged: (v) => setSt(() => curStatus = v ?? curStatus),
                    ),
                  if (canTransfer && _deptList.length > 1) ...[
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      value: curDept,
                      decoration: const InputDecoration(labelText: 'تحويل الإشارة إلى قسم آخر', isDense: true),
                      items: _deptList.where((d) => d != 'جميع الأقسام').map((d) => DropdownMenuItem(value: d, child: Text(d))).toList(),
                      onChanged: (v) => setSt(() => curDept = v ?? curDept),
                    ),
                  ],
                  if (persons.isNotEmpty) ...[
                    const Divider(),
                    Text('الأشخاص المرتبطون (${persons.length}):', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF22C55E))),
                    ...persons.map((pr) => ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text('${pr['full_name']} (${pr['person_role']})', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                          subtitle: Text('هوية: ${pr['person_id']} | محافظة: ${pr['governorate']} | جوال: ${pr['mobile']}', style: const TextStyle(fontSize: 11)),
                        )),
                  ],
                  if (atts.isNotEmpty) ...[
                    const Divider(),
                    Text('المرفقات والصور (${atts.length}):', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF38BDF8))),
                    ...atts.map((a) => ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.image, color: Colors.amber),
                          title: Text(a['custom_name'].toString(), style: const TextStyle(fontSize: 12.5)),
                          subtitle: Text(a['file_path'].toString(), style: const TextStyle(fontSize: 10, color: Colors.white54)),
                        )),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            if (canEdit || canTransfer)
              ElevatedButton(
                onPressed: () async {
                  await db.update(
                    'signals',
                    {
                      'status': curStatus,
                      'department': curDept,
                      'updated_at': DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now()),
                    },
                    where: 'signal_uid = ?',
                    whereArgs: [uid],
                  );
                  await ArchiveDbService.instance.logAudit(username, curDept, 'تحديث إشارة', 'إشارة ${sig['signal_number']} -> $curStatus ($curDept)');
                  if (ctx.mounted) Navigator.pop(ctx);
                  await _refreshSignals();
                },
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white),
                child: const Text('حفظ التحديث'),
              ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('رجوع للخلف')),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canAdd = isAdmin || (widget.currentUser['can_add'] as int? ?? 0) == 1;
    final canRep = isAdmin || (widget.currentUser['can_reports'] as int? ?? 0) == 1;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_navDeptHistory.isNotEmpty) {
          setState(() => _selectedDept = _navDeptHistory.removeLast());
          _refreshSignals();
        } else {
          showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              backgroundColor: const Color(0xFF1E293B),
              title: const Text('تأكيد الخروج'),
              content: const Text('هل تريد الخروج من تطبيق وطن للأرشيف الإلكتروني؟'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
                ElevatedButton(
                  onPressed: () async {
                    await ArchiveDbService.instance.lockCivilRegistryOnExit();
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (mounted) Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const BootAndLoginScreen()));
                  },
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
                  child: const Text('خروج'),
                ),
              ],
            ),
          );
        }
      },
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: const Color(0xFF1E293B),
          leading: _navDeptHistory.isNotEmpty
              ? IconButton(
                  tooltip: 'رجوع للقسم السابق',
                  icon: const Icon(Icons.arrow_back, color: Color(0xFFFBBF24)),
                  onPressed: () {
                    setState(() => _selectedDept = _navDeptHistory.removeLast());
                    _refreshSignals();
                  },
                )
              : const Icon(Icons.shield, color: Color(0xFFFBBF24)),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('إدارة المباحث العامة - وطن للأرشيف', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF38BDF8))),
              Text('المستخدم: $displayName', style: const TextStyle(fontSize: 10.5, color: Colors.white70)),
            ],
          ),
          actions: [
            IconButton(tooltip: 'الأمان وكلمة المرور والنمط', icon: const Icon(Icons.lock_person, color: Color(0xFF22C55E)), onPressed: _openSecuritySettingsDialog),
            if (isAdmin)
              IconButton(
                tooltip: 'مركز تحكم المدير العام',
                icon: const Icon(Icons.admin_panel_settings, color: Color(0xFFFBBF24)),
                onPressed: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => const AdminControlCenterPage()));
                  await _refreshSignals();
                },
              ),
          ],
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_overdueSignals.isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.redAccent.withOpacity(0.18),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.redAccent),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.warning_amber_rounded, color: Colors.redAccent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'تنبيه هام: يوجد (${_overdueSignals.length}) كتاب/إشارة عالقة أو متأخرة تجاوزت 72 ساعة!',
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: Colors.amber),
                        ),
                      ),
                    ],
                  ),
                ),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: const Color(0xFF1E293B), borderRadius: BorderRadius.circular(12)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (isAdmin && _deptList.isNotEmpty)
                      DropdownButtonFormField<String>(
                        value: _selectedDept,
                        decoration: const InputDecoration(labelText: 'تصفية حسب القسم', isDense: true, border: OutlineInputBorder()),
                        items: _deptList.map((d) => DropdownMenuItem(value: d, child: Text(d))).toList(),
                        onChanged: (v) {
                          if (v != null && v != _selectedDept) {
                            _navDeptHistory.add(_selectedDept);
                            setState(() => _selectedDept = v);
                            _refreshSignals();
                          }
                        },
                      )
                    else
                      Text('القسم المختص: $_selectedDept', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFFBBF24))),
                    const SizedBox(height: 8),
                    Text(_civilStatusLabel, style: const TextStyle(fontSize: 11.5, color: Color(0xFF22C55E))),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        if (canAdd)
                          ElevatedButton.icon(
                            onPressed: () async {
                              final initialDept = _selectedDept == 'جميع الأقسام' ? 'قسم العمليات' : _selectedDept;
                              await Navigator.push(context, MaterialPageRoute(builder: (_) => NewSignalEntryPage(initialDepartment: initialDept, username: username, isAdmin: isAdmin)));
                              await _refreshSignals();
                            },
                            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white),
                            icon: const Icon(Icons.add_circle, size: 17),
                            label: const Text('إدخال إشارة / أرشيف', style: TextStyle(fontSize: 12)),
                          ),
                        if (canRep)
                          ElevatedButton.icon(
                            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ReportsAndStatsPage(currentDepartment: _selectedDept, isAdmin: isAdmin, username: username))),
                            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white),
                            icon: const Icon(Icons.bar_chart, size: 17),
                            label: const Text('التقارير والإحصائيات', style: TextStyle(fontSize: 12)),
                          ),
                        OutlinedButton.icon(
                          onPressed: _linkCivilDbFile,
                          icon: const Icon(Icons.storage, size: 16),
                          label: const Text('ربط السجل المدني', style: TextStyle(fontSize: 12)),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _handleBackupAction(isExport: true),
                          icon: const Icon(Icons.backup, size: 16, color: Colors.amber),
                          label: const Text('تصدير نسخة احتياطية', style: TextStyle(fontSize: 12, color: Colors.amber)),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _handleBackupAction(isExport: false),
                          icon: const Icon(Icons.restore, size: 16, color: Color(0xFF38BDF8)),
                          label: const Text('استعادة / دمج نسخة', style: TextStyle(fontSize: 12, color: Color(0xFF38BDF8))),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (_) => _refreshSignals(),
                      decoration: InputDecoration(
                        hintText: 'بحث برقم الإشارة، الاسم، الهوية، الموضوع...',
                        prefixIcon: const Icon(Icons.search),
                        isDense: true,
                        filled: true,
                        fillColor: const Color(0xFF1E293B),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _statusFilter,
                      isDense: true,
                      decoration: InputDecoration(filled: true, fillColor: const Color(0xFF1E293B), border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                      items: const [
                        DropdownMenuItem(value: 'الكل', child: Text('الكل')),
                        DropdownMenuItem(value: 'قيد العمل', child: Text('قيد العمل')),
                        DropdownMenuItem(value: 'عالق / متأخر', child: Text('عالق')),
                        DropdownMenuItem(value: 'منجز ومغلق', child: Text('منجز')),
                      ],
                      onChanged: (v) {
                        setState(() => _statusFilter = v ?? 'الكل');
                        _refreshSignals();
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ..._signals.map((s) {
                final st = s['status'].toString();
                final stCol = st == 'منجز ومغلق' ? const Color(0xFF22C55E) : (st == 'عالق / متأخر' ? Colors.redAccent : Colors.amber);
                return Card(
                  color: const Color(0xFF1E293B),
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    onTap: () => _openSignalDetails(s),
                    title: Text('${s['signal_number']} | ${s['task_type']}', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF38BDF8), fontSize: 13.5)),
                    subtitle: Text('القسم: ${s['department']} | الجهة: ${s['external_entity']}\nالموضوع: ${s['subject']}\nالتاريخ: ${s['created_at']}', style: const TextStyle(fontSize: 11.5)),
                    trailing: Chip(
                      label: Text(st, style: const TextStyle(fontSize: 10.5, color: Colors.black, fontWeight: FontWeight.bold)),
                      backgroundColor: stCol,
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
      ),
    );
  }
}
class NewSignalEntryPage extends StatefulWidget {
  final String initialDepartment;
  final String username;
  final bool isAdmin;

  const NewSignalEntryPage({
    super.key,
    required this.initialDepartment,
    required this.username,
    required this.isAdmin,
  });

  @override
  State<NewSignalEntryPage> createState() => _NewSignalEntryPageState();
}

class _NewSignalEntryPageState extends State<NewSignalEntryPage> {
  final _numCtrl = TextEditingController();
  final _entityCtrl = TextEditingController();
  final _subjectCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _personIdCtrl = TextEditingController();

  String _direction = 'وارد';
  late String _dept;
  String _task = '';
  final String _status = 'قيد العمل';
  String _selectedRole = 'مطلوب';
  final DateTime _dueDate = DateTime.now().add(const Duration(hours: 72));

  List<String> _depts = [];
  List<String> _tasks = [];
  List<String> _roles = [];
  final List<Map<String, dynamic>> _linkedPersons = [];
  final List<Map<String, String>> _pendingFiles = [];

  @override
  void initState() {
    super.initState();
    _dept = widget.initialDepartment;
    _loadDropdowns();
  }

  Future<void> _loadDropdowns() async {
    final db = ArchiveDbService.instance.db!;
    final dRows = await db.query('departments', orderBy: 'id ASC');
    final rRows = await db.query('person_roles', orderBy: 'id ASC');
    final dList = dRows.map((e) => e['name'].toString()).toList();
    if (!dList.contains(_dept) && dList.isNotEmpty) _dept = dList.first;
    final tRows = await db.query('department_tasks', where: 'department_name = ?', whereArgs: [_dept]);
    final tList = tRows.map((e) => e['task_name'].toString()).toList();
    final rList = rRows.map((e) => e['role_name'].toString()).toList();

    if (!mounted) return;
    setState(() {
      _depts = dList;
      _tasks = tList;
      _task = tList.isNotEmpty ? tList.first : '';
      _roles = rList;
      if (rList.isNotEmpty && !rList.contains(_selectedRole)) _selectedRole = rList.first;
    });
  }

  Future<void> _lookupAndAddPerson() async {
    final queryStr = _personIdCtrl.text.trim();
    if (queryStr.isEmpty) return;

    final matches = await ArchiveDbService.instance.searchPersonsInCivilRegistry(queryStr);
    if (!mounted) return;

    if (matches.length == 1) {
      final found = matches.first;
      setState(() {
        _linkedPersons.add({
          'person_id': found['id'],
          'full_name': found['full_name'],
          'governorate': found['governorate'],
          'mobile': found['mobile'],
          'person_role': _selectedRole,
        });
        _personIdCtrl.clear();
      });
    } else if (matches.length > 1) {
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          title: Text('اختر الشخص المطابق (${matches.length})', style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 15)),
          content: SizedBox(
            width: double.maxFinite,
            height: 300,
            child: ListView.builder(
              itemCount: matches.length,
              itemBuilder: (_, i) {
                final m = matches[i];
                return ListTile(
                  title: Text(m['full_name'].toString(), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                  subtitle: Text('هوية: ${m['id']} | ${m['governorate']}', style: const TextStyle(fontSize: 11.5)),
                  onTap: () {
                    setState(() {
                      _linkedPersons.add({
                        'person_id': m['id'],
                        'full_name': m['full_name'],
                        'governorate': m['governorate'],
                        'mobile': m['mobile'],
                        'person_role': _selectedRole,
                      });
                      _personIdCtrl.clear();
                    });
                    Navigator.pop(ctx);
                  },
                );
              },
            ),
          ),
        ),
      );
    } else {
      final manualNameCtrl = TextEditingController(text: RegExp(r'^\d+$').hasMatch(queryStr) ? '' : queryStr);
      final manualIdCtrl = TextEditingController(text: RegExp(r'^\d+$').hasMatch(queryStr) ? queryStr : '');
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          title: const Text('إدخال بيانات الشخص يدوياً'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: manualIdCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'رقم الهوية')),
              const SizedBox(height: 8),
              TextField(controller: manualNameCtrl, decoration: const InputDecoration(labelText: 'الاسم الكامل')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('إضافة')),
          ],
        ),
      );
      if (ok == true && manualNameCtrl.text.trim().isNotEmpty) {
        setState(() {
          _linkedPersons.add({
            'person_id': manualIdCtrl.text.trim(),
            'full_name': manualNameCtrl.text.trim(),
            'governorate': '',
            'mobile': '',
            'person_role': _selectedRole,
          });
          _personIdCtrl.clear();
        });
      }
    }
  }

  Future<void> _pickAttachment({required bool fromCamera}) async {
    String? srcPath;
    if (fromCamera) {
      final img = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 90);
      srcPath = img?.path;
    } else {
      final res = await FilePicker.platform.pickFiles(type: FileType.any);
      srcPath = res?.files.single.path;
    }
    if (srcPath == null || !mounted) return;

    final nameCtrl = TextEditingController(text: p.basenameWithoutExtension(srcPath));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: const Text('تسمية المرفق / الصورة'),
        content: TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'اسم المرفق في الأرشيف')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('اعتماد الاسم')),
        ],
      ),
    );
    if (ok == true) {
      setState(() {
        _pendingFiles.add({
          'src': srcPath!,
          'name': nameCtrl.text.trim().isEmpty ? p.basenameWithoutExtension(srcPath!) : nameCtrl.text.trim(),
        });
      });
    }
  }

  Future<void> _saveSignalRecord() async {
    if (_numCtrl.text.trim().isEmpty || _subjectCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('يرجى إدخال رقم الإشارة والموضوع أولاً.')));
      return;
    }

    final db = ArchiveDbService.instance.db!;
    final nowStr = DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now());
    final uid = 'SIG_${DateTime.now().millisecondsSinceEpoch}';
    final folder = await ArchiveDbService.instance.createSignalArchiveFolder(_dept, '${_numCtrl.text.trim()}_${_subjectCtrl.text.trim()}');

    await db.insert('signals', {
      'signal_uid': uid,
      'signal_number': _numCtrl.text.trim(),
      'direction': _direction,
      'department': _dept,
      'task_type': _task,
      'external_entity': _entityCtrl.text.trim(),
      'subject': _subjectCtrl.text.trim(),
      'status': _status,
      'due_date': DateFormat('yyyy-MM-dd HH:mm:ss').format(_dueDate),
      'notes': _notesCtrl.text.trim(),
      'folder_path': folder.path,
      'created_by': widget.username,
      'created_at': nowStr,
      'updated_at': nowStr,
    });

    for (final pr in _linkedPersons) {
      await db.insert('signal_persons', {
        'signal_uid': uid,
        'person_id': pr['person_id'],
        'full_name': pr['full_name'],
        'governorate': pr['governorate'],
        'mobile': pr['mobile'],
        'person_role': pr['person_role'],
      });
    }

    for (int i = 0; i < _pendingFiles.length; i++) {
      final fItem = _pendingFiles[i];
      final ext = p.extension(fItem['src']!);
      final safeName = fItem['name']!.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final destPath = p.join(folder.path, '${i + 1}_$safeName$ext');
      await File(fItem['src']!).copy(destPath);
      await db.insert('attachments', {
        'signal_uid': uid,
        'custom_name': fItem['name']!,
        'file_path': destPath,
        'created_at': nowStr,
      });
    }

    await ArchiveDbService.instance.logAudit(widget.username, _dept, 'إدخال إشارة', 'رقم: ${_numCtrl.text.trim()} | ${_subjectCtrl.text.trim()}');
    if (!mounted) return;
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF1E293B),
        leading: IconButton(
          tooltip: 'رجوع للخلف',
          icon: const Icon(Icons.arrow_back, color: Color(0xFFFBBF24)),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('إدخال إشارة / أرشفة ملف جديد', style: TextStyle(fontSize: 15, color: Color(0xFF38BDF8))),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: TextField(controller: _numCtrl, decoration: const InputDecoration(labelText: 'رقم الإشارة / الكتاب', border: OutlineInputBorder()))),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _direction,
                    decoration: const InputDecoration(labelText: 'الاتجاه', border: OutlineInputBorder()),
                    items: const [
                      DropdownMenuItem(value: 'وارد', child: Text('وارد')),
                      DropdownMenuItem(value: 'صادر', child: Text('صادر')),
                    ],
                    onChanged: (v) => setState(() => _direction = v ?? 'وارد'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (_depts.isNotEmpty)
              DropdownButtonFormField<String>(
                value: _dept,
                decoration: const InputDecoration(labelText: 'القسم المختص', border: OutlineInputBorder()),
                items: _depts.map((d) => DropdownMenuItem(value: d, child: Text(d))).toList(),
                onChanged: widget.isAdmin
                    ? (v) {
                        if (v != null) {
                          setState(() => _dept = v);
                          _loadDropdowns();
                        }
                      }
                    : null,
              ),
            const SizedBox(height: 10),
            if (_tasks.isNotEmpty)
              DropdownButtonFormField<String>(
                value: _task,
                decoration: const InputDecoration(labelText: 'نوع المهمة / الإشارة', border: OutlineInputBorder()),
                items: _tasks.map((t) => DropdownMenuItem(value: t, child: Text(t))).toList(),
                onChanged: (v) => setState(() => _task = v ?? _task),
              ),
            const SizedBox(height: 10),
            TextField(controller: _entityCtrl, decoration: const InputDecoration(labelText: 'الجهة الواردة / الصادرة', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            TextField(controller: _subjectCtrl, decoration: const InputDecoration(labelText: 'موضوع الإشارة / اسم الملف', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            TextField(controller: _notesCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'ملاحظات وتفاصيل إضافية', border: OutlineInputBorder())),
            const Divider(height: 24),
            const Text('ربط الأشخاص (بحث برقم الهوية أو الاسم):', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF22C55E))),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: TextField(controller: _personIdCtrl, onSubmitted: (_) => _lookupAndAddPerson(), decoration: const InputDecoration(labelText: 'رقم الهوية أو الاسم', isDense: true, border: OutlineInputBorder()))),
                const SizedBox(width: 6),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _selectedRole,
                    isDense: true,
                    decoration: const InputDecoration(labelText: 'الصفة', border: OutlineInputBorder()),
                    items: _roles.map((r) => DropdownMenuItem(value: r, child: Text(r))).toList(),
                    onChanged: (v) => setState(() => _selectedRole = v ?? _selectedRole),
                  ),
                ),
                const SizedBox(width: 6),
                ElevatedButton(onPressed: _lookupAndAddPerson, child: const Text('بحث/إضافة')),
              ],
            ),
            ..._linkedPersons.map((pr) => ListTile(
                  dense: true,
                  title: Text('${pr['full_name']} (${pr['person_role']})'),
                  subtitle: Text('هوية: ${pr['person_id']} | ${pr['governorate']}'),
                  trailing: IconButton(
                    icon: const Icon(Icons.close, color: Colors.redAccent),
                    onPressed: () => setState(() => _linkedPersons.remove(pr)),
                  ),
                )),
            const Divider(height: 24),
            const Text('المرفقات والصور (تحفظ في مجلد باسم الملف والتاريخ):', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF38BDF8))),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickAttachment(fromCamera: true),
                    icon: const Icon(Icons.camera_alt),
                    label: const Text('تصوير بالكاميرا'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickAttachment(fromCamera: false),
                    icon: const Icon(Icons.attach_file),
                    label: const Text('اختيار ملف / صورة'),
                  ),
                ),
              ],
            ),
            ..._pendingFiles.map((f) => ListTile(
                  dense: true,
                  leading: const Icon(Icons.insert_drive_file, color: Colors.amber),
                  title: Text(f['name']!),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete, color: Colors.redAccent),
                    onPressed: () => setState(() => _pendingFiles.remove(f)),
                  ),
                )),
            const SizedBox(height: 18),
            SizedBox(
              height: 48,
              child: ElevatedButton.icon(
                onPressed: _saveSignalRecord,
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white),
                icon: const Icon(Icons.save),
                label: const Text('حفظ وأرشفة الإشارة', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class PatternLockPad extends StatefulWidget {
  final double size;
  final List<int> selectedNodes;
  final ValueChanged<List<int>> onChanged;
  final VoidCallback? onComplete;

  const PatternLockPad({
    super.key,
    this.size = 230,
    required this.selectedNodes,
    required this.onChanged,
    this.onComplete,
  });

  @override
  State<PatternLockPad> createState() => _PatternLockPadState();
}

class _PatternLockPadState extends State<PatternLockPad> {
  Offset? _currentDrag;

  Offset _nodeCenter(int index) {
    final step = widget.size / 3.0;
    final row = index ~/ 3;
    final col = index % 3;
    return Offset(col * step + step / 2.0, row * step + step / 2.0);
  }

  void _handleTouch(Offset localPos) {
    setState(() => _currentDrag = localPos);
    final hitRadius = widget.size / 7.5;
    for (int i = 0; i < 9; i++) {
      final nodeNum = i + 1;
      if (!widget.selectedNodes.contains(nodeNum)) {
        if ((localPos - _nodeCenter(i)).distance <= hitRadius) {
          final updated = List<int>.from(widget.selectedNodes)..add(nodeNum);
          widget.onChanged(updated);
          break;
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: GestureDetector(
        onPanStart: (d) {
          widget.onChanged(<int>[]);
          _handleTouch(d.localPosition);
        },
        onPanUpdate: (d) => _handleTouch(d.localPosition),
        onPanEnd: (_) {
          setState(() => _currentDrag = null);
          if (widget.selectedNodes.isNotEmpty && widget.onComplete != null) {
            widget.onComplete!();
          }
        },
        child: Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            color: const Color(0xFF0F172A),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFF334155)),
          ),
          child: CustomPaint(
            painter: _PatternPainter(
              selectedNodes: widget.selectedNodes,
              currentDrag: _currentDrag,
              nodeCenterBuilder: _nodeCenter,
            ),
          ),
        ),
      ),
    );
  }
}

class _PatternPainter extends CustomPainter {
  final List<int> selectedNodes;
  final Offset? currentDrag;
  final Offset Function(int) nodeCenterBuilder;

  _PatternPainter({
    required this.selectedNodes,
    required this.currentDrag,
    required this.nodeCenterBuilder,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final linePaint = Paint()
      ..color = const Color(0xFF38BDF8)
      ..strokeWidth = 4.5
      ..strokeCap = StrokeCap.round;

    for (int i = 0; i < selectedNodes.length - 1; i++) {
      final p1 = nodeCenterBuilder(selectedNodes[i] - 1);
      final p2 = nodeCenterBuilder(selectedNodes[i + 1] - 1);
      canvas.drawLine(p1, p2, linePaint);
    }

    if (selectedNodes.isNotEmpty && currentDrag != null) {
      final lastCenter = nodeCenterBuilder(selectedNodes.last - 1);
      canvas.drawLine(lastCenter, currentDrag!, linePaint..color = const Color(0xFF38BDF8).withOpacity(0.55));
    }

    for (int i = 0; i < 9; i++) {
      final center = nodeCenterBuilder(i);
      final isSel = selectedNodes.contains(i + 1);

      final outerPaint = Paint()
        ..color = isSel ? const Color(0xFF38BDF8).withOpacity(0.22) : Colors.transparent
        ..style = PaintingStyle.fill;
      canvas.drawCircle(center, 22, outerPaint);

      final ringPaint = Paint()
        ..color = isSel ? const Color(0xFF22C55E) : const Color(0xFF475569)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2;
      canvas.drawCircle(center, 18, ringPaint);

      final dotPaint = Paint()
        ..color = isSel ? const Color(0xFF22C55E) : Colors.white70
        ..style = PaintingStyle.fill;
      canvas.drawCircle(center, isSel ? 7 : 5, dotPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _PatternPainter oldDelegate) => true;
}
