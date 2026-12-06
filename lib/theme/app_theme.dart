import 'dart:ui';

import 'package:flutter/material.dart';

import '../data/settings.dart';

class ThemeSpec {
  const ThemeSpec(this.id, this.nameKey, this.accent, this.darkBg);
  final String id;
  final String nameKey;
  final Color accent;
  final Color darkBg;
}

const List<ThemeSpec> kThemes = [
  ThemeSpec('gold', 'theme_gold', Color(0xFFFFD700), Color(0xFF000000)),
  ThemeSpec('midnight', 'theme_midnight', Color(0xFF5B8CFF), Color(0xFF050B1C)),
  ThemeSpec('emerald', 'theme_emerald', Color(0xFF2ECC71), Color(0xFF03130C)),
  ThemeSpec('purple', 'theme_purple', Color(0xFFB36BFF), Color(0xFF0B0518)),
  ThemeSpec('crimson', 'theme_crimson', Color(0xFFFF3B5C), Color(0xFF110306)),
  ThemeSpec('silver', 'theme_silver', Color(0xFFC9CFD8), Color(0xFF08090B)),
  ThemeSpec('rosegold', 'theme_rosegold', Color(0xFFE9A598), Color(0xFF130A0A)),
  ThemeSpec('ocean', 'theme_ocean', Color(0xFF00B4D8), Color(0xFF021219)),
  ThemeSpec('custom', 'theme_custom', Color(0xFFFFD700), Color(0xFF000000)),
];

const List<Color> kAccentChoices = [
  Color(0xFFFFD700), Color(0xFFFF9F1C), Color(0xFFFF3B5C), Color(0xFFE056FD), Color(0xFF7C4DFF), Color(0xFF5B8CFF),
  Color(0xFF00B4D8), Color(0xFF1DE9B6), Color(0xFF2ECC71), Color(0xFFB8E000), Color(0xFFFFFFFF), Color(0xFFE9A598),
];

Color onColor(Color c) => ThemeData.estimateBrightnessForColor(c) == Brightness.dark ? Colors.white : Colors.black;

/// Brand tokens exposed to widgets through Theme.of(context).extension<Brand>().
class Brand extends ThemeExtension<Brand> {
  const Brand({
    required this.accent,
    required this.accentText,
    required this.cardStyle,
    required this.compact,
    required this.isDark,
    required this.reduceMotion,
  });

  final Color accent;
  final Color accentText; // readable accent for text/icons on the current background
  final String cardStyle;
  final bool compact;
  final bool isDark;
  final bool reduceMotion;

  static Brand of(BuildContext c) => Theme.of(c).extension<Brand>()!;

  Duration dur(int ms) => reduceMotion ? Duration.zero : Duration(milliseconds: ms);

  @override
  Brand copyWith({Color? accent}) => Brand(
      accent: accent ?? this.accent,
      accentText: accentText,
      cardStyle: cardStyle,
      compact: compact,
      isDark: isDark,
      reduceMotion: reduceMotion);

  @override
  Brand lerp(ThemeExtension<Brand>? other, double t) => this;
}

class _NoTransitions extends PageTransitionsBuilder {
  const _NoTransitions();
  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation,
          Animation<double> secondaryAnimation, Widget child) =>
      child;
}

Color accentFor(Settings s) {
  final id = s.str('themeId');
  if (id == 'custom') return Color(s.integer('customAccent'));
  return kThemes.firstWhere((t) => t.id == id, orElse: () => kThemes.first).accent;
}

Color _darkBg(Settings s) {
  switch (s.str('bgStyle')) {
    case 'black':
      return Colors.black;
    case 'graphite':
      return const Color(0xFF141416);
    default:
      final id = s.str('themeId');
      return kThemes.firstWhere((t) => t.id == id, orElse: () => kThemes.first).darkBg;
  }
}

