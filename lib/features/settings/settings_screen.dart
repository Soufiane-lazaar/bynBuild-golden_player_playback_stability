import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/widgets.dart';
import '../../data/library.dart';
import '../../data/settings.dart';
import '../../data/user_data.dart';
import '../../localization/l10n.dart';
import '../../theme/app_theme.dart';
import '../../services/admob_service.dart';
import '../library/library_screens.dart';
import '../music_player/now_playing_screen.dart';
import 'capabilities_screen.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final n = ref.read(settingsProvider.notifier);
    final brand = Brand.of(context);

    Widget sw(String key, String title, {String? sub}) => SwitchListTile(
          title: Text(context.t(title)),
          subtitle: sub == null ? null : Text(context.t(sub)),
          value: s.flag(key),
          onChanged: (v) => n.set(key, v),
        );

    Widget choice(String key, String title, Map<String, String> options, {bool translate = true}) {
      final cur = s.get<Object>(key).toString();
      final numeric = options.keys.every((k) => num.tryParse(k) != null);
      return ListTile(
        title: Text(context.t(title)),
        subtitle: Text(translate ? context.t(options[cur] ?? options.values.first) : (options[cur] ?? cur)),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => _pick(context, context.t(title), cur, options, translate, (v) {
          if (numeric) {
            final x = num.parse(v);
            n.set(key, key == 'defaultSpeed' ? x.toDouble() : x.toInt());
          } else {
            n.set(key, v);
          }
        }, leading: key == 'searchEngine' ? const {
          'google': _EngineBadge(label: 'G', color: Color(0xFF4285F4)),
          'bing': _EngineBadge(label: 'b', color: Color(0xFF008373)),
          'yahoo': _EngineBadge(label: 'Y!', color: Color(0xFF6001D2)),
          'duckduckgo': _EngineBadge(label: 'D', color: Color(0xFFDE5833)),
          'brave': _EngineBadge(label: 'B', color: Color(0xFFFB542B)),
        } : null),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(context.t('settings'))),
      body: ListView(padding: const EdgeInsets.only(bottom: 40), children: [
        // ---------- appearance
        _Group(context.t('set_appearance'), [
          choice('themeMode', 'theme_mode', {'system': 'follow_system', 'dark': 'dark_mode', 'light': 'light_mode'}),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text(context.t('theme'), style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          SizedBox(
            height: 92,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
              for (final t in kThemes)
                GestureDetector(
                  onTap: () {
                    n.set('themeId', t.id);
                    if (t.id == 'custom') _customAccent(context, ref);
                  },
                  child: Container(
                    width: 78,
                    margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                    child: Column(children: [
                      Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: t.id == 'custom' ? Color(s.integer('customAccent')) : t.accent,
                          border: Border.all(color: s.str('themeId') == t.id ? Theme.of(context).colorScheme.onSurface : Colors.transparent, width: 3),
                          boxShadow: [BoxShadow(color: t.accent.withValues(alpha: 0.4), blurRadius: 10)],
                        ),
                        child: Container(
                          margin: const EdgeInsets.all(9),
                          decoration: BoxDecoration(shape: BoxShape.circle, color: t.id == 'custom' ? Colors.black26 : t.darkBg),
                          child: t.id == 'custom' ? const Icon(Icons.colorize_rounded, size: 18, color: Colors.white) : null,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(context.t(t.nameKey), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10.5)),
                    ]),
                  ),
                ),
            ]),
          ),
          if (s.str('themeId') == 'custom')
            ListTile(
              leading: CircleAvatar(radius: 12, backgroundColor: Color(s.integer('customAccent'))),
              title: Text(context.t('custom_accent')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _customAccent(context, ref),
            ),
          choice('bgStyle', 'background_style', {'theme': 'bg_theme', 'black': 'bg_black', 'graphite': 'bg_graphite'}),
          choice('cardStyle', 'card_style', {'glass': 'card_glass', 'solid': 'card_solid', 'outlined': 'card_outlined'}),
          choice('density', 'density', {'comfortable': 'density_comfortable', 'compact': 'density_compact'}),
          sw('reduceMotion', 'reduce_motion', sub: 'reduce_motion_hint'),
        ]),
        // ---------- language
        _Group(context.t('language'), [
          ListTile(
            leading: const Icon(Icons.translate_rounded),
            title: Text(context.t('language')),
            subtitle: Text(s.str('lang') == 'system' ? context.t('follow_system') : kLanguages.firstWhere((e) => e.$1 == s.str('lang'), orElse: () => kLanguages.first).$2),
            onTap: () => _pick(context, context.t('language'), s.str('lang'), {'system': context.t('follow_system'), for (final e in kLanguages) e.$1: e.$2}, false, (v) => n.set('lang', v)),
          ),
        ]),
        // ---------- player
        _Group(context.t('set_player'), [
          sw('resume', 'resume_playback'),
          sw('gestures', 'gesture_controls', sub: 'gesture_controls_hint'),
          sw('keepScreenOn', 'keep_screen_on'),
          sw('autoPip', 'auto_pip', sub: 'auto_pip_hint'),
          sw('backgroundVideoAudio', 'bg_video_audio', sub: 'bg_video_audio_hint'),
          choice('defaultSpeed', 'default_speed', {for (final v in ['0.5', '0.75', '1.0', '1.25', '1.5', '2.0']) v: '$v×'}, translate: false),
          choice('seekStep', 'seek_step', {for (final v in ['5', '10', '15', '30']) v: '$v s'}, translate: false),
        ]),
        // ---------- subtitles
        _Group(context.t('subtitles'), [
          sw('subAutoLoad', 'sub_autoload', sub: 'sub_autoload_hint'),
          sw('subBg', 'sub_background'),
          ListTile(title: Text(context.t('sub_size')), subtitle: Slider(min: 12, max: 40, value: s.number('subSize'), onChanged: (v) => n.set('subSize', v))),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Container(
              padding: const EdgeInsets.all(12),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(12)),
              child: Text(context.t('sub_preview'), style: TextStyle(fontSize: s.number('subSize'), color: Color(s.integer('subColor')), fontWeight: FontWeight.w600)),
            ),
          ),
        ]),
        // ---------- audio
        _Group(context.t('set_audio'), [
          sw('audioResume', 'resume_playback'),
          ListTile(leading: const Icon(Icons.equalizer_rounded), title: Text(context.t('equalizer')), trailing: const Icon(Icons.chevron_right_rounded), onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const EqualizerScreen()))),
          ListTile(leading: const Icon(Icons.memory_rounded), title: Text(context.t('capabilities')), subtitle: Text(context.t('capabilities_hint')), trailing: const Icon(Icons.chevron_right_rounded), onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CapabilitiesScreen()))),
          Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(context.t('audio_limits'), style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant))),
        ]),
        // ---------- browser
        _Group(context.t('browser'), [
          ListTile(
            title: Text(context.t('home_page')),
            subtitle: Text(s.str('homePage')),
            onTap: () async {
              final v = await promptText(context, title: context.t('home_page'), initial: s.str('homePage'), hint: 'https://');
              if (v != null && v.trim().isNotEmpty) {
                final u = Uri.tryParse(v.trim().contains('://') ? v.trim() : 'https://${v.trim()}');
                if (u != null && u.host.contains('.')) n.set('homePage', u.toString());
              }
            },
          ),
          choice('searchEngine', 'search_engine', {'google': 'Google', 'bing': 'Bing', 'yahoo': 'Yahoo', 'duckduckgo': 'DuckDuckGo', 'brave': 'Brave Search'}, translate: false),
          sw('desktopDefault', 'desktop_default'),
          sw('jsEnabled', 'javascript'),
          sw('saveWebHistory', 'save_web_history'),
          ListTile(
            leading: const Icon(Icons.cleaning_services_outlined),
            title: Text(context.t('clear_browsing_data')),
            onTap: () async {
              if (!await confirm(context, title: context.t('clear_browsing_data'), message: context.t('clear_browsing_data_msg'), yes: context.t('clear'))) return;
              try {
                await InAppWebViewController.clearAllCache();
                await CookieManager.instance().deleteAllCookies();
                await WebStorageManager.instance().deleteAllData();
              } catch (_) {}
              ref.read(userDataProvider.notifier).clearWebHistory();
              if (context.mounted) toast(context, context.t('cleared'));
            },
          ),
        ]),
        // ---------- downloads
        _Group(context.t('downloads'), [
          choice('maxConcurrent', 'max_concurrent', {for (final v in ['1', '2', '3', '4', '5']) v: v}, translate: false),
          choice('publicFolder', 'download_folder', {'auto': 'folder_auto', 'Download': 'folder_download'}),
          sw('autoRetry', 'auto_retry', sub: 'auto_retry_hint'),
          sw('downloadNotifications', 'dl_notifications'),
          Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(context.t('dl_folder_note'), style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant))),
        ]),
        // ---------- storage
        _Group(context.t('set_storage'), [
          ListTile(leading: const Icon(Icons.refresh_rounded), title: Text(context.t('refresh_library')), onTap: () async {
            await ref.read(libraryProvider.notifier).refresh();
            if (context.mounted) toast(context, context.t('library_refreshed'));
          }),
          ListTile(leading: const Icon(Icons.visibility_off_outlined), title: Text(context.t('hidden_folders')), onTap: () => showHiddenFolders(context, ref)),
          ListTile(
            leading: const Icon(Icons.delete_sweep_outlined),
            title: Text(context.t('clear_cache')),
            subtitle: Text(context.t('clear_cache_hint')),
            onTap: () async {
              ThumbCache.clear();
              imageCache.clear();
              try {
                final t = await getTemporaryDirectory();
                if (await t.exists()) {
                  for (final f in t.listSync()) {
                    try {
                      f.deleteSync(recursive: true);
                    } catch (_) {}
                  }
                }
              } catch (_) {}
              if (context.mounted) toast(context, context.t('cache_cleared'));
            },
          ),
        ]),
        // ---------- privacy
        _Group(context.t('set_privacy'), [
          sw('saveHistory', 'save_history', sub: 'save_history_hint'),
          ListTile(
            leading: const Icon(Icons.history_toggle_off_rounded),
            title: Text(context.t('clear_playback_history')),
            onTap: () async {
              if (!await confirm(context, title: context.t('clear_playback_history'), message: context.t('are_you_sure'), yes: context.t('clear'))) return;
              ref.read(userDataProvider.notifier).clearHistory();
              if (context.mounted) toast(context, context.t('cleared'));
            },
          ),
          ListTile(
            leading: const Icon(Icons.delete_forever_outlined),
            title: Text(context.t('clear_all_data')),
            subtitle: Text(context.t('clear_all_data_hint')),
            onTap: () async {
              if (!await confirm(context, title: context.t('clear_all_data'), message: context.t('clear_all_data_hint'), yes: context.t('clear'))) return;
              await ref.read(userDataProvider.notifier).clearAll();
              if (context.mounted) toast(context, context.t('cleared'));
            },
          ),
          ListTile(leading: const Icon(Icons.notifications_outlined), title: Text(context.t('notification_permission')), subtitle: Text(context.t('notification_permission_hint')), onTap: openAppSettings),
          FutureBuilder<bool>(
            future: AdMobService.instance.privacyOptionsRequired(),
            builder: (context, snapshot) => snapshot.data == true
                ? ListTile(
                    leading: const Icon(Icons.tune_rounded),
                    title: Text(context.t('ad_privacy_choices')),
                    subtitle: Text(context.t('ad_privacy_choices_subtitle')),
                    onTap: () => AdMobService.instance.showPrivacyOptions(),
                  )
                : const SizedBox.shrink(),
          ),
          ListTile(leading: const Icon(Icons.privacy_tip_outlined), title: Text(context.t('privacy_statement')), subtitle: Text(context.t('privacy_statement_body'))),
        ]),
        // ---------- about
        _Group(context.t('about'), [
          ListTile(
            leading: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(shape: BoxShape.circle, gradient: goldGradient(brand.accent)),
              child: Icon(Icons.play_arrow_rounded, color: onColor(brand.accent)),
            ),
            title: const Text('GOLDEN PLAYER', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1)),
            subtitle: Text('${context.t('version')} 1.0.0'),
          ),
          ListTile(leading: const Icon(Icons.info_outline_rounded), title: Text(context.t('about_golden')), subtitle: Text(context.t('about_body'))),
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: Text(context.t('licenses')),
            onTap: () => showLicensePage(context: context, applicationName: 'GOLDEN PLAYER', applicationVersion: '1.0.0', applicationLegalese: 'Open-source components: Flutter, AndroidX Media3 / ExoPlayer, just_audio, audio_service, flutter_inappwebview and others.'),
          ),
          ListTile(leading: const Icon(Icons.verified_outlined), title: Text(context.t('dolby_notice_title')), subtitle: Text(context.t('dolby_notice'))),
          ListTile(
            leading: const Icon(Icons.restart_alt_rounded),
            title: Text(context.t('reset_settings')),
            onTap: () async {
              if (!await confirm(context, title: context.t('reset_settings'), message: context.t('are_you_sure'), yes: context.t('reset'))) return;
              await n.resetAll();
              if (context.mounted) toast(context, context.t('cleared'));
            },
          ),
        ]),
      ]),
    );
  }

  Future<void> _pick(BuildContext context, String title, String current, Map<String, String> options, bool translate, void Function(String) onSelect, {Map<String, Widget>? leading}) async {
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(title),
        children: [
          for (final e in options.entries)
            RadioListTile<String>(
              value: e.key,
              groupValue: current,
              title: Text(translate ? ctx.t(e.value) : e.value),
              secondary: leading?[e.key],
              onChanged: (v) => Navigator.pop(ctx, v),
            ),
        ],
      ),
    );
    if (v != null) onSelect(v);
  }

  Future<void> _customAccent(BuildContext context, WidgetRef ref) async {
    final s = ref.read(settingsProvider);
    var color = Color(s.integer('customAccent'));
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(ctx.t('custom_accent')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Wrap(spacing: 10, runSpacing: 10, children: [
                for (final c in kAccentChoices)
                  GestureDetector(
                    onTap: () => set(() => color = c),
                    child: Container(width: 36, height: 36, decoration: BoxDecoration(color: c, shape: BoxShape.circle, border: Border.all(color: color.toARGB32() == c.toARGB32() ? Colors.white : Colors.transparent, width: 3))),
                  ),
              ]),
              const SizedBox(height: 14),
              for (final ch in [('R', 0), ('G', 1), ('B', 2)])
                Row(children: [
                  Text(ch.$1),
                  Expanded(
                    child: Slider(
                      min: 0,
                      max: 255,
                      value: [color.r, color.g, color.b][ch.$2] * 255,
                      onChanged: (v) => set(() {
                        final r = (color.r * 255).round(), g = (color.g * 255).round(), b = (color.b * 255).round();
                        color = Color.fromARGB(255, ch.$2 == 0 ? v.round() : r, ch.$2 == 1 ? v.round() : g, ch.$2 == 2 ? v.round() : b);
                      }),
                    ),
                  ),
                ]),
              Container(height: 40, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(12))),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.t('cancel'))),
            FilledButton(
              onPressed: () {
                ref.read(settingsProvider.notifier).set('customAccent', color.toARGB32());
                ref.read(settingsProvider.notifier).set('themeId', 'custom');
                Navigator.pop(ctx);
              },
              child: Text(ctx.t('ok')),
            ),
          ],
        ),
      ),
    );
  }
}

class _EngineBadge extends StatelessWidget {
  const _EngineBadge({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => CircleAvatar(
        radius: 14,
        backgroundColor: color,
        child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w900)),
      );
}

class _Group extends StatelessWidget {
  const _Group(this.title, this.children);
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SectionHeader(title),
      AppCard(margin: const EdgeInsets.symmetric(horizontal: 16), padding: const EdgeInsets.symmetric(vertical: 4), radius: 20, child: Column(children: children)),
    ]);
  }
}
