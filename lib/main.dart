import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart' as intl;
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart';
import 'db_and_backup.dart';
import 'reports_and_admin.dart';
import 'security_and_license.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);
  await LicenseSecurityService.instance.init();
  await ArchiveDbService.instance.initAll();
  runApp(const WatanArchiveApp());
}

class WatanArchiveApp extends StatelessWidget {
  const WatanArchiveApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'وطن للأرشيف الإلكتروني',
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0B132B),
        primaryColor: const Color(0xFFD4AF37),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFFD4AF37),
          secondary: Color(0xFF1E6091),
          surface: Color(0xFF111D35),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF091024),
          foregroundColor: Color(0xFFD4AF37),
          centerTitle: true,
          elevation: 2,
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFF14223D),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFF283E66)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFF283E66)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFD4AF37), width: 1.5),
          ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        ),
      ),
      home: const AppEntryGate(),
    );
  }
}

class AppEntryGate extends StatefulWidget {
  const AppEntryGate({super.key});

  @override
  State<AppEntryGate> createState() => _AppEntryGateState();
}

class _AppEntryGateState extends State<AppEntryGate> with WidgetsBindingObserver {
  bool _checking = true;
  bool _licensed = false;
  String _licenseStatusMsg = '';
  Map<String, dynamic>? _loggedUser;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkLicense();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      ArchiveDbService.instance.lockCivilRegistryOnExit();
    }
  }

  Future<void> _checkLicense() async {
    final res = await LicenseSecurityService.instance.checkLicenseStatus();
    if (mounted) {
      setState(() {
        _licensed = res['valid'] == true;
        _licenseStatusMsg = (res['message'] ?? '').toString();
        _checking = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_checking) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!_licensed) {
      return LicenseActivationScreen(
        statusMessage: _licenseStatusMsg,
        onActivated: _checkLicense,
      );
    }
    if (_loggedUser == null) {
      return LoginScreen(
        onLoginSuccess: (u) => setState(() => _loggedUser = u),
      );
    }
    return MainWorkspaceHub(
      currentUser: _loggedUser!,
      onLogout: () async {
        await ArchiveDbService.instance.lockCivilRegistryOnExit();
        if (mounted) setState(() => _loggedUser = null);
      },
      onUserUpdated: (updated) => setState(() => _loggedUser = updated),
    );
  }
}

class LicenseActivationScreen extends StatefulWidget {
  final String statusMessage;
  final VoidCallback onActivated;

  const LicenseActivationScreen({
    super.key,
    required this.statusMessage,
    required this.onActivated,
  });

  @override
  State<LicenseActivationScreen> createState() => _LicenseActivationScreenState();
}

class _LicenseActivationScreenState extends State<LicenseActivationScreen> {
  final _keyCtrl = TextEditingController();
  String _error = '';

