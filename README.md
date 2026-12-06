# GOLDEN PLAYER

Offline video & music player for Android with a built-in browser and a download manager.
Flutter 3.38 · Dart 3.10 · Riverpod · Android API 24+ · AndroidX Media3/ExoPlayer (via `video_player`) · `just_audio` + `audio_service` + `audio_session`.
No account, no app backend, no analytics, no paid API. Media, playback history, bookmarks, and preferences stay on-device; consent-gated AdMob requests require internet access.

## Build the APK with GitHub Actions

1. Push this repository to GitHub (the whole folder, including `.github/workflows/build.yml`).
2. Open the **Actions** tab → **Build GOLDEN PLAYER APK** (it also runs on every push; use **Run workflow** to start it manually).
3. When the run is green, open it and download the artifact **GOLDEN-PLAYER-Android-Release** → unzip → `app-release.apk` → install on the phone (allow "install unknown apps").

The workflow: sets up Java 17 + Flutter 3.38.5 → `flutter create --platforms=android` (platform files are generated, not stored) →
`tools/patch_android.py` (permissions, services, PiP, intent filters, copies `native/MainActivity.kt` and `native/res`) →
`flutter pub get` → `flutter analyze` → `flutter test` → `flutter build apk --release` → `actions/upload-artifact@v4`.
The release APK is signed with the debug key so it is installable without secrets.

Local build: `flutter create --platforms=android --org com.goldenplayer --project-name golden_player . && python3 tools/patch_android.py && flutter pub get && flutter build apk --release`.

## Project structure

```
lib/app            MaterialApp, theme mode, system bars, RTL/locale
lib/core           shared widgets, media actions (rename/delete/details/info sheet)
lib/theme          9 themes, custom accent, card styles, density, reduced motion
lib/localization   12 languages loaded from assets/l10n/*.json (switch live, RTL for Arabic)
lib/navigation     bottom navigation shell, back handling, external "open with"
lib/domain         models
lib/data           settings, user data (favorites/history/playlists/bookmarks), MediaStore+SAF library
lib/services       native bridge (MethodChannel), capability & media info analysis
lib/features/*     home, video_player, music_player, browser, downloads, library, search, settings
native/            Kotlin MainActivity (MediaStore, thumbnails, MediaCodec/HDR/Dolby detection, PiP, SAF) + resources/icon/splash
tools/             manifest patcher used by CI
test/              unit tests (subtitles, localization completeness, download/URL safety, HDR/Dolby verdicts)
```

## What works (implemented)

- **Home**: continue watching, recently played/added, favorite videos/music, downloaded media, recent folders, storage overview, quick access, show/hide sections.
- **Library**: MediaStore scan (permission asked only on tap, with explanation), file picker import and folder attach through the Storage Access Framework (no permission needed), folders, artists/albums/genres, sort, search, multi-select, rename, delete (system consent dialog on Android 10+), details, hidden folders, favorites, playlists, history.
- **Video**: ExoPlayer (Media3) playback, resume, speed 0.25–4×, brightness/volume/seek gestures, double-tap seek, seek-preview thumbnails, aspect modes, rotation lock, touch-lock of the controls, PiP (manual + auto), sleep timer, A-B repeat, screenshot (local files), external subtitles (SRT/VTT/ASS/SSA, sync offset, size/colour/background), audio-track selection, playback errors with retry, SurfaceView (platform view) for HDR/Dolby Vision files.
- **Music**: just_audio with media notification, lock-screen and Bluetooth controls, queue (reorder/remove), shuffle/repeat, gapless where the platform supports it, sleep timer, equalizer with presets + custom presets + bass enhancement (Android audio effects), lyrics (.lrc synced / .txt that you load), quality info.
- **Honest capability reports**: *Detected* (found in file) vs *Supported* (decoder/display/passthrough reported by Android) vs *Active* (never claimed unless verified – Android does not expose Atmos/Dolby Vision activation to apps, so it is shown as "cannot be verified"). See Settings → Audio & video capabilities.
- **Browser**: tabs, private tabs (WebView incognito), search/address bar, back/forward/refresh/home, bookmarks, history, desktop mode, find in page, share/copy, clear data, long-press link download, download interception, configurable home page/search engine.
- **Downloads**: queue with concurrency limit, pause/resume (HTTP Range), retry + automatic network recovery, speed/size, duplicate detection, storage-space check, HTTPS enforcement (downgrade redirects blocked), warnings for HTTP and risky file types, HTML-instead-of-media detection, rename/delete, publish to MediaStore (Movies/Music/Download → "GOLDEN PLAYER"), library refresh, notifications, link analyzer that lists media files a public page itself links to (quality choice by the labels the page exposes).
- **Settings**: theme mode, 9 themes, custom accent, background style, card style, density, reduced motion, language, player/subtitle/audio/browser/download/storage/privacy settings – all persisted.
- **Privacy**: no accounts, no analytics, no tracking, no uploads. Clear history/cache/all data.

## Limits you should know (honest report)

