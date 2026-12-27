import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String kLicenseSecretSalt = 'WATAN_ARCHIVE_MABAHETH_SECRET_2026_#99';
const String kDbLockMagicHeader = 'MA_LOCKED_DB_V1';

String sha256Text(String input) {
  return sha256.convert(utf8.encode(input)).toString();
}

class LicenseAndSecurityManager {
  static String _cachedDeviceCode = '';

  static Future<String> getDeviceCode() async {
    if (_cachedDeviceCode.isNotEmpty) return _cachedDeviceCode;
    final prefs = await SharedPreferences.getInstance();
    String? saved = prefs.getString('watan_device_hw_id');
    if (saved != null && saved.startsWith('MA-')) {
      _cachedDeviceCode = saved;
      return saved;
    }

    String rawId = 'UNKNOWN_DEVICE';
    try {
      final info = DeviceInfoPlugin();
      if (Platform.isAndroid) {
        final android = await info.androidInfo;
        rawId = '${android.id}_${android.brand}_${android.model}_${android.fingerprint}';
      } else if (Platform.isWindows) {
        final win = await info.windowsInfo;
        rawId = '${win.deviceId}_${win.computerName}_${win.numberOfCores}';
      }
    } catch (_) {}

    final hash = sha256Text('$rawId|$kLicenseSecretSalt').toUpperCase();
    final code = 'MA-${hash.substring(0, 4)}-${hash.substring(4, 8)}-${hash.substring(8, 12)}';
    await prefs.setString('watan_device_hw_id', code);
    _cachedDeviceCode = code;
    return code;
  }

  /// توليد مفتاح تفعيل لجهاز معين وصلاحية محددة بالأيام (0 = دائم)
  static String generateActivationKey(String deviceCode, int validDays) {
    final cleanCode = deviceCode.trim().toUpperCase();
    final daysStr = validDays <= 0 ? 'PERM' : validDays.toString();
    final sig = sha256Text('$cleanCode|$daysStr|$kLicenseSecretSalt').toUpperCase().substring(0, 12);
    return 'WTN-$daysStr-${sig.substring(0, 4)}-${sig.substring(4, 8)}-${sig.substring(8, 12)}';
  }

  static Future<Map<String, dynamic>> checkLicenseStatus() async {
    final prefs = await SharedPreferences.getInstance();
    final deviceCode = await getDeviceCode();
    final savedKey = prefs.getString('watan_activation_key') ?? '';
    final expiryStr = prefs.getString('watan_license_expiry') ?? '';
    final lastSeenStr = prefs.getString('watan_last_seen_utc') ?? '';

    final nowUtc = DateTime.now().toUtc();
    if (lastSeenStr.isNotEmpty) {
      final lastSeen = DateTime.tryParse(lastSeenStr);
      if (lastSeen != null && nowUtc.isBefore(lastSeen.subtract(const Duration(minutes: 10)))) {
        return {'valid': false, 'reason': 'تم اكتشاف تلاعب في تاريخ وساعة الجهاز! يرجى ضبط الوقت الصحيح.'};
      }
    }
    await prefs.setString('watan_last_seen_utc', nowUtc.toIso8601String());

    if (savedKey.isEmpty) {
      return {'valid': false, 'reason': 'التطبيق غير مفعّل على هذا الجهاز.'};
    }

    final parts = savedKey.split('-');
    if (parts.length != 5 || parts[0] != 'WTN') {
      return {'valid': false, 'reason': 'مفتاح التفعيل غير صالح.'};
    }

    final daysPart = parts[1];
    final validDays = daysPart == 'PERM' ? 0 : (int.tryParse(daysPart) ?? -1);
    if (validDays < 0) {
      return {'valid': false, 'reason': 'صيغة مدة الصلاحية غير صحيحة.'};
    }

    final expectedKey = generateActivationKey(deviceCode, validDays);
    if (savedKey != expectedKey) {
      return {'valid': false, 'reason': 'مفتاح التفعيل لا يطابق بصمة هذا الجهاز!'};
    }

    if (validDays == 0) {
      return {'valid': true, 'remaining': 'دائم (مدى الحياة)'};
    }

    final expiry = DateTime.tryParse(expiryStr);
    if (expiry == null || nowUtc.isAfter(expiry)) {
      return {'valid': false, 'reason': 'انتهت مدة صلاحية الترخيص! تواصل مع المدير العام للتجديد.'};
    }

    final remDays = expiry.difference(nowUtc).inDays + 1;
    return {'valid': true, 'remaining': '$remDays يوم'};
  }

