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
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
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
      locale: const Locale('ar', 'PS'),
      supportedLocales: const [Locale('ar', 'PS'), Locale('ar')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0A141E),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF0284C7),
          brightness: Brightness.dark,
          primary: const Color(0xFF38BDF8),
          secondary: const Color(0xFFFBBF24),
          surface: const Color(0xFF132638),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF070F17),
          elevation: 2,
          centerTitle: true,
        ),
      ),
      home: const AppBootstrapGate(),
    );
  }
}

class AppBootstrapGate extends StatefulWidget {
  const AppBootstrapGate({super.key});

  @override
  State<AppBootstrapGate> createState() => _AppBootstrapGateState();
}

class _AppBootstrapGateState extends State<AppBootstrapGate> with WidgetsBindingObserver {
  bool _loading = true;
  bool _licenseValid = false;
  String _licenseReason = '';
  String _deviceCode = '';
  Map<String, dynamic>? _currentUser;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initSystem();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ArchiveDbService.instance.lockCivilRegistryOnExit();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      ArchiveDbService.instance.lockCivilRegistryOnExit();
    }
  }

  Future<void> _initSystem() async {
    await Permission.storage.request();
    await Permission.manageExternalStorage.request();
    await Permission.camera.request();

    final devCode = await LicenseAndSecurityManager.getDeviceFingerprintCode();
    final licStatus = await LicenseAndSecurityManager.verifyLicenseStatus();

    await ArchiveDbService.instance.initDatabase();
    await ArchiveDbService.instance.autoDiscoverAndConnectCivilRegistry();

    if (!mounted) return;
    setState(() {
      _deviceCode = devCode;
      _licenseValid = licStatus['valid'] == true;
      _licenseReason = (licStatus['reason'] ?? '').toString();
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CircularProgressIndicator(color: Color(0xFFFBBF24)),
              SizedBox(height: 16),
              Text('جاري تهيئة الخزنة المشفرة والربط الذكي...', style: TextStyle(fontSize: 15)),
            ],
          ),
        ),
      );
    }

    if (!_licenseValid) {
      return LicenseActivationScreen(
        deviceCode: _deviceCode,
        reason: _licenseReason,
        onActivated: _initSystem,
      );
    }

    if (_currentUser == null) {
      return LoginScreen(
        onLoginSuccess: (userMap) {
          setState(() => _currentUser = userMap);
        },
      );
    }

    return MainWorkspaceHub(
      user: _currentUser!,
      onLogout: () async {
        await ArchiveDbService.instance.closePreviewBackup();
        await ArchiveDbService.instance.lockCivilRegistryOnExit();
        if (mounted) setState(() => _currentUser = null);
      },
      onUserUpdated: (updated) {
        setState(() => _currentUser = updated);
      },
    );
  }
}

class LicenseActivationScreen extends StatefulWidget {
  final String deviceCode;
  final String reason;
  final VoidCallback onActivated;

