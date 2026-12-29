import 'dart:ui' as ui;
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'db_and_backup.dart';
import 'reports_and_admin.dart';
import 'security_and_license.dart';

const MethodChannel _authChannel = MethodChannel('com.watan.archive/security_auth');
final GlobalKey<NavigatorState> _rootNavigatorKey = GlobalKey<NavigatorState>();
bool _isUserLoggedIn = false;
bool _ignoreNextLifecycleLock = false;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _requestStoragePermissions();
  await ArchiveDbService.instance.initDatabase();
  runApp(const WatanArchiveApp());
}

Future<void> _requestStoragePermissions() async {
  if (Platform.isAndroid) {
    await Permission.manageExternalStorage.request();
    await Permission.storage.request();
    await Permission.camera.request();
  }
}

class WatanArchiveApp extends StatefulWidget {
  const WatanArchiveApp({super.key});

  @override
  State<WatanArchiveApp> createState() => _WatanArchiveAppState();
}

class _WatanArchiveAppState extends State<WatanArchiveApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ArchiveDbService.instance.lockCivilRegistryOnExit();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      if (_ignoreNextLifecycleLock) {
        return;
      }
      if (_isUserLoggedIn) {
        _isUserLoggedIn = false;
        _rootNavigatorKey.currentState?.pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const LoginScreen(lockedNotice: true)),
          (route) => false,
        );
      }
    } else if (state == AppLifecycleState.resumed) {
      Future.delayed(const Duration(milliseconds: 500), () {
        _ignoreNextLifecycleLock = false;
      });
    } else if (state == AppLifecycleState.detached) {
      ArchiveDbService.instance.lockCivilRegistryOnExit();
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _rootNavigatorKey,
      debugShowCheckedModeBanner: false,
      title: 'وطن للأرشيف الإلكتروني',
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0A141E),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF38BDF8),
          secondary: Color(0xFFFBBF24),
          surface: Color(0xFF132638),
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

class _AppBootstrapGateState extends State<AppBootstrapGate> {
  bool _checking = true;
  bool _licensed = false;
  String _statusMsg = '';
  String _deviceCode = '';

  @override
  void initState() {
    super.initState();
    _checkLicense();
  }

  Future<void> _checkLicense() async {
    final code = await LicenseAndSecurityManager.getDeviceFingerprintCode();
    final res = await LicenseAndSecurityManager.verifyLicenseStatus();
    if (!mounted) return;
    setState(() {
      _deviceCode = code;
      _licensed = res['valid'] == true;
      _statusMsg = res['reason']?.toString() ?? '';
      _checking = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_checking) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!_licensed) {
      return ActivationScreen(
        deviceCode: _deviceCode,
        reasonMessage: _statusMsg,
        onActivated: _checkLicense,
      );
    }
    return const LoginScreen();
  }
}

class ActivationScreen extends StatefulWidget {
  final String deviceCode;
  final String reasonMessage;
  final VoidCallback onActivated;

  const ActivationScreen({
    super.key,
    required this.deviceCode,
    required this.reasonMessage,
    required this.onActivated,
  });

  @override
  State<ActivationScreen> createState() => _ActivationScreenState();
}

class _ActivationScreenState extends State<ActivationScreen> {
  final _keyController = TextEditingController();
  String _error = '';

  Future<void> _submitKey() async {
    final ok = await LicenseAndSecurityManager.activateWithKey(_keyController.text);
    if (ok) {
      widget.onActivated();
    } else {
      setState(() => _error = 'مفتاح التفعيل غير صحيح أو لا يطابق بصمة هذا الجهاز!');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Card(
            color: const Color(0xFF132638),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.verified_user, size: 64, color: Color(0xFFFBBF24)),
                  const SizedBox(height: 12),
                  const Text('وطن للأرشيف الإلكتروني', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Color(0xFF38BDF8))),
                  const Text('إدارة المباحث العامة - نظام الحماية والترخيص', style: TextStyle(color: Colors.white70)),
                  const SizedBox(height: 18),
                  if (widget.reasonMessage.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.all(10),
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(color: Colors.red.withOpacity(0.18), borderRadius: BorderRadius.circular(10)),
                      child: Text(widget.reasonMessage, textAlign: TextAlign.center, style: const TextStyle(color: Colors.redAccent)),
                    ),
                  const Text('كود بصمة الجهاز الخاص بك:', style: TextStyle(color: Colors.white70)),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(color: const Color(0xFF0A141E), borderRadius: BorderRadius.circular(10)),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SelectableText(widget.deviceCode, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFFFBBF24))),
                        IconButton(
                          icon: const Icon(Icons.copy, size: 20, color: Color(0xFF38BDF8)),
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: widget.deviceCode));
                            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم نسخ كود الجهاز لإرساله للإدارة')));
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _keyController,
                    textAlign: TextAlign.center,
                    decoration: InputDecoration(
                      labelText: 'أدخل مفتاح التفعيل المعتمد',
                      filled: true,
                      fillColor: const Color(0xFF0A141E),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  if (_error.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(_error, style: const TextStyle(color: Colors.redAccent)),
                  ],
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton.icon(
                      onPressed: _submitKey,
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0284C7), foregroundColor: Colors.white),
                      icon: const Icon(Icons.lock_open),
                      label: const Text('تفعيل البرنامج الآن', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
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

class LoginScreen extends StatefulWidget {
  final bool lockedNotice;
  const LoginScreen({super.key, this.lockedNotice = false});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  String _selectedDepartment = 'المدير العام';
  List<String> _departments = [];
  int _loginMode = 0;
  bool _rememberMe = true;
  String _err = '';

  @override
  void initState() {
    super.initState();
    _loadDepartmentsAndSavedLogin();
  }

  Future<void> _loadDepartmentsAndSavedLogin() async {
    final rows = await ArchiveDbService.instance.db!.query('departments', orderBy: 'id ASC');
    final prefs = await SharedPreferences.getInstance();
    final savedRemember = prefs.getBool('watan_remember_login') ?? true;
    final savedUser = prefs.getString('watan_saved_user') ?? '';
    final savedPass = prefs.getString('watan_saved_pass') ?? '';
    final savedDept = prefs.getString('watan_saved_dept') ?? 'المدير العام';

    if (!mounted) return;
    setState(() {
      _departments = rows.map((e) => e['name'].toString()).toList();
      _rememberMe = savedRemember;
      if (savedRemember) {
        _userCtrl.text = savedUser;
        _passCtrl.text = savedPass;
        _selectedDepartment = _departments.contains(savedDept)
            ? savedDept
            : (_departments.isNotEmpty ? _departments.first : 'المدير العام');
      } else if (_departments.isNotEmpty && !_departments.contains(_selectedDepartment)) {
        _selectedDepartment = _departments.first;
      }
    });
  }

  Future<void> _saveLoginPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('watan_remember_login', _rememberMe);
    if (_rememberMe) {
      await prefs.setString('watan_saved_user', _userCtrl.text.trim());
      await prefs.setString('watan_saved_pass', _passCtrl.text);
      await prefs.setString('watan_saved_dept', _selectedDepartment);
    } else {
      await prefs.remove('watan_saved_user');
      await prefs.remove('watan_saved_pass');
      await prefs.remove('watan_saved_dept');
    }
  }

  Future<void> _completeLogin(Map<String, dynamic> user, String activeDept, String methodLabel) async {
    await _saveLoginPrefs();
    _isUserLoggedIn = true;
    await ArchiveDbService.instance.logAudit(user['username'], activeDept, 'تسجيل دخول', methodLabel);
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => MainWorkspaceHub(currentUser: user, activeDepartment: activeDept),
      ),
    );
  }

  Future<void> _loginWithPassword() async {
    final uname = _userCtrl.text.trim();
    final pass = _passCtrl.text;
    if (uname.isEmpty || pass.isEmpty) {
      setState(() => _err = 'يرجى إدخال اسم المستخدم وكلمة المرور');
      return;
    }

    final rows = await ArchiveDbService.instance.db!.query(
      'users',
      where: 'username = ? AND password_hash = ?',
      whereArgs: [uname, sha256Text(pass)],
    );

    if (rows.isEmpty) {
      setState(() => _err = 'بيانات الدخول غير صحيحة!');
      return;
    }

    final user = rows.first;
    if ((user['is_active'] as int? ?? 1) != 1) {
      setState(() => _err = 'هذا الحساب موقوف حالياً من قبل الإدارة!');
      return;
    }

    final isAdmin = user['role_level'] == 'admin';
    if (!isAdmin && user['department'] != _selectedDepartment) {
      setState(() => _err = 'هذا المستخدم يتبع لـ (${user['department']}) وليس للقسم المختار!');
      return;
    }

    final activeDept = isAdmin ? _selectedDepartment : user['department'].toString();
    await _completeLogin(user, activeDept, 'دخول بكلمة المرور');
  }

  Future<void> _loginWithPattern(List<int> patternPoints) async {
    final uname = _userCtrl.text.trim();
    if (uname.isEmpty) {
      setState(() => _err = 'يرجى كتابة اسم المستخدم أولاً قبل رسم النمط');
      return;
    }
    final pHash = sha256Text(patternPoints.join('-'));
    final rows = await ArchiveDbService.instance.db!.query(
      'users',
      where: 'username = ? AND pattern_hash = ?',
      whereArgs: [uname, pHash],
    );

    if (rows.isEmpty) {
      setState(() => _err = 'النمط غير مطابق أو لم يتم تعيين نمط لهذا الحساب بعد!');
      return;
    }

    final user = rows.first;
    if ((user['is_active'] as int? ?? 1) != 1) {
      setState(() => _err = 'هذا الحساب موقوف حالياً من قبل الإدارة!');
      return;
    }

    final isAdmin = user['role_level'] == 'admin';
    final activeDept = isAdmin ? _selectedDepartment : user['department'].toString();
    await _completeLogin(user, activeDept, 'دخول بقفل النمط');
  }

  Future<void> _loginWithBiometrics() async {
    final uname = _userCtrl.text.trim();
    if (uname.isEmpty) {
      setState(() => _err = 'يرجى كتابة اسم المستخدم أولاً لتفعيل بصمة الإصبع');
      return;
    }
    final rows = await ArchiveDbService.instance.db!.query('users', where: 'username = ?', whereArgs: [uname]);
    if (rows.isEmpty) {
      setState(() => _err = 'اسم المستخدم غير موجود!');
      return;
    }
    final user = rows.first;
    if ((user['is_active'] as int? ?? 1) != 1) {
      setState(() => _err = 'هذا الحساب موقوف حالياً من قبل الإدارة!');
      return;
    }
    if ((user['biometric_enabled'] as int? ?? 0) != 1) {
      setState(() => _err = 'البصمة غير مفعّلة لهذا المستخدم؛ ادخل بكلمة المرور وفعّلها من الإعدادات');
      return;
    }

    try {
      final bool ok = await _authChannel.invokeMethod('authenticateBiometric') ?? false;
      if (ok) {
        final isAdmin = user['role_level'] == 'admin';
        final activeDept = isAdmin ? _selectedDepartment : user['department'].toString();
        await _completeLogin(user, activeDept, 'دخول ببصمة الإصبع');
      }
    } catch (_) {
      setState(() => _err = 'تعذر التحقق من بصمة الإصبع على هذا الجهاز');
    }
  }
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Card(
            color: const Color(0xFF132638),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.security, size: 58, color: Color(0xFF38BDF8)),
                  const SizedBox(height: 8),
                  const Text('وطن للأرشيف الإلكتروني', style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold)),
                  const Text('إدارة المباحث العامة', style: TextStyle(color: Color(0xFFFBBF24), fontWeight: FontWeight.w600)),
                  if (widget.lockedNotice) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(color: Colors.amber.withOpacity(0.18), borderRadius: BorderRadius.circular(8)),
                      child: const Text('تم قفل التطبيق تلقائياً لحماية السرية؛ يرجى تأكيد الدخول', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFFFBBF24), fontSize: 12)),
                    ),
                  ],
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    value: _departments.contains(_selectedDepartment) ? _selectedDepartment : null,
                    decoration: InputDecoration(
                      labelText: 'القسم / الإدارة',
                      prefixIcon: const Icon(Icons.account_balance, color: Color(0xFF38BDF8)),
                      filled: true,
                      fillColor: const Color(0xFF0A141E),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    items: _departments.map((d) => DropdownMenuItem(value: d, child: Text(d))).toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _selectedDepartment = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _userCtrl,
                    decoration: InputDecoration(
                      labelText: 'اسم المستخدم',
                      prefixIcon: const Icon(Icons.person, color: Color(0xFF38BDF8)),
                      filled: true,
                      fillColor: const Color(0xFF0A141E),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  const SizedBox(height: 14),
                  SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 0, icon: Icon(Icons.password, size: 18), label: Text('كلمة مرور')),
                      ButtonSegment(value: 1, icon: Icon(Icons.pattern, size: 18), label: Text('نمط')),
                      ButtonSegment(value: 2, icon: Icon(Icons.fingerprint, size: 18), label: Text('بصمة')),
                    ],
                    selected: {_loginMode},
                    onSelectionChanged: (s) => setState(() {
                      _loginMode = s.first;
                      _err = '';
                    }),
                  ),
                  const SizedBox(height: 14),
                  if (_loginMode == 0) ...[
                    TextField(
                      controller: _passCtrl,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: 'كلمة المرور',
                        prefixIcon: const Icon(Icons.lock, color: Color(0xFFFBBF24)),
                        filled: true,
                        fillColor: const Color(0xFF0A141E),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                    CheckboxListTile(
                      value: _rememberMe,
                      contentPadding: EdgeInsets.zero,
                      activeColor: const Color(0xFF22C55E),
                      title: const Text('حفظ بيانات الدخول (القسم، المستخدم، كلمة المرور)', style: TextStyle(fontSize: 12.5)),
                      onChanged: (v) => setState(() => _rememberMe = v ?? true),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton.icon(
                        onPressed: _loginWithPassword,
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0284C7), foregroundColor: Colors.white),
                        icon: const Icon(Icons.login),
                        label: const Text('تسجيل الدخول', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                      ),
                    ),
                  ] else if (_loginMode == 1) ...[
                    const Text('ارسم نمط الدخول الخاص بك:', style: TextStyle(color: Colors.white70)),
                    const SizedBox(height: 8),
                    PatternLockGrid(onCompleted: _loginWithPattern),
                  ] else ...[
                    const SizedBox(height: 8),
                    ElevatedButton.icon(
                      onPressed: _loginWithBiometrics,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF16A34A),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                      ),
                      icon: const Icon(Icons.fingerprint, size: 32),
                      label: const Text('المصادقة ببصمة الإصبع', style: TextStyle(fontSize: 16)),
                    ),
                  ],
                  if (_err.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(_err, textAlign: TextAlign.center, style: const TextStyle(color: Colors.redAccent)),
                  ],
                      const SizedBox(height: 18),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0A141E).withOpacity(0.75),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: const Color(0xFFD4AF37).withOpacity(0.55), width: 1),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.verified, size: 15, color: Color(0xFFFBBF24)),
                            SizedBox(width: 6),
                            Text(
                              'المصمم / ',
                              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: Color(0xFFFBBF24)),
                            ),
                            Text(
                              'Anas',
                              textDirection: ui.TextDirection.ltr,
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white, letterSpacing: 0.5),
                            ),
                          ],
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
  final ValueChanged<List<int>> onCompleted;
  const PatternLockGrid({super.key, required this.onCompleted});

  @override
  State<PatternLockGrid> createState() => _PatternLockGridState();
}

