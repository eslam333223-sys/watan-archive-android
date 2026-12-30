import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:shared_preferences/shared_preferences.dart';

const String _kMasterSalt = 'WATAN_ARCHIVE_MABAHETH_SECRET_2026_#99';

String sha256Text(String input) {
  return sha256.convert(utf8.encode(input.trim())).toString();
}

class LicenseAndSecurityManager {
  static const String _prefLicenseKey = 'watan_license_key_v2';
  static const String _prefActivatedAt = 'watan_activated_at_v2';
  static const String _prefLastSeenTime = 'watan_last_seen_time_v2';

  static Future<String> getDeviceFingerprintCode() async {
    final info = DeviceInfoPlugin();
    String rawId = 'UNKNOWN_DEVICE';
    if (Platform.isAndroid) {
      final android = await info.androidInfo;
      rawId = '${android.id}_${android.brand}_${android.model}_${android.hardware}_${android.fingerprint}';
    } else if (Platform.isWindows) {
      final win = await info.windowsInfo;
      rawId = '${win.deviceId}_${win.computerName}';
    }
    final digest = sha256.convert(utf8.encode('$_kMasterSalt|$rawId')).toString().toUpperCase();
    return 'MA-${digest.substring(0, 4)}-${digest.substring(4, 8)}-${digest.substring(8, 12)}';
  }

  /// توليد مفتاح متطابق 100% مع أداة البايثون: WTN-{period}-{sig0:4}-{sig4:8}-{sig8:12}
  static String generateActivationKeyWithPeriod(String deviceCode, String periodCode) {
    final cleanCode = deviceCode.trim().toUpperCase();
    final cleanPeriod = periodCode.trim().toUpperCase();
    final raw = '$cleanCode|$cleanPeriod|$_kMasterSalt';
    final sig = sha256.convert(utf8.encode(raw)).toString().toUpperCase().substring(0, 12);
    return 'WTN-$cleanPeriod-${sig.substring(0, 4)}-${sig.substring(4, 8)}-${sig.substring(8, 12)}';
  }

  /// دالة متوافقة مع شاشة المدير داخل التطبيق (تحوّل عدد الأيام إلى periodCode)
  static String generateActivationKey(String deviceCode, int validDays) {
    final periodCode = validDays == 0 ? 'PERM' : validDays.toString();
    return generateActivationKeyWithPeriod(deviceCode, periodCode);
  }

  static int? _periodToMilliseconds(String periodCode) {
    if (periodCode == 'PERM') return 0; // دائم
    if (periodCode == '48H') return 48 * 60 * 60 * 1000;
    final days = int.tryParse(periodCode);
    if (days != null && days > 0) {
      return days * 24 * 60 * 60 * 1000;
    }
    return null;
  }

  static Future<bool> activateWithKey(String inputKey) async {
    final cleanKey = inputKey.trim().toUpperCase();
    final parts = cleanKey.split('-');
    if (parts.length != 5 || parts[0] != 'WTN') return false;

    final periodCode = parts[1];
    if (_periodToMilliseconds(periodCode) == null) return false;

    final deviceCode = await getDeviceFingerprintCode();
    final expected = generateActivationKeyWithPeriod(deviceCode, periodCode);
    if (cleanKey != expected) return false;

    final prefs = await SharedPreferences.getInstance();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    await prefs.setString(_prefLicenseKey, cleanKey);
    await prefs.setInt(_prefActivatedAt, nowMs);
    await prefs.setInt(_prefLastSeenTime, nowMs);
    return true;
  }