  static Future<bool> activateWithKey(String inputKey) async {
    final cleanKey = inputKey.trim().toUpperCase();
    final deviceCode = await getDeviceCode();
    final parts = cleanKey.split('-');
    if (parts.length != 5 || parts[0] != 'WTN') return false;

    final daysPart = parts[1];
    final validDays = daysPart == 'PERM' ? 0 : (int.tryParse(daysPart) ?? -1);
    if (validDays < 0) return false;

    if (cleanKey != generateActivationKey(deviceCode, validDays)) return false;

    final prefs = await SharedPreferences.getInstance();
    final nowUtc = DateTime.now().toUtc();
    await prefs.setString('watan_activation_key', cleanKey);
    await prefs.setString('watan_last_seen_utc', nowUtc.toIso8601String());
    if (validDays == 0) {
      await prefs.setString('watan_license_expiry', 'PERMANENT');
    } else {
      final exp = nowUtc.add(Duration(days: validDays));
      await prefs.setString('watan_license_expiry', exp.toIso8601String());
    }
    return true;
  }

  /// فحص وتشفير/فك تشفير أول 4096 بايت من قاعدة السجل المدني لحماية الملكية
  static Future<bool> isCivilDbLocked(String dbPath) async {
    try {
      final f = File(dbPath);
      if (!await f.exists() || await f.length() < 32) return false;
      final raf = await f.open(mode: FileMode.read);
      final head = await raf.read(kDbLockMagicHeader.length);
      await raf.close();
      return utf8.decode(head, allowMalformed: true) == kDbLockMagicHeader;
    } catch (_) {
      return false;
    }
  }

  static Future<void> toggleCivilDbLock(String dbPath, {required bool lock}) async {
    final f = File(dbPath);
    if (!await f.exists()) return;
    final currentlyLocked = await isCivilDbLocked(dbPath);
    if (lock && currentlyLocked) return;
    if (!lock && !currentlyLocked) return;

    final keyBytes = utf8.encode(kLicenseSecretSalt);
    final raf = await f.open(mode: FileMode.append);
    await raf.setPosition(0);
    const int blockSize = 4096;
    final len = await f.length();
    final readLen = len < blockSize ? len : blockSize;
    final buf = Uint8List.fromList(await raf.read(readLen));

    for (int i = 0; i < buf.length; i++) {
      buf[i] = buf[i] ^ keyBytes[i % keyBytes.length];
    }

    await raf.setPosition(0);
    await raf.writeFrom(buf);
    await raf.flush();
    await raf.close();
  }
}

class LicenseActivationScreen extends StatefulWidget {
  final Widget child;
  const LicenseActivationScreen({super.key, required this.child});

  @override
  State<LicenseActivationScreen> createState() => _LicenseActivationScreenState();
}

class _LicenseActivationScreenState extends State<LicenseActivationScreen> {
  bool _loading = true;
  bool _isValid = false;
  String _deviceCode = '';
  String _statusMsg = '';
  final _keyCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _verify();
  }

  Future<void> _verify() async {
    final code = await LicenseAndSecurityManager.getDeviceCode();
    final res = await LicenseAndSecurityManager.checkLicenseStatus();
    if (!mounted) return;
    setState(() {
      _deviceCode = code;
      _isValid = res['valid'] == true;
      _statusMsg = (res['reason'] ?? '').toString();
      _loading = false;
    });
  }

  Future<void> _submitKey() async {
    final ok = await LicenseAndSecurityManager.activateWithKey(_keyCtrl.text);
    if (!mounted) return;
    if (ok) {
      await _verify();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(backgroundColor: Colors.redAccent, content: Text('مفتاح التفعيل غير صحيح لهذا الجهاز!')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_isValid) return widget.child;

    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Card(
            color: const Color(0xFF1E293B),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.verified_user, size: 56, color: Color(0xFFFBBF24)),
                  const SizedBox(height: 10),
                  const Text('إدارة المباحث العامة', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFFFBBF24))),
                  const Text('وطن للأرشيف الإلكتروني', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Color(0xFF38BDF8))),
                  const SizedBox(height: 12),
                  Text(_statusMsg, textAlign: TextAlign.center, style: const TextStyle(color: Colors.redAccent, fontSize: 13)),
                  const SizedBox(height: 16),
                  const Text('كود الجهاز (أرسله للمدير العام للحصول على مفتاح التفعيل):', style: TextStyle(fontSize: 12, color: Colors.white70)),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFF38BDF8)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SelectableText(_deviceCode, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Color(0xFF22C55E), letterSpacing: 1.2)),
                        const SizedBox(width: 8),
                        IconButton(
                          icon: const Icon(Icons.copy, color: Color(0xFF38BDF8), size: 20),
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: _deviceCode));
                            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم نسخ كود الجهاز')));
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _keyCtrl,
                    textAlign: TextAlign.center,
                    decoration: InputDecoration(
                      labelText: 'أدخل مفتاح التفعيل (WTN-...)',
                      filled: true,
                      fillColor: const Color(0xFF0F172A),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: ElevatedButton.icon(
                      onPressed: _submitKey,
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white),
                      icon: const Icon(Icons.vpn_key),
                      label: const Text('تفعيل البرنامج الآن', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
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