  const LicenseActivationScreen({
    super.key,
    required this.deviceCode,
    required this.reason,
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
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Card(
              color: const Color(0xFF132638),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: const BorderSide(color: Color(0xFFD4AF37), width: 1.5),
              ),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xFF0A141E),
                        border: Border.all(color: const Color(0xFFD4AF37), width: 2),
                      ),
                      child: Image.asset(
                        'app_icon.png',
                        width: 72,
                        height: 72,
                        errorBuilder: (_, __, ___) => const Icon(Icons.shield, size: 64, color: Color(0xFFFBBF24)),
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text('تفعيل نسخة وطن للأرشيف الإلكتروني', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFFFBBF24))),
                    const SizedBox(height: 6),
                    Text(widget.reason, textAlign: TextAlign.center, style: const TextStyle(color: Colors.orangeAccent, fontSize: 12.5)),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: const Color(0xFF0A141E), borderRadius: BorderRadius.circular(12)),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('بصمة الجهاز الخاصة بك:', style: TextStyle(fontSize: 11.5, color: Colors.white60)),
                                const SizedBox(height: 4),
                                SelectableText(widget.deviceCode, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, letterSpacing: 1.3, color: Color(0xFF38BDF8))),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.copy, color: Color(0xFFFBBF24)),
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: widget.deviceCode));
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
                        labelText: 'أدخل مفتاح التفعيل (WTN-...)',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.vpn_key, color: Color(0xFFFBBF24)),
                      ),
                    ),
                    if (_error.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(_error, style: const TextStyle(color: Colors.redAccent, fontSize: 12.5)),
                      ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFBBF24), foregroundColor: Colors.black),
                        icon: const Icon(Icons.verified_user),
                        label: const Text('تفعيل البرنامج الآن', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                        onPressed: () async {
                          final ok = await LicenseAndSecurityManager.activateWithKey(_keyCtrl.text);
                          if (ok) {
                            widget.onActivated();
                          } else {
                            setState(() => _error = 'مفتاح التفعيل غير صحيح أو لا يطابق بصمة الجهاز!');
                          }
                        },
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text('المصمم / Anas  •  $kAppVersion', style: TextStyle(fontSize: 12, color: Colors.white60, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class PatternLockGrid extends StatefulWidget {
  final void Function(List<int> pattern) onPatternCompleted;
  final double size;

  const PatternLockGrid({
    super.key,
    required this.onPatternCompleted,
    this.size = 216,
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

  void _onTouch(Offset pos) {
    final clamped = Offset(pos.dx.clamp(0.0, widget.size), pos.dy.clamp(0.0, widget.size));
    setState(() {
      _currentDrag = clamped;
      final hitRadius = (widget.size / 3.0) * 0.36;
      for (int i = 0; i < 9; i++) {
        if (!_selected.contains(i) && (clamped - _dotCenter(i)).distance <= hitRadius) {
          _selected.add(i);
          HapticFeedback.selectionClick();
        }
      }
    });
  }

  void _onRelease() {
    if (_selected.isNotEmpty) {
      widget.onPatternCompleted(List<int>.from(_selected));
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
          color: const Color(0xFF0A141E),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFD4AF37).withOpacity(0.45)),
        ),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (d) => _onTouch(d.localPosition),
          onPanUpdate: (d) => _onTouch(d.localPosition),
          onPanEnd: (_) => _onRelease(),
          onPanCancel: _onRelease,
          child: CustomPaint(
            size: Size(widget.size, widget.size),
            painter: _PatternPainter(selected: _selected, currentDrag: _currentDrag, size: widget.size),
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
                        color: active ? const Color(0xFFFBBF24) : const Color(0xFF1E3A5F),
                        border: Border.all(
                          color: active ? Colors.white : const Color(0xFFFBBF24).withOpacity(0.6),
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

  _PatternPainter({required this.selected, required this.currentDrag, required this.size});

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
      ..color = const Color(0xFFFBBF24).withOpacity(0.85)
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

  const LoginScreen({
    super.key,
    required this.onLoginSuccess,
  });

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  static const MethodChannel _authChannel = MethodChannel('com.watan.archive/security_auth');
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  List<String> _departments = [];
  String _selectedDepartment = 'المدير العام';
  bool _rememberCredentials = true;
  int _authTab = 0; // 0: password, 1: pattern
  String _error = '';

  @override
  void initState() {
    super.initState();
    _initLoginDefaults();
  }

  Future<void> _initLoginDefaults() async {
    final db = ArchiveDbService.instance.db!;
    final rows = await db.query('departments', orderBy: 'id ASC');
    final prefs = await SharedPreferences.getInstance();
    final savedRemember = prefs.getBool('watan_remember_login') ?? true;
    final savedDept = prefs.getString('watan_saved_dept') ?? 'المدير العام';
    final savedUser = prefs.getString('watan_saved_user') ?? '';
    final savedPass = prefs.getString('watan_saved_pass') ?? '';

    if (mounted) {
      setState(() {
        _departments = rows.map((e) => e['name'].toString()).toList();
        _rememberCredentials = savedRemember;
        if (savedRemember) {
          if (_departments.contains(savedDept)) _selectedDepartment = savedDept;
          _userCtrl.text = savedUser;
          _passCtrl.text = savedPass;
        } else if (_departments.isNotEmpty && !_departments.contains(_selectedDepartment)) {
          _selectedDepartment = _departments.first;
        }
      });
    }
  }

  Future<void> _persistCredentialsIfNeeded() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('watan_remember_login', _rememberCredentials);
    if (_rememberCredentials) {
      await prefs.setString('watan_saved_dept', _selectedDepartment);
      await prefs.setString('watan_saved_user', _userCtrl.text.trim());
      await prefs.setString('watan_saved_pass', _passCtrl.text.trim());
    } else {
      await prefs.remove('watan_saved_dept');
      await prefs.remove('watan_saved_user');
      await prefs.remove('watan_saved_pass');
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
    final rows = await db.query('users', where: 'username = ? AND password_hash = ? AND is_active = 1', whereArgs: [u, pHash]);
    if (rows.isEmpty) {
      setState(() => _error = 'اسم المستخدم أو كلمة المرور غير صحيحة!');
      return;
    }
    final user = Map<String, dynamic>.from(rows.first);
    if (user['role_level'] != 'admin' && user['department'] != _selectedDepartment) {
      setState(() => _error = 'هذا الحساب يتبع لقسم (${user['department']})!');
      return;
    }
    if (user['role_level'] == 'admin') {
      user['active_department'] = _selectedDepartment;
    }
    await _persistCredentialsIfNeeded();
    await ArchiveDbService.instance.logAudit(u, _selectedDepartment, 'تسجيل دخول', 'دخول بكلمة المرور');
    widget.onLoginSuccess(user);
  }
  Future<void> _loginWithPattern(List<int> pattern) async {
    final u = _userCtrl.text.trim();
    if (u.isEmpty) {
      setState(() => _error = 'أدخل اسم المستخدم أولاً ثم ارسم النمط');
      return;
    }
    final patHash = sha256Text(pattern.join('-'));
    final db = ArchiveDbService.instance.db!;
    final rows = await db.query('users', where: 'username = ? AND pattern_hash = ? AND is_active = 1', whereArgs: [u, patHash]);
    if (rows.isEmpty) {
      setState(() => _error = 'النمط غير صحيح أو غير مفعّل لهذا الحساب!');
      return;
    }
    final user = Map<String, dynamic>.from(rows.first);
    if (user['role_level'] != 'admin' && user['department'] != _selectedDepartment) {
      setState(() => _error = 'هذا الحساب يتبع لقسم (${user['department']})!');
      return;
    }
    if (user['role_level'] == 'admin') {
      user['active_department'] = _selectedDepartment;
    }
    await _persistCredentialsIfNeeded();
    await ArchiveDbService.instance.logAudit(u, _selectedDepartment, 'تسجيل دخول', 'دخول بقفل النمط');
    widget.onLoginSuccess(user);
  }

  Future<void> _loginWithBiometric() async {
    final u = _userCtrl.text.trim();
    if (u.isEmpty) {
      setState(() => _error = 'أدخل اسم المستخدم أولاً لاستخدام البصمة');
      return;
    }
    final db = ArchiveDbService.instance.db!;
    final rows = await db.query('users', where: 'username = ? AND biometric_enabled = 1 AND is_active = 1', whereArgs: [u]);
    if (rows.isEmpty) {
      setState(() => _error = 'المصادقة بالبصمة غير مفعّلة لهذا المستخدم');
      return;
    }
    try {
      final ok = await _authChannel.invokeMethod<bool>('authenticateBiometric') ?? false;
      if (ok) {
        final user = Map<String, dynamic>.from(rows.first);
        if (user['role_level'] == 'admin') {
          user['active_department'] = _selectedDepartment;
        }
        await _persistCredentialsIfNeeded();
        await ArchiveDbService.instance.logAudit(u, _selectedDepartment, 'تسجيل دخول', 'دخول بالبصمة');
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
            child: Card(
              color: const Color(0xFF132638),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: const BorderSide(color: Color(0xFFD4AF37), width: 1.5),
              ),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0A141E),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: const Color(0xFFD4AF37).withOpacity(0.5)),
                          ),
                          child: const Text('خزنة مشفرة', style: TextStyle(fontSize: 11, color: Color(0xFF22C55E), fontWeight: FontWeight.bold)),
                        ),
                        IconButton(
                          icon: const Icon(Icons.power_settings_new, color: Colors.redAccent),
                          tooltip: 'إغلاق البرنامج',
                          onPressed: () => SystemNavigator.pop(),
                        ),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: const LinearGradient(colors: [Color(0xFF0A141E), Color(0xFF1E3A5F)]),
                        border: Border.all(color: const Color(0xFFD4AF37), width: 2.2),
                        boxShadow: [
                          BoxShadow(color: const Color(0xFFD4AF37).withOpacity(0.25), blurRadius: 16, spreadRadius: 2),
                        ],
                      ),
                      child: Image.asset(
                        'app_icon.png',
                        width: 76,
                        height: 76,
                        errorBuilder: (_, __, ___) => const Icon(Icons.shield, size: 68, color: Color(0xFFFBBF24)),
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text('وطن للأرشيف الإلكتروني', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Color(0xFFFBBF24))),
                    const SizedBox(height: 2),
                    const Text('إدارة المباحث العامة', style: TextStyle(color: Colors.white70, fontSize: 13.5, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 16),
                    DropdownButtonFormField<String>(
                      value: _departments.contains(_selectedDepartment) ? _selectedDepartment : null,
                      dropdownColor: const Color(0xFF132638),
                      decoration: const InputDecoration(
                        labelText: 'القسم / الإدارة',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.account_balance, color: Color(0xFFFBBF24)),
                      ),
                      items: _departments.map((d) => DropdownMenuItem(value: d, child: Text(d))).toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _selectedDepartment = v);
                      },
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _userCtrl,
                      decoration: const InputDecoration(
                        labelText: 'اسم المستخدم',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.person, color: Color(0xFF38BDF8)),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SegmentedButton<int>(
                      segments: const [
                        ButtonSegment(value: 0, label: Text('كلمة المرور'), icon: Icon(Icons.lock_outline)),
                        ButtonSegment(value: 1, label: Text('قفل النمط'), icon: Icon(Icons.pattern)),
                      ],
                      selected: {_authTab},
                      onSelectionChanged: (s) => setState(() {
                        _authTab = s.first;
                        _error = '';
                      }),
                    ),
                    const SizedBox(height: 14),
                    if (_authTab == 0) ...[
                      TextField(
                        controller: _passCtrl,
                        obscureText: true,
                        onSubmitted: (_) => _loginWithPassword(),
                        decoration: const InputDecoration(
                          labelText: 'كلمة المرور',
                          border: OutlineInputBorder(),
                          prefixIcon: Icon(Icons.vpn_key, color: Color(0xFFFBBF24)),
                        ),
                      ),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                        activeColor: const Color(0xFFFBBF24),
                        checkColor: Colors.black,
                        title: const Text('حفظ بيانات الدخول تلقائياً (القسم والمستخدم وكلمة المرور)', style: TextStyle(fontSize: 12, color: Colors.white70)),
                        value: _rememberCredentials,
                        onChanged: (v) => setState(() => _rememberCredentials = v ?? true),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: SizedBox(
                              height: 48,
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFBBF24), foregroundColor: Colors.black),
                                icon: const Icon(Icons.login),
                                label: const Text('دخول للنظام', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                                onPressed: _loginWithPassword,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            height: 48,
                            child: OutlinedButton(
                              onPressed: _loginWithBiometric,
                              child: const Icon(Icons.fingerprint, size: 30, color: Color(0xFF38BDF8)),
                            ),
                          ),
                        ],
                      ),
                    ] else ...[
                      const Text('ارسم النمط الخاص بحسابك:', style: TextStyle(fontSize: 12.5, color: Colors.white70)),
                      const SizedBox(height: 10),
                      PatternLockGrid(
                        size: 216,
                        onPatternCompleted: _loginWithPattern,
                      ),
                    ],
                    if (_error.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(_error, textAlign: TextAlign.center, style: const TextStyle(color: Colors.redAccent, fontSize: 12.5)),
                      ),
                    const SizedBox(height: 16),
                    const Text('المصمم / Anas  •  $kAppVersion', style: TextStyle(fontSize: 12, color: Colors.white60, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class MainWorkspaceHub extends StatefulWidget {
  final Map<String, dynamic> user;
  final VoidCallback onLogout;
  final void Function(Map<String, dynamic> updated) onUserUpdated;

  const MainWorkspaceHub({
    super.key,
    required this.user,
    required this.onLogout,
    required this.onUserUpdated,
  });

  @override
  State<MainWorkspaceHub> createState() => _MainWorkspaceHubState();
}

class _MainWorkspaceHubState extends State<MainWorkspaceHub> {
  static const MethodChannel _authChannel = MethodChannel('com.watan.archive/security_auth');
  Key _statsKey = UniqueKey();

  bool get _isAdmin => widget.user['role_level'] == 'admin';
  String get _activeDept => (widget.user['active_department'] ?? widget.user['department'] ?? '').toString();
  bool get _civilConnected => ArchiveDbService.instance.civilDb != null && ArchiveDbService.instance.civilDb!.isOpen;

  void _refreshStats() {
    setState(() => _statsKey = UniqueKey());
  }

  void _openSignalDetails(Map<String, dynamic> signal) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SignalDetailViewPage(
          signal: signal,
          currentUser: widget.user,
          onChanged: _refreshStats,
        ),
      ),
    );
  }

  Future<void> _openNewEntryPage() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => NewSignalEntryPage(currentUser: widget.user),
      ),
    );
    if (saved == true) _refreshStats();
  }

  void _openArchiveListPage() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ArchiveListScreen(
          currentUser: widget.user,
          onChanged: _refreshStats,
        ),
      ),
    );
  }

  void _openSecurityPrefs() {
    final passCtrl = TextEditingController();
    bool bio = (widget.user['biometric_enabled'] ?? 0) == 1;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF132638),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        side: BorderSide(color: Color(0xFFD4AF37), width: 1.2),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 20),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const Icon(Icons.fingerprint, color: Color(0xFF38BDF8)),
                    const SizedBox(width: 8),
                    const Expanded(child: Text('إعدادات الأمان الشخصي', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFFBBF24), fontSize: 15))),
                    IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(ctx)),
                  ],
                ),
                const Divider(),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('تفعيل الدخول ببصمة الإصبع / الوجه', style: TextStyle(fontSize: 13)),
                  value: bio,
                  onChanged: (v) async {
                    if (v) {
                      try {
                        final ok = await _authChannel.invokeMethod<bool>('authenticateBiometric') ?? false;
                        if (!ok) return;
                      } catch (_) {}
                    }
                    final db = ArchiveDbService.instance.primaryDb!;
                    await db.update('users', {'biometric_enabled': v ? 1 : 0}, where: 'username = ?', whereArgs: [widget.user['username']]);
                    final updated = Map<String, dynamic>.from(widget.user)..['biometric_enabled'] = v ? 1 : 0;
                    widget.onUserUpdated(updated);
                    setS(() => bio = v);
                  },
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: passCtrl,
                        obscureText: true,
                        decoration: const InputDecoration(labelText: 'تغيير كلمة المرور الجديدة', border: OutlineInputBorder()),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () async {
                        if (passCtrl.text.trim().isEmpty) return;
                        final db = ArchiveDbService.instance.primaryDb!;
                        await db.update('users', {'password_hash': sha256Text(passCtrl.text.trim())}, where: 'username = ?', whereArgs: [widget.user['username']]);
                        passCtrl.clear();
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تحديث كلمة المرور بنجاح')));
                        }
                      },
                      child: const Text('حفظ'),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                const Text('تعيين أو تحديث قفل النمط (4 نقاط على الأقل):', style: TextStyle(fontSize: 12, color: Colors.white70)),
                const SizedBox(height: 10),
                PatternLockGrid(
                  size: 216,
                  onPatternCompleted: (pat) async {
                    if (pat.length < 4) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('يرجى ربط 4 نقاط على الأقل')));
                      return;
                    }
                    final db = ArchiveDbService.instance.primaryDb!;
                    final ph = sha256Text(pat.join('-'));
                    await db.update('users', {'pattern_hash': ph}, where: 'username = ?', whereArgs: [widget.user['username']]);
                    final updated = Map<String, dynamic>.from(widget.user)..['pattern_hash'] = ph;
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

  Future<void> _connectCivilRegistry() async {
    final res = await FilePicker.platform.pickFiles(type: FileType.any);
    if (res != null && res.files.single.path != null) {
      final out = await ArchiveDbService.instance.connectCivilRegistry(res.files.single.path!);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(out['message'].toString())));
        _refreshStats();
      }
    }
  }

  Future<void> _importOfficers() async {
    final res = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx', 'xls']);
    if (res != null && res.files.single.path != null) {
      final out = await ArchiveDbService.instance.importOfficersExcel(res.files.single.path!);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(out['message'].toString())));
      }
    }
  }

  void _openBackupDialog() {
    String scope = _isAdmin ? 'جميع الأقسام' : _activeDept;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          backgroundColor: const Color(0xFF132638),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: Color(0xFFD4AF37), width: 1.2),
          ),
          title: const Row(
            children: [
              Icon(Icons.backup, color: Color(0xFFFBBF24)),
              SizedBox(width: 8),
              Expanded(child: Text('النسخ الاحتياطي، المعاينة والدمج', style: TextStyle(color: Color(0xFFFBBF24), fontSize: 15, fontWeight: FontWeight.bold))),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_isAdmin) ...[
                DropdownButtonFormField<String>(
                  value: scope,
                  dropdownColor: const Color(0xFF132638),
                  decoration: const InputDecoration(labelText: 'نطاق تصدير النسخة المؤرخة', border: OutlineInputBorder()),
                  items: ['جميع الأقسام', ...kDefaultDepartments].map((d) => DropdownMenuItem(value: d, child: Text(d))).toList(),
                  onChanged: (v) => setS(() => scope = v ?? scope),
                ),
                const SizedBox(height: 10),
              ],
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white),
                icon: const Icon(Icons.archive_outlined),
                label: const Text('تصدير نسخة مؤرخة بالتاريخ والوقت (ZIP)'),
                onPressed: () async {
                  final zipPath = await ArchiveDbService.instance.exportBackupZip(specificDepartment: scope);
                  await Share.shareXFiles([XFile(zipPath)], text: 'نسخة احتياطية مؤرخة - وطن للأرشيف الإلكتروني');
                },
              ),
              const Divider(height: 22),
              const Text('عند استلام نسخة من قسم آخر:', style: TextStyle(fontSize: 12, color: Colors.white70, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFFBBF24), side: const BorderSide(color: Color(0xFFFBBF24))),
                icon: const Icon(Icons.visibility),
                label: const Text('معاينة مستقلة (دون التأثير على قاعدتي)'),
                onPressed: () async {
                  final res = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['zip']);
                  if (res != null && res.files.single.path != null) {
                    final msg = await ArchiveDbService.instance.previewBackupZipIsolated(res.files.single.path!);
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
                      _refreshStats();
                    }
                  }
                },
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF38BDF8), side: const BorderSide(color: Color(0xFF38BDF8))),
                icon: const Icon(Icons.merge_type),
                label: const Text('دمج وتحديث بيانات القسم في قاعدتي'),
                onPressed: () async {
                  final res = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['zip']);
                  if (res != null && res.files.single.path != null) {
                    final msg = await ArchiveDbService.instance.restoreBackupZip(res.files.single.path!);
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
                      _refreshStats();
                    }
                  }
                },
              ),
            ],
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
        ),
      ),
    );
  }

  void _openAdminCenter() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AdminUsersControlScreen(onUpdated: _refreshStats),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canAdd = _isAdmin || (widget.user['can_add'] ?? 1) == 1;
    final canCivil = _isAdmin || (widget.user['can_civil_lookup'] ?? 1) == 1;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final exit = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: const Color(0xFF132638),
            title: const Text('خيارات الخروج', style: TextStyle(color: Color(0xFFFBBF24), fontSize: 16)),
            content: const Text('هل تريد تسجيل الخروج أم إغلاق البرنامج نهائياً؟'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              TextButton(
                onPressed: () {
                  Navigator.pop(ctx, false);
                  widget.onLogout();
                },
                child: const Text('تسجيل الخروج', style: TextStyle(color: Colors.orangeAccent)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('إغلاق البرنامج'),
              ),
            ],
          ),
        );
        if (exit == true) {
          SystemNavigator.pop();
        }
      },
      child: ReportsAndStatsPage(
        key: _statsKey,
        currentDepartment: _activeDept,
        isAdmin: _isAdmin,
        username: widget.user['username'].toString(),
        canCivil: canCivil,
        civilConnected: _civilConnected,
        onOpenArchiveList: _openArchiveListPage,
        onNewCasePressed: canAdd ? _openNewEntryPage : null,
        onLogoutPressed: widget.onLogout,
        onConnectCivilPressed: _connectCivilRegistry,
        onImportOfficersPressed: _importOfficers,
        onBackupPressed: _openBackupDialog,
        onSecurityPrefsPressed: _openSecurityPrefs,
        onOpenAdminCenterPressed: _isAdmin ? _openAdminCenter : null,
        onExitPreviewPressed: () async {
          await ArchiveDbService.instance.closePreviewBackup();
          _refreshStats();
        },
        onOpenSignalDetail: _openSignalDetails,
      ),
    );
  }
}