  @override
  Widget build(BuildContext context) {
    final fp = LicenseSecurityService.instance.deviceFingerprint;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: const Color(0xFF111D35),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xFFD4AF37).withValues(alpha: 0.5)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.verified_user, size: 56, color: Color(0xFFD4AF37)),
                  const SizedBox(height: 12),
                  const Text('وطن للأرشيف الإلكتروني', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Color(0xFFD4AF37))),
                  const Text('إدارة المباحث العامة - تفعيل ترخيص الجهاز', style: TextStyle(color: Colors.white70, fontSize: 13)),
                  const SizedBox(height: 16),
                  if (widget.statusMessage.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(widget.statusMessage, textAlign: TextAlign.center, style: const TextStyle(color: Colors.orangeAccent, fontSize: 12)),
                    ),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: const Color(0xFF0B132B), borderRadius: BorderRadius.circular(12)),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('بصمة الجهاز (Device ID):', style: TextStyle(fontSize: 11, color: Colors.white54)),
                              const SizedBox(height: 4),
                              SelectableText(fp, style: const TextStyle(fontWeight: FontWeight.bold, letterSpacing: 1.2, color: Color(0xFFD4AF37))),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.copy, color: Color(0xFFD4AF37)),
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: fp));
                            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم نسخ بصمة الجهاز')));
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _keyCtrl,
                    textDirection: TextDirection.ltr,
                    decoration: const InputDecoration(
                      labelText: 'مفتاح التفعيل (WTN-...)',
                      prefixIcon: Icon(Icons.vpn_key, color: Color(0xFFD4AF37)),
                    ),
                  ),
                  if (_error.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(_error, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
                    ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFD4AF37), foregroundColor: Colors.black),
                      icon: const Icon(Icons.lock_open),
                      label: const Text('تفعيل البرنامج الآن', style: TextStyle(fontWeight: FontWeight.bold)),
                      onPressed: () async {
                        final res = await LicenseSecurityService.instance.activateLicenseKey(_keyCtrl.text);
                        if (res['ok'] == true) {
                          widget.onActivated();
                        } else {
                          setState(() => _error = (res['message'] ?? 'مفتاح غير صالح').toString());
                        }
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
class PatternLockGrid extends StatefulWidget {
  final void Function(List<int> pattern) onCompleted;
  final double size;

  const PatternLockGrid({
    super.key,
    required this.onCompleted,
    this.size = 220,
  });

  @override
  State<PatternLockGrid> createState() => _PatternLockGridState();
}

class _PatternLockGridState extends State<PatternLockGrid> {
  final List<int> _selected = [];
  Offset? _currentDrag;

  Offset _dotCenter(int index) {
    final row = index ~/ 3;
    final col = index % 3;
    final cell = widget.size / 3.0;
    return Offset(col * cell + cell / 2.0, row * cell + cell / 2.0);
  }

  void _handleTouch(Offset localPos) {
    final clamped = Offset(
      localPos.dx.clamp(0.0, widget.size),
      localPos.dy.clamp(0.0, widget.size),
    );
    setState(() {
      _currentDrag = clamped;
      final hitRadius = (widget.size / 3.0) * 0.36;
      for (int i = 0; i < 9; i++) {
        if (!_selected.contains(i)) {
          if ((clamped - _dotCenter(i)).distance <= hitRadius) {
            _selected.add(i);
            HapticFeedback.selectionClick();
          }
        }
      }
    });
  }

  void _finishTouch() {
    if (_selected.isNotEmpty) {
      final result = List<int>.from(_selected);
      widget.onCompleted(result);
    }
    setState(() {
      _selected.clear();
      _currentDrag = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final cell = widget.size / 3.0;
    return Center(
      child: Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(
          color: const Color(0xFF0E1833),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFD4AF37).withValues(alpha: 0.35)),
        ),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (d) => _handleTouch(d.localPosition),
          onPanUpdate: (d) => _handleTouch(d.localPosition),
          onPanEnd: (_) => _finishTouch(),
          onPanCancel: _finishTouch,
          child: CustomPaint(
            size: Size(widget.size, widget.size),
            painter: _PatternPainter(
              selected: _selected,
              currentDrag: _currentDrag,
              size: widget.size,
            ),
            child: Stack(
              children: List.generate(9, (i) {
                final row = i ~/ 3;
                final col = i % 3;
                final active = _selected.contains(i);
                return Positioned(
                  left: col * cell,
                  top: row * cell,
                  width: cell,
                  height: cell,
                  child: Center(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      width: active ? 26 : 18,
                      height: active ? 26 : 18,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: active ? const Color(0xFFD4AF37) : const Color(0xFF283E66),
                        border: Border.all(
                          color: active ? Colors.white : const Color(0xFFD4AF37).withValues(alpha: 0.5),
                          width: 2,
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),
        ),
      ),
    );
  }
}

class _PatternPainter extends CustomPainter {
  final List<int> selected;
  final Offset? currentDrag;
  final double size;

  _PatternPainter({
    required this.selected,
    required this.currentDrag,
    required this.size,
  });

  Offset _center(int index) {
    final row = index ~/ 3;
    final col = index % 3;
    final cell = size / 3.0;
    return Offset(col * cell + cell / 2.0, row * cell + cell / 2.0);
  }

  @override
  void paint(Canvas canvas, Size s) {
    if (selected.isEmpty) return;
    final paint = Paint()
      ..color = const Color(0xFFD4AF37).withValues(alpha: 0.85)
      ..strokeWidth = 4.0
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final path = Path();
    path.moveTo(_center(selected.first).dx, _center(selected.first).dy);
    for (int i = 1; i < selected.length; i++) {
      final c = _center(selected[i]);
      path.lineTo(c.dx, c.dy);
    }
    if (currentDrag != null) {
      path.lineTo(currentDrag!.dx, currentDrag!.dy);
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _PatternPainter oldDelegate) => true;
}

class LoginScreen extends StatefulWidget {
  final void Function(Map<String, dynamic> user) onLoginSuccess;

  const LoginScreen({super.key, required this.onLoginSuccess});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  static const MethodChannel _bioChannel = MethodChannel('com.watan.archive/security_auth');
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  List<String> _departments = [];
  String _selectedDept = 'المدير العام';
  int _loginMode = 0; // 0: password, 1: pattern
  String _error = '';

  @override
  void initState() {
    super.initState();
    _loadDepartments();
  }

  Future<void> _loadDepartments() async {
    final db = ArchiveDbService.instance.db!;
    final rows = await db.query('departments', orderBy: 'id ASC');
    if (mounted) {
      setState(() {
        _departments = rows.map((e) => e['name'].toString()).toList();
        if (_departments.isNotEmpty && !_departments.contains(_selectedDept)) {
          _selectedDept = _departments.first;
        }
      });
    }
  }

  Future<void> _loginWithPassword() async {
    final u = _userCtrl.text.trim();
    final pHash = sha256Text(_passCtrl.text.trim());
    if (u.isEmpty || _passCtrl.text.isEmpty) {
      setState(() => _error = 'يرجى إدخال اسم المستخدم وكلمة المرور');
      return;
    }
    final db = ArchiveDbService.instance.db!;
    final rows = await db.query(
      'users',
      where: 'username = ? AND password_hash = ? AND is_active = 1',
      whereArgs: [u, pHash],
    );
    if (rows.isEmpty) {
      setState(() => _error = 'بيانات الدخول غير صحيحة أو الحساب معطّل');
      return;
    }
    final user = Map<String, dynamic>.from(rows.first);
    if (user['role_level'] != 'admin' && user['department'] != _selectedDept) {
      setState(() => _error = 'هذا الحساب يتبع لقسم (${user['department']}) وليس ($_selectedDept)');
      return;
    }
    if (user['role_level'] == 'admin') {
      user['active_department'] = _selectedDept;
    }
    await ArchiveDbService.instance.logAudit(u, _selectedDept, 'تسجيل دخول', 'دخول بكلمة المرور');
    widget.onLoginSuccess(user);
  }

  Future<void> _loginWithPattern(List<int> pattern) async {
    final u = _userCtrl.text.trim();
    if (u.isEmpty) {
      setState(() => _error = 'اكتب اسم المستخدم أولاً ثم ارسم النمط');
      return;
    }
    final patHash = sha256Text(pattern.join('-'));
    final db = ArchiveDbService.instance.db!;
    final rows = await db.query(
      'users',
      where: 'username = ? AND pattern_hash = ? AND is_active = 1',
      whereArgs: [u, patHash],
    );
    if (rows.isEmpty) {
      setState(() => _error = 'النمط المرسوم غير مطابق لهذا المستخدم');
      return;
    }
    final user = Map<String, dynamic>.from(rows.first);
    if (user['role_level'] != 'admin' && user['department'] != _selectedDept) {
      setState(() => _error = 'هذا الحساب يتبع لقسم (${user['department']})');
      return;
    }
    if (user['role_level'] == 'admin') {
      user['active_department'] = _selectedDept;
    }
    await ArchiveDbService.instance.logAudit(u, _selectedDept, 'تسجيل دخول', 'دخول بالنمط');
    widget.onLoginSuccess(user);
  }

  Future<void> _loginWithBiometric() async {
    final u = _userCtrl.text.trim();
    if (u.isEmpty) {
      setState(() => _error = 'أدخل اسم المستخدم أولاً لاستخدام البصمة');
      return;
    }
    final db = ArchiveDbService.instance.db!;
    final rows = await db.query(
      'users',
      where: 'username = ? AND biometric_enabled = 1 AND is_active = 1',
      whereArgs: [u],
    );
    if (rows.isEmpty) {
      setState(() => _error = 'البصمة غير مفعّلة لهذا المستخدم من إعدادات الأمان');
      return;
    }
    try {
      final ok = await _bioChannel.invokeMethod<bool>('authenticateBiometric') ?? false;
      if (ok) {
        final user = Map<String, dynamic>.from(rows.first);
        if (user['role_level'] == 'admin') {
          user['active_department'] = _selectedDept;
        }
        await ArchiveDbService.instance.logAudit(u, _selectedDept, 'تسجيل دخول', 'دخول بالبصمة');
        widget.onLoginSuccess(user);
      }
    } catch (e) {
      setState(() => _error = 'تعذرت المصادقة بالبصمة: $e');
    }
  }
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: const Color(0xFF111D35),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xFFD4AF37).withValues(alpha: 0.45)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircleAvatar(
                    radius: 34,
                    backgroundColor: Color(0xFF0B132B),
                    child: Icon(Icons.shield, size: 38, color: Color(0xFFD4AF37)),
                  ),
                  const SizedBox(height: 10),
                  const Text('وطن للأرشيف الإلكتروني', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Color(0xFFD4AF37))),
                  const Text('إدارة المباحث العامة', style: TextStyle(color: Colors.white70, fontSize: 13)),
                  const SizedBox(height: 18),
                  DropdownButtonFormField<String>(
                    value: _departments.contains(_selectedDept) ? _selectedDept : null,
                    dropdownColor: const Color(0xFF1A2946),
                    decoration: const InputDecoration(
                      labelText: 'القسم / الإدارة',
                      prefixIcon: Icon(Icons.account_balance, color: Color(0xFFD4AF37)),
                    ),
                    items: _departments.map((d) => DropdownMenuItem(value: d, child: Text(d))).toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _selectedDept = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _userCtrl,
                    decoration: const InputDecoration(
                      labelText: 'اسم المستخدم',
                      prefixIcon: Icon(Icons.person, color: Color(0xFFD4AF37)),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 0, label: Text('كلمة المرور'), icon: Icon(Icons.password)),
                      ButtonSegment(value: 1, label: Text('قفل النمط'), icon: Icon(Icons.pattern)),
                    ],
                    selected: {_loginMode},
                    onSelectionChanged: (s) => setState(() {
                      _loginMode = s.first;
                      _error = '';
                    }),
                  ),
                  const SizedBox(height: 14),
                  if (_loginMode == 0) ...[
                    TextField(
                      controller: _passCtrl,
                      obscureText: true,
                      onSubmitted: (_) => _loginWithPassword(),
                      decoration: const InputDecoration(
                        labelText: 'كلمة المرور',
                        prefixIcon: Icon(Icons.lock, color: Color(0xFFD4AF37)),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 46,
                            child: ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFD4AF37), foregroundColor: Colors.black),
                              icon: const Icon(Icons.login),
                              label: const Text('تسجيل الدخول', style: TextStyle(fontWeight: FontWeight.bold)),
                              onPressed: _loginWithPassword,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          height: 46,
                          child: OutlinedButton(
                            onPressed: _loginWithBiometric,
                            child: const Icon(Icons.fingerprint, size: 28, color: Color(0xFFD4AF37)),
                          ),
                        ),
                      ],
                    ),
                  ] else ...[
                    const Text('ارسم النمط الخاص بحسابك:', style: TextStyle(fontSize: 12, color: Colors.white70)),
                    const SizedBox(height: 10),
                    PatternLockGrid(
                      size: 225,
                      onCompleted: _loginWithPattern,
                    ),
                  ],
                  if (_error.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(_error, textAlign: TextAlign.center, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class MainWorkspaceHub extends StatefulWidget {
  final Map<String, dynamic> currentUser;
  final VoidCallback onLogout;
  final void Function(Map<String, dynamic> updated) onUserUpdated;

  const MainWorkspaceHub({
    super.key,
    required this.currentUser,
    required this.onLogout,
    required this.onUserUpdated,
  });

  @override
  State<MainWorkspaceHub> createState() => _MainWorkspaceHubState();
}

class _MainWorkspaceHubState extends State<MainWorkspaceHub> {
  static const MethodChannel _bioChannel = MethodChannel('com.watan.archive/security_auth');
  int _tabIndex = 0;
  List<Map<String, dynamic>> _signals = [];
  String _searchQuery = '';
  String _statusFilter = 'الكل';
  bool _loading = true;

  bool get _isAdmin => widget.currentUser['role_level'] == 'admin';
  String get _activeDept => (widget.currentUser['active_department'] ?? widget.currentUser['department'] ?? '').toString();

  @override
  void initState() {
    super.initState();
    _loadSignals();
  }

  Future<void> _loadSignals() async {
    setState(() => _loading = true);
    final db = ArchiveDbService.instance.db!;
    final rows = _isAdmin
        ? await db.query('signals', orderBy: 'id DESC')
        : await db.query('signals', where: 'department = ?', whereArgs: [_activeDept], orderBy: 'id DESC');
    if (mounted) {
      setState(() {
        _signals = rows;
        _loading = false;
      });
    }
  }

  void _openSignalDetail(Map<String, dynamic> signal) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SignalDetailScreen(
          signal: signal,
          currentUser: widget.currentUser,
          onUpdated: _loadSignals,
        ),
      ),
    );
  }

  void _openDepartmentCategoriesManager() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF111D35),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => DepartmentCategoriesManagerSheet(
        department: _activeDept,
        onUpdated: _loadSignals,
      ),
    );
  }

  void _openPersonalSecuritySheet() {
    final newPassCtrl = TextEditingController();
    bool bioEnabled = (widget.currentUser['biometric_enabled'] ?? 0) == 1;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF111D35),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 20),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const Icon(Icons.security, color: Color(0xFFD4AF37)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'الحساب الشخصي والأمان (${widget.currentUser['username']})',
                        style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFD4AF37), fontSize: 15),
                      ),
                    ),
                    IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(ctx)),
                  ],
                ),
                const Divider(),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.tune, color: Color(0xFFD4AF37)),
                  title: const Text('إدارة تصنيفات وخانات القسم', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  subtitle: Text('تخصيص التصنيف الرئيسي والفرعي وخانات الإدخال لقسم: $_activeDept', style: const TextStyle(fontSize: 11, color: Colors.white70)),
                  trailing: ElevatedButton(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _openDepartmentCategoriesManager();
                    },
                    child: const Text('فتح'),
                  ),
                ),
                const Divider(),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('تفعيل الدخول ببصمة الإصبع / الوجه', style: TextStyle(fontSize: 13)),
                  value: bioEnabled,
                  onChanged: (v) async {
                    if (v) {
                      try {
                        final ok = await _bioChannel.invokeMethod<bool>('authenticateBiometric') ?? false;
                        if (!ok) return;
                      } catch (_) {}
                    }
                    final db = ArchiveDbService.instance.db!;
                    await db.update('users', {'biometric_enabled': v ? 1 : 0}, where: 'id = ?', whereArgs: [widget.currentUser['id']]);
                    final updated = Map<String, dynamic>.from(widget.currentUser)..['biometric_enabled'] = v ? 1 : 0;
                    widget.onUserUpdated(updated);
                    setS(() => bioEnabled = v);
                  },
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: newPassCtrl,
                        obscureText: true,
                        decoration: const InputDecoration(labelText: 'تغيير كلمة المرور الجديدة'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () async {
                        if (newPassCtrl.text.trim().isEmpty) return;
                        final db = ArchiveDbService.instance.db!;
                        final h = sha256Text(newPassCtrl.text.trim());
                        await db.update('users', {'password_hash': h}, where: 'id = ?', whereArgs: [widget.currentUser['id']]);
                        newPassCtrl.clear();
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تحديث كلمة المرور بنجاح')));
                        }
                      },
                      child: const Text('حفظ'),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                const Text('تعيين أو تحديث قفل النمط الشخصي (ارسم 4 نقاط على الأقل):', style: TextStyle(fontSize: 12, color: Colors.white70)),
                const SizedBox(height: 10),
                PatternLockGrid(
                  size: 215,
                  onCompleted: (pat) async {
                    if (pat.length < 4) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('يرجى ربط 4 نقاط على الأقل')));
                      return;
                    }
                    final db = ArchiveDbService.instance.db!;
                    final ph = sha256Text(pat.join('-'));
                    await db.update('users', {'pattern_hash': ph}, where: 'id = ?', whereArgs: [widget.currentUser['id']]);
                    final updated = Map<String, dynamic>.from(widget.currentUser)..['pattern_hash'] = ph;
                    widget.onUserUpdated(updated);
                    if (ctx.mounted) {
                      Navigator.pop(ctx);
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم حفظ قفل النمط الشخصي بنجاح')));
                    }
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Map<String, dynamic>> get _visibleSignals {
    return _signals.where((s) {
      if (_statusFilter != 'الكل' && s['status'] != _statusFilter) return false;
      if (_searchQuery.trim().isEmpty) return true;
      final hay = '${s['signal_number']} ${s['subject']} ${s['department']} ${s['main_category']} ${s['sub_category']} ${s['assigned_officer_name']} ${s['custom_fields_json']}';
      return isFuzzyArabicMatch(_searchQuery, hay);
    }).toList();
  }

  Color _statusColor(String status) {
    switch (status) {
      case 'منجز':
      case 'نشاط منجز':
        return Colors.greenAccent;
      case 'قيد العمل':
        return Colors.orangeAccent;
      case 'حفظ مؤقت':
        return Colors.cyanAccent;
      case 'خارج الاختصاص':
        return Colors.redAccent;
      default:
        return const Color(0xFFD4AF37);
    }
  }

  Widget _buildArchiveListTab() {
    final items = _visibleSignals;
    final canAdd = _isAdmin || (widget.currentUser['can_add'] ?? 1) == 1;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  onChanged: (v) => setState(() => _searchQuery = v),
                  decoration: const InputDecoration(
                    hintText: 'بحث سريع في سجل الملفات...',
                    prefixIcon: Icon(Icons.search, color: Color(0xFFD4AF37)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                style: IconButton.styleFrom(backgroundColor: const Color(0xFF1A2946)),
                icon: const Icon(Icons.person_search, color: Color(0xFFD4AF37)),
                tooltip: 'استعلام شامل السجل المدني والأرشيف',
                onPressed: () {
                  showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    backgroundColor: const Color(0xFF111D35),
                    builder: (_) => QuickInquirySheet(
                      currentUser: widget.currentUser,
                      onOpenSignalDetail: _openSignalDetail,
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        SizedBox(
          height: 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: ['الكل', ...kDefaultStatuses].map((st) {
              final selected = _statusFilter == st;
              return Padding(
                padding: const EdgeInsets.only(left: 6),
                child: ChoiceChip(
                  label: Text(st, style: TextStyle(fontSize: 12, color: selected ? Colors.black : Colors.white)),
                  selected: selected,
                  selectedColor: const Color(0xFFD4AF37),
                  onSelected: (_) => setState(() => _statusFilter = st),
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : items.isEmpty
                  ? const Center(child: Text('لا توجد ملفات مؤرشفة مطابقة حالياً', style: TextStyle(color: Colors.white54)))
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 84),
                      itemCount: items.length,
                      itemBuilder: (_, i) {
                        final s = items[i];
                        final stColor = _statusColor(s['status'].toString());
                        return Card(
                          color: const Color(0xFF111D35),
                          margin: const EdgeInsets.only(bottom: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: BorderSide(color: const Color(0xFFD4AF37).withValues(alpha: 0.25)),
                          ),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => _openSignalDetail(s),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFD4AF37).withValues(alpha: 0.16),
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          '${s['direction']} ${s['signal_number']}',
                                          style: const TextStyle(color: Color(0xFFD4AF37), fontWeight: FontWeight.bold, fontSize: 12),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          s['department'].toString(),
                                          style: const TextStyle(color: Colors.white60, fontSize: 11),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: stColor.withValues(alpha: 0.15),
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Text(s['status'].toString(), style: TextStyle(color: stColor, fontSize: 11, fontWeight: FontWeight.bold)),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Text(s['subject'].toString(), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white)),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${s['main_category']}  ◀  ${s['sub_category']}',
                                    style: const TextStyle(fontSize: 12, color: Colors.white70),
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      const Icon(Icons.calendar_today, size: 12, color: Colors.white54),
                                      const SizedBox(width: 4),
                                      Text(s['assignment_date'].toString(), style: const TextStyle(fontSize: 11, color: Colors.white54)),
                                      if ((s['assigned_officer_name'] ?? '').toString().isNotEmpty) ...[
                                        const SizedBox(width: 12),
                                        const Icon(Icons.badge, size: 12, color: Colors.white54),
                                        const SizedBox(width: 4),
                                        Expanded(
                                          child: Text(
                                            s['assigned_officer_name'].toString(),
                                            style: const TextStyle(fontSize: 11, color: Colors.white54),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
        ),
        if (canAdd)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            child: SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFD4AF37),
                  foregroundColor: Colors.black,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                icon: const Icon(Icons.add_circle_outline),
                label: const Text('إدخال ملف / معاملة جديدة', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                onPressed: () async {
                  final saved = await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => SignalEntryScreen(currentUser: widget.currentUser),
                    ),
                  );
                  if (saved == true) _loadSignals();
                },
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final canReports = _isAdmin || (widget.currentUser['can_reports'] ?? 1) == 1;
    final pages = [
      _buildArchiveListTab(),
      if (canReports)
        ReportsAndStatsPage(
          currentUser: widget.currentUser,
          onRefreshParent: _loadSignals,
          onOpenSignalDetail: _openSignalDetail,
        ),
      if (_isAdmin)
        AdminControlCenterPage(
          currentUser: widget.currentUser,
          onRefreshParent: _loadSignals,
        ),
    ];

    final navItems = [
      const NavigationDestination(icon: Icon(Icons.folder_copy_outlined), selectedIcon: Icon(Icons.folder_copy), label: 'سجل الأرشيف'),
      if (canReports)
        const NavigationDestination(icon: Icon(Icons.analytics_outlined), selectedIcon: Icon(Icons.analytics), label: 'الإحصائيات'),
      if (_isAdmin)
        const NavigationDestination(icon: Icon(Icons.admin_panel_settings_outlined), selectedIcon: Icon(Icons.admin_panel_settings), label: 'الإدارة'),
    ];

    if (_tabIndex >= pages.length) _tabIndex = 0;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          children: [
            const Text('وطن للأرشيف الإلكتروني', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            Text(_activeDept, style: const TextStyle(fontSize: 11, color: Colors.white70)),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.tune),
            tooltip: 'إدارة تصنيفات وخانات القسم',
            onPressed: _openDepartmentCategoriesManager,
          ),
          IconButton(
            icon: const Icon(Icons.manage_accounts),
            tooltip: 'الحساب الشخصي والأمان',
            onPressed: _openPersonalSecuritySheet,
          ),
          IconButton(
            icon: const Icon(Icons.logout, color: Colors.redAccent),
            tooltip: 'تسجيل الخروج',
            onPressed: widget.onLogout,
          ),
        ],
      ),
      body: pages[_tabIndex],
      bottomNavigationBar: navItems.length > 1
          ? NavigationBar(
              backgroundColor: const Color(0xFF091024),
              selectedIndex: _tabIndex,
              onDestinationSelected: (i) => setState(() => _tabIndex = i),
              destinations: navItems,
            )
          : null,
    );
  }
}

class SignalEntryScreen extends StatefulWidget {
  final Map<String, dynamic> currentUser;
  final Map<String, dynamic>? existingSignal;

  const SignalEntryScreen({
    super.key,
    required this.currentUser,
    this.existingSignal,
  });

  @override
  State<SignalEntryScreen> createState() => _SignalEntryScreenState();
}

class _SignalEntryScreenState extends State<SignalEntryScreen> {
  final _numCtrl = TextEditingController();
  final _subjectCtrl = TextEditingController();
  final _officerNameCtrl = TextEditingController();
  final _officerIdCtrl = TextEditingController();
  final _incidentLocCtrl = TextEditingController();
  final _seizedCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();

  String _direction = 'وارد';
  String _selectedMainCat = '';
  String _selectedSubCat = '';
  String _selectedStatus = 'قيد العمل';
  String _selectedExhibitType = 'لا يوجد مبرزات';
  DateTime _assignmentDate = DateTime.now();
  DateTime? _incidentDate;

  List<String> _mainCategories = [];
  List<String> _subCategories = [];
  List<String> _customFieldLabels = [];
  final Map<String, TextEditingController> _customControllers = {};
  final List<Map<String, dynamic>> _linkedPersons = [];
  final List<Map<String, dynamic>> _pendingAttachments = [];
  bool _saving = false;

  String get _activeDept => (widget.existingSignal?['department'] ??
          widget.currentUser['active_department'] ??
          widget.currentUser['department'] ??
          '')
      .toString();

  bool get _isCriminalDept => ArchiveDbService.instance.isStandardCriminalDepartment(_activeDept);

  @override
  void initState() {
    super.initState();
    final ex = widget.existingSignal;
    if (ex != null) {
      _numCtrl.text = ex['signal_number']?.toString() ?? '';
      _direction = ex['direction']?.toString() ?? 'وارد';
      _selectedMainCat = ex['main_category']?.toString() ?? '';
      _selectedSubCat = ex['sub_category']?.toString() ?? '';
      _selectedStatus = ex['status']?.toString() ?? 'قيد العمل';
      _subjectCtrl.text = ex['subject']?.toString() ?? '';
      _officerNameCtrl.text = ex['assigned_officer_name']?.toString() ?? '';
      _officerIdCtrl.text = ex['assigned_officer_id']?.toString() ?? '';
      _incidentLocCtrl.text = ex['incident_location']?.toString() ?? '';
      _seizedCtrl.text = ex['seized_items']?.toString() ?? '';
      _notesCtrl.text = ex['notes']?.toString() ?? '';
      _assignmentDate = DateTime.tryParse(ex['assignment_date']?.toString() ?? '') ?? DateTime.now();
      if ((ex['incident_date'] ?? '').toString().isNotEmpty) {
        _incidentDate = DateTime.tryParse(ex['incident_date'].toString());
      }
    }
    _loadDepartmentSchema();
  }

  Future<void> _loadDepartmentSchema() async {
    final db = ArchiveDbService.instance.db!;
    final mainSet = <String>{};

    if (_isCriminalDept) {
      final stdMains = await db.query('main_categories', orderBy: 'id ASC');
      mainSet.addAll(stdMains.map((e) => e['name'].toString()));
    }

    final customRows = await db.query(
      'dept_custom_categories',
      where: 'department = ?',
      whereArgs: [_activeDept],
      orderBy: 'id ASC',
    );
    mainSet.addAll(customRows.map((e) => e['main_category'].toString()));

    if (mainSet.isEmpty) {
      mainSet.add(_activeDept);
    }

    final fieldRows = await db.query(
      'dept_custom_fields',
      where: 'department = ?',
      whereArgs: [_activeDept],
      orderBy: 'id ASC',
    );

    Map<String, dynamic> existingCustomValues = {};
    if (widget.existingSignal != null) {
      try {
        existingCustomValues = jsonDecode((widget.existingSignal!['custom_fields_json'] ?? '{}').toString()) as Map<String, dynamic>;
      } catch (_) {}
      final uid = widget.existingSignal!['signal_uid'].toString();
      final pRows = await db.query('signal_persons', where: 'signal_uid = ?', whereArgs: [uid]);
      _linkedPersons.clear();
      _linkedPersons.addAll(pRows.map((e) => Map<String, dynamic>.from(e)));
    }

    final labels = fieldRows.map((e) => e['field_label'].toString()).toList();
    for (final k in existingCustomValues.keys) {
      if (!labels.contains(k)) labels.add(k);
    }

    for (final lbl in labels) {
      _customControllers.putIfAbsent(
        lbl,
        () => TextEditingController(text: existingCustomValues[lbl]?.toString() ?? ''),
      );
    }

    if (mounted) {
      setState(() {
        _mainCategories = mainSet.toList();
        if (_selectedMainCat.isEmpty || !_mainCategories.contains(_selectedMainCat)) {
          _selectedMainCat = _mainCategories.first;
        }
        _customFieldLabels = labels;
      });
    }
    await _loadSubCategoriesForMain(_selectedMainCat);
  }

  Future<void> _loadSubCategoriesForMain(String mainCat) async {
    final db = ArchiveDbService.instance.db!;
    final subSet = <String>{};

    if (_isCriminalDept) {
      final stdSubs = await db.query('sub_categories', where: 'main_category = ?', whereArgs: [mainCat], orderBy: 'id ASC');
      subSet.addAll(stdSubs.map((e) => e['sub_name'].toString()));
    }

    final custSubs = await db.query(
      'dept_custom_categories',
      where: 'department = ? AND main_category = ?',
      whereArgs: [_activeDept, mainCat],
      orderBy: 'id ASC',
    );
    subSet.addAll(custSubs.map((e) => e['sub_name'].toString()));

    if (subSet.isEmpty) {
      subSet.add('مهمة / معاملة عامة');
    }

    if (mounted) {
      setState(() {
        _subCategories = subSet.toList();
        if (_selectedSubCat.isEmpty || !_subCategories.contains(_selectedSubCat)) {
          _selectedSubCat = _subCategories.first;
        }
      });
    }
  }

  Future<void> _pickOfficerFromList() async {
    final db = ArchiveDbService.instance.db!;
    final officers = await db.query('officers', orderBy: 'full_name ASC');
    if (!mounted) return;
    if (officers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('لا يوجد كشف ضباط مستورد حالياً؛ يمكنك كتابة الاسم يدوياً')),
      );
      return;
    }
    String q = '';
    await showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF111D35),
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final filtered = officers.where((o) => isFuzzyArabicMatch(q, '${o['full_name']} ${o['id_number']}')).toList();
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.7,
            builder: (_, ctrl) => Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: TextField(
                    onChanged: (v) => setS(() => q = v),
                    decoration: const InputDecoration(hintText: 'ابحث باسم الضابط أو رقم هويته...', prefixIcon: Icon(Icons.search)),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    controller: ctrl,
                    itemCount: filtered.length,
                    itemBuilder: (_, i) {
                      final o = filtered[i];
                      return ListTile(
                        title: Text(o['full_name'].toString()),
                        subtitle: Text('الهوية: ${o['id_number']} | ${o['workplace']}'),
                        onTap: () {
                          _officerNameCtrl.text = o['full_name'].toString();
                          _officerIdCtrl.text = o['id_number'].toString();
                          Navigator.pop(ctx);
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _openLinkPersonSheet() async {
    final idCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final addrCtrl = TextEditingController();
    final mobCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    String selectedRole = 'طرف ذو علاقة';
    List<Map<String, dynamic>> civilMatches = [];

    final db = ArchiveDbService.instance.db!;
    final rolesRows = await db.query('person_roles', orderBy: 'id ASC');
    final roles = rolesRows.map((e) => e['role_name'].toString()).toList();
    if (roles.isNotEmpty) selectedRole = roles.first;

    if (!mounted) return;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF111D35),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 18),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const Icon(Icons.person_add, color: Color(0xFFD4AF37)),
                    const SizedBox(width: 8),
                    const Expanded(child: Text('ربط شخص بالملف', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFD4AF37)))),
                    IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(ctx)),
                  ],
                ),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: idCtrl,
                        decoration: const InputDecoration(labelText: 'رقم الهوية أو الاسم للبحث'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.search, size: 18),
                      label: const Text('سجل مدني'),
                      onPressed: () async {
                        final res = await ArchiveDbService.instance.searchPersonsInCivilRegistry(idCtrl.text);
                        setS(() => civilMatches = res);
                      },
                    ),
                  ],
                ),
                if (civilMatches.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    constraints: const BoxConstraints(maxHeight: 140),
                    decoration: BoxDecoration(color: const Color(0xFF0B132B), borderRadius: BorderRadius.circular(10)),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: civilMatches.length,
                      itemBuilder: (_, i) {
                        final m = civilMatches[i];
                        return ListTile(
                          dense: true,
                          title: Text(m['full_name'].toString(), style: const TextStyle(fontSize: 12, color: Colors.amberAccent)),
                          subtitle: Text('الهوية: ${m['id']} | ${m['governorate']}', style: const TextStyle(fontSize: 11)),
                          onTap: () {
                            setS(() {
                              idCtrl.text = m['id'].toString();
                              nameCtrl.text = m['full_name'].toString();
                              addrCtrl.text = m['governorate'].toString();
                              mobCtrl.text = m['mobile'].toString();
                              civilMatches = [];
                            });
                          },
                        );
                      },
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'الاسم الكامل للشخص *')),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: roles.contains(selectedRole) ? selectedRole : null,
                  dropdownColor: const Color(0xFF1A2946),
                  decoration: const InputDecoration(labelText: 'الصفة في الملف'),
                  items: roles.map((r) => DropdownMenuItem(value: r, child: Text(r))).toList(),
                  onChanged: (v) => setS(() => selectedRole = v ?? selectedRole),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: TextField(controller: mobCtrl, decoration: const InputDecoration(labelText: 'رقم الجوال'))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: addrCtrl, decoration: const InputDecoration(labelText: 'العنوان / السكن'))),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(controller: noteCtrl, decoration: const InputDecoration(labelText: 'ملاحظات حول الشخص')),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFD4AF37), foregroundColor: Colors.black),
                    icon: const Icon(Icons.check),
                    label: const Text('إضافة الشخص للملف', style: TextStyle(fontWeight: FontWeight.bold)),
                    onPressed: () {
                      if (nameCtrl.text.trim().isEmpty) return;
                      setState(() {
                        _linkedPersons.add({
                          'id_number': idCtrl.text.trim(),
                          'full_name': nameCtrl.text.trim(),
                          'person_role': selectedRole,
                          'mobile': mobCtrl.text.trim(),
                          'address': addrCtrl.text.trim(),
                          'notes': noteCtrl.text.trim(),
                        });
                      });
                      Navigator.pop(ctx);
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
  Future<void> _captureCameraPhoto() async {
    try {
      final picker = ImagePicker();
      final photo = await picker.pickImage(source: ImageSource.camera, imageQuality: 85);
      if (photo != null) {
        setState(() {
          _pendingAttachments.add({
            'path': photo.path,
            'name': 'صورة_كاميرا_${DateTime.now().millisecondsSinceEpoch}.jpg',
          });
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر فتح الكاميرا: $e')));
      }
    }
  }

  Future<void> _pickFileAttachment() async {
    try {
      final res = await FilePicker.platform.pickFiles(allowMultiple: true);
      if (res != null) {
        setState(() {
          for (final f in res.files) {
            if (f.path != null) {
              _pendingAttachments.add({'path': f.path!, 'name': f.name});
            }
          }
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر اختيار الملف: $e')));
      }
    }
  }

  Future<void> _saveSignalRecord() async {
    if (_numCtrl.text.trim().isEmpty || _subjectCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('يرجى إدخال رقم الملف وموضوع الملف على الأقل')),
      );
      return;
    }
    setState(() => _saving = true);

    try {
      final db = ArchiveDbService.instance.db!;
      final nowIso = DateTime.now().toIso8601String();
      final userLabel = (widget.currentUser['display_name']?.toString().isNotEmpty == true)
          ? '${widget.currentUser['display_name']} (${widget.currentUser['username']})'
          : widget.currentUser['username'].toString();

      final customMap = <String, String>{};
      for (final lbl in _customFieldLabels) {
        customMap[lbl] = _customControllers[lbl]?.text.trim() ?? '';
      }

      final seizedCombined = _isCriminalDept
          ? (_selectedExhibitType == 'لا يوجد مبرزات' && _seizedCtrl.text.trim().isEmpty
              ? ''
              : '$_selectedExhibitType${_seizedCtrl.text.trim().isNotEmpty ? ': ${_seizedCtrl.text.trim()}' : ''}')
          : '';

      final isEdit = widget.existingSignal != null;
      final uid = isEdit
          ? widget.existingSignal!['signal_uid'].toString()
          : 'SIG_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(9999)}';

      String folderPath = isEdit ? (widget.existingSignal!['folder_path'] ?? '').toString() : '';
      if (folderPath.isEmpty) {
        final dir = await ArchiveDbService.instance.createSignalArchiveFolder(_activeDept, _numCtrl.text.trim());
        folderPath = dir.path;
      }

      final assignStr = intl.DateFormat('yyyy-MM-dd').format(_assignmentDate);
      final incStr = _incidentDate != null ? intl.DateFormat('yyyy-MM-dd').format(_incidentDate!) : '';
      final hashSig = sha256Text('$uid|${_numCtrl.text.trim()}|${_subjectCtrl.text.trim()}|$nowIso');

      final rowData = <String, dynamic>{
        'signal_uid': uid,
        'signal_number': _numCtrl.text.trim(),
        'direction': _direction,
        'department': _activeDept,
        'main_category': _selectedMainCat,
        'sub_category': _selectedSubCat,
        'subject': _subjectCtrl.text.trim(),
        'seized_items': seizedCombined,
        'custom_fields_json': jsonEncode(customMap),
        'status': _selectedStatus,
        'status_updated_at': nowIso,
        'assignment_date': assignStr,
        'incident_date': incStr,
        'incident_location': _isCriminalDept ? _incidentLocCtrl.text.trim() : '',
        'assigned_officer_name': _officerNameCtrl.text.trim(),
        'assigned_officer_id': _officerIdCtrl.text.trim(),
        'notes': _notesCtrl.text.trim(),
        'folder_path': folderPath,
        'created_by': isEdit ? widget.existingSignal!['created_by'] : userLabel,
        'created_at': isEdit ? widget.existingSignal!['created_at'] : nowIso,
        'updated_at': nowIso,
        'record_hash': hashSig,
      };

      if (isEdit) {
        await db.update('signals', rowData, where: 'signal_uid = ?', whereArgs: [uid]);
        await db.delete('signal_persons', where: 'signal_uid = ?', whereArgs: [uid]);
      } else {
        await db.insert('signals', rowData);
      }

      for (final per in _linkedPersons) {
        await db.insert('signal_persons', {
          'signal_uid': uid,
          'id_number': per['id_number'] ?? '',
          'full_name': per['full_name'] ?? '',
          'person_role': per['person_role'] ?? '',
          'mobile': per['mobile'] ?? '',
          'address': per['address'] ?? '',
          'notes': per['notes'] ?? '',
        });
      }

      for (final att in _pendingAttachments) {
        final srcFile = File(att['path'].toString());
        if (await srcFile.exists()) {
          final destName = '${DateTime.now().millisecondsSinceEpoch}_${p.basename(att['name'].toString())}';
          final destPath = p.join(folderPath, destName);
          await LicenseSecurityService.instance.encryptFileToDestination(srcFile.path, destPath);
          await db.insert('signal_attachments', {
            'signal_uid': uid,
            'custom_name': att['name'].toString(),
            'file_name': destName,
            'file_path': destPath,
            'added_by': userLabel,
            'created_at': nowIso,
          });
        }
      }

      await ArchiveDbService.instance.recordSignalStatusAction(
        signalUid: uid,
        statusName: _selectedStatus,
        performedBy: userLabel,
        actionTime: nowIso,
        notes: isEdit ? 'تعديل بيانات الملف' : 'إنشاء وأرشفة الملف الأولية',
      );

      await ArchiveDbService.instance.logAudit(
        widget.currentUser['username'].toString(),
        _activeDept,
        isEdit ? 'تعديل ملف' : 'أرشفة ملف جديد',
        'ملف رقم ${_numCtrl.text.trim()} - ${_subjectCtrl.text.trim()}',
      );

      if (mounted) {
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('خطأ أثناء حفظ الملف: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.existingSignal == null ? 'إدخال ملف / معاملة جديدة' : 'تعديل بيانات الملف'),
        actions: [
          IconButton(
            icon: const Icon(Icons.tune),
            tooltip: 'تخصيص تصنيفات وخانات القسم',
            onPressed: () {
              showModalBottomSheet(
                context: context,
                isScrollControlled: true,
                backgroundColor: const Color(0xFF111D35),
                builder: (_) => DepartmentCategoriesManagerSheet(
                  department: _activeDept,
                  onUpdated: _loadDepartmentSchema,
                ),
              );
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Row(
            children: [
              Expanded(
                flex: 2,
                child: DropdownButtonFormField<String>(
                  value: _direction,
                  dropdownColor: const Color(0xFF1A2946),
                  decoration: const InputDecoration(labelText: 'النوع / الاتجاه'),
                  items: const [
                    DropdownMenuItem(value: 'وارد', child: Text('وارد')),
                    DropdownMenuItem(value: 'صادر', child: Text('صادر')),
                    DropdownMenuItem(value: 'معلومة', child: Text('معلومة')),
                    DropdownMenuItem(value: 'نشاط', child: Text('نشاط')),
                    DropdownMenuItem(value: 'استدلال', child: Text('استدلال')),
                  ],
                  onChanged: (v) => setState(() => _direction = v ?? 'وارد'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _numCtrl,
                  decoration: const InputDecoration(labelText: 'رقم الملف / الإشارة *'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _mainCategories.contains(_selectedMainCat) ? _selectedMainCat : null,
                  dropdownColor: const Color(0xFF1A2946),
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'التصنيف الرئيسي'),
                  items: _mainCategories.map((c) => DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis))).toList(),
                  onChanged: (v) async {
                    if (v != null) {
                      setState(() {
                        _selectedMainCat = v;
                        _selectedSubCat = '';
                      });
                      await _loadSubCategoriesForMain(v);
                    }
                  },
                ),
              ),
              const SizedBox(width: 6),
              IconButton.filled(
                style: IconButton.styleFrom(backgroundColor: const Color(0xFF1A2946)),
                icon: const Icon(Icons.add, color: Color(0xFFD4AF37)),
                tooltip: 'إضافة تصنيف أو مهمة للقسم',
                onPressed: () {
                  showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    backgroundColor: const Color(0xFF111D35),
                    builder: (_) => DepartmentCategoriesManagerSheet(
                      department: _activeDept,
                      onUpdated: _loadDepartmentSchema,
                    ),
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            value: _subCategories.contains(_selectedSubCat) ? _selectedSubCat : null,
            dropdownColor: const Color(0xFF1A2946),
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'التصنيف الفرعي (المهمة / النوع)'),
            items: _subCategories.map((s) => DropdownMenuItem(value: s, child: Text(s, overflow: TextOverflow.ellipsis))).toList(),
            onChanged: (v) => setState(() => _selectedSubCat = v ?? _selectedSubCat),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: kDefaultStatuses.contains(_selectedStatus) ? _selectedStatus : 'قيد العمل',
                  dropdownColor: const Color(0xFF1A2946),
                  decoration: const InputDecoration(labelText: 'الإجراء / الحالة'),
                  items: kDefaultStatuses.map((st) => DropdownMenuItem(value: st, child: Text(st))).toList(),
                  onChanged: (v) => setState(() => _selectedStatus = v ?? 'قيد العمل'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: InkWell(
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: _assignmentDate,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2035),
                    );
                    if (picked != null) setState(() => _assignmentDate = picked);
                  },
                  child: InputDecorator(
                    decoration: const InputDecoration(labelText: 'تاريخ التكليف'),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(intl.DateFormat('yyyy-MM-dd').format(_assignmentDate), style: const TextStyle(fontSize: 13)),
                        const Icon(Icons.calendar_today, size: 16, color: Color(0xFFD4AF37)),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _officerNameCtrl,
                  decoration: const InputDecoration(labelText: 'الضابط / الموظف المكلف'),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                style: IconButton.styleFrom(backgroundColor: const Color(0xFF1A2946)),
                icon: const Icon(Icons.badge, color: Color(0xFFD4AF37)),
                tooltip: 'اختيار من كشف الضباط',
                onPressed: _pickOfficerFromList,
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _subjectCtrl,
            decoration: const InputDecoration(labelText: 'الموضوع *'),
          ),
          if (_customFieldLabels.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text('خانات القسم المخصصة:', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFD4AF37), fontSize: 13)),
            const SizedBox(height: 8),
            ..._customFieldLabels.map((lbl) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TextField(
                    controller: _customControllers[lbl],
                    decoration: InputDecoration(labelText: lbl),
                  ),
                )),
          ],
          if (_isCriminalDept) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _incidentLocCtrl,
                    decoration: const InputDecoration(labelText: 'مكان الواقعة (اختياري)'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: InkWell(
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _incidentDate ?? DateTime.now(),
                        firstDate: DateTime(2015),
                        lastDate: DateTime(2035),
                      );
                      if (picked != null) setState(() => _incidentDate = picked);
                    },
                    child: InputDecorator(
                      decoration: const InputDecoration(labelText: 'تاريخ الواقعة'),
                      child: Text(
                        _incidentDate == null ? 'غير محدد' : intl.DateFormat('yyyy-MM-dd').format(_incidentDate!),
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: kExhibitTypes.contains(_selectedExhibitType) ? _selectedExhibitType : 'لا يوجد مبرزات',
              dropdownColor: const Color(0xFF1A2946),
              decoration: const InputDecoration(labelText: 'نوع المبرزات / المضبوطات'),
              items: kExhibitTypes.map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
              onChanged: (v) => setState(() => _selectedExhibitType = v ?? 'لا يوجد مبرزات'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _seizedCtrl,
              decoration: const InputDecoration(labelText: 'وصف المضبوطات / المبرزات'),
            ),
          ],
          const SizedBox(height: 10),
          TextField(
            controller: _notesCtrl,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'ملاحظات وتفاصيل المتابعة'),
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFFD4AF37),
              side: const BorderSide(color: Color(0xFFD4AF37)),
              minimumSize: const Size(double.infinity, 44),
            ),
            icon: const Icon(Icons.person_add_alt_1),
            label: Text('ربط أشخاص بالملف (${_linkedPersons.length})'),
            onPressed: _openLinkPersonSheet,
          ),
          if (_linkedPersons.isNotEmpty) ...[
            const SizedBox(height: 6),
            ..._linkedPersons.asMap().entries.map((entry) {
              final idx = entry.key;
              final pItem = entry.value;
              return Card(
                color: const Color(0xFF1A2946),
                child: ListTile(
                  dense: true,
                  title: Text('${pItem['full_name']} (${pItem['person_role']})', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  subtitle: Text('الهوية: ${pItem['id_number']} | جوال: ${pItem['mobile']}', style: const TextStyle(fontSize: 11)),
                  trailing: IconButton(
                    icon: const Icon(Icons.close, color: Colors.redAccent, size: 18),
                    onPressed: () => setState(() => _linkedPersons.removeAt(idx)),
                  ),
                ),
              );
            }),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.camera_alt, color: Color(0xFFD4AF37)),
                  label: const Text('تصوير بالكاميرا'),
                  onPressed: _captureCameraPhoto,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.attach_file, color: Color(0xFFD4AF37)),
                  label: const Text('إرفاق ملف'),
                  onPressed: _pickFileAttachment,
                ),
              ),
            ],
          ),
          if (_pendingAttachments.isNotEmpty) ...[
            const SizedBox(height: 6),
            ..._pendingAttachments.asMap().entries.map((entry) {
              final idx = entry.key;
              final att = entry.value;
              return ListTile(
                dense: true,
                leading: const Icon(Icons.insert_drive_file, color: Colors.amberAccent, size: 18),
                title: Text(att['name'].toString(), style: const TextStyle(fontSize: 12)),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 18),
                  onPressed: () => setState(() => _pendingAttachments.removeAt(idx)),
                ),
              );
            }),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: 50,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFD4AF37),
                foregroundColor: Colors.black,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              icon: _saving
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                  : const Icon(Icons.verified_outlined),
              label: const Text('حفظ وأرشفة الملف وبصمة الإجراء', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              onPressed: _saving ? null : _saveSignalRecord,
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}
class SignalDetailScreen extends StatefulWidget {
  final Map<String, dynamic> signal;
  final Map<String, dynamic> currentUser;
  final VoidCallback onUpdated;