ThemeData buildTheme(Brightness b, Settings s, {required bool reduceMotion}) {
  final dark = b == Brightness.dark;
  final accent = accentFor(s);
  final bg = dark ? _darkBg(s) : const Color(0xFFFAF7F0);
  final surface = dark ? Color.lerp(bg, Colors.white, 0.08)! : Colors.white;
  final surfaceHigh = dark ? Color.lerp(bg, Colors.white, 0.14)! : const Color(0xFFF1ECE0);
  final fg = dark ? const Color(0xFFF5F2EA) : const Color(0xFF1B1A17);
  final hsl = HSLColor.fromColor(accent);
  final accentText = dark ? accent : hsl.withLightness(hsl.lightness.clamp(0.0, 0.34)).withSaturation((hsl.saturation).clamp(0.0, 0.95)).toColor();
  final onAccent = onColor(accent);

  final scheme = ColorScheme(
    brightness: b,
    primary: accent,
    onPrimary: onAccent,
    secondary: accent,
    onSecondary: onAccent,
    error: dark ? const Color(0xFFFF6B6B) : const Color(0xFFB3261E),
    onError: Colors.white,
    surface: bg,
    onSurface: fg,
    surfaceContainerLowest: bg,
    surfaceContainerLow: surface,
    surfaceContainer: surface,
    surfaceContainerHigh: surfaceHigh,
    surfaceContainerHighest: surfaceHigh,
    onSurfaceVariant: fg.withValues(alpha: 0.72),
    outline: fg.withValues(alpha: 0.28),
    outlineVariant: fg.withValues(alpha: 0.12),
    primaryContainer: accent.withValues(alpha: dark ? 0.22 : 0.35),
    onPrimaryContainer: fg,
  );

  final compact = s.str('density') == 'compact';
  final base = ThemeData(brightness: b, useMaterial3: true, colorScheme: scheme);

  return base.copyWith(
    scaffoldBackgroundColor: bg,
    canvasColor: bg,
    visualDensity: compact ? VisualDensity.compact : VisualDensity.standard,
    splashFactory: reduceMotion ? NoSplash.splashFactory : InkRipple.splashFactory,
    pageTransitionsTheme: PageTransitionsTheme(builders: {
      TargetPlatform.android: reduceMotion ? const _NoTransitions() : const FadeForwardsPageTransitionsBuilder(),
    }),
    textTheme: base.textTheme.apply(bodyColor: fg, displayColor: fg),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      foregroundColor: fg,
      titleTextStyle: TextStyle(color: fg, fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: 0.2),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: dark ? Color.lerp(bg, Colors.white, 0.04) : Colors.white,
      indicatorColor: accent.withValues(alpha: dark ? 0.2 : 0.4),
      surfaceTintColor: Colors.transparent,
      height: compact ? 62 : 70,
      labelTextStyle: WidgetStatePropertyAll(TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: fg)),
      iconTheme: WidgetStateProperty.resolveWith((st) => IconThemeData(color: st.contains(WidgetState.selected) ? (dark ? accent : Colors.black) : fg.withValues(alpha: 0.7))),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: accent,
      thumbColor: accent,
      inactiveTrackColor: fg.withValues(alpha: 0.18),
      overlayColor: accent.withValues(alpha: 0.15),
      trackHeight: 3,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: accent, linearTrackColor: fg.withValues(alpha: 0.12)),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((st) => st.contains(WidgetState.selected) ? onAccent : fg.withValues(alpha: 0.7)),
      trackColor: WidgetStateProperty.resolveWith((st) => st.contains(WidgetState.selected) ? accent : fg.withValues(alpha: 0.18)),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: accent,
        foregroundColor: onAccent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      ),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: accentText)),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: fg,
        side: BorderSide(color: accent.withValues(alpha: 0.6)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(backgroundColor: accent, foregroundColor: onAccent),
    chipTheme: ChipThemeData(
      backgroundColor: surfaceHigh,
      selectedColor: accent.withValues(alpha: dark ? 0.28 : 0.5),
      side: BorderSide(color: fg.withValues(alpha: 0.1)),
      labelStyle: TextStyle(color: fg, fontSize: 13),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: dark ? Color.lerp(bg, Colors.white, 0.1) : Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: dark ? Color.lerp(bg, Colors.white, 0.08) : Colors.white,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surfaceHigh,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: accent, width: 1.5)),
    ),
    dividerTheme: DividerThemeData(color: fg.withValues(alpha: 0.08)),
    listTileTheme: ListTileThemeData(iconColor: accentText, contentPadding: const EdgeInsets.symmetric(horizontal: 16)),
    tabBarTheme: TabBarThemeData(
      labelColor: accentText,
      unselectedLabelColor: fg.withValues(alpha: 0.6),
      indicatorColor: accent,
      dividerColor: Colors.transparent,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark ? const Color(0xFF2A2A2E) : const Color(0xFF2B2A27),
      contentTextStyle: const TextStyle(color: Colors.white),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    extensions: [
      Brand(
        accent: accent,
        accentText: accentText,
        cardStyle: s.str('cardStyle'),
        compact: compact,
        isDark: dark,
        reduceMotion: reduceMotion,
      ),
    ],
  );
}

/// Card surface following the user's card style (glass / solid / outlined).
class AppCard extends StatelessWidget {
  const AppCard({super.key, required this.child, this.padding, this.radius = 20, this.blur = false, this.onTap, this.margin});
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final double radius;
  final bool blur;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    final brand = Brand.of(context);
    final cs = Theme.of(context).colorScheme;
    final dark = brand.isDark;
    BoxDecoration deco;
    switch (brand.cardStyle) {
      case 'solid':
        deco = BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(radius));
        break;
      case 'outlined':
        deco = BoxDecoration(
            borderRadius: BorderRadius.circular(radius), border: Border.all(color: brand.accent.withValues(alpha: 0.55), width: 1));
        break;
      default:
        deco = BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: dark
                ? [Colors.white.withValues(alpha: 0.10), Colors.white.withValues(alpha: 0.04)]
                : [Colors.white.withValues(alpha: 0.95), Colors.white.withValues(alpha: 0.7)],
          ),
          border: Border.all(color: (dark ? Colors.white : brand.accent).withValues(alpha: dark ? 0.12 : 0.25)),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.35 : 0.06), blurRadius: 18, offset: const Offset(0, 6))],
        );
    }
    Widget w = Container(decoration: deco, padding: padding, child: child);
    if (blur && brand.cardStyle == 'glass') {
      w = ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18), child: w));
    }
    if (onTap != null) {
      w = Material(
        color: Colors.transparent,
        child: InkWell(borderRadius: BorderRadius.circular(radius), onTap: onTap, child: w),
      );
    }
    if (margin != null) w = Padding(padding: margin!, child: w);
    return w;
  }
}

/// Gold gradient used for hero accents.
LinearGradient goldGradient(Color accent) => LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [accent, Color.lerp(accent, Colors.black, 0.35)!],
    );