  static Future<Map<String, dynamic>> verifyLicenseStatus() async {
    final prefs = await SharedPreferences.getInstance();
    final savedKey = prefs.getString(_prefLicenseKey);
    final activatedAt = prefs.getInt(_prefActivatedAt) ?? 0;
    final lastSeen = prefs.getInt(_prefLastSeenTime) ?? 0;

    if (savedKey == null || activatedAt == 0) {
      return {'valid': false, 'reason': 'البرنامج غير مفعّل على هذا الجهاز.'};
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (nowMs + (3600 * 1000) < lastSeen) {
      return {'valid': false, 'reason': 'تم اكتشاف تلاعب بتاريخ ووقت الجهاز! يرجى ضبط الساعة ثم إعادة التفعيل.'};
    }
    await prefs.setInt(_prefLastSeenTime, nowMs);

    final parts = savedKey.split('-');
    if (parts.length != 5 || parts[0] != 'WTN') {
      return {'valid': false, 'reason': 'مفتاح تفعيل تالف.'};
    }

    final periodCode = parts[1];
    final durationMs = _periodToMilliseconds(periodCode);
    if (durationMs == null) return {'valid': false, 'reason': 'مدة ترخيص غير صالحة.'};

    final deviceCode = await getDeviceFingerprintCode();
    if (generateActivationKeyWithPeriod(deviceCode, periodCode) != savedKey) {
      return {'valid': false, 'reason': 'نسخة غير مصرحة: بصمة الجهاز لا تطابق الترخيص!'};
    }

    if (durationMs == 0) {
      return {'valid': true, 'daysLeft': 99999, 'permanent': true};
    }

    final expiryMs = activatedAt + durationMs;
    if (nowMs > expiryMs) {
      return {'valid': false, 'reason': 'انتهت مدة ترخيص البرنامج. يرجى التواصل مع الإدارة لتجديد المفتاح.'};
    }

    final left = ((expiryMs - nowMs) / (24 * 60 * 60 * 1000)).ceil();
    return {'valid': true, 'daysLeft': left, 'permanent': false};
  }

  static enc.Encrypter _buildEncrypter(String password) {
    final keyBytes = sha256.convert(utf8.encode('$_kMasterSalt|AES|$password')).bytes;
    final key = enc.Key(Uint8List.fromList(keyBytes));
    return enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
  }

  static Uint8List encryptBytes(Uint8List plainBytes, String password) {
    final iv = enc.IV.fromSecureRandom(16);
    final encrypter = _buildEncrypter(password);
    final encrypted = encrypter.encryptBytes(plainBytes, iv: iv);
    final out = BytesBuilder();
    out.add(iv.bytes);
    out.add(encrypted.bytes);
    return out.toBytes();
  }

  static Uint8List decryptBytes(Uint8List cipherBytes, String password) {
    final iv = enc.IV(cipherBytes.sublist(0, 16));
    final body = cipherBytes.sublist(16);
    final encrypter = _buildEncrypter(password);
    return Uint8List.fromList(encrypter.decryptBytes(enc.Encrypted(body), iv: iv));
  }
}
class LicenseSecurityService {
  LicenseSecurityService._();
  static final LicenseSecurityService instance = LicenseSecurityService._();

  String deviceFingerprint = '';

  Future<void> init() async {
    deviceFingerprint = await LicenseAndSecurityManager.getDeviceFingerprintCode();
  }

  Future<Map<String, dynamic>> checkLicenseStatus() async {
    final res = await LicenseAndSecurityManager.verifyLicenseStatus();
    return {
      'valid': res['valid'] == true,
      'message': (res['reason'] ?? '').toString(),
    };
  }

  Future<Map<String, dynamic>> activateLicenseKey(String key) async {
    final ok = await LicenseAndSecurityManager.activateWithKey(key);
    return {
      'ok': ok,
      'message': ok ? 'تم التفعيل بنجاح' : 'مفتاح التفعيل غير صحيح أو لا يطابق بصمة الجهاز',
    };
  }

  Future<void> encryptFileToDestination(String srcPath, String destPath) async {
    final plain = await File(srcPath).readAsBytes();
    final encBytes = LicenseAndSecurityManager.encryptBytes(plain, _kMasterSalt);
    await File(destPath).writeAsBytes(encBytes, flush: true);
  }

  Future<void> decryptFileToTemp(String encPath, String outPath) async {
    final cipher = await File(encPath).readAsBytes();
    final plainBytes = LicenseAndSecurityManager.decryptBytes(cipher, _kMasterSalt);
    await File(outPath).writeAsBytes(plainBytes, flush: true);
  }
}