class _PatternLockGridState extends State<PatternLockGrid> {
  final List<int> _selected = [];
  Offset? _currentDragPos;

  static const double _boxSize = 230.0;

  Offset _centerOfNode(int idx) {
    final row = idx ~/ 3;
    final col = idx % 3;
    const cell = _boxSize / 3.0;
    return Offset(col * cell + cell / 2.0, row * cell + cell / 2.0);
  }

  void _handleTouch(Offset localPos) {
    setState(() {
      _currentDragPos = localPos;
      for (int i = 0; i < 9; i++) {
        if (!_selected.contains(i)) {
          final center = _centerOfNode(i);
          if ((localPos - center).distance <= 30.0) {
            _selected.add(i);
          }
        }
      }
    });
  }

  void _finishDrag() {
    setState(() => _currentDragPos = null);
    if (_selected.length >= 4) {
      widget.onCompleted(List<int>.from(_selected));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Directionality(
          textDirection: ui.TextDirection.ltr,
          child:        
        GestureDetector(
          onPanStart: (d) {
            _selected.clear();
            _handleTouch(d.localPosition);
          },
          onPanUpdate: (d) => _handleTouch(d.localPosition),
          onPanEnd: (_) => _finishDrag(),
          child: SizedBox(
            width: _boxSize,
            height: _boxSize,
            child: CustomPaint(
              painter: _PatternLinePainter(
                selected: _selected,
                currentPos: _currentDragPos,
                centerOfNode: _centerOfNode,
              ),
              child: GridView.builder(
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3),
                itemCount: 9,
                itemBuilder: (_, idx) {
                  final active = _selected.contains(idx);
                  return Center(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      width: active ? 46 : 38,
                      height: active ? 46 : 38,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: active ? const Color(0xFF38BDF8).withOpacity(0.25) : const Color(0xFF0A141E),
                        border: Border.all(
                          color: active ? const Color(0xFFFBBF24) : Colors.white38,
                          width: active ? 2.5 : 1.8,
                        ),
                      ),
                      child: Center(
                        child: Container(
                          width: active ? 16 : 10,
                          height: active ? 16 : 10,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: active ? const Color(0xFFFBBF24) : Colors.white54,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
          ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            TextButton.icon(
              onPressed: () => setState(() {
                _selected.clear();
                _currentDragPos = null;
              }),
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('مسح النمط'),
            ),
            const SizedBox(width: 10),
            ElevatedButton(
              onPressed: _selected.length >= 4 ? () => widget.onCompleted(List<int>.from(_selected)) : null,
              child: const Text('تأكيد النمط'),
            ),
          ],
        ),
      ],
    );
  }
}

class _PatternLinePainter extends CustomPainter {
  final List<int> selected;
  final Offset? currentPos;
  final Offset Function(int) centerOfNode;

  _PatternLinePainter({
    required this.selected,
    required this.currentPos,
    required this.centerOfNode,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (selected.isEmpty) return;
    final paint = Paint()
      ..color = const Color(0xFF38BDF8)
      ..strokeWidth = 4.0
      ..strokeCap = StrokeCap.round;

    for (int i = 0; i < selected.length - 1; i++) {
      canvas.drawLine(centerOfNode(selected[i]), centerOfNode(selected[i + 1]), paint);
    }
    if (currentPos != null) {
      canvas.drawLine(centerOfNode(selected.last), currentPos!, paint..color = const Color(0xFFFBBF24));
    }
  }

  @override
  bool shouldRepaint(covariant _PatternLinePainter oldDelegate) => true;
}

class MainWorkspaceHub extends StatefulWidget {
  final Map<String, dynamic> currentUser;
  final String activeDepartment;

  const MainWorkspaceHub({
    super.key,
    required this.currentUser,
    required this.activeDepartment,
  });

  @override
  State<MainWorkspaceHub> createState() => _MainWorkspaceHubState();
}

class _MainWorkspaceHubState extends State<MainWorkspaceHub> {
  int _refreshSeed = 0;
  bool _civilConnected = false;

  bool get isAdmin => widget.currentUser['role_level'] == 'admin';
  bool get canAdd => (widget.currentUser['can_add'] as int? ?? 1) == 1;
  bool get canCivil => (widget.currentUser['can_civil_lookup'] as int? ?? 1) == 1;

  @override
  void initState() {
    super.initState();
    _civilConnected = ArchiveDbService.instance.civilDb != null && ArchiveDbService.instance.civilDb!.isOpen;
  }

  Future<bool> _confirmExitApp() async {
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF132638),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: Color(0xFFD4AF37)),
        ),
        title: const Row(
          children: [
            Icon(Icons.exit_to_app, color: Color(0xFFFBBF24)),
            SizedBox(width: 8),
            Text('تأكيد الخروج', style: TextStyle(fontSize: 16, color: Color(0xFFFBBF24))),
          ],
        ),
        content: const Text('هل تريد الخروج من التطبيق؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('لا (بقاء)')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('نعم (خروج)'),
          ),
        ],
      ),
    );
    return res ?? false;
  }

  Future<void> _connectCivilFromHome() async {
    _ignoreNextLifecycleLock = true;
    final res = await FilePicker.platform.pickFiles(type: FileType.any);
    if (res == null || res.files.single.path == null) {
      _ignoreNextLifecycleLock = false;
      return;
    }
    final result = await ArchiveDbService.instance.connectCivilRegistry(res.files.single.path!);
    if (!mounted) return;
    final ok = result['ok'] == true;
    setState(() => _civilConnected = ok);
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF132638),
        title: Row(
          children: [
            Icon(ok ? Icons.check_circle : Icons.error, color: ok ? const Color(0xFF22C55E) : Colors.redAccent),
            const SizedBox(width: 8),
            Text(ok ? 'تم الربط بنجاح' : 'فشل ربط السجل المدني', style: const TextStyle(fontSize: 16)),
          ],
        ),
        content: Text(result['message'].toString()),
        actions: [ElevatedButton(onPressed: () => Navigator.pop(ctx), child: const Text('موافق'))],
      ),
    );
  }

  Future<void> _importOfficersFromHome() async {
    _ignoreNextLifecycleLock = true;
    final pick = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx', 'xls']);
    if (pick == null || pick.files.single.path == null) {
      _ignoreNextLifecycleLock = false;
      return;
    }
    final res = await ArchiveDbService.instance.importOfficersExcel(pick.files.single.path!);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: res['ok'] == true ? const Color(0xFF16A34A) : Colors.redAccent,
        content: Text(res['message'].toString()),
      ),
    );
  }

  Future<void> _backupRestoreFromHome() async {
    final dRows = await ArchiveDbService.instance.db!.query('departments', orderBy: 'id ASC');
    final depts = ['جميع الأقسام', ...dRows.map((e) => e['name'].toString())];
    String chosenDept = isAdmin ? 'جميع الأقسام' : widget.activeDepartment;
    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF132638),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('النسخ الاحتياطي والاستعادة الذكية (ZIP)', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Color(0xFF38BDF8))),
              const SizedBox(height: 12),
              if (isAdmin)
                DropdownButtonFormField<String>(
                  value: chosenDept,
                  decoration: const InputDecoration(labelText: 'نطاق النسخة الاحتياطية', border: OutlineInputBorder()),
                  items: depts.map((d) => DropdownMenuItem(value: d, child: Text(d))).toList(),
                  onChanged: (v) => setSt(() => chosenDept = v ?? 'جميع الأقسام'),
                ),
              const SizedBox(height: 12),
              ElevatedButton.icon(
                onPressed: () async {
                  Navigator.pop(ctx);
                  _ignoreNextLifecycleLock = true;
                  final zipPath = await ArchiveDbService.instance.exportBackupZip(specificDepartment: chosenDept);
                  await ArchiveDbService.instance.logAudit(widget.currentUser['username'], widget.activeDepartment, 'نسخ احتياطي', chosenDept);
                  await Share.shareXFiles([XFile(zipPath)], text: 'نسخة احتياطية مشفرة - $chosenDept');
                },
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0284C7), foregroundColor: Colors.white),
                icon: const Icon(Icons.archive),
                label: const Text('تصدير ومشاركة نسخة احتياطية مضغوطة'),
              ),
              const SizedBox(height: 10),
              ElevatedButton.icon(
                onPressed: () async {
                  Navigator.pop(ctx);
                  _ignoreNextLifecycleLock = true;
                  final pick = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['zip']);
                  if (pick == null || pick.files.single.path == null) {
                    _ignoreNextLifecycleLock = false;
                    return;
                  }
                  final msg = await ArchiveDbService.instance.restoreBackupZip(pick.files.single.path!);
                  if (!mounted) return;
                  setState(() => _refreshSeed++);
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor: const Color(0xFF16A34A), content: Text(msg)));
                },
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white),
                icon: const Icon(Icons.unarchive),
                label: const Text('استعادة / دمج نسخة احتياطية من ملف ZIP'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _securityPrefsFromHome() async {
    final uname = widget.currentUser['username'].toString();
    bool bio = (widget.currentUser['biometric_enabled'] as int? ?? 0) == 1;
    List<int> newPattern = [];
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          backgroundColor: const Color(0xFF132638),
          title: const Text('إعدادات البصمة وقفل النمط', style: TextStyle(color: Color(0xFFFBBF24), fontSize: 16)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SwitchListTile(
                  value: bio,
                  title: const Text('تفعيل الدخول ببصمة الإصبع'),
                  onChanged: (v) => setSt(() => bio = v),
                ),
                const Divider(),
                const Text('اسحب بإصبعك لرسم نمط الدخول الجديد (4 نقاط على الأقل):', style: TextStyle(fontSize: 12.5, color: Colors.white70)),
                const SizedBox(height: 8),
                PatternLockGrid(onCompleted: (pts) {
                  setSt(() => newPattern = pts);
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم التقاط النمط الجديد؛ اضغط حفظ الإعدادات')));
                }),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: () async {
                final upd = <String, dynamic>{'biometric_enabled': bio ? 1 : 0};
                if (newPattern.length >= 4) {
                  upd['pattern_hash'] = sha256Text(newPattern.join('-'));
                }
                await ArchiveDbService.instance.db!.update('users', upd, where: 'username = ?', whereArgs: [uname]);
                widget.currentUser['biometric_enabled'] = bio ? 1 : 0;
                if (ctx.mounted) Navigator.pop(ctx);
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(backgroundColor: Color(0xFF16A34A), content: Text('تم حفظ إعدادات الأمان والنمط بنجاح')));
              },
              child: const Text('حفظ الإعدادات'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final shouldExit = await _confirmExitApp();
        if (shouldExit) {
          await ArchiveDbService.instance.lockCivilRegistryOnExit();
          SystemNavigator.pop();
        }
      },
      child: ReportsAndStatsPage(
        key: ValueKey(_refreshSeed),
        currentDepartment: widget.activeDepartment,
        isAdmin: isAdmin,
        username: widget.currentUser['username'].toString(),
        canCivil: canCivil,
        civilConnected: _civilConnected,
        onConnectCivilPressed: _connectCivilFromHome,
        onImportOfficersPressed: _importOfficersFromHome,
        onBackupPressed: _backupRestoreFromHome,
        onSecurityPrefsPressed: _securityPrefsFromHome,
        onOpenAdminCenterPressed: isAdmin
            ? () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => const AdminControlCenterPage()));
                if (mounted) setState(() => _refreshSeed++);
              }
            : null,
        onOpenArchiveList: () async {
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => DashboardHomeScreen(
                currentUser: widget.currentUser,
                activeDepartment: widget.activeDepartment,
              ),
            ),
          );
          if (mounted) setState(() => _refreshSeed++);
        },
        onNewCasePressed: canAdd
            ? () async {
                final created = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => NewSignalEntryPage(
                      currentUser: widget.currentUser,
                      activeDepartment: widget.activeDepartment,
                    ),
                  ),
                );
                if (created == true && mounted) setState(() => _refreshSeed++);
              }
            : null,
        onLogoutPressed: () async {
          _isUserLoggedIn = false;
          await ArchiveDbService.instance.lockCivilRegistryOnExit();
          if (!mounted) return;
          Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const LoginScreen()));
        },
      ),
    );
  }
}

