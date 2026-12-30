import 'package:material_ui/material_ui.dart';

enum VellumOpticsMode {
  paper,
  sepia,
  eInk,
  midnight,
}

class VellumOpticsTheme {
  final VellumOpticsMode mode;
  final String label;
  final Color background;
  final Color surface;
  final Color ink;
  final Color secondaryInk;
  final Color accent;
  final Color border;
  final bool isDark;

  const VellumOpticsTheme({
    required this.mode,
    required this.label,
    required this.background,
    required this.surface,
    required this.ink,
    required this.secondaryInk,
    required this.accent,
    required this.border,
    required this.isDark,
  });

  static const VellumOpticsTheme paper = VellumOpticsTheme(
    mode: VellumOpticsMode.paper,
    label: 'Paper',
    background: Color(0xFFFAF8F5),
    surface: Color(0xFFF3EFE8),
    ink: Color(0xFF1C1917),
    secondaryInk: Color(0xFF6B635B),
    accent: Color(0xFF8C5E3C),
    border: Color(0xFFE5DFD5),
    isDark: false,
  );

  static const VellumOpticsTheme sepia = VellumOpticsTheme(
    mode: VellumOpticsMode.sepia,
    label: 'Sepia',
    background: Color(0xFFF4ECD8),
    surface: Color(0xFFEBE0C6),
    ink: Color(0xFF3D2E1E),
    secondaryInk: Color(0xFF7A6550),
    accent: Color(0xFF9E5A2B),
    border: Color(0xFFDCD0B4),
    isDark: false,
  );

  static const VellumOpticsTheme eInk = VellumOpticsTheme(
    mode: VellumOpticsMode.eInk,
    label: 'E-Ink',
    background: Color(0xFFE8E9E4),
    surface: Color(0xFFDADCD5),
    ink: Color(0xFF0B0C0C),
    secondaryInk: Color(0xFF4A4D4A),
    accent: Color(0xFF1E2220),
    border: Color(0xFFC4C7BE),
    isDark: false,
  );

  static const VellumOpticsTheme midnight = VellumOpticsTheme(
    mode: VellumOpticsMode.midnight,
    label: 'Midnight',
    background: Color(0xFF141311),
    surface: Color(0xFF1E1C19),
    ink: Color(0xFFE6DFD3),
    secondaryInk: Color(0xFF9E9589),
    accent: Color(0xFFD4A373),
    border: Color(0xFF2D2A26),
    isDark: true,
  );

  static VellumOpticsTheme fromMode(VellumOpticsMode mode) {
    switch (mode) {
      case VellumOpticsMode.paper:
        return paper;
      case VellumOpticsMode.sepia:
        return sepia;
      case VellumOpticsMode.eInk:
        return eInk;
      case VellumOpticsMode.midnight:
        return midnight;
    }
  }

  /// 0% CPU GPU-level 4x5 ColorMatrix for circadian warmth & contrast calibration.
  /// [warmth] in [0.0, 1.0] attenuates blue light and warms highlights.
  /// [contrast] in [0.8, 1.4] calibrates E-Ink / reading crispness.
  static ColorFilter buildOpticsColorFilter({
    required double warmth,
    required double contrast,
    required VellumOpticsMode mode,
  }) {
    final w = warmth.clamp(0.0, 1.0);
    final c = (mode == VellumOpticsMode.eInk ? contrast * 1.12 : contrast)
        .clamp(0.75, 1.45);
    final translate = 128.0 * (1.0 - c);

    final rScale = c * (1.0 + 0.04 * w);
    final gScale = c * (1.0 - 0.03 * w);
    final bScale = c * (1.0 - 0.24 * w);

    // For E-Ink, desaturate slightly for crisp monochrome-like paper feel
    if (mode == VellumOpticsMode.eInk) {
      const lumR = 0.299;
      const lumG = 0.587;
      const lumB = 0.114;
      const sat = 0.25;
      const invSat = 1.0 - sat;
      return ColorFilter.matrix(<double>[
        (invSat * lumR + sat) * rScale, invSat * lumG * rScale, invSat * lumB * rScale, 0, translate,
        invSat * lumR * gScale, (invSat * lumG + sat) * gScale, invSat * lumB * gScale, 0, translate,
        invSat * lumR * bScale, invSat * lumG * bScale, (invSat * lumB + sat) * bScale, 0, translate,
        0, 0, 0, 1, 0,
      ]);
    }

    return ColorFilter.matrix(<double>[
      rScale, 0, 0, 0, translate,
      0, gScale, 0, 0, translate,
      0, 0, bScale, 0, translate,
      0, 0, 0, 1, 0,
    ]);
  }
}

class VellumHighlightPalette {
  static const List<Color> colors = [
    Color(0xFFFDE68A), // Amber Gold
    Color(0xFFA7F3D0), // Sage Leaf
    Color(0xFFFECDD3), // Terracotta Rose
    Color(0xFFBAE6FD), // Cerulean Ink
  ];

  static const List<String> names = [
    'Amber Gold',
    'Sage Leaf',
    'Terracotta Rose',
    'Cerulean Ink',
  ];
}
