import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../data/settings.dart';

/// To add a language: drop `assets/l10n/<code>.json` and add it here.
const List<(String, String)> kLanguages = [
  ('en', 'English'),
  ('ar', 'العربية'),
  ('fr', 'Français'),
  ('de', 'Deutsch'),
  ('es', 'Español'),
  ('pt', 'Português'),
  ('it', 'Italiano'),
  ('tr', 'Türkçe'),
  ('ru', 'Русский'),
  ('ja', '日本語'),
  ('zh', '中文'),
  ('hi', 'हिन्दी'),
];

const Set<String> kRtlLanguages = {'ar'};

Future<Map<String, Map<String, String>>> loadTranslations() async {
  final out = <String, Map<String, String>>{};
  for (final l in kLanguages) {
    try {
      final raw = await rootBundle.loadString('assets/l10n/${l.$1}.json');
      out[l.$1] = Map<String, String>.from((jsonDecode(raw) as Map).map((k, v) => MapEntry(k as String, v.toString())));
    } catch (_) {
      out[l.$1] = {};
    }
  }
  return out;
}

class L10n {
  L10n(this.code, this._all);
  final String code;
  final Map<String, Map<String, String>> _all;

  Locale get locale => Locale(code);
  bool get isRtl => kRtlLanguages.contains(code);

  /// Translate [key]; falls back to English, then to the key itself.
  String t(String key, [Map<String, Object>? args]) {
    var s = _all[code]?[key] ?? _all['en']?[key] ?? key;
    if (args != null) {
      args.forEach((k, v) => s = s.replaceAll('{$k}', v is num ? number(v) : v.toString()));
    }
    return s;
  }

  String number(num n) => NumberFormat.decimalPattern(code).format(n);

  String date(DateTime d) => DateFormat.yMMMd(code).format(d);
  String dateTime(DateTime d) => DateFormat.yMMMd(code).add_Hm().format(d);

  String bytes(int b) {
    if (b < 0) return '—';
    const u = ['B', 'KB', 'MB', 'GB', 'TB'];
    double v = b.toDouble();
    var i = 0;
    while (v >= 1024 && i < u.length - 1) {
      v /= 1024;
      i++;
    }
    return '${NumberFormat(i == 0 ? '#,##0' : '#,##0.0', code).format(v)} ${u[i]}';
  }

  String duration(int ms) {
    if (ms <= 0) return '0:00';
    final s = ms ~/ 1000;
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    final sec = s % 60;
    final two = NumberFormat('00', code);
    final one = NumberFormat('0', code);
    return h > 0 ? '${one.format(h)}:${two.format(m)}:${two.format(sec)}' : '${one.format(m)}:${two.format(sec)}';
  }

  String speed(double bps) => '${bytes(bps.round())}/s';
}

String resolveLanguage(String setting, Iterable<String> supported) {
  if (setting != 'system' && supported.contains(setting)) return setting;
  final sys = ui.PlatformDispatcher.instance.locale.languageCode;
  return supported.contains(sys) ? sys : 'en';
}

final translationsProvider = Provider<Map<String, Map<String, String>>>((ref) => throw UnimplementedError());

final l10nProvider = Provider<L10n>((ref) {
  final all = ref.watch(translationsProvider);
  final lang = ref.watch(settingsProvider.select((s) => s.str('lang')));
  return L10n(resolveLanguage(lang, all.keys), all);
});

class L10nScope extends InheritedWidget {
  const L10nScope({super.key, required this.l10n, required super.child});
  final L10n l10n;

  static L10n of(BuildContext c) => c.dependOnInheritedWidgetOfExactType<L10nScope>()!.l10n;

  @override
  bool updateShouldNotify(L10nScope old) => old.l10n.code != l10n.code;
}

extension L10nContext on BuildContext {
  L10n get l10n => L10nScope.of(this);
  String t(String key, [Map<String, Object>? args]) => L10nScope.of(this).t(key, args);
}
