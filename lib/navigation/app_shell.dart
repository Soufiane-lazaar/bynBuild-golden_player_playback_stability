import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/library.dart';
import '../domain/models.dart';
import '../features/browser/browser_screen.dart';
import '../features/downloads/downloads_screen.dart';
import '../features/downloads/download_service.dart';
import '../features/home/home_screen.dart';
import '../features/library/library_screens.dart';
import '../features/music_player/music_controller.dart';
import '../features/music_player/now_playing_screen.dart';
import '../features/video_player/video_player_screen.dart';
import '../services/admob_service.dart';
import '../localization/l10n.dart';
import '../services/native_bridge.dart';
import 'nav_providers.dart';

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});
  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  final _browserKey = GlobalKey<BrowserScreenState>();
  final Set<int> _visited = {0};
  StreamSubscription<Map<String, dynamic>>? _uriSub;

  @override
  void initState() {
    super.initState();
    // Silent: only loads if media permission was granted before. Never prompts on launch.
    ref.read(libraryProvider.notifier).start();
    _uriSub = NativeBridge.instance.openUri.stream.listen(_openExternal);
    NativeBridge.instance.initialUri().then((m) {
      if (m != null && mounted) _openExternal(m);
    });
  }

  @override
  void dispose() {
    _uriSub?.cancel();
    super.dispose();
  }

  void _openExternal(Map<String, dynamic> m) {
    final uri = m['uri'] as String?;
    if (uri == null || !mounted) return;
    final mime = m['mime'] as String?;
    final isAudio = (mime ?? '').startsWith('audio') || RegExp(r'\.(mp3|flac|wav|aac|m4a|ogg|opus|wma)$', caseSensitive: false).hasMatch(uri);
    final item = MediaItem.fromUri(uri, mime: mime, kind: isAudio ? MediaKind.audio : MediaKind.video);
    if (isAudio) {
      ref.read(musicProvider).playQueue([item], 0);
      openNowPlaying(context);
    } else {
      openVideo(context, [item], 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(tabIndexProvider, (previous, next) {
      if (previous == null || previous == next) return;
      final musicPlaying = ref.read(musicProvider).playing;
      final downloads = ref.read(downloadsProvider);
      final downloadActive = downloads.any((task) =>
          task.status == DownloadStatus.running || task.status == DownloadStatus.queued);
      unawaited(AdMobService.instance.showInterstitialIfEligible(
        mediaPlaying: musicPlaying || videoPlaybackActive.value,
        downloadActive: downloadActive,
      ));
    });
    final index = ref.watch(tabIndexProvider);
    _visited.add(index);
    final pages = <Widget>[
      const HomeScreen(),
      const VideosScreen(),
      const MusicScreen(),
      BrowserScreen(key: _browserKey),
      const DownloadsScreen(),
    ];
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (index == 3 && (_browserKey.currentState?.handleBack() ?? false)) return;
        if (index != 0) {
          ref.read(tabIndexProvider.notifier).state = 0;
        } else {
          SystemNavigator.pop();
        }
      },
      child: Scaffold(
        extendBody: false,
        body: IndexedStack(
          index: index,
          children: [for (var i = 0; i < pages.length; i++) _visited.contains(i) ? pages[i] : const SizedBox.shrink()],
        ),
        bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
          if (index != 3) const MiniPlayer(),
          NavigationBar(
            selectedIndex: index,
            onDestinationSelected: (i) => ref.read(tabIndexProvider.notifier).state = i,
            destinations: [
              NavigationDestination(icon: const Icon(Icons.home_outlined), selectedIcon: const Icon(Icons.home_rounded), label: context.t('home')),
              NavigationDestination(icon: const Icon(Icons.movie_outlined), selectedIcon: const Icon(Icons.movie_rounded), label: context.t('videos')),
              NavigationDestination(icon: const Icon(Icons.library_music_outlined), selectedIcon: const Icon(Icons.library_music_rounded), label: context.t('music')),
              NavigationDestination(icon: const Icon(Icons.language_outlined), selectedIcon: const Icon(Icons.language_rounded), label: context.t('browser')),
              NavigationDestination(icon: const Icon(Icons.download_outlined), selectedIcon: const Icon(Icons.download_rounded), label: context.t('downloads')),
            ],
          ),
        ]),
      ),
    );
  }
}