class DashboardHomeScreen extends StatefulWidget {
  final Map<String, dynamic> currentUser;
  final String activeDepartment;

  const DashboardHomeScreen({
    super.key,
    required this.currentUser,
    required this.activeDepartment,
  });

  @override
  State<DashboardHomeScreen> createState() => _DashboardHomeScreenState();
}

class _DashboardHomeScreenState extends State<DashboardHomeScreen> {
  final _searchCtrl = TextEditingController();
  String _statusFilter = 'الكل';
  List<Map<String, dynamic>> _signals = [];
  bool _civilConnected = false;

  bool get isAdmin => widget.currentUser['role_level'] == 'admin';
  bool get canAdd => (widget.currentUser['can_add'] as int? ?? 1) == 1;
  bool get canEdit => (widget.currentUser['can_edit'] as int? ?? 1) == 1;
  bool get canDelete => (widget.currentUser['can_delete'] as int? ?? 0) == 1;
  bool get canTransfer => (widget.currentUser['can_transfer'] as int? ?? 1) == 1;
  bool get canReports => (widget.currentUser['can_reports'] as int? ?? 1) == 1;
  bool get canCivil => (widget.currentUser['can_civil_lookup'] as int? ?? 1) == 1;

  @override
  void initState() {
    super.initState();
    _civilConnected = ArchiveDbService.instance.civilDb != null && ArchiveDbService.instance.civilDb!.isOpen;
    _loadSignals();
  }