class ArchiveListScreen extends StatefulWidget {
  final Map<String, dynamic> currentUser;
  final VoidCallback onChanged;

  const ArchiveListScreen({
    super.key,
    required this.currentUser,
    required this.onChanged,
  });

  @override
  State<ArchiveListScreen> createState() => _ArchiveListScreenState();
}

class _ArchiveListScreenState extends State<ArchiveListScreen> {
  List<Map<String, dynamic>> _items = [];
  String _query = '';
  String _statusFilter = 'الكل';
  bool _loading = true;

  bool get _isAdmin => widget.currentUser['role_level'] == 'admin';
  String get _activeDept => (widget.currentUser['active_department'] ?? widget.currentUser['department'] ?? '').toString();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final db = ArchiveDbService.instance.db!;
    final isPrev = ArchiveDbService.instance.isPreviewMode;
    final rows = (_isAdmin || isPrev)
        ? await db.query('signals', orderBy: 'created_at DESC')
        : await db.query('signals', where: 'department = ?', whereArgs: [_activeDept], orderBy: 'created_at DESC');
    if (mounted) {
      setState(() {
        _items = rows.map((e) => Map<String, dynamic>.from(e)).toList();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _items.where((s) {
      if (_statusFilter != 'الكل' && s['status'] != _statusFilter) return false;
      if (_query.trim().isEmpty) return true;
      final hay = '${s['signal_number']} ${s['subject']} ${s['department']} ${s['main_category']} ${s['sub_category']} ${s['assigned_officer_name']} ${s['custom_fields_json']}';
      return isFuzzyArabicMatch(_query, hay);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Color(0xFFFBBF24)),
          tooltip: 'رجوع',
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('سجل الملفات والمعاملات المؤرشفة', style: TextStyle(fontSize: 16, color: Color(0xFFFBBF24))),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              onChanged: (v) => setState(() => _query = v),
              decoration: const InputDecoration(
                hintText: 'ابحث برقم الملف، الموضوع، الضابط، أو القسم...',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.search, color: Color(0xFFFBBF24)),
              ),
            ),
          ),
          SizedBox(
            height: 38,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: ['الكل', ...kSignalActionStatuses].map((st) {
                final sel = _statusFilter == st;
                return Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: ChoiceChip(
                    label: Text(st, style: TextStyle(fontSize: 11.5, color: sel ? Colors.black : Colors.white)),
                    selected: sel,
                    selectedColor: const Color(0xFFFBBF24),
                    onSelected: (_) => setState(() => _statusFilter = st),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : filtered.isEmpty
                    ? const Center(child: Text('لا توجد ملفات مطابقة حالياً.', style: TextStyle(color: Colors.white60)))
                    : ListView.builder(
                        padding: const EdgeInsets.all(12),
                        itemCount: filtered.length,
                        itemBuilder: (_, i) {
                          final s = filtered[i];
                          return Card(
                            color: const Color(0xFF132638),
                            margin: const EdgeInsets.only(bottom: 8),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: BorderSide(color: const Color(0xFFD4AF37).withOpacity(0.35)),
                            ),
                            child: ListTile(
                              onTap: () async {
                                await Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => SignalDetailViewPage(
                                      signal: s,
                                      currentUser: widget.currentUser,
                                      onChanged: () {
                                        _load();
                                        widget.onChanged();
                                      },
                                    ),
                                  ),
                                );
                              },
                              title: Text('${s['direction']} ${s['signal_number']} | ${s['subject']}', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFFBBF24), fontSize: 13.5)),
                              subtitle: Text(
                                'القسم: ${s['department']} | ${s['main_category']} - ${s['sub_category']}\nالحالة: ${s['status']} | التاريخ: ${s['assignment_date']}',
                                style: const TextStyle(fontSize: 11.5, color: Colors.white70),
                              ),
                              trailing: const Icon(Icons.arrow_forward_ios, size: 15, color: Color(0xFF38BDF8)),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

class NewSignalEntryPage extends StatefulWidget {
  final Map<String, dynamic> currentUser;
  final Map<String, dynamic>? existingSignal;

  const NewSignalEntryPage({
    super.key,
    required this.currentUser,
    this.existingSignal,
  });

  @override
  State<NewSignalEntryPage> createState() => _NewSignalEntryPageState();
}

class _NewSignalEntryPageState extends State<NewSignalEntryPage> {
  final _numCtrl = TextEditingController();
  final _subjectCtrl = TextEditingController();
  final _officerNameCtrl = TextEditingController();
  final _officerIdCtrl = TextEditingController();
  final _incidentLocCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();

  String _direction = 'وارد';
  String _selectedMainCat = '';
  String _selectedSubCat = '';
  String _selectedStatus = 'قيد العمل';
  String _selectedEntity = 'أخرى';
  String _selectedExhibit = 'لا يوجد مبرزات';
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

  bool get _isCriminalDept => ArchiveDbService.instance.isCriminalDepartment(_activeDept);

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
      _selectedEntity = ex['external_entity']?.toString() ?? 'أخرى';
      _selectedExhibit = ex['attached_exhibits']?.toString().isNotEmpty == true ? ex['attached_exhibits'].toString() : 'لا يوجد مبرزات';
      _subjectCtrl.text = ex['subject']?.toString() ?? '';
      _officerNameCtrl.text = ex['assigned_officer_name']?.toString() ?? '';
      _officerIdCtrl.text = ex['assigned_officer_id']?.toString() ?? '';
      _incidentLocCtrl.text = ex['incident_location']?.toString() ?? '';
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
    await _loadSubCategories(_selectedMainCat);
  }

  Future<void> _loadSubCategories(String mainCat) async {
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

  Future<void> _pickOfficerDialog() async {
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
      backgroundColor: const Color(0xFF132638),
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final filtered = officers.where((o) => isFuzzyArabicMatch(q, '${o['full_name']} ${o['officer_id']}')).toList();
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.7,
            builder: (_, ctrl) => Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: TextField(
                    onChanged: (v) => setS(() => q = v),
                    decoration: const InputDecoration(hintText: 'ابحث باسم الضابط أو رقم الهوية...', border: OutlineInputBorder(), prefixIcon: Icon(Icons.search)),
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
                        subtitle: Text('الهوية: ${o['officer_id']} | ${o['workplace']}'),
                        onTap: () {
                          _officerNameCtrl.text = o['full_name'].toString();
                          _officerIdCtrl.text = o['officer_id'].toString();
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
  Future<void> _openLinkPersonDialog() async {
    final idCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final govCtrl = TextEditingController();
    final mobCtrl = TextEditingController();
    String role = 'مشتبه به';
    List<Map<String, dynamic>> civilMatches = [];

    final db = ArchiveDbService.instance.db!;
    final roleRows = await db.query('person_roles', orderBy: 'id ASC');
    final roles = roleRows.map((e) => e['role_name'].toString()).toList();
    if (roles.isNotEmpty) role = roles.first;

    if (!mounted) return;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF132638),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 18),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const Icon(Icons.person_add, color: Color(0xFFFBBF24)),
                    const SizedBox(width: 8),
                    const Expanded(child: Text('ربط أشخاص بالملف', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFFBBF24)))),
                    IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(ctx)),
                  ],
                ),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: idCtrl,
                        decoration: const InputDecoration(labelText: 'رقم الهوية أو الاسم للبحث', border: OutlineInputBorder()),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0284C7), foregroundColor: Colors.white),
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
                    decoration: BoxDecoration(color: const Color(0xFF0A141E), borderRadius: BorderRadius.circular(10)),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: civilMatches.length,
                      itemBuilder: (_, i) {
                        final m = civilMatches[i];
                        return ListTile(
                          dense: true,
                          title: Text(m['full_name'].toString(), style: const TextStyle(fontSize: 12, color: Color(0xFF22C55E))),
                          subtitle: Text('الهوية: ${m['id']} | ${m['governorate']}', style: const TextStyle(fontSize: 11)),
                          onTap: () {
                            setS(() {
                              idCtrl.text = m['id'].toString();
                              nameCtrl.text = m['full_name'].toString();
                              govCtrl.text = m['governorate'].toString();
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
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'الاسم الكامل *', border: OutlineInputBorder())),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: roles.contains(role) ? role : null,
                  dropdownColor: const Color(0xFF132638),
                  decoration: const InputDecoration(labelText: 'الصفة', border: OutlineInputBorder()),
                  items: roles.map((r) => DropdownMenuItem(value: r, child: Text(r))).toList(),
                  onChanged: (v) => setS(() => role = v ?? role),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: TextField(controller: mobCtrl, decoration: const InputDecoration(labelText: 'الجوال', border: OutlineInputBorder()))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: govCtrl, decoration: const InputDecoration(labelText: 'المحافظة / السكن', border: OutlineInputBorder()))),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFBBF24), foregroundColor: Colors.black),
                    icon: const Icon(Icons.check),
                    label: const Text('إضافة الشخص للملف', style: TextStyle(fontWeight: FontWeight.bold)),
                    onPressed: () {
                      if (nameCtrl.text.trim().isEmpty) return;
                      setState(() {
                        _linkedPersons.add({
                          'person_id': idCtrl.text.trim(),
                          'full_name': nameCtrl.text.trim(),
                          'person_role': role,
                          'mobile': mobCtrl.text.trim(),
                          'governorate': govCtrl.text.trim(),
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

  Future<void> _capturePhoto() async {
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

  Future<void> _pickAttachment() async {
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

  Future<void> _saveSignal() async {
    if (_numCtrl.text.trim().isEmpty || _subjectCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('يرجى إدخال رقم الملف والموضوع على الأقل')),
      );
      return;
    }
    setState(() => _saving = true);

    try {
      final db = ArchiveDbService.instance.primaryDb!;
      final nowStr = intl.DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now());
      final userLabel = widget.currentUser['username'].toString();

      final customMap = <String, String>{};
      for (final lbl in _customFieldLabels) {
        customMap[lbl] = _customControllers[lbl]?.text.trim() ?? '';
      }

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

      final rowData = <String, dynamic>{
        'signal_uid': uid,
        'signal_number': _numCtrl.text.trim(),
        'direction': _direction,
        'department': _activeDept,
        'main_category': _selectedMainCat,
        'sub_category': _selectedSubCat,
        'task_type': _selectedSubCat,
        'external_entity': _selectedEntity,
        'subject': _subjectCtrl.text.trim(),
        'custom_fields_json': jsonEncode(customMap),
        'status': _selectedStatus,
        'status_updated_at': nowStr,
        'assignment_date': assignStr,
        'incident_date': _isCriminalDept ? incStr : '',
        'incident_location': _isCriminalDept ? _incidentLocCtrl.text.trim() : '',
        'attached_exhibits': _isCriminalDept ? _selectedExhibit : 'لا يوجد مبرزات',
        'assigned_officer_name': _officerNameCtrl.text.trim(),
        'assigned_officer_id': _officerIdCtrl.text.trim(),
        'due_date': assignStr,
        'notes': _notesCtrl.text.trim(),
        'folder_path': folderPath,
        'created_by': isEdit ? widget.existingSignal!['created_by'] : userLabel,
        'created_at': isEdit ? widget.existingSignal!['created_at'] : nowStr,
        'updated_at': nowStr,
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
          'person_id': per['person_id'] ?? '',
          'full_name': per['full_name'] ?? '',
          'governorate': per['governorate'] ?? '',
          'mobile': per['mobile'] ?? '',
          'person_role': per['person_role'] ?? '',
        });
      }

      for (final att in _pendingAttachments) {
        final srcFile = File(att['path'].toString());
        if (await srcFile.exists()) {
          final destName = '${DateTime.now().millisecondsSinceEpoch}_${p.basename(att['name'].toString())}';
          final destPath = p.join(folderPath, destName);
          final plainBytes = await srcFile.readAsBytes();
          final encBytes = LicenseAndSecurityManager.encryptBytes(plainBytes, _numCtrl.text.trim());
          await File(destPath).writeAsBytes(encBytes);
          await db.insert('attachments', {
            'signal_uid': uid,
            'custom_name': att['name'].toString(),
            'file_path': destPath,
            'created_at': nowStr,
          });
        }
      }

      await ArchiveDbService.instance.recordSignalStatusAction(
        signalUid: uid,
        statusName: _selectedStatus,
        performedBy: userLabel,
        actionTime: nowStr,
        notes: isEdit ? 'تعديل بيانات الملف' : 'إنشاء وأرشفة الملف',
      );

      await ArchiveDbService.instance.logAudit(
        userLabel,
        _activeDept,
        isEdit ? 'تعديل ملف' : 'أرشفة ملف جديد',
        'ملف رقم ${_numCtrl.text.trim()} - ${_subjectCtrl.text.trim()}',
      );

      if (mounted) Navigator.pop(context, true);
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
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Color(0xFFFBBF24)),
          tooltip: 'رجوع',
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(widget.existingSignal == null ? 'إدخال ملف / معاملة جديدة' : 'تعديل بيانات الملف', style: const TextStyle(fontSize: 16, color: Color(0xFFFBBF24))),
        actions: [
          IconButton(
            icon: const Icon(Icons.tune, color: Color(0xFFFBBF24)),
            tooltip: 'إدارة تصنيفات وخانات القسم',
            onPressed: () {
              showModalBottomSheet(
                context: context,
                isScrollControlled: true,
                backgroundColor: const Color(0xFF132638),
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
                  dropdownColor: const Color(0xFF132638),
                  decoration: const InputDecoration(labelText: 'النوع', border: OutlineInputBorder()),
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
                  decoration: const InputDecoration(labelText: 'رقم الملف / الإشارة *', border: OutlineInputBorder()),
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
                  dropdownColor: const Color(0xFF132638),
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'التصنيف الرئيسي', border: OutlineInputBorder()),
                  items: _mainCategories.map((c) => DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis))).toList(),
                  onChanged: (v) async {
                    if (v != null) {
                      setState(() {
                        _selectedMainCat = v;
                        _selectedSubCat = '';
                      });
                      await _loadSubCategories(v);
                    }
                  },
                ),
              ),
              const SizedBox(width: 6),
              IconButton.filled(
                style: IconButton.styleFrom(backgroundColor: const Color(0xFF132638)),
                icon: const Icon(Icons.add, color: Color(0xFFFBBF24)),
                tooltip: 'إضافة تصنيف أو خانة للقسم',
                onPressed: () {
                  showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    backgroundColor: const Color(0xFF132638),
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
            dropdownColor: const Color(0xFF132638),
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'التصنيف الفرعي (المهمة / النوع)', border: OutlineInputBorder()),
            items: _subCategories.map((s) => DropdownMenuItem(value: s, child: Text(s, overflow: TextOverflow.ellipsis))).toList(),
            onChanged: (v) => setState(() => _selectedSubCat = v ?? _selectedSubCat),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: kSignalActionStatuses.contains(_selectedStatus) ? _selectedStatus : 'قيد العمل',
                  dropdownColor: const Color(0xFF132638),
                  decoration: const InputDecoration(labelText: 'الإجراء / الحالة', border: OutlineInputBorder()),
                  items: kSignalActionStatuses.map((st) => DropdownMenuItem(value: st, child: Text(st))).toList(),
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
                    decoration: const InputDecoration(labelText: 'تاريخ التكليف', border: OutlineInputBorder()),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(intl.DateFormat('yyyy-MM-dd').format(_assignmentDate), style: const TextStyle(fontSize: 13)),
                        const Icon(Icons.calendar_today, size: 16, color: Color(0xFFFBBF24)),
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
                  decoration: const InputDecoration(labelText: 'الضابط / الموظف المكلف', border: OutlineInputBorder()),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                style: IconButton.styleFrom(backgroundColor: const Color(0xFF132638)),
                icon: const Icon(Icons.badge, color: Color(0xFFFBBF24)),
                tooltip: 'اختيار من كشف الضباط',
                onPressed: _pickOfficerDialog,
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _subjectCtrl,
            decoration: const InputDecoration(labelText: 'الموضوع *', border: OutlineInputBorder()),
          ),
          if (_customFieldLabels.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text('خانات القسم المخصصة:', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFFBBF24), fontSize: 13)),
            const SizedBox(height: 8),
            ..._customFieldLabels.map((lbl) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TextField(
                    controller: _customControllers[lbl],
                    decoration: InputDecoration(labelText: lbl, border: const OutlineInputBorder()),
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
                    decoration: const InputDecoration(labelText: 'مكان الواقعة (اختياري)', border: OutlineInputBorder()),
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
                      decoration: const InputDecoration(labelText: 'تاريخ الواقعة', border: OutlineInputBorder()),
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
              value: kExhibitTypes.contains(_selectedExhibit) ? _selectedExhibit : 'لا يوجد مبرزات',
              dropdownColor: const Color(0xFF132638),
              decoration: const InputDecoration(labelText: 'المبرزات / المضبوطات', border: OutlineInputBorder()),
              items: kExhibitTypes.map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
              onChanged: (v) => setState(() => _selectedExhibit = v ?? 'لا يوجد مبرزات'),
            ),
          ],
          const SizedBox(height: 10),
          TextField(
            controller: _notesCtrl,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'ملاحظات وتفاصيل المتابعة', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFFFBBF24),
              side: const BorderSide(color: Color(0xFFFBBF24)),
              minimumSize: const Size(double.infinity, 44),
            ),
            icon: const Icon(Icons.person_add_alt_1),
            label: Text('ربط أشخاص بالملف (${_linkedPersons.length})'),
            onPressed: _openLinkPersonDialog,
          ),
          if (_linkedPersons.isNotEmpty) ...[
            const SizedBox(height: 6),
            ..._linkedPersons.asMap().entries.map((entry) {
              final idx = entry.key;
              final pItem = entry.value;
              return Card(
                color: const Color(0xFF132638),
                child: ListTile(
                  dense: true,
                  title: Text('${pItem['full_name']} (${pItem['person_role']})', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  subtitle: Text('الهوية: ${pItem['person_id']} | جوال: ${pItem['mobile']}', style: const TextStyle(fontSize: 11)),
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
                  icon: const Icon(Icons.camera_alt, color: Color(0xFF38BDF8)),
                  label: const Text('تصوير بالكاميرا'),
                  onPressed: _capturePhoto,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.attach_file, color: Color(0xFFFBBF24)),
                  label: const Text('إرفاق ملف'),
                  onPressed: _pickAttachment,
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
                backgroundColor: const Color(0xFFFBBF24),
                foregroundColor: Colors.black,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              icon: _saving
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                  : const Icon(Icons.verified_outlined),
              label: const Text('حفظ وأرشفة الملف وبصمة الإجراء', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              onPressed: _saving ? null : _saveSignal,
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}
class SignalDetailViewPage extends StatefulWidget {
  final Map<String, dynamic> signal;
  final Map<String, dynamic> currentUser;
  final VoidCallback onChanged;

  const SignalDetailViewPage({
    super.key,
    required this.signal,
    required this.currentUser,
    required this.onChanged,
  });

  @override
  State<SignalDetailViewPage> createState() => _SignalDetailViewPageState();
}

class _SignalDetailViewPageState extends State<SignalDetailViewPage> {
  late Map<String, dynamic> _sig;
  List<Map<String, dynamic>> _persons = [];
  List<Map<String, dynamic>> _attachments = [];
  List<Map<String, dynamic>> _history = [];

  bool get _isPreview => ArchiveDbService.instance.isPreviewMode;
  bool get _isAdmin => widget.currentUser['role_level'] == 'admin';
  bool get _canEdit => !_isPreview && (_isAdmin || (widget.currentUser['can_edit'] ?? 1) == 1);
  bool get _canDelete => !_isPreview && (_isAdmin || (widget.currentUser['can_delete'] ?? 0) == 1);

  @override
  void initState() {
    super.initState();
    _sig = Map<String, dynamic>.from(widget.signal);
    _reload();
  }

  Future<void> _reload() async {
    final db = ArchiveDbService.instance.db!;
    final uid = _sig['signal_uid'].toString();
    final sRows = await db.query('signals', where: 'signal_uid = ?', whereArgs: [uid]);
    final pRows = await db.query('signal_persons', where: 'signal_uid = ?', whereArgs: [uid]);
    final aRows = await db.query('attachments', where: 'signal_uid = ?', whereArgs: [uid]);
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

  Future<void> _changeStatus() async {
    String nextSt = _sig['status'].toString();
    final noteCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          backgroundColor: const Color(0xFF132638),
          title: const Text('تحديث إجراء / حالة الملف', style: TextStyle(color: Color(0xFFFBBF24), fontSize: 16)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                value: kSignalActionStatuses.contains(nextSt) ? nextSt : 'قيد العمل',
                dropdownColor: const Color(0xFF132638),
                items: kSignalActionStatuses.map((s) => DropdownMenuItem(value: s, child: Text(s))).toList(),
                onChanged: (v) => setS(() => nextSt = v ?? nextSt),
              ),
              const SizedBox(height: 10),
              TextField(controller: noteCtrl, decoration: const InputDecoration(labelText: 'ملاحظة الإجراء', border: OutlineInputBorder())),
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
      final db = ArchiveDbService.instance.primaryDb!;
      final nowStr = intl.DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now());
      final userLabel = widget.currentUser['username'].toString();
      await db.update(
        'signals',
        {'status': nextSt, 'status_updated_at': nowStr, 'updated_at': nowStr},
        where: 'signal_uid = ?',
        whereArgs: [_sig['signal_uid']],
      );
      await ArchiveDbService.instance.recordSignalStatusAction(
        signalUid: _sig['signal_uid'].toString(),
        statusName: nextSt,
        performedBy: userLabel,
        actionTime: nowStr,
        notes: noteCtrl.text.trim(),
      );
      await _reload();
      widget.onChanged();
    }
  }

  Future<void> _openAttachment(Map<String, dynamic> att) async {
    try {
      final encPath = att['file_path'].toString();
      final name = att['custom_name'].toString();
      final cipher = await File(encPath).readAsBytes();
      final plain = LicenseAndSecurityManager.decryptBytes(cipher, _sig['signal_number'].toString());
      final tempOut = p.join(ArchiveDbService.instance.rootDir, 'temp_${DateTime.now().millisecondsSinceEpoch}_$name');
      await File(tempOut).writeAsBytes(plain);
      await OpenFilex.open(tempOut);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر فتح المرفق: $e')));
      }
    }
  }

  Future<void> _deleteFile() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF132638),
        title: const Text('تأكيد حذف الملف', style: TextStyle(color: Colors.redAccent)),
        content: const Text('هل تريد حذف هذا الملف وجميع بياناته ومرفقاته نهائياً؟'),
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
    if (ok == true) {
      final db = ArchiveDbService.instance.primaryDb!;
      final uid = _sig['signal_uid'].toString();
      await db.delete('signals', where: 'signal_uid = ?', whereArgs: [uid]);
      await db.delete('signal_persons', where: 'signal_uid = ?', whereArgs: [uid]);
      await db.delete('attachments', where: 'signal_uid = ?', whereArgs: [uid]);
      await db.delete('signal_status_history', where: 'signal_uid = ?', whereArgs: [uid]);
      widget.onChanged();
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
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Color(0xFFFBBF24)),
          tooltip: 'رجوع',
          onPressed: () => Navigator.pop(context),
        ),
        title: Text('${_sig['direction']} ${_sig['signal_number']}', style: const TextStyle(color: Color(0xFFFBBF24))),
        actions: [
          if (_canEdit)
            IconButton(
              icon: const Icon(Icons.edit, color: Color(0xFF38BDF8)),
              tooltip: 'تعديل الملف',
              onPressed: () async {
                final edited = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => NewSignalEntryPage(currentUser: widget.currentUser, existingSignal: _sig),
                  ),
                );
                if (edited == true) {
                  await _reload();
                  widget.onChanged();
                }
              },
            ),
          if (_canDelete)
            IconButton(
              icon: const Icon(Icons.delete_forever, color: Colors.redAccent),
              tooltip: 'حذف الملف',
              onPressed: _deleteFile,
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Card(
            color: const Color(0xFF132638),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: Color(0xFFD4AF37))),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(_sig['subject'].toString(), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFFFBBF24)))),
                      ActionChip(
                        label: Text(_sig['status'].toString(), style: const TextStyle(fontWeight: FontWeight.bold)),
                        onPressed: _canEdit ? _changeStatus : null,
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
                  if ((_sig['attached_exhibits'] ?? '').toString().isNotEmpty && _sig['attached_exhibits'] != 'لا يوجد مبرزات') ...[
                    const SizedBox(height: 4),
                    Text('المبرزات: ${_sig['attached_exhibits']}', style: const TextStyle(fontSize: 13, color: Colors.amberAccent)),
                  ],
                  ...customFields.entries.where((e) => e.value.toString().trim().isNotEmpty).map(
                        (e) => Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text('${e.key}: ${e.value}', style: const TextStyle(fontSize: 13, color: Color(0xFF38BDF8))),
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
          Text('الأشخاص المرتبطون بالملف (${_persons.length})', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFFBBF24))),
          const SizedBox(height: 6),
          if (_persons.isEmpty)
            const Text('لا يوجد أشخاص مرتبطون بهذا الملف.', style: TextStyle(color: Colors.white54, fontSize: 12))
          else
            ..._persons.map((pItem) => Card(
                  color: const Color(0xFF132638),
                  child: ListTile(
                    leading: const Icon(Icons.person, color: Color(0xFF38BDF8)),
                    title: Text('${pItem['full_name']} (${pItem['person_role']})', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                    subtitle: Text('الهوية: ${pItem['person_id']} | جوال: ${pItem['mobile']} | ${pItem['governorate']}', style: const TextStyle(fontSize: 11.5)),
                  ),
                )),
          const SizedBox(height: 12),
          Text('المرفقات المشفرة (${_attachments.length})', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFFBBF24))),
          const SizedBox(height: 6),
          if (_attachments.isEmpty)
            const Text('لا توجد مرفقات محفوظة.', style: TextStyle(color: Colors.white54, fontSize: 12))
          else
            ..._attachments.map((att) => Card(
                  color: const Color(0xFF132638),
                  child: ListTile(
                    leading: const Icon(Icons.lock_outline, color: Color(0xFF22C55E)),
                    title: Text(att['custom_name'].toString(), style: const TextStyle(fontSize: 13)),
                    trailing: const Icon(Icons.open_in_new, color: Color(0xFFFBBF24), size: 18),
                    onTap: () => _openAttachment(att),
                  ),
                )),
          const SizedBox(height: 12),
          const Text('سجل بصمة الإجراءات والمتابعة', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFFBBF24))),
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

