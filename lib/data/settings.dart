import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Overridden in main() once SharedPreferences is ready.
final prefsProvider = Provider<SharedPreferences>((ref) => throw UnimplementedError());

const Map<String, Object> kSettingDefaults = {
  // appearance
  'themeMode': 'system', // system | dark | light
  'themeId': 'gold',
  'customAccent': 0xFFFFD700,
  'bgStyle': 'theme', // theme | black | graphite
  'cardStyle': 'glass', // glass | solid | outlined
  'density': 'comfortable', // comfortable | compact
  'reduceMotion': false,
  'lang': 'system',
  // home
  'hiddenSections': '', // comma separated
  // player
  'resume': true,
  'gestures': true,
  'defaultSpeed': 1.0,
  'seekStep': 10,
  'autoPip': true,
  'rememberAspect': false,
  'keepScreenOn': true,
  'backgroundVideoAudio': false,
  // subtitles
  'subSize': 20.0,
  'subBg': true,
  'subColor': 0xFFFFFFFF,
  'subAutoLoad': true,
  // audio
  'eqEnabled': false,
  'eqPreset': 'Flat',
  'eqGains': '',
  'eqCustom': '',
  'bassBoost': 0.0,
  'audioResume': true,
  // browser
  'homePage': 'https://www.google.com',
  'searchEngine': 'google', // google | bing | yahoo | duckduckgo | brave
  'desktopDefault': false,
  'jsEnabled': true,
  'saveWebHistory': true,
  // downloads
  'maxConcurrent': 2,
  'publicFolder': 'auto', // auto | Movies | Music | Download
  'downloadNotifications': true,
  'autoRetry': true,
  // privacy / library
  'saveHistory': true,
  'hiddenFolders': '', // '|' separated
};

class Settings {
  Settings(this._values);
  final Map<String, Object> _values;

  T get<T>(String key) => (_values[key] ?? kSettingDefaults[key]) as T;
  String str(String k) => get<String>(k);
  bool flag(String k) => get<bool>(k);
  int integer(String k) => (get<num>(k)).toInt();
  double number(String k) => (get<num>(k)).toDouble();

  List<String> list(String k, [String sep = ',']) {
    final s = str(k);
    return s.isEmpty ? <String>[] : s.split(sep);
  }
}

class SettingsNotifier extends Notifier<Settings> {
  @override
  Settings build() {
    final p = ref.read(prefsProvider);
    final m = <String, Object>{};
    for (final k in kSettingDefaults.keys) {
      final v = p.get(k);
      if (v != null) m[k] = v;
    }
    return Settings(m);
  }

  Future<void> set(String key, Object value) async {
    final p = ref.read(prefsProvider);
    if (value is bool) {
      await p.setBool(key, value);
    } else if (value is int) {
      await p.setInt(key, value);
    } else if (value is double) {
      await p.setDouble(key, value);
    } else if (value is String) {
      await p.setString(key, value);
    }
    final m = Map<String, Object>.from(state._values);
    m[key] = value;
    state = Settings(m);
  }

  Future<void> resetAll() async {
    final p = ref.read(prefsProvider);
    for (final k in kSettingDefaults.keys) {
      await p.remove(k);
    }
    state = Settings(<String, Object>{});
  }
}

final settingsProvider = NotifierProvider<SettingsNotifier, Settings>(SettingsNotifier.new);
