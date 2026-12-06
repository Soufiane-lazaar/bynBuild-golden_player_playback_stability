import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'data/settings.dart';
import 'localization/l10n.dart';
import 'services/admob_service.dart';

Future<void> main() async {
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    // Consent and ads initialize asynchronously; offline app startup stays immediate.
    unawaited(AdMobService.instance.initialize());
    // Errors are logged without any user data.
    FlutterError.onError = (d) => debugPrint('FlutterError: ${d.exceptionAsString()}');
    await JustAudioBackground.init(
      androidNotificationChannelId: 'com.goldenplayer.golden_player.audio',
      androidNotificationChannelName: 'GOLDEN PLAYER playback',
      androidNotificationOngoing: true,
      androidNotificationIcon: 'drawable/ic_stat_golden',
    );
    // Apply the app's final music audio-focus policy after audio plugins load.
    final audioSession = await AudioSession.instance;
    await audioSession.configure(const AudioSessionConfiguration.music());
    await initializeDateFormatting();
    final prefs = await SharedPreferences.getInstance();
    final translations = await loadTranslations();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    runApp(ProviderScope(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        translationsProvider.overrideWithValue(translations),
      ],
      child: const GoldenApp(),
    ));
  }, (e, st) => debugPrint('Unhandled error: ${e.runtimeType}'));
}