class AdminUsersControlScreen extends StatefulWidget {
  final VoidCallback onUpdated;
  const AdminUsersControlScreen({super.key, required this.onUpdated});

  @override
  State<AdminUsersControlScreen> createState() => _AdminUsersControlScreenState();
}

class _AdminUsersControlScreenState extends State<AdminUsersControlScreen> {
  List<Map<String, dynamic>> _users = [];
  List<String> _departments = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = ArchiveDbService.instance.primaryDb!;
    final u = await db.query('users');
    final d = await db.query('departments', orderBy: 'id ASC');
    if (mounted) {
      setState(() {
        _users = u;
        _departments = d.map((e) => e['name'].toString()).toList();
      });
    }
  }

  Future<void> _editUser([Map<String, dynamic>? existing]) async {
    final uCtrl = TextEditingController(text: existing?['username']?.toString() ?? '');
    final nCtrl = TextEditingController(text: existing?['display_name']?.toString() ?? '');
    final pCtrl = TextEditingController();
    String role = existing?['role_level']?.toString() ?? 'officer';
    String dept = existing?['department']?.toString() ?? (_departments.isNotEmpty ? _departments.first : 'المدير العام');
    bool canAdd = (existing?['can_add'] ?? 1) == 1;
    bool canEdit = (existing?['can_edit'] ?? 1) == 1;
    bool canDelete = (existing?['can_delete'] ?? 0) == 1;
    bool canCivil = (existing?['can_civil_lookup'] ?? 1) == 1;
    bool active = (existing?['is_active'] ?? 1) == 1;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          backgroundColor: const Color(0xFF132638),
          title: Text(existing == null ? 'إضافة مستخدم جديد' : 'تعديل المستخدم', style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 16)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: uCtrl, enabled: existing == null, decoration: const InputDecoration(labelText: 'اسم المستخدم', border: OutlineInputBorder())),
                const SizedBox(height: 8),
                TextField(controller: nCtrl, decoration: const InputDecoration(labelText: 'الرتبة والاسم', border: OutlineInputBorder())),
                const SizedBox(height: 8),
                TextField(controller: pCtrl, obscureText: true, decoration: InputDecoration(labelText: existing == null ? 'كلمة المرور' : 'كلمة مرور جديدة (اختياري)', border: const OutlineInputBorder())),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: role,
                  dropdownColor: const Color(0xFF132638),
                  decoration: const InputDecoration(labelText: 'المستوى', border: OutlineInputBorder()),
                  items: const [
                    DropdownMenuItem(value: 'admin', child: Text('مدير نظام شامل')),
                    DropdownMenuItem(value: 'dept_head', child: Text('رئيس قسم')),
                    DropdownMenuItem(value: 'officer', child: Text('ضابط / مدخل بيانات')),
                  ],
                  onChanged: (v) => setS(() => role = v ?? 'officer'),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: _departments.contains(dept) ? dept : null,
                  dropdownColor: const Color(0xFF132638),
                  decoration: const InputDecoration(labelText: 'القسم', border: OutlineInputBorder()),
                  items: _departments.map((d) => DropdownMenuItem(value: d, child: Text(d))).toList(),
                  onChanged: (v) => setS(() => dept = v ?? dept),
                ),
                CheckboxListTile(dense: true, title: const Text('إضافة ملفات'), value: canAdd, onChanged: (v) => setS(() => canAdd = v ?? true)),
                CheckboxListTile(dense: true, title: const Text('تعديل ملفات'), value: canEdit, onChanged: (v) => setS(() => canEdit = v ?? true)),
                CheckboxListTile(dense: true, title: const Text('حذف ملفات'), value: canDelete, onChanged: (v) => setS(() => canDelete = v ?? false)),
                CheckboxListTile(dense: true, title: const Text('السجل المدني'), value: canCivil, onChanged: (v) => setS(() => canCivil = v ?? true)),
                CheckboxListTile(dense: true, title: const Text('الحساب نشط'), value: active, onChanged: (v) => setS(() => active = v ?? true)),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: () async {
                if (uCtrl.text.trim().isEmpty) return;
                final db = ArchiveDbService.instance.primaryDb!;
                final map = <String, dynamic>{
                  'username': uCtrl.text.trim(),
                  'display_name': nCtrl.text.trim(),
                  'role_level': role,
                  'department': dept,
                  'can_add': canAdd ? 1 : 0,
                  'can_edit': canEdit ? 1 : 0,
                  'can_delete': canDelete ? 1 : 0,
                  'can_civil_lookup': canCivil ? 1 : 0,
                  'is_active': active ? 1 : 0,
                };
                if (pCtrl.text.trim().isNotEmpty) {
                  map['password_hash'] = sha256Text(pCtrl.text.trim());
                } else if (existing == null) {
                  map['password_hash'] = sha256Text('123456');
                }
                if (existing == null) {
                  await db.insert('users', map, conflictAlgorithm: ConflictAlgorithm.replace);
                } else {
                  await db.update('users', map, where: 'username = ?', whereArgs: [existing['username']]);
                }
                if (ctx.mounted) Navigator.pop(ctx);
                await _load();
                widget.onUpdated();
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Color(0xFFFBBF24)),
          tooltip: 'رجوع',
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('مركز تحكم المدير العام', style: TextStyle(fontSize: 16, color: Color(0xFFFBBF24))),
      ),
      floatingActionButton: FloatingActionButton(
        backgroundColor: const Color(0xFFFBBF24),
        foregroundColor: Colors.black,
        onPressed: () => _editUser(),
        child: const Icon(Icons.person_add),
      ),
      body: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: _users.length,
        itemBuilder: (_, i) {
          final u = _users[i];
          return Card(
            color: const Color(0xFF132638),
            child: ListTile(
              leading: Icon(Icons.person, color: (u['is_active'] ?? 1) == 1 ? const Color(0xFF22C55E) : Colors.redAccent),
              title: Text('${u['display_name']} (${u['username']})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
              subtitle: Text('القسم: ${u['department']} | المستوى: ${u['role_level']}', style: const TextStyle(fontSize: 12)),
              trailing: IconButton(icon: const Icon(Icons.edit, color: Color(0xFFFBBF24)), onPressed: () => _editUser(u)),
            ),
          );
        },
      ),
    );
  }
}
