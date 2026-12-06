import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/settings.dart';
import '../localization/l10n.dart';
import '../navigation/app_shell.dart';
import '../theme/app_theme.dart';

class GoldenApp extends ConsumerStatefulWidget {
  const GoldenApp({super.key});
  @override
  ConsumerState<GoldenApp> createState() => _GoldenAppState();
}

class _GoldenAppState extends ConsumerState<GoldenApp> with WidgetsBindingObserver {
  bool _systemReduce = ui.PlatformDispatcher.instance.accessibilityFeatures.disableAnimations;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAccessibilityFeatures() {
    setState(() => _systemReduce = ui.PlatformDispatcher.instance.accessibilityFeatures.disableAnimations);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider);
    final l10n = ref.watch(l10nProvider);
    final reduce = _systemReduce || s.flag('reduceMotion');
    final mode = switch (s.str('themeMode')) {
      'dark' => ThemeMode.dark,
      'light' => ThemeMode.light,
      _ => ThemeMode.system,
    };
    return MaterialApp(
      title: 'GOLDEN PLAYER',
      debugShowCheckedModeBanner: false,
      themeMode: mode,
      theme: buildTheme(Brightness.light, s, reduceMotion: reduce),
      darkTheme: buildTheme(Brightness.dark, s, reduceMotion: reduce),
      themeAnimationDuration: reduce ? Duration.zero : const Duration(milliseconds: 250),
      locale: l10n.locale,
      supportedLocales: [for (final l in kLanguages) Locale(l.$1)],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) {
        final theme = Theme.of(context);
        final dark = theme.brightness == Brightness.dark;
        final navColor = theme.navigationBarTheme.backgroundColor ?? theme.scaffoldBackgroundColor;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
            statusBarBrightness: dark ? Brightness.dark : Brightness.light,
            systemNavigationBarColor: navColor,
            systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
            systemNavigationBarDividerColor: Colors.transparent,
          ),
          child: L10nScope(
            l10n: l10n,
            child: MediaQuery(
              // respect the user's font scale but keep layouts usable
              data: MediaQuery.of(context).copyWith(textScaler: MediaQuery.of(context).textScaler.clamp(minScaleFactor: 0.8, maxScaleFactor: 1.6)),
              child: child ?? const SizedBox.shrink(),
            ),
          ),
        );
      },
      home: const AppShell(),
    );
  }
}