- The APK was **not built in the authoring environment** (no Android SDK / Java available). `flutter analyze` (no errors) and the 13 unit tests pass with Flutter 3.38.5; the Kotlin code and Android resources are compiled for the first time by the GitHub Actions run. If that run reports an error, send it and it will be fixed.
- No libVLC: evaluated, not integrated (LGPL obligations, large size). Format support = what ExoPlayer and the device's MediaCodec decoders support. WMV/ASF/VOB/FLV and some codecs may fail on devices without decoders (a clear error is shown). There is no software-vs-hardware decoder switch.
- Video has no media notification / lock-screen controls (the video plugin has no MediaSession); music has them. Embedded subtitle tracks cannot be selected (only external files and same-name sidecar files); ASS styling is ignored (plain text).
- Not implemented because Android/plugins do not reliably offer them: crossfade, virtualizer/spatial effects, forced bit-perfect output, Atmos/Dolby Vision "active" confirmation, HLS/DASH downloading, cookie-based (signed-in) downloads. DRM, paywalls, authentication and streaming-service protections are never bypassed; known streaming services are refused with an explanation.
- Downloads run while the app process is alive (progress notifications are shown, but there is no dedicated foreground download service). Interrupted downloads resume if the server supports Range.
- Destination folder: scoped storage forbids arbitrary paths, so choose *Automatic* (Movies/Music/Download by type) or *Download*; files appear under a `GOLDEN PLAYER` sub-folder.
- Hidden folders apply to MediaStore items. Cleartext HTTP pages are allowed in the browser (marked with an open lock) but downloads over HTTP require confirmation.
- Translations (12 languages) were prepared without a native-speaker review; layout is mirrored automatically for Arabic. Widget/integration tests and testing on physical devices of different Android versions have **not** been done; please test before release.
- minSdk is Flutter's default (24). Picture-in-Picture needs Android 8+. Notification permission prompt appears on Android 13+ at the first download.

## Hardware / OS / licensing dependent features

| Feature | Depends on |
|---|---|
| HDR10 / HLG / HDR10+ / Dolby Vision output | display HDR types, HEVC/AV1/VP9/DV decoders, Android version |
| Dolby Digital / Plus / AC-4 / Atmos (JOC) | device-integrated licensed decoders or HDMI/eARC passthrough; GOLDEN PLAYER ships **no** Dolby code and is **not** Dolby-certified |
| Equalizer / bass | device audio-effect support |
| Thumbnails / album art | Android 10+ (`loadThumbnail`) |
| Rename / delete outside the app | system consent dialog (Android 10+) |
| PiP | Android 8+ |

## Open-source acknowledgements

Flutter (BSD-3), AndroidX Media3/ExoPlayer via video_player (Apache-2.0), just_audio, just_audio_background, audio_service (MIT/Apache-2.0), audio_session (MIT),
flutter_inappwebview (Apache-2.0), flutter_riverpod (MIT), shared_preferences, path_provider, permission_handler, file_picker, intl (BSD/MIT).
The full license list is available inside the app (Settings → About → Open-source licenses).


## Maintenance update — December 2026

- Browser search defaults to Google and supports exactly Google, Bing, Yahoo, DuckDuckGo, and Brave Search. The selected provider is read when a query is submitted, query text is URI-encoded, and direct HTTP(S) URLs remain unchanged. The setting is persisted with the existing SharedPreferences/Riverpod settings layer.
- Music player operations that replace or change the active queue are serialized. The controller now restores the saved queue, selected index, shuffle/repeat state, and the selected track's saved position; it also persists queue state on app lifecycle changes and catches next/previous/queue-operation failures.
- Video playback progress is saved on a timer and app lifecycle changes. When a saved position exists, the user is offered Continue or Start from beginning. Each video URI/episode retains its own history entry.
- Added centralized AdMob production IDs, Google test ad units for all non-release builds, consent-gated SDK initialization through UMP, adaptive banner placements on Home and Downloads, a clearly attributed native advanced placement on Home, and a five-minute interstitial cooldown at tab transitions. The generated Android app is configured for API 24+ to meet the current Google Mobile Ads SDK minimum.
- Interstitial presentation is blocked while music/video playback is active or a download is running/queued. Banner/native placements reserve space only after the ad loads and dispose their ad objects when removed.
- Added an Ad privacy choices entry in Settings when UMP reports that the privacy-options form is required.

### AdMob release checklist

The app code contains the supplied Android App ID and the three production ad-unit IDs. Before publishing, the publisher must still configure the app and ad units in the AdMob account, create the required privacy/consent messages in AdMob Privacy & messaging, publish a valid privacy-policy URL in the store and AdMob settings, and complete the applicable store and audience declarations. UMP can only present messages configured in the publisher account. Ads are not requested until UMP reports that ads may be requested. Offline playback remains available when ad requests cannot be made.

### Verification status

The source changes and configuration files were reviewed and static file checks were performed. This workspace does not have the Flutter/Dart SDK installed, so `flutter pub get`, `flutter analyze`, `flutter test`, and an APK build could not be executed here. Use the included GitHub Actions workflow to run those checks in a Flutter 3.38.5 environment; do not treat this archive as a verified release APK until that workflow completes successfully.
