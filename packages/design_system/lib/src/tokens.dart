import 'package:material_ui/material_ui.dart';

abstract final class PosSpace {
  static const xs = 4.0,
      sm = 8.0,
      md = 12.0,
      lg = 16.0,
      xl = 24.0,
      xxl = 32.0,
      xxxl = 48.0,
      max = 64.0;
}

abstract final class PosLayout {
  static const compact = 600.0, expanded = 840.0, desktop = 1200.0;
  static const target = 48.0, send = 56.0, pay = 64.0;
  static const r4 = Radius.circular(4),
      r8 = Radius.circular(8),
      r12 = Radius.circular(12),
      r16 = Radius.circular(16);
  static const press = Duration(milliseconds: 100);
  static const add = Duration(milliseconds: 150);
  static const tab = Duration(milliseconds: 150);
  static const sheet = Duration(milliseconds: 200);
  static const success = Duration(milliseconds: 275);

  static Duration motion(BuildContext context, Duration duration) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : duration;
}

abstract final class PosCompact {
  static const panel = 12.0;
  static const chrome = 10.0;
  static const gap = 6.0;
  static const controlPadding = 10.0;
  static const icon = 18.0;
  static const hairline = .75;
  static const cardHeight = 96.0;
  static const cardTextInset = 5.0;
  static const cardNameHeight = 30.0;
  static const tableRow = PosLayout.target;
  static const tableRowMax = 52.0;
  static const tablePaging = 8;
  static double typeSize(double size) =>
      (size * .75).clamp(11, double.infinity);
  static bool largeText(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(16) > 20;
}

enum PosBrand {
  forest(0xFF173E35, 0xFF9DCCB4),
  carbon(0xFF242629, 0xFFD6D8DD),
  ocean(0xFF1E40AF, 0xFF93B8FF),
  terracotta(0xFF9A3412, 0xFFFFC1A1),
  plum(0xFF6B3A75, 0xFFE5B6EC);

  const PosBrand(this.light, this.dark);
  final int light, dark;
}

enum PosTone {
  success(0xFF166534, 0xFFDCFCE7, Icons.check_circle_outline),
  warning(0xFF92400E, 0xFFFEF3C7, Icons.schedule_outlined),
  danger(0xFFB91C1C, 0xFFFEE2E2, Icons.error_outline),
  info(0xFF1D4ED8, 0xFFDBEAFE, Icons.info_outline);

  const PosTone(this.ink, this.fill, this.icon);
  final int ink, fill;
  final IconData icon;
}

abstract final class PosTheme {
  static const forest50 = Color(0xFFEAF3EF);
  static const forest200 = Color(0xFFC5DDD2);
  static const forest300 = Color(0xFF8CB9A6);
  static const forest600 = Color(0xFF39745E);

  static ThemeData build(PosBrand brand, Brightness brightness, Locale locale) {
    final dark = brightness == Brightness.dark;
    final primary = Color(dark ? brand.dark : brand.light);
    final surface = Color(dark ? 0xFF1D231F : 0xFFFFFFFF);
    final canvas = Color(dark ? 0xFF111513 : 0xFFF7F8F5);
    final ink = Color(dark ? 0xFFF4F6F4 : 0xFF171C19);
    final muted = Color(dark ? 0xFFB2BCB5 : 0xFF52605A);
    final border = Color(dark ? 0xFF434E46 : 0xFFE2E6E2);
    final tint = dark
        ? Color.alphaBlend(primary.withValues(alpha: .14), surface)
        : brand == PosBrand.forest
        ? forest50
        : Color.alphaBlend(primary.withValues(alpha: .08), surface);
    final family = switch (locale.languageCode) {
      'lo' => 'NotoSansLao',
      'th' => 'NotoSansThai',
      _ => 'Inter',
    };
    const fallbacks = [
      'packages/pos_design_system/Inter',
      'packages/pos_design_system/NotoSansLao',
      'packages/pos_design_system/NotoSansThai',
    ];
    TextStyle type(double size, [FontWeight weight = FontWeight.w400]) =>
        TextStyle(
          fontFamily: 'packages/pos_design_system/$family',
          fontFamilyFallback: fallbacks,
          fontSize: PosCompact.typeSize(size),
          fontWeight: weight,
          height: 1.36,
          fontFeatures: const [FontFeature.tabularFigures()],
        );
    final colors =
        ColorScheme.fromSeed(
          seedColor: primary,
          brightness: brightness,
        ).copyWith(
          primary: primary,
          onPrimary: dark ? const Color(0xFF111513) : Colors.white,
          primaryContainer: tint,
          onPrimaryContainer: dark ? primary : Color(brand.light),
          surface: surface,
          onSurface: ink,
          onSurfaceVariant: muted,
          surfaceContainerLowest: canvas,
          surfaceContainerLow: canvas,
          surfaceContainer: surface,
          surfaceContainerHigh: tint,
          outline: muted,
          outlineVariant: border,
          error: Color(dark ? 0xFFFCA5A5 : PosTone.danger.ink),
        );
    return ThemeData(
      useMaterial3: true,
      fontFamily: 'packages/pos_design_system/$family',
      fontFamilyFallback: fallbacks,
      brightness: brightness,
      colorScheme: colors,
      scaffoldBackgroundColor: canvas,
      focusColor: dark
          ? primary.withValues(alpha: .32)
          : primary.withValues(alpha: .22),
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      textTheme: TextTheme(
        headlineLarge: type(32, FontWeight.w600),
        headlineSmall: type(24, FontWeight.w600),
        titleLarge: type(20, FontWeight.w600),
        titleMedium: type(16, FontWeight.w600),
        titleSmall: type(14, FontWeight.w500),
        bodyLarge: type(16),
        bodyMedium: type(16),
        bodySmall: type(12),
        labelLarge: type(14, FontWeight.w500),
        labelMedium: type(14, FontWeight.w500),
        labelSmall: type(12, FontWeight.w500),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        contentPadding: const EdgeInsets.all(PosCompact.controlPadding),
        constraints: const BoxConstraints(minHeight: PosLayout.target),
        border: const OutlineInputBorder(
          borderRadius: BorderRadius.all(PosLayout.r8),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: const BorderRadius.all(PosLayout.r8),
          borderSide: BorderSide(color: muted),
        ),
      ),
    );
  }
}