  Future<void> _loadSignals() async {
    final db = ArchiveDbService.instance.db!;
    final q = _searchCtrl.text.trim();
    final whereParts = <String>[];
    final args = <dynamic>[];

    if (widget.activeDepartment != 'المدير العام' && widget.activeDepartment != 'نائب المدير العام') {
      whereParts.add('s.department = ?');
      args.add(widget.activeDepartment);
    }
    if (_statusFilter != 'الكل') {
      whereParts.add('s.status = ?');
      args.add(_statusFilter);
    }

    final sql = '''
      SELECT DISTINCT s.* FROM signals s
      LEFT JOIN signal_persons p ON s.signal_uid = p.signal_uid
      ${whereParts.isEmpty ? '' : 'WHERE ${whereParts.join(' AND ')}'}
      ORDER BY s.created_at DESC
    ''';

    final rows = await db.rawQuery(sql, args);

    if (q.isEmpty) {
      if (!mounted) return;
      setState(() => _signals = rows.map((e) => Map<String, dynamic>.from(e)).toList());
      return;
    }

    final matched = <Map<String, dynamic>>[];
    for (final r in rows) {
      final uid = r['signal_uid'].toString();
      final directMatch = r['signal_number'].toString().contains(q) ||
          r['subject'].toString().contains(q) ||
          r['external_entity'].toString().contains(q) ||
          (r['main_category'] ?? '').toString().contains(q) ||
          (r['sub_category'] ?? '').toString().contains(q) ||
          (r['assigned_officer_name'] ?? '').toString().contains(q) ||
          (r['incident_location'] ?? '').toString().contains(q) ||
          r['task_type'].toString().contains(q);

      if (directMatch) {
        matched.add(Map<String, dynamic>.from(r));
        continue;
      }

      final persons = await db.query('signal_persons', where: 'signal_uid = ?', whereArgs: [uid]);
      bool personHit = false;
      for (final pr in persons) {
        if (pr['person_id'].toString().contains(q) || isFuzzyArabicMatch(q, pr['full_name'].toString())) {
          personHit = true;
          break;
        }
      }
      if (personHit) {
        matched.add(Map<String, dynamic>.from(r));
      }
    }

    if (!mounted) return;
    setState(() => _signals = matched);
  }

  bool _isOverdue72Hours(Map<String, dynamic> s) {
    if (kClosedActionStatuses.contains(s['status'].toString())) return false;
    final created = DateTime.tryParse(s['created_at'].toString());
    if (created == null) return false;
    return DateTime.now().difference(created).inHours >= 72;
  }

