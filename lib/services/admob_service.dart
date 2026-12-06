import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

/// Centralized AdMob identifiers. Every non-release build uses Google test units.
class AdMobConfig {
  static const appId = 'ca-app-pub-3464295202449245~8207776892';
  static const bannerProduction = 'ca-app-pub-3464295202449245/2516466519';
  static const interstitialProduction = 'ca-app-pub-3464295202449245/7329809495';
  static const nativeProduction = 'ca-app-pub-3464295202449245/1726129028';

  static String get banner => kReleaseMode
      ? 'ca-app-pub-3940256099942544/6300978111'
      : bannerProduction;
  static String get interstitial => kReleaseMode
      ? 'ca-app-pub-3940256099942544/1033173712'
      : interstitialProduction;
  static String get native => kReleaseMode
      ? 'ca-app-pub-3940256099942544/2247696110'
      : nativeProduction;
}

/// Consent-aware, centralized ad lifecycle and frequency control.
class AdMobService {
  AdMobService._();
  static final AdMobService instance = AdMobService._();

  Future<void>? _initialization;
  bool _ready = false;
  final ValueNotifier<bool> readySignal = ValueNotifier<bool>(false);
  InterstitialAd? _interstitial;
  DateTime? _lastInterstitialAt;
  bool _interstitialShowing = false;

  bool get canRequestAds => _ready;
  bool get hasInterstitial => _interstitial != null;

  Future<void> initialize() => _initialization ??= _initializeWithConsent();

  Future<void> _initializeWithConsent() async {
    final completed = Completer<void>();

    Future<void> initializeSdkIfAllowed() async {
      try {
        if (await ConsentInformation.instance.canRequestAds()) {
          await MobileAds.instance.updateRequestConfiguration(
            RequestConfiguration(maxAdContentRating: MaxAdContentRating.pg),
          );
          await MobileAds.instance.initialize();
          _ready = true;
          readySignal.value = true;
          unawaited(preloadInterstitial());
        }
      } catch (e) {
        debugPrint('GOLDEN PLAYER AdMob initialization unavailable: $e');
      } finally {
        if (!completed.isCompleted) completed.complete();
      }
    }

    try {
      ConsentInformation.instance.requestConsentInfoUpdate(
        ConsentRequestParameters(),
        () async {
          try {
            await ConsentForm.loadAndShowConsentFormIfRequired((_) {});
          } catch (e) {
            debugPrint('GOLDEN PLAYER consent form unavailable: $e');
          }
          await initializeSdkIfAllowed();
        },
        (error) async {
          debugPrint('GOLDEN PLAYER consent update failed: ${error.message}');
          // UMP may still have a valid choice from the previous session.
          await initializeSdkIfAllowed();
        },
      );
      // Do not hold first launch hostage to a network/consent service timeout.
      await Future.any<void>([
        completed.future,
        Future<void>.delayed(const Duration(seconds: 6)),
      ]);
    } catch (e) {
      debugPrint('GOLDEN PLAYER consent initialization failed: $e');
    }
  }

  Future<bool> privacyOptionsRequired() async {
    try {
      await initialize();
      return await ConsentInformation.instance.getPrivacyOptionsRequirementStatus() ==
          PrivacyOptionsRequirementStatus.required;
    } catch (_) {
      return false;
    }
  }

  Future<void> showPrivacyOptions() async {
    try {
      await ConsentForm.showPrivacyOptionsForm((error) {
        if (error != null) debugPrint('GOLDEN PLAYER privacy options: ${error.message}');
      });
    } catch (e) {
      debugPrint('GOLDEN PLAYER privacy options unavailable: $e');
    }
  }

  BannerAd createBanner({
    required AdSize size,
    required void Function(BannerAd ad) onLoaded,
    required void Function(LoadAdError error) onFailed,
  }) {
    final ad = BannerAd(
      adUnitId: AdMobConfig.banner,
      request: const AdRequest(),
      size: size,
      listener: BannerAdListener(
        onAdLoaded: (ad) => onLoaded(ad as BannerAd),
        onAdFailedToLoad: (ad, error) {
          ad.dispose();
          onFailed(error);
        },
      ),
    );
    return ad;
  }

  Future<void> preloadInterstitial() async {
    if (!_ready || _interstitial != null) return;
    await InterstitialAd.load(
      adUnitId: AdMobConfig.interstitial,
      request: const AdRequest(),
      adLoadCallback: InterstitialAdLoadCallback(
        onAdLoaded: (ad) => _interstitial = ad,
        onAdFailedToLoad: (error) {
          debugPrint('GOLDEN PLAYER interstitial load failed: $error');
          _interstitial = null;
        },
      ),
    );
  }

