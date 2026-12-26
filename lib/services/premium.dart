import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_features.dart';

/// Features that need LocalWave Player Premium. Everything else is free.
const premiumFeatures = {
  Feature.stems,
  Feature.versions,
  Feature.versionDiff,
  Feature.familyTree,
  Feature.songParts,
  Feature.eraMode,
  Feature.pairTransitions,
  Feature.lyricsFind,
  Feature.vault,
  Feature.convert,
  Feature.healthCheck,
};

/// Whether this phone has Premium. Remembered between starts; Google Play
/// is asked again at every start (Billing), so a refund or a new phone
/// sorts itself out.
class Premium {
  Premium._();
  static const _k = 'premium_active';
  static final active = ValueNotifier<bool>(false);

  static bool locked(Feature f) => premiumFeatures.contains(f) && !active.value;

  static Future<void> load() async {
    active.value = (await SharedPreferences.getInstance()).getBool(_k) ?? false;
  }

  static Future<void> set(bool on) async {
    active.value = on;
    await (await SharedPreferences.getInstance()).setBool(_k, on);
  }
}
