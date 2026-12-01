import 'dart:io';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Android's "App Standby" firewall cuts the internet for apps it considers
/// idle (a freshly installed app starts in the "never used" bucket, and XOS /
/// other skins push apps into restricted buckets aggressively). The socket
/// then fails with "Network is unreachable" even though mobile data and Wi-Fi
/// are allowed. Apps exempt from battery optimization skip that firewall.
class NetworkAccess {
  static const _askedKey = 'asked_battery_exemption';

  static Future<bool> isUnrestricted() async {
    if (!Platform.isAndroid) return true;
    return Permission.ignoreBatteryOptimizations.isGranted;
  }

  /// Shows Android's "Let LocalWave always run in background?" dialog.
  static Future<bool> requestUnrestricted() async {
    if (!Platform.isAndroid) return true;
    if (await isUnrestricted()) return true;
    return (await Permission.ignoreBatteryOptimizations.request()).isGranted;
  }

  /// Asks once, the first time the app starts.
  static Future<void> askOnce() async {
    if (!Platform.isAndroid) return;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_askedKey) ?? false) return;
    await prefs.setBool(_askedKey, true);
    await requestUnrestricted();
  }
}