  /// Call only at a natural navigation transition. Eligibility is rechecked
  /// immediately before showing so playback/download activity is never covered.
  Future<void> showInterstitialIfEligible({
    required bool mediaPlaying,
    required bool downloadActive,
  }) async {
    if (!_ready || mediaPlaying || downloadActive || _interstitialShowing) return;
    final now = DateTime.now();
    if (_lastInterstitialAt != null &&
        now.difference(_lastInterstitialAt!) < const Duration(minutes: 5)) return;
    final ad = _interstitial;
    if (ad == null) {
      unawaited(preloadInterstitial());
      return;
    }
    _interstitial = null;
    _interstitialShowing = true;
    _lastInterstitialAt = now;
    ad.fullScreenContentCallback = FullScreenContentCallback<InterstitialAd>(
      onAdDismissedFullScreenContent: (ad) {
        ad.dispose();
        _interstitialShowing = false;
        unawaited(preloadInterstitial());
      },
      onAdFailedToShowFullScreenContent: (ad, error) {
        debugPrint('GOLDEN PLAYER interstitial show failed: $error');
        ad.dispose();
        _interstitialShowing = false;
        unawaited(preloadInterstitial());
      },
    );
    try {
      await ad.show();
    } catch (e) {
      ad.dispose();
      _interstitialShowing = false;
      debugPrint('GOLDEN PLAYER interstitial exception: $e');
      unawaited(preloadInterstitial());
    }
  }
}

/// Adaptive, non-blocking banner placement. It reserves space only after load.
class AdBannerPlacement extends StatefulWidget {
  const AdBannerPlacement({super.key, this.margin = const EdgeInsets.symmetric(horizontal: 16, vertical: 8)});
  final EdgeInsetsGeometry margin;

  @override
  State<AdBannerPlacement> createState() => _AdBannerPlacementState();
}

class _AdBannerPlacementState extends State<AdBannerPlacement> {
  BannerAd? _ad;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    AdMobService.instance.readySignal.addListener(_onAdsReady);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  void _onAdsReady() {
    if (AdMobService.instance.canRequestAds && _ad == null && !_failed) _load();
  }

  Future<void> _load() async {
    final service = AdMobService.instance;
    if (!service.canRequestAds || !mounted || _ad != null || _failed) return;
    final width = MediaQuery.sizeOf(context).width.truncate();
    final size = await AdSize.getCurrentOrientationAnchoredAdaptiveBannerAdSize(width);
    if (!mounted || size == null) return;
    final ad = service.createBanner(
      size: size,
      onLoaded: (loaded) {
        if (!mounted) {
          loaded.dispose();
          return;
        }
        setState(() => _ad = loaded);
      },
      onFailed: (error) {
        debugPrint('GOLDEN PLAYER banner load failed: $error');
        if (mounted) setState(() => _failed = true);
      },
    );
    ad.load();
  }

  @override
  void dispose() {
    AdMobService.instance.readySignal.removeListener(_onAdsReady);
    _ad?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ad = _ad;
    if (ad == null || _failed) return const SizedBox.shrink();
    return Padding(
      padding: widget.margin,
      child: Center(
        child: SizedBox(
          width: ad.size.width.toDouble(),
          height: ad.size.height.toDouble(),
          child: AdWidget(ad: ad),
        ),
      ),
    );
  }
}


/// Native advanced placement; Android renders the registered GOLDEN PLAYER template.
class NativeAdPlacement extends StatefulWidget {
  const NativeAdPlacement({super.key, this.margin = const EdgeInsets.symmetric(horizontal: 16, vertical: 8)});
  final EdgeInsetsGeometry margin;

  @override
  State<NativeAdPlacement> createState() => _NativeAdPlacementState();
}

class _NativeAdPlacementState extends State<NativeAdPlacement> {
  NativeAd? _ad;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    AdMobService.instance.readySignal.addListener(_load);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  void _load() {
    if (!mounted || !AdMobService.instance.canRequestAds || _ad != null || _failed) return;
    final ad = NativeAd(
      adUnitId: AdMobConfig.native,
      factoryId: 'goldenNative',
      request: const AdRequest(),
      listener: NativeAdListener(
        onAdLoaded: (loaded) {
          if (!mounted) {
            loaded.dispose();
            return;
          }
          setState(() => _ad = loaded as NativeAd);
        },
        onAdFailedToLoad: (failedAd, error) {
          failedAd.dispose();
          debugPrint('GOLDEN PLAYER native ad failed: $error');
          if (mounted) setState(() => _failed = true);
        },
      ),
    );
    ad.load();
  }

  @override
  void dispose() {
    AdMobService.instance.readySignal.removeListener(_load);
    _ad?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ad = _ad;
    if (ad == null || _failed) return const SizedBox.shrink();
    return Padding(
      padding: widget.margin,
      child: AppNativeAdFrame(child: AdWidget(ad: ad)),
    );
  }
}

class AppNativeAdFrame extends StatelessWidget {
  const AppNativeAdFrame({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: SizedBox(height: 190, width: double.infinity, child: child),
      );
}
