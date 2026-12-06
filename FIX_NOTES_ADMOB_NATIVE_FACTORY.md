# GOLDEN PLAYER - Native AdFactory Kotlin compile fix

Fixed the Kotlin symbol resolution failure in `native/MainActivity.kt` by importing the nested Google Mobile Ads interface explicitly:

`io.flutter.plugins.googlemobileads.GoogleMobileAdsPlugin.NativeAdFactory`

`GoldenNativeAdFactory` now implements the imported `NativeAdFactory` type. The `createNativeAd` signature remains `MutableMap<String, Any>?`, matching the Kotlin interface mapping used by Google's Flutter native-ad example. The factory ID remains `goldenNative`; registration and cleanup remain unchanged.

The workflow continues to copy `native/MainActivity.kt` into the generated Android project through `tools/patch_android.py`.
