import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:shared_preferences/shared_preferences.dart';

const String _kMasterSalt = 'WATAN_MABAHITH_GAZA_2026_SEC_#9910';

String sha256Text(String input) {
  return sha256.convert(utf8.encode(input.trim())).toString();
}

class LicenseAndSecurityManager {
  static const String _prefLicenseKey = 'watan_license_key_v1';
  static const String _prefActivatedAt = 'watan_activated_at_v1';
  static const String _prefLastSeenTime = 'watan_last_seen_time_v1';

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

  static String generateActivationKey(String deviceCode, int validDays) {
    final cleanCode = deviceCode.trim().toUpperCase();
    final payload = '$cleanCode|$validDays';
    final sig = sha256.convert(utf8.encode('$_kMasterSalt|SIGN|$payload')).toString().toUpperCase().substring(0, 12);
    return '$validDays-$sig';
  }

  static Future<bool> activateWithKey(String inputKey) async {
    final cleanKey = inputKey.trim().toUpperCase();
    final parts = cleanKey.split('-');
    if (parts.length != 2) return false;
    final days = int.tryParse(parts[0]);
    if (days == null || days < 0) return false;

    final deviceCode = await getDeviceFingerprintCode();
    final expected = generateActivationKey(deviceCode, days);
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
    if (parts.length != 2) return {'valid': false, 'reason': 'مفتاح تفعيل تالف.'};
    final days = int.tryParse(parts[0]) ?? -1;

    final deviceCode = await getDeviceFingerprintCode();
    if (generateActivationKey(deviceCode, days) != savedKey) {
      return {'valid': false, 'reason': 'نسخة غير مصرحة: بصمة الجهاز لا تطابق الترخيص!'};
    }

    if (days == 0) {
      return {'valid': true, 'daysLeft': 99999, 'permanent': true};
    }

    final expiryMs = activatedAt + (days * 24 * 60 * 60 * 1000);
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