  Future<void> _pickAndConnectCivilDb() async {
    _ignoreNextLifecycleLock = true;
    final res = await FilePicker.platform.pickFiles(type: FileType.any);
    if (res == null || res.files.single.path == null) {
      _ignoreNextLifecycleLock = false;
      return;
    }
    final path = res.files.single.path!;
    final result = await ArchiveDbService.instance.connectCivilRegistry(path);
    if (!mounted) return;
    final ok = result['ok'] == true;
    setState(() => _civilConnected = ok);
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF132638),
        title: Row(
          children: [
            Icon(ok ? Icons.check_circle : Icons.error, color: ok ? const Color(0xFF22C55E) : Colors.redAccent),
            const SizedBox(width: 8),
            Text(ok ? 'تم الربط بنجاح' : 'فشل ربط السجل المدني', style: const TextStyle(fontSize: 16)),
          ],
        ),
        content: Text(result['message'].toString()),
        actions: [
          ElevatedButton(onPressed: () => Navigator.pop(ctx), child: const Text('موافق')),
        ],
      ),
    );
  }

  Future<void> _importOfficersExcelFromMenu() async {
    _ignoreNextLifecycleLock = true;
    final pick = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx', 'xls']);
    if (pick == null || pick.files.single.path == null) {
      _ignoreNextLifecycleLock = false;
      return;
    }
    final res = await ArchiveDbService.instance.importOfficersExcel(pick.files.single.path!);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: res['ok'] == true ? const Color(0xFF16A34A) : Colors.redAccent,
        content: Text(res['message'].toString()),
      ),
    );
  }
  Future<void> _showBackupRestoreSheet() async {
    final dRows = await ArchiveDbService.instance.db!.query('departments', orderBy: 'id ASC');
    final depts = ['جميع الأقسام', ...dRows.map((e) => e['name'].toString())];
    String chosenDept = isAdmin ? 'جميع الأقسام' : widget.activeDepartment;

    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF132638),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('النسخ الاحتياطي والاستعادة الذكية (ZIP)', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Color(0xFF38BDF8))),
              const SizedBox(height: 12),
              if (isAdmin)
                DropdownButtonFormField<String>(
                  value: chosenDept,
                  decoration: const InputDecoration(labelText: 'نطاق النسخة الاحتياطية', border: OutlineInputBorder()),
                  items: depts.map((d) => DropdownMenuItem(value: d, child: Text(d))).toList(),
                  onChanged: (v) => setSt(() => chosenDept = v ?? 'جميع الأقسام'),
                ),
              const SizedBox(height: 12),
              ElevatedButton.icon(
                onPressed: () async {
                  Navigator.pop(ctx);
                  _ignoreNextLifecycleLock = true;
                  final zipPath = await ArchiveDbService.instance.exportBackupZip(specificDepartment: chosenDept);
                  await ArchiveDbService.instance.logAudit(widget.currentUser['username'], widget.activeDepartment, 'نسخ احتياطي', chosenDept);
                  await Share.shareXFiles([XFile(zipPath)], text: 'نسخة احتياطية مشفرة - $chosenDept');
                },
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0284C7), foregroundColor: Colors.white),
                icon: const Icon(Icons.archive),
                label: const Text('تصدير ومشاركة نسخة احتياطية مضغوطة'),
              ),
              const SizedBox(height: 10),
              ElevatedButton.icon(
                onPressed: () async {
                  Navigator.pop(ctx);
                  _ignoreNextLifecycleLock = true;
                  final pick = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['zip']);
                  if (pick == null || pick.files.single.path == null) {
                    _ignoreNextLifecycleLock = false;
                    return;
                  }
                  final msg = await ArchiveDbService.instance.restoreBackupZip(pick.files.single.path!);
                  await _loadSignals();
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor: const Color(0xFF16A34A), content: Text(msg)));
                },
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white),
                icon: const Icon(Icons.unarchive),
                label: const Text('استعادة / دمج نسخة احتياطية من ملف ZIP'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showSecurityPreferencesDialog() async {
    final uname = widget.currentUser['username'].toString();
    bool bio = (widget.currentUser['biometric_enabled'] as int? ?? 0) == 1;
    List<int> newPattern = [];

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          backgroundColor: const Color(0xFF132638),
          title: const Text('إعدادات البصمة وقفل النمط', style: TextStyle(color: Color(0xFFFBBF24), fontSize: 16)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SwitchListTile(
                  value: bio,
                  title: const Text('تفعيل الدخول ببصمة الإصبع'),
                  onChanged: (v) => setSt(() => bio = v),
                ),
                const Divider(),
                const Text('تعيين / تحديث نمط الدخول السريع (4 نقاط على الأقل):', style: TextStyle(fontSize: 12.5, color: Colors.white70)),
                const SizedBox(height: 8),
                PatternLockGrid(onCompleted: (pts) {
                  setSt(() => newPattern = pts);
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم التقاط النمط الجديد؛ اضغط حفظ بالأسفل')));
                }),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: () async {
                final upd = <String, dynamic>{'biometric_enabled': bio ? 1 : 0};
                if (newPattern.length >= 4) {
                  upd['pattern_hash'] = sha256Text(newPattern.join('-'));
                }
                await ArchiveDbService.instance.db!.update('users', upd, where: 'username = ?', whereArgs: [uname]);
                widget.currentUser['biometric_enabled'] = bio ? 1 : 0;
                if (ctx.mounted) Navigator.pop(ctx);
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم حفظ إعدادات الأمان بنجاح')));
              },
              child: const Text('حفظ الإعدادات'),
            ),
          ],
        ),
      ),
    );
  }

  Color _badgeColorForStatus(String status) {
    switch (status) {
      case 'منجز':
        return const Color(0xFF22C55E);
      case 'قيد العمل':
        return const Color(0xFF38BDF8);
      case 'حفظ مؤقت':
        return const Color(0xFFF59E0B);
      case 'تنازل':
        return const Color(0xFFA855F7);
      case 'تعهد':
        return const Color(0xFF14B8A6);
      case 'نشاط منجز':
        return const Color(0xFF84CC16);
      case 'خارج الاختصاص':
        return Colors.redAccent;
      default:
        return Colors.amber;
    }
  }

  @override
  Widget build(BuildContext context) {
    final filterOptions = ['الكل', ...kSignalActionStatuses];

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF112233),
        leading: IconButton(
          tooltip: 'رجوع للإحصائيات الشاملة',
          icon: const Icon(Icons.arrow_back, color: Color(0xFFFBBF24)),
          onPressed: () => Navigator.pop(context),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('سجل القضايا والأرشيف', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
            Text('${widget.activeDepartment} | ${widget.currentUser['display_name']}', style: const TextStyle(fontSize: 11, color: Color(0xFFFBBF24))),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'تحديث السجل',
            icon: const Icon(Icons.refresh, color: Color(0xFF38BDF8)),
            onPressed: _loadSignals,
          ),
        ],
      ),
      floatingActionButton: canAdd
          ? FloatingActionButton.extended(
              backgroundColor: const Color(0xFF0284C7),
              foregroundColor: Colors.white,
              onPressed: () async {
                final created = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => NewSignalEntryPage(
                      currentUser: widget.currentUser,
                      activeDepartment: widget.activeDepartment,
                    ),
                  ),
                );
                if (created == true) _loadSignals();
              },
              icon: const Icon(Icons.add),
              label: const Text('إدخال قضية / أرشفة ملف', style: TextStyle(fontWeight: FontWeight.bold)),
            )
          : null,

      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                TextField(
                  controller: _searchCtrl,
                  onChanged: (_) => _loadSignals(),
                  decoration: InputDecoration(
                    hintText: 'بحث شامل: رقم الاستدلال، التصنيف، موضوع القضية، الضابط، أو الاسم/الهوية...',
                    prefixIcon: const Icon(Icons.search, color: Color(0xFF38BDF8)),
                    suffixIcon: _searchCtrl.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear),
                            onPressed: () {
                              _searchCtrl.clear();
                              _loadSignals();
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: const Color(0xFF132638),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                  ),
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: filterOptions.map((st) {
                      final sel = _statusFilter == st;
                      return Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: ChoiceChip(
                          label: Text(st, style: TextStyle(fontSize: 12, color: sel ? Colors.black : Colors.white)),
                          selected: sel,
                          selectedColor: const Color(0xFF38BDF8),
                          onSelected: (_) {
                            setState(() => _statusFilter = st);
                            _loadSignals();
                          },
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _signals.isEmpty
                ? const Center(child: Text('لا توجد قضايا مطابقة حالياً', style: TextStyle(color: Colors.white54)))
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 80),
                    itemCount: _signals.length,
                    itemBuilder: (_, idx) {
                      final s = _signals[idx];
                      final overdue = _isOverdue72Hours(s);
                      final st = s['status'].toString();
                      final badgeColor = _badgeColorForStatus(st);
                      final mainCat = (s['main_category'] ?? '').toString();
                      final subCat = (s['sub_category'] ?? '').toString().isNotEmpty ? s['sub_category'].toString() : s['task_type'].toString();
                      final statusStamp = (s['status_updated_at'] ?? '').toString();
                      final officerName = (s['assigned_officer_name'] ?? '').toString();

                      return Card(
                        color: const Color(0xFF132638),
                        margin: const EdgeInsets.only(bottom: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(color: overdue ? Colors.redAccent : Colors.white12, width: overdue ? 1.5 : 1),
                        ),
                        child: ListTile(
                          onTap: () => _openSignalDetails(s),
                          leading: CircleAvatar(
                            backgroundColor: badgeColor.withOpacity(0.2),
                            child: Icon(
                              s['direction'] == 'وارد' ? Icons.call_received : Icons.call_made,
                              color: badgeColor,
                            ),
                          ),
                          title: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'استدلال ${s['signal_number']} | ${s['subject']}',
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (overdue)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(color: Colors.redAccent, borderRadius: BorderRadius.circular(6)),
                                  child: const Text('متأخرة +72س', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold)),
                                ),
                            ],
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (mainCat.isNotEmpty)
                                  Text(
                                    'التصنيف: $mainCat -> $subCat',
                                    style: const TextStyle(fontSize: 12, color: Color(0xFFFBBF24)),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                if (officerName.isNotEmpty)
                                  Text('الضابط المكلف: $officerName', style: const TextStyle(fontSize: 11.5, color: Color(0xFF22C55E))),
                                Text('القسم: ${s['department']} | المكان: ${s['incident_location'] ?? '-'}', style: const TextStyle(fontSize: 11.5, color: Colors.white70)),
                                const SizedBox(height: 3),
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: badgeColor.withOpacity(0.2),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(color: badgeColor.withOpacity(0.6)),
                                      ),
                                      child: Text(st, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: badgeColor)),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        statusStamp.isNotEmpty ? 'بصمة الإجراء: $statusStamp' : 'تاريخ الإدخال: ${s['created_at']}',
                                        style: const TextStyle(fontSize: 11, color: Color(0xFF38BDF8)),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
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
        ],
      ),
    );
  }

  Future<void> _shareCaseDetails(Map<String, dynamic> signal, List<Map<String, dynamic>> persons) async {
    final sb = StringBuffer();
    sb.writeln('📋 *بيانات قضية - إدارة المباحث العامة*');
    sb.writeln('• رقم الاستدلال: ${signal['signal_number']} (قضية ${signal['direction']})');
    sb.writeln('• القسم: ${signal['department']}');
    sb.writeln('• التصنيف: ${signal['main_category']} - ${signal['sub_category']}');
    sb.writeln('• موضوع القضية: ${signal['subject']}');
    if ((signal['assigned_officer_name'] ?? '').toString().isNotEmpty) {
      sb.writeln('• الضابط المكلف: ${signal['assigned_officer_name']}');
    }
    if ((signal['assignment_date'] ?? '').toString().isNotEmpty) {
      sb.writeln('• تاريخ التكليف: ${signal['assignment_date']}');
    }
    if ((signal['incident_date'] ?? '').toString().isNotEmpty) {
      sb.writeln('• تاريخ الواقعة: ${signal['incident_date']}');
    }
    if ((signal['incident_location'] ?? '').toString().isNotEmpty) {
      sb.writeln('• مكان الواقعة: ${signal['incident_location']}');
    }
    if ((signal['attached_exhibits'] ?? '').toString().isNotEmpty) {
      sb.writeln('• المبرزات المرفقة: ${signal['attached_exhibits']}');
    }
    sb.writeln('• الإجراء الحالي: ${signal['status']} (${signal['status_updated_at']})');
    if (persons.isNotEmpty) {
      sb.writeln('• الأشخاص المرتبطون بالقضية:');
      for (final pr in persons) {
        sb.writeln('  - ${pr['full_name']} (${pr['person_role']} | هوية: ${pr['person_id']})');
      }
    }
    _ignoreNextLifecycleLock = true;
    await Share.share(sb.toString());
  }

  Future<void> _openSignalDetails(Map<String, dynamic> signal) async {
    final db = ArchiveDbService.instance.db!;
    final uid = signal['signal_uid'].toString();
    final persons = await db.query('signal_persons', where: 'signal_uid = ?', whereArgs: [uid]);
    final atts = await db.query('attachments', where: 'signal_uid = ?', whereArgs: [uid]);
    var history = await db.query('signal_status_history', where: 'signal_uid = ?', whereArgs: [uid], orderBy: 'id DESC');
    String currentStatus = signal['status'].toString();
    final validStatuses = kSignalActionStatuses.contains(currentStatus)
        ? kSignalActionStatuses
        : [currentStatus, ...kSignalActionStatuses];

    if (!mounted) return;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF132638),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.9,
          builder: (_, scrollCtrl) => ListView(
            controller: scrollCtrl,
            padding: const EdgeInsets.all(18),
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: 'رجوع',
                    icon: const Icon(Icons.arrow_back, color: Color(0xFFFBBF24)),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                  Expanded(
                    child: Text('رقم الاستدلال: ${signal['signal_number']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Color(0xFF38BDF8))),
                  ),
                  IconButton(
                    tooltip: 'مشاركة بيانات القضية',
                    icon: const Icon(Icons.share, color: Color(0xFF22C55E)),
                    onPressed: () => _shareCaseDetails(signal, persons.map((e) => Map<String, dynamic>.from(e)).toList()),
                  ),
                  if (canDelete)
                    IconButton(
                      tooltip: 'حذف القضية',
                      icon: const Icon(Icons.delete_forever, color: Colors.redAccent),
                      onPressed: () async {
                        await db.delete('signals', where: 'signal_uid = ?', whereArgs: [uid]);
                        await db.delete('signal_persons', where: 'signal_uid = ?', whereArgs: [uid]);
                        await db.delete('attachments', where: 'signal_uid = ?', whereArgs: [uid]);
                        await db.delete('signal_status_history', where: 'signal_uid = ?', whereArgs: [uid]);
                        await ArchiveDbService.instance.logAudit(widget.currentUser['username'], widget.activeDepartment, 'حذف قضية', signal['signal_number']);
                        if (ctx.mounted) Navigator.pop(ctx);
                        _loadSignals();
                      },
                    ),
                ],
              ),
              const Divider(),
              if ((signal['main_category'] ?? '').toString().isNotEmpty) ...[
                Text('التصنيف الرئيسي: ${signal['main_category']}', style: const TextStyle(color: Color(0xFFFBBF24), fontWeight: FontWeight.bold)),
                Text('التصنيف الفرعي: ${signal['sub_category']}', style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold)),
              ],
              const SizedBox(height: 6),
              Text('موضوع القضية: ${signal['subject']}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              if ((signal['assigned_officer_name'] ?? '').toString().isNotEmpty)
                Text('الضابط المكلف: ${signal['assigned_officer_name']} (${signal['assigned_officer_id'] ?? ''})', style: const TextStyle(color: Color(0xFF22C55E), fontWeight: FontWeight.bold)),
              if ((signal['assignment_date'] ?? '').toString().isNotEmpty)
                Text('تاريخ التكليف: ${signal['assignment_date']}'),
              if ((signal['incident_date'] ?? '').toString().isNotEmpty)
                Text('تاريخ الواقعة: ${signal['incident_date']}'),
              if ((signal['incident_location'] ?? '').toString().isNotEmpty)
                Text('مكان الواقعة: ${signal['incident_location']}'),
              if ((signal['attached_exhibits'] ?? '').toString().isNotEmpty)
                Text('المبرزات المرفقة: ${signal['attached_exhibits']}', style: const TextStyle(color: Color(0xFFFBBF24))),
              Text('الجهة: ${signal['external_entity']} | القسم: ${signal['department']}'),
              Text('تاريخ الإدخال: ${signal['created_at']} | بواسطة: ${signal['created_by']}', style: const TextStyle(fontSize: 12, color: Colors.white60)),
              if ((signal['notes'] ?? '').toString().isNotEmpty) ...[
                const SizedBox(height: 6),
                Text('ملاحظات: ${signal['notes']}', style: const TextStyle(color: Colors.white70)),
              ],
              const SizedBox(height: 14),
              if (canEdit) ...[
                const Text('تحديث الإجراء / الحالة (يُسجّل ببصمة تاريخ ووقت تلقائية):', style: TextStyle(fontSize: 12.5, color: Color(0xFFFBBF24), fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                DropdownButtonFormField<String>(
                  value: currentStatus,
                  decoration: const InputDecoration(labelText: 'الإجراء / الحالة الحالية', border: OutlineInputBorder()),
                  items: validStatuses.map((s) => DropdownMenuItem(value: s, child: Text(s))).toList(),
                  onChanged: (v) async {
                    if (v == null || v == currentStatus) return;
                    final nowStr = DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now());
                    final actor = '${widget.currentUser['display_name']} (${widget.activeDepartment})';
                    await db.update(
                      'signals',
                      {'status': v, 'status_updated_at': nowStr, 'updated_at': nowStr},
                      where: 'signal_uid = ?',
                      whereArgs: [uid],
                    );
                    await ArchiveDbService.instance.recordSignalStatusAction(
                      signalUid: uid,
                      statusName: v,
                      performedBy: actor,
                      actionTime: nowStr,
                    );
                    final updatedHist = await db.query('signal_status_history', where: 'signal_uid = ?', whereArgs: [uid], orderBy: 'id DESC');
                    setSt(() {
                      currentStatus = v;
                      history = updatedHist;
                    });
                    _loadSignals();
                  },
                ),
              ],
              const SizedBox(height: 14),
              const Text('السجل الزمني للإجراءات وبصمات التاريخ:', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF38BDF8))),
              const SizedBox(height: 6),
              if (history.isEmpty)
                const Text('لا توجد حركات مسجلة في السجل الزمني بعد', style: TextStyle(color: Colors.white54, fontSize: 12))
              else
                ...history.map((h) => Card(
                      color: const Color(0xFF0A141E),
                      margin: const EdgeInsets.only(bottom: 6),
                      child: ListTile(
                        dense: true,
                        leading: const Icon(Icons.history_toggle_off, color: Color(0xFF22C55E)),
                        title: Text('${h['status_name']}', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF22C55E))),
                        subtitle: Text('بواسطة: ${h['performed_by']}', style: const TextStyle(fontSize: 11.5, color: Colors.white70)),
                        trailing: Text('${h['action_time']}', style: const TextStyle(fontSize: 11.5, color: Color(0xFFFBBF24), fontWeight: FontWeight.bold)),
                      ),
                    )),
              if (canTransfer) ...[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () async {
                    final dRows = await db.query('departments', orderBy: 'id ASC');
                    final depts = dRows.map((e) => e['name'].toString()).toList();
                    String target = signal['department'].toString();
                    if (!ctx.mounted) return;
                    await showDialog(
                      context: ctx,
                      builder: (dCtx) => AlertDialog(
                        backgroundColor: const Color(0xFF132638),
                        title: const Text('تحويل القضية لقسم آخر'),
                        content: DropdownButtonFormField<String>(
                          value: depts.contains(target) ? target : null,
                          items: depts.map((d) => DropdownMenuItem(value: d, child: Text(d))).toList(),
                          onChanged: (v) => target = v ?? target,
                        ),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(dCtx), child: const Text('إلغاء')),
                          ElevatedButton(
                            onPressed: () async {
                              await db.update('signals', {'department': target, 'updated_at': DateTime.now().toIso8601String()}, where: 'signal_uid = ?', whereArgs: [uid]);
                              if (dCtx.mounted) Navigator.pop(dCtx);
                            },
                            child: const Text('تنفيذ التحويل'),
                          ),
                        ],
                      ),
                    );
                    if (ctx.mounted) Navigator.pop(ctx);
                    _loadSignals();
                  },
                  icon: const Icon(Icons.swap_horiz),
                  label: const Text('تحويل القضية إلى قسم آخر'),
                ),
              ],
              const SizedBox(height: 14),
              const Text('الأشخاص المرتبطون بالقضية:', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFFBBF24))),
              if (persons.isEmpty)
                const Text('لا يوجد أشخاص مسجلون', style: TextStyle(color: Colors.white54))
              else
                ...persons.map((pr) => ListTile(
                      dense: true,
                      leading: const Icon(Icons.person_pin, color: Color(0xFF38BDF8)),
                      title: Text('${pr['full_name']} (${pr['person_role']})'),
                      subtitle: Text('هوية: ${pr['person_id']} | جوال: ${pr['mobile']} | ${pr['governorate']}'),
                    )),
              const SizedBox(height: 14),
              const Text('المرفقات المؤرشفة:', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFFBBF24))),
              if (atts.isEmpty)
                const Text('لا توجد مرفقات', style: TextStyle(color: Colors.white54))
              else
                ...atts.map((at) => Card(
                      color: const Color(0xFF0A141E),
                      child: ListTile(
                        leading: const Icon(Icons.insert_drive_file, color: Color(0xFF22C55E)),
                        title: Text(at['custom_name'].toString()),
                        subtitle: Text(p.basename(at['file_path'].toString()), style: const TextStyle(fontSize: 11)),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'مشاركة الملف',
                              icon: const Icon(Icons.share, color: Color(0xFF22C55E)),
                              onPressed: () {
                                _ignoreNextLifecycleLock = true;
                                Share.shareXFiles([XFile(at['file_path'].toString())], text: at['custom_name'].toString());
                              },
                            ),
                            IconButton(
                              tooltip: 'فتح الملف',
                              icon: const Icon(Icons.open_in_new, color: Color(0xFF38BDF8)),
                              onPressed: () {
                                _ignoreNextLifecycleLock = true;
                                OpenFilex.open(at['file_path'].toString());
                              },
                            ),
                          ],
                        ),
                      ),
                    )),
            ],
          ),
        ),
      ),
    );
  }
}

