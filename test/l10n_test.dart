import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:golden_player/localization/l10n.dart';

void main() {
  Map<String, dynamic> load(String code) => jsonDecode(File('assets/l10n/$code.json').readAsStringSync()) as Map<String, dynamic>;

  test('all 12 languages contain every English key', () {
    final en = load('en');
    expect(kLanguages.length, 12);
    for (final l in kLanguages) {
      final m = load(l.$1);
      for (final k in en.keys) {
        expect(m.containsKey(k), isTrue, reason: '${l.$1} is missing $k');
        expect((m[k] as String).trim().isNotEmpty, isTrue, reason: '${l.$1}.$k is empty');
      }
    }
  });

  test('placeholders are preserved in every language', () {
    final en = load('en');
    final re = RegExp(r'\{\w+\}');
    for (final l in kLanguages) {
      final m = load(l.$1);
      for (final k in en.keys) {
        expect(re.allMatches(m[k] as String).map((e) => e.group(0)).toSet(), re.allMatches(en[k] as String).map((e) => e.group(0)).toSet(),
            reason: '${l.$1}.$k');
      }
    }
  });

  test('L10n falls back to English and formats values', () {
    final all = {for (final l in kLanguages) l.$1: load(l.$1).map((k, v) => MapEntry(k, v as String))};
    all['fr']!.remove('shuffle');
    final fr = L10n('fr', all);
    expect(fr.t('shuffle'), 'Shuffle');
    expect(fr.t('items_count', {'n': 3}), contains('3'));
    expect(L10n('ar', all).isRtl, isTrue);
    expect(L10n('en', all).duration(65000), '1:05');
    expect(L10n('en', all).bytes(1536), '1.5 KB');
  });

  test('resolveLanguage honors explicit choice', () {
    expect(resolveLanguage('de', ['en', 'de']), 'de');
    expect(resolveLanguage('xx', ['en', 'de']), anyOf('en', 'de'));
  });
}
