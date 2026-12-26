import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import 'premium.dart';

/// Light ads (AdMob): one banner at the bottom of Home / Search / Library,
/// and at most one full-screen ad every 20 minutes when you change tab.
/// Never in the player, lyrics, lock screen, car mode or stems. Ads are
/// muted so they never play over your music. None with Premium.
class Ads {
  Ads._();

  // Google's official TEST ad units. Replace with LocalWave Player's own
  // when the AdMob account exists (and the app id in AndroidManifest.xml).
  static const _bannerId = 'ca-app-pub-3940256099942544/9214589741';
  static const _interstitialId = 'ca-app-pub-3940256099942544/1033173712';

  static const _gap = Duration(minutes: 20);
  static final ready = ValueNotifier<bool>(false);
  static DateTime _started = DateTime.now();
  static DateTime? _lastFull;
  static InterstitialAd? _full;

  /// At start: the consent form where the law asks for it (EU, UK…), then
  /// AdMob. Nothing at all with Premium.
  static Future<void> init() async {
    _started = DateTime.now();
    if (Premium.active.value) return;
    final done = Completer<void>();
    ConsentInformation.instance.requestConsentInfoUpdate(
      ConsentRequestParameters(),
      () => ConsentForm.loadAndShowConsentFormIfRequired((_) => done.complete()),
      (_) => done.complete(),
    );
    await done.future.timeout(const Duration(seconds: 20), onTimeout: () {});
    if (!await ConsentInformation.instance.canRequestAds()) return;
    await MobileAds.instance.initialize();
    // Ads never make a sound over your music.
    await MobileAds.instance.setAppMuted(true);
    await MobileAds.instance.setAppVolume(0);
    ready.value = true;
    _loadFull();
  }

  static bool get _show => ready.value && !Premium.active.value;

  static void _loadFull() {
    if (!_show || _full != null) return;
    InterstitialAd.load(
      adUnitId: _interstitialId,
      request: const AdRequest(),
      adLoadCallback: InterstitialAdLoadCallback(
        onAdLoaded: (ad) => _full = ad,
        onAdFailedToLoad: (_) => _full = null,
      ),
    );
  }

  /// Changing tab: a full-screen ad, if one is due (first one after 20
  /// minutes of use, then at most every 20 minutes).
  static void maybeFullScreen() {
    if (!_show) return;
    final now = DateTime.now();
    if (now.difference(_lastFull ?? _started) < _gap) return;
    final ad = _full;
    if (ad == null) {
      _loadFull();
      return;
    }
    _full = null;
    _lastFull = now;
    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (a) {
        a.dispose();
        _loadFull();
      },
      onAdFailedToShowFullScreenContent: (a, _) {
        a.dispose();
        _loadFull();
      },
    );
    ad.show();
  }

  /// Settings > Privacy: change your ad consent.
  static Future<bool> privacyOptionsNeeded() async =>
      await ConsentInformation.instance.getPrivacyOptionsRequirementStatus() == PrivacyOptionsRequirementStatus.required;

  static void showPrivacyOptions() => ConsentForm.showPrivacyOptionsForm((_) {});
}

/// The banner at the bottom of the main tabs (nothing with Premium).
class AdBanner extends StatefulWidget {
  const AdBanner({super.key});
  @override
  State<AdBanner> createState() => _AdBannerState();
}

class _AdBannerState extends State<AdBanner> {
  BannerAd? _ad;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    Ads.ready.addListener(_load);
    Premium.active.addListener(_premium);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load();
  }

  void _premium() {
    if (Premium.active.value) {
      _ad?.dispose();
      _ad = null;
      if (mounted) setState(() => _loaded = false);
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    if (!Ads._show || _ad != null || !mounted) return;
    final width = MediaQuery.of(context).size.width.truncate();
    final size = await AdSize.getCurrentOrientationAnchoredAdaptiveBannerAdSize(width);
    if (size == null || !mounted || _ad != null) return;
    _ad = BannerAd(
      adUnitId: Ads._bannerId,
      size: size,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (_) {
          if (mounted) setState(() => _loaded = true);
        },
        onAdFailedToLoad: (ad, e) {
          debugPrint('[Ads] banner: ${e.message}');
          ad.dispose();
          _ad = null;
        },
      ),
    )..load();
  }

  @override
  void dispose() {
    Ads.ready.removeListener(_load);
    Premium.active.removeListener(_premium);
    _ad?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ad = _ad;
    if (!_loaded || ad == null || Premium.active.value) return const SizedBox.shrink();
    return SizedBox(width: ad.size.width.toDouble(), height: ad.size.height.toDouble(), child: AdWidget(ad: ad));
  }
}