class NewSignalEntryPage extends StatefulWidget {
  final Map<String, dynamic> currentUser;
  final String activeDepartment;

  const NewSignalEntryPage({
    super.key,
    required this.currentUser,
    required this.activeDepartment,
  });

  @override
  State<NewSignalEntryPage> createState() => _NewSignalEntryPageState();
}

class _NewSignalEntryPageState extends State<NewSignalEntryPage> {
  final _numCtrl = TextEditingController();
  final _entityCtrl = TextEditingController();
  final _subjectCtrl = TextEditingController();
  final _locationCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _assignDateCtrl = TextEditingController();
  final _incidentDateCtrl = TextEditingController();
  final _customExhibitCtrl = TextEditingController();

  String _direction = 'وارد';
  late String _targetDept;
  List<String> _depts = [];
  List<String> _mainCategories = [];
  String _selectedMainCategory = '';
  List<String> _subCategories = [];
  String _selectedSubCategory = '';
  String _selectedActionStatus = kSignalActionStatuses.first;
  String _selectedEntity = kExternalEntities.first;
  String _selectedExhibit = kExhibitTypes.first;
  List<String> _roles = [];
  List<Map<String, dynamic>> _officers = [];
  Map<String, dynamic>? _selectedOfficer;

  final List<Map<String, String>> _addedPersons = [];
  final List<Map<String, String>> _stagedFiles = [];

  @override
  void initState() {
    super.initState();
    _targetDept = widget.activeDepartment == 'المدير العام' ? 'قسم العمليات' : widget.activeDepartment;
    _assignDateCtrl.text = DateFormat('yyyy-MM-dd').format(DateTime.now());
    _initLookups();
  }