  const SignalDetailScreen({
    super.key,
    required this.signal,
    required this.currentUser,
    required this.onUpdated,
  });

  @override
  State<SignalDetailScreen> createState() => _SignalDetailScreenState();
}

class _SignalDetailScreenState extends State<SignalDetailScreen> {
  late Map<String, dynamic> _sig;
  List<Map<String, dynamic>> _persons = [];
  List<Map<String, dynamic>> _attachments = [];
  List<Map<String, dynamic>> _history = [];

  bool get _isAdmin => widget.currentUser['role_level'] == 'admin';
  bool get _canEdit => _isAdmin || (widget.currentUser['can_edit'] ?? 1) == 1;
  bool get _canDelete => _isAdmin || (widget.currentUser['can_delete'] ?? 0) == 1;

  @override
  void initState() {
    super.initState();
    _sig = Map<String, dynamic>.from(widget.signal);
    _reloadDetails();
  }

  Future<void> _reloadDetails() async {
    final db = ArchiveDbService.instance.db!;
    final uid = _sig['signal_uid'].toString();
    final sRows = await db.query('signals', where: 'signal_uid = ?', whereArgs: [uid]);
    final pRows = await db.query('signal_persons', where: 'signal_uid = ?', whereArgs: [uid]);
    final aRows = await db.query('signal_attachments', where: 'signal_uid = ?', whereArgs: [uid]);
    final hRows = await db.query('signal_status_history', where: 'signal_uid = ?', whereArgs: [uid], orderBy: 'id DESC');
    if (mounted) {
      setState(() {
        if (sRows.isNotEmpty) _sig = Map<String, dynamic>.from(sRows.first);
        _persons = pRows;
        _attachments = aRows;
        _history = hRows;
      });
    }
  }