  Future<void> _initLookups() async {
    final db = ArchiveDbService.instance.db!;
    final dRows = await db.query('departments', orderBy: 'id ASC');
    final mRows = await db.query('main_categories', orderBy: 'id ASC');
    final rRows = await db.query('person_roles', orderBy: 'id ASC');
    final oRows = await db.query('officers', orderBy: 'full_name ASC');

    final dList = dRows.map((e) => e['name'].toString()).toList();
    final mList = mRows.map((e) => e['name'].toString()).toList();
    final rList = rRows.map((e) => e['role_name'].toString()).toList();
    final oList = oRows.map((e) => Map<String, dynamic>.from(e)).toList();

    String firstMain = mList.isNotEmpty ? mList.first : '';
    List<String> sList = [];
    if (firstMain.isNotEmpty) {
      final sRows = await db.query('sub_categories', where: 'main_category = ?', whereArgs: [firstMain], orderBy: 'id ASC');
      sList = sRows.map((e) => e['sub_name'].toString()).toList();
    }

    if (!mounted) return;
    setState(() {
      _depts = dList;
      if (!_depts.contains(_targetDept) && _depts.isNotEmpty) _targetDept = _depts.first;
      _mainCategories = mList;
      _selectedMainCategory = firstMain;
      _subCategories = sList;
      _selectedSubCategory = _subCategories.isNotEmpty ? _subCategories.first : '';
      _roles = rList;
      _officers = oList;
    });
  }