  Future<void> _changeStatusDialog() async {
    String nextStatus = _sig['status'].toString();
    final noteCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          backgroundColor: const Color(0xFF111D35),
          title: const Text('تحديث إجراء / حالة الملف', style: TextStyle(color: Color(0xFFD4AF37), fontSize: 16)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                value: kDefaultStatuses.contains(nextStatus) ? nextStatus : 'قيد العمل',
                dropdownColor: const Color(0xFF1A2946),
                items: kDefaultStatuses.map((s) => DropdownMenuItem(value: s, child: Text(s))).toList(),
                onChanged: (v) => setS(() => nextStatus = v ?? nextStatus),
              ),
              const SizedBox(height: 10),
              TextField(controller: noteCtrl, decoration: const InputDecoration(labelText: 'ملاحظة الإجراء')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('اعتماد')),
          ],
        ),
      ),
    );
    if (ok == true) {
      final db = ArchiveDbService.instance.db!;
      final nowIso = DateTime.now().toIso8601String();
      final userLabel = widget.currentUser['username'].toString();
      await db.update(
        'signals',
        {'status': nextStatus, 'status_updated_at': nowIso, 'updated_at': nowIso},
        where: 'signal_uid = ?',
        whereArgs: [_sig['signal_uid']],
      );
      await ArchiveDbService.instance.recordSignalStatusAction(
        signalUid: _sig['signal_uid'].toString(),
        statusName: nextStatus,
        performedBy: userLabel,
        actionTime: nowIso,
        notes: noteCtrl.text.trim(),
      );
      await _reloadDetails();
      widget.onUpdated();
    }
  }

  Future<void> _openEncryptedAttachment(Map<String, dynamic> att) async {
    try {
      final encPath = att['file_path'].toString();
      final origName = att['custom_name'].toString().isNotEmpty ? att['custom_name'].toString() : att['file_name'].toString();
      final tempOut = p.join(ArchiveDbService.instance.tempDecryptedDir.path, 'view_${DateTime.now().millisecondsSinceEpoch}_$origName');
      await LicenseSecurityService.instance.decryptFileToTemp(encPath, tempOut);
      await OpenFilex.open(tempOut);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر فتح المرفق: $e')));
      }
    }
  }

  Future<void> _deleteSignal() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF111D35),
        title: const Text('تأكيد حذف الملف', style: TextStyle(color: Colors.redAccent)),
        content: const Text('هل أنت متأكد من حذف هذا الملف وكافة مرفقاته وبياناته نهائياً؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حذف نهائي'),
          ),
        ],
      ),
    );
    if (confirm == true) {
      final db = ArchiveDbService.instance.db!;
      final uid = _sig['signal_uid'].toString();
      await db.delete('signals', where: 'signal_uid = ?', whereArgs: [uid]);
      await db.delete('signal_persons', where: 'signal_uid = ?', whereArgs: [uid]);
      await db.delete('signal_attachments', where: 'signal_uid = ?', whereArgs: [uid]);
      await db.delete('signal_status_history', where: 'signal_uid = ?', whereArgs: [uid]);
      widget.onUpdated();
      if (mounted) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    Map<String, dynamic> customFields = {};
    try {
      customFields = jsonDecode((_sig['custom_fields_json'] ?? '{}').toString()) as Map<String, dynamic>;
    } catch (_) {}

    return Scaffold(
      appBar: AppBar(
        title: Text('${_sig['direction']} ${_sig['signal_number']}'),
        actions: [
          if (_canEdit)
            IconButton(
              icon: const Icon(Icons.edit),
              tooltip: 'تعديل الملف',
              onPressed: () async {
                final edited = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => SignalEntryScreen(currentUser: widget.currentUser, existingSignal: _sig),
                  ),
                );
                if (edited == true) {
                  await _reloadDetails();
                  widget.onUpdated();
                }
              },
            ),
          if (_canDelete)
            IconButton(
              icon: const Icon(Icons.delete_forever, color: Colors.redAccent),
              tooltip: 'حذف الملف',
              onPressed: _deleteSignal,
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Card(
            color: const Color(0xFF111D35),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(_sig['subject'].toString(), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFFD4AF37))),
                      ),
                      ActionChip(
                        label: Text(_sig['status'].toString(), style: const TextStyle(fontWeight: FontWeight.bold)),
                        onPressed: _canEdit ? _changeStatusDialog : null,
                      ),
                    ],
                  ),
                  const Divider(),
                  Text('القسم: ${_sig['department']}', style: const TextStyle(fontSize: 13)),
                  const SizedBox(height: 4),
                  Text('التصنيف: ${_sig['main_category']}  ◀  ${_sig['sub_category']}', style: const TextStyle(fontSize: 13)),
                  const SizedBox(height: 4),
                  Text('تاريخ التكليف: ${_sig['assignment_date']}', style: const TextStyle(fontSize: 13)),
                  if ((_sig['assigned_officer_name'] ?? '').toString().isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text('المكلف بالمتابعة: ${_sig['assigned_officer_name']}', style: const TextStyle(fontSize: 13)),
                  ],
                  if ((_sig['incident_location'] ?? '').toString().isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text('مكان الواقعة: ${_sig['incident_location']}', style: const TextStyle(fontSize: 13)),
                  ],
                  if ((_sig['seized_items'] ?? '').toString().isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text('المبرزات / المضبوطات: ${_sig['seized_items']}', style: const TextStyle(fontSize: 13, color: Colors.amberAccent)),
                  ],
                  ...customFields.entries.where((e) => e.value.toString().trim().isNotEmpty).map(
                        (e) => Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text('${e.key}: ${e.value}', style: const TextStyle(fontSize: 13, color: Colors.cyanAccent)),
                        ),
                      ),
                  if ((_sig['notes'] ?? '').toString().isNotEmpty) ...[
                    const Divider(),
                    const Text('ملاحظات وتفاصيل المتابعة:', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white70, fontSize: 12)),
                    const SizedBox(height: 4),
                    Text(_sig['notes'].toString(), style: const TextStyle(fontSize: 13)),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text('الأشخاص المرتبطون بالملف (${_persons.length})', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFD4AF37))),
          const SizedBox(height: 6),
          if (_persons.isEmpty)
            const Text('لا يوجد أشخاص مرتبطون بهذا الملف', style: TextStyle(color: Colors.white54, fontSize: 12))
          else
            ..._persons.map((pItem) => Card(
                  color: const Color(0xFF1A2946),
                  child: ListTile(
                    leading: const Icon(Icons.person, color: Color(0xFFD4AF37)),
                    title: Text('${pItem['full_name']} (${pItem['person_role']})', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                    subtitle: Text('الهوية: ${pItem['id_number']} | جوال: ${pItem['mobile']}\nالعنوان: ${pItem['address']}', style: const TextStyle(fontSize: 11)),
                  ),
                )),
          const SizedBox(height: 12),
          Text('المرفقات المشفرة (${_attachments.length})', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFD4AF37))),
          const SizedBox(height: 6),
          if (_attachments.isEmpty)
            const Text('لا توجد مرفقات محفوظة', style: TextStyle(color: Colors.white54, fontSize: 12))
          else
            ..._attachments.map((att) => Card(
                  color: const Color(0xFF1A2946),
                  child: ListTile(
                    leading: const Icon(Icons.lock_outline, color: Colors.greenAccent),
                    title: Text(att['custom_name'].toString(), style: const TextStyle(fontSize: 13)),
                    trailing: const Icon(Icons.open_in_new, color: Color(0xFFD4AF37), size: 18),
                    onTap: () => _openEncryptedAttachment(att),
                  ),
                )),
          const SizedBox(height: 12),
          const Text('سجل بصمة الإجراءات والمتابعة', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFD4AF37))),
          const SizedBox(height: 6),
          ..._history.map((h) => ListTile(
                dense: true,
                leading: const Icon(Icons.history, size: 18, color: Colors.white70),
                title: Text('${h['status_name']} — بواسطة: ${h['performed_by']}', style: const TextStyle(fontSize: 12)),
                subtitle: Text('${h['action_time']} ${h['notes'].toString().isNotEmpty ? '| ${h['notes']}' : ''}', style: const TextStyle(fontSize: 11, color: Colors.white54)),
              )),
        ],
      ),
    );
  }
}