  Future<void> _importOfficersDirect() async {
    _ignoreNextLifecycleLock = true;
    final pick = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx', 'xls']);
    if (pick == null || pick.files.single.path == null) {
      _ignoreNextLifecycleLock = false;
      return;
    }
    final res = await ArchiveDbService.instance.importOfficersExcel(pick.files.single.path!);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: res['ok'] == true ? const Color(0xFF16A34A) : Colors.redAccent,
        content: Text(res['message'].toString()),
      ),
    );
    await _initLookups();
  }

  Future<void> _pickDateField(TextEditingController ctrl) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null) {
      setState(() => ctrl.text = DateFormat('yyyy-MM-dd').format(picked));
    }
  }

  Future<void> _onMainCategoryChanged(String? newMain) async {
    if (newMain == null) return;
    final db = ArchiveDbService.instance.db!;
    final sRows = await db.query('sub_categories', where: 'main_category = ?', whereArgs: [newMain], orderBy: 'id ASC');
    final sList = sRows.map((e) => e['sub_name'].toString()).toList();
    if (!mounted) return;
    setState(() {
      _selectedMainCategory = newMain;
      _subCategories = sList;
      _selectedSubCategory = _subCategories.isNotEmpty ? _subCategories.first : '';
    });
  }
  Future<void> _addPersonDialog() async {
    final searchCtrl = TextEditingController();
    final idCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final govCtrl = TextEditingController();
    final mobCtrl = TextEditingController();
    String role = _roles.isNotEmpty ? _roles.first : 'مشتبه به';
    List<Map<String, dynamic>> searchResults = [];
    bool searching = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          backgroundColor: const Color(0xFF132638),
          title: const Text('ربط أشخاص بالقضية والسجل المدني', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 16)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: searchCtrl,
                        decoration: const InputDecoration(
                          labelText: 'بحث بالاسم أو رقم الهوية',
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'بحث في السجل المدني',
                      icon: searching
                          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.person_search, color: Color(0xFFFBBF24), size: 28),
                      onPressed: () async {
                        if (searchCtrl.text.trim().isEmpty) return;
                        setSt(() => searching = true);
                        final res = await ArchiveDbService.instance.searchPersonsInCivilRegistry(searchCtrl.text.trim());
                        setSt(() {
                          searching = false;
                          searchResults = res;
                        });
                        if (res.isEmpty && ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            const SnackBar(content: Text('لا توجد نتائج مطابقة؛ تأكد من ربط aids.db أو أدخل البيانات يدوياً')),
                          );
                        }
                      },
                    ),
                  ],
                ),
                if (searchResults.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    constraints: const BoxConstraints(maxHeight: 160),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0A141E),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFF38BDF8)),
                    ),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: searchResults.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final item = searchResults[i];
                        return ListTile(
                          dense: true,
                          title: Text(item['full_name'].toString(), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: Color(0xFF22C55E))),
                          subtitle: Text('هوية: ${item['id']} | ${item['governorate']} | الأم: ${item['mother_name']}', style: const TextStyle(fontSize: 11)),
                          onTap: () {
                            setSt(() {
                              idCtrl.text = item['id'].toString();
                              nameCtrl.text = item['full_name'].toString();
                              govCtrl.text = item['governorate'].toString();
                              mobCtrl.text = item['mobile'].toString();
                              searchResults = [];
                            });
                          },
                        );
                      },
                    ),
                  ),
                ],
                const Divider(height: 18),
                TextField(
                  controller: idCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'رقم الهوية'),
                ),
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'الاسم الكامل')),
                TextField(controller: govCtrl, decoration: const InputDecoration(labelText: 'المحافظة / السكن')),
                TextField(controller: mobCtrl, decoration: const InputDecoration(labelText: 'رقم الجوال')),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: role,
                  decoration: const InputDecoration(labelText: 'صفة الشخص في القضية'),
                  items: _roles.map((r) => DropdownMenuItem(value: r, child: Text(r))).toList(),
                  onChanged: (v) => setSt(() => role = v ?? role),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: () {
                if (nameCtrl.text.trim().isEmpty) return;
                setState(() {
                  _addedPersons.add({
                    'person_id': idCtrl.text.trim(),
                    'full_name': nameCtrl.text.trim(),
                    'governorate': govCtrl.text.trim(),
                    'mobile': mobCtrl.text.trim(),
                    'person_role': role,
                  });
                });
                Navigator.pop(ctx);
              },
              child: const Text('إضافة للقضية'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _attachFromCameraOrFile({required bool useCamera}) async {
    _ignoreNextLifecycleLock = true;
    String? srcPath;

    if (useCamera) {
      final picker = ImagePicker();
      final photo = await picker.pickImage(source: ImageSource.camera, imageQuality: 85);
      if (photo == null) {
        _ignoreNextLifecycleLock = false;
        return;
      }
      srcPath = photo.path;
    } else {
      final res = await FilePicker.platform.pickFiles(type: FileType.any);
      if (res == null || res.files.single.path == null) {
        _ignoreNextLifecycleLock = false;
        return;
      }
      srcPath = res.files.single.path!;
    }

    if (!mounted) return;
    final defaultTitle = useCamera
        ? 'صورة_كاميرا_${DateFormat('HHmmss').format(DateTime.now())}'
        : p.basenameWithoutExtension(srcPath);
    final titleCtrl = TextEditingController(text: defaultTitle);

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF132638),
        title: const Text('تسمية الملف المرفق قبل الأرشفة', style: TextStyle(color: Color(0xFFFBBF24), fontSize: 16)),
        content: TextField(
          controller: titleCtrl,
          decoration: const InputDecoration(labelText: 'اكتب الاسم الوصفي للملف (مثال: إفادة، صورة هوية، محضر)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('اعتماد الاسم')),
        ],
      ),
    );

    if (ok == true) {
      setState(() {
        _stagedFiles.add({
          'custom_name': titleCtrl.text.trim().isEmpty ? defaultTitle : titleCtrl.text.trim(),
          'source_path': srcPath!,
        });
      });
    }
  }

  Future<void> _saveFullSignal() async {
    if (_numCtrl.text.trim().isEmpty || _subjectCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('يرجى تعبئة رقم الاستدلال وموضوع القضية على الأقل')));
      return;
    }

    final db = ArchiveDbService.instance.db!;
    final uid = 'SIG_${DateTime.now().millisecondsSinceEpoch}';
    final nowStr = DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now());
    final dueStr = DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now().add(const Duration(hours: 72)));
    final actor = '${widget.currentUser['display_name']} ($_targetDept)';

    final folder = await ArchiveDbService.instance.createSignalArchiveFolder(
      _targetDept,
      '${_numCtrl.text.trim()}_${_subjectCtrl.text.trim()}',
    );

    final canClassify = (widget.currentUser['can_classify'] as int? ?? 1) == 1;
    final subOrTask = canClassify ? (_selectedSubCategory.isNotEmpty ? _selectedSubCategory : 'عام') : 'عام';
    await db.insert('signals', {
      'signal_uid': uid,
      'signal_number': _numCtrl.text.trim(),
      'direction': _direction,
      'department': _targetDept,
      'main_category': canClassify ? _selectedMainCategory : 'إداري',

      'sub_category': subOrTask,
      'task_type': subOrTask,
      'external_entity': _selectedEntity == 'أخرى' ? (_entityCtrl.text.trim().isEmpty ? 'أخرى' : _entityCtrl.text.trim()) : _selectedEntity,
      'subject': _subjectCtrl.text.trim(),
      'status': _selectedActionStatus,
      'status_updated_at': nowStr,
      'assignment_date': _assignDateCtrl.text.trim(),
      'incident_date': _incidentDateCtrl.text.trim(),
      'incident_location': _locationCtrl.text.trim(),
      'attached_exhibits': (_selectedExhibit == 'مبرزات ومضبوطات أخرى' && _customExhibitCtrl.text.trim().isNotEmpty) ? _customExhibitCtrl.text.trim() : _selectedExhibit,
      'assigned_officer_name': _selectedOfficer == null ? '' : '${_selectedOfficer!['full_name']} (${_selectedOfficer!['workplace'] ?? ''})',
      'assigned_officer_id': _selectedOfficer?['officer_id']?.toString() ?? '',
      'due_date': dueStr,
      'notes': _notesCtrl.text.trim(),
      'folder_path': folder.path,
      'created_by': widget.currentUser['username'],
      'created_at': nowStr,
      'updated_at': nowStr,
    });

    await ArchiveDbService.instance.recordSignalStatusAction(
      signalUid: uid,
      statusName: _selectedActionStatus,
      performedBy: actor,
      actionTime: nowStr,
      notes: 'إدخال أولي للقضية',
    );

    for (final pr in _addedPersons) {
      await db.insert('signal_persons', {
        'signal_uid': uid,
        ...pr,
      });
    }

    for (final st in _stagedFiles) {
      final src = File(st['source_path']!);
      if (await src.exists()) {
        final ext = p.extension(src.path);
        final safeCustom = st['custom_name']!.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
        final destPath = p.join(folder.path, '$safeCustom$ext');
        await src.copy(destPath);
        await db.insert('attachments', {
          'signal_uid': uid,
          'custom_name': st['custom_name']!,
          'file_path': destPath,
          'created_at': nowStr,
        });
      }
    }

    await ArchiveDbService.instance.logAudit(
      widget.currentUser['username'],
      _targetDept,
      'إدخال قضية',
      '${_numCtrl.text.trim()} | $_selectedMainCategory -> $subOrTask ($_selectedActionStatus)',
    );

    if (!mounted) return;
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final isAdmin = widget.currentUser['role_level'] == 'admin';

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF112233),
        leading: IconButton(
          tooltip: 'رجوع بدون حفظ',
          icon: const Icon(Icons.arrow_back, color: Color(0xFFFBBF24)),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('إدخال قضية وأرشفة ملفات', style: TextStyle(fontSize: 16, color: Color(0xFF38BDF8))),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'وارد', icon: Icon(Icons.call_received), label: Text('قضية واردة')),
                ButtonSegment(value: 'صادر', icon: Icon(Icons.call_made), label: Text('قضية صادرة')),
              ],
              selected: {_direction},
              onSelectionChanged: (s) => setState(() => _direction = s.first),
            ),
            const SizedBox(height: 12),
            if (isAdmin) ...[
              DropdownButtonFormField<String>(
                value: _depts.contains(_targetDept) ? _targetDept : null,
                decoration: const InputDecoration(labelText: 'القسم المختص', border: OutlineInputBorder()),
                items: _depts.map((d) => DropdownMenuItem(value: d, child: Text(d))).toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _targetDept = v);
                },
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: _numCtrl,
              decoration: const InputDecoration(labelText: 'رقم الاستدلال / الملف *', border: OutlineInputBorder()),
            ),
            if ((widget.currentUser['can_classify'] as int? ?? 1) == 1) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _mainCategories.contains(_selectedMainCategory) ? _selectedMainCategory : null,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'التصنيف الرئيسي (العنوان الأول) *',
                prefixIcon: Icon(Icons.category, color: Color(0xFFFBBF24)),
                border: OutlineInputBorder(),
              ),
              items: _mainCategories.map((m) => DropdownMenuItem(value: m, child: Text(m, overflow: TextOverflow.ellipsis))).toList(),
              onChanged: _onMainCategoryChanged,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _subCategories.contains(_selectedSubCategory) ? _selectedSubCategory : null,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'التصنيف الفرعي *',
                prefixIcon: Icon(Icons.subdirectory_arrow_left, color: Color(0xFF38BDF8)),
                border: OutlineInputBorder(),
              ),
              items: _subCategories.map((s) => DropdownMenuItem(value: s, child: Text(s, overflow: TextOverflow.ellipsis))).toList(),
              onChanged: (v) {
                if (v != null) setState(() => _selectedSubCategory = v);
              },
            ),
              ],
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _selectedActionStatus,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'الإجراء / الحالة (تُسجّل ببصمة التاريخ والوقت تلقائياً) *',
                prefixIcon: Icon(Icons.rule_folder, color: Color(0xFF22C55E)),
                border: OutlineInputBorder(),
              ),
              items: kSignalActionStatuses.map((st) => DropdownMenuItem(value: st, child: Text(st))).toList(),
              onChanged: (v) {
                if (v != null) setState(() => _selectedActionStatus = v);
              },
            ),
            const SizedBox(height: 12),
            // الضابط المكلف + زر ربط مستند Excel (بيانات الضباط)
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<Map<String, dynamic>>(
                    value: _selectedOfficer,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'اسم الضابط المكلف',
                      prefixIcon: Icon(Icons.military_tech, color: Color(0xFFFBBF24)),
                      border: OutlineInputBorder(),
                    ),
                    items: _officers
                        .map((of) => DropdownMenuItem<Map<String, dynamic>>(
                              value: of,
                              child: Text('${of['full_name']} — ${of['workplace'] ?? ''}', overflow: TextOverflow.ellipsis),
                            ))
                        .toList(),
                    onChanged: (v) => setState(() => _selectedOfficer = v),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton.filled(
                  tooltip: 'ربط مستند إكسل (بيانات الضباط)',
                  style: IconButton.styleFrom(backgroundColor: const Color(0xFF0284C7)),
                  onPressed: _importOfficersDirect,
                  icon: const Icon(Icons.upload_file, color: Colors.white),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _assignDateCtrl,
                    readOnly: true,
                    onTap: () => _pickDateField(_assignDateCtrl),
                    decoration: const InputDecoration(
                      labelText: 'تاريخ التكليف',
                      prefixIcon: Icon(Icons.event_available, color: Color(0xFF38BDF8)),
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _incidentDateCtrl,
                    readOnly: true,
                    onTap: () => _pickDateField(_incidentDateCtrl),
                    decoration: const InputDecoration(
                      labelText: 'تاريخ الواقعة',
                      prefixIcon: Icon(Icons.event, color: Color(0xFFFBBF24)),
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _locationCtrl,
              decoration: const InputDecoration(
                labelText: 'مكان الواقعة',
                prefixIcon: Icon(Icons.location_on, color: Colors.redAccent),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _selectedExhibit,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'المبرزات المرفقة / المضبوطات',
                prefixIcon: Icon(Icons.inventory_2, color: Color(0xFF22C55E)),
                border: OutlineInputBorder(),
              ),
              items: kExhibitTypes.map((ex) => DropdownMenuItem(value: ex, child: Text(ex))).toList(),
              onChanged: (v) {
                if (v != null) setState(() => _selectedExhibit = v);
              },
            ),
            if (_selectedExhibit == 'مبرزات ومضبوطات أخرى') ...[
              const SizedBox(height: 8),
              TextField(
                controller: _customExhibitCtrl,
                decoration: const InputDecoration(
                  labelText: 'اكتب اسم / وصف المبرز غير المدرج في القائمة *',
                  prefixIcon: Icon(Icons.edit_note, color: Color(0xFFFBBF24)),
                  border: OutlineInputBorder(),
                ),
              ),
            ],
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _selectedEntity,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'الجهة المرسلة / المستقبلة',
                prefixIcon: Icon(Icons.account_balance, color: Color(0xFF38BDF8)),
                border: OutlineInputBorder(),
              ),
              items: kExternalEntities.map((ent) => DropdownMenuItem(value: ent, child: Text(ent))).toList(),
              onChanged: (v) {
                if (v != null) setState(() => _selectedEntity = v);
              },
            ),
            if (_selectedEntity == 'أخرى') ...[
              const SizedBox(height: 8),
              TextField(
                controller: _entityCtrl,
                decoration: const InputDecoration(
                  labelText: 'اكتب اسم الجهة المرسلة / المستقبلة *',
                  prefixIcon: Icon(Icons.edit, color: Color(0xFFFBBF24)),
                  border: OutlineInputBorder(),
                ),
              ),
            ],

            const SizedBox(height: 12),
            TextField(
              controller: _subjectCtrl,
              decoration: const InputDecoration(labelText: 'موضوع القضية باختصار *', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _notesCtrl,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'ملاحظات وتفاصيل المتابعة', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _addPersonDialog,
              icon: const Icon(Icons.person_add, color: Color(0xFF38BDF8)),
              label: Text('ربط أشخاص بالقضية (${_addedPersons.length})'),
            ),
            ..._addedPersons.map((pr) => ListTile(
                  dense: true,
                  title: Text('${pr['full_name']} (${pr['person_role']})'),
                  subtitle: Text('هوية: ${pr['person_id']}'),
                  trailing: IconButton(
                    icon: const Icon(Icons.close, color: Colors.redAccent),
                    onPressed: () => setState(() => _addedPersons.remove(pr)),
                  ),
                )),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _attachFromCameraOrFile(useCamera: true),
                    icon: const Icon(Icons.camera_alt, color: Color(0xFF22C55E)),
                    label: const Text('تصوير بالكاميرا'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _attachFromCameraOrFile(useCamera: false),
                    icon: const Icon(Icons.attach_file, color: Color(0xFFFBBF24)),
                    label: Text('إرفاق ملف (${_stagedFiles.length})'),
                  ),
                ),
              ],
            ),
            ..._stagedFiles.map((st) => ListTile(
                  dense: true,
                  title: Text(st['custom_name']!),
                  subtitle: Text(p.basename(st['source_path']!)),
                  trailing: IconButton(
                    icon: const Icon(Icons.close, color: Colors.redAccent),
                    onPressed: () => setState(() => _stagedFiles.remove(st)),
                  ),
                )),
            const SizedBox(height: 22),
            SizedBox(
              height: 50,
              child: ElevatedButton.icon(
                onPressed: _saveFullSignal,
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white),
                icon: const Icon(Icons.save),
                label: const Text('حفظ وأرشفة القضية وبصمة الإجراء', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
