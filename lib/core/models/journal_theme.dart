import 'package:flutter/material.dart';

/// A visual theme variant for Portion.
///
/// Each variant bundles a background image, card texture, accent colour, and
/// the dark fallback colour shown on iOS when the user over-scrolls past the
/// top or bottom edge of the screen.
///
/// Add future variants by appending enum entries and supplying matching assets
/// in assets/images/. Register new assets in pubspec.yaml before use.
enum JournalTheme {
  warmDesk(
    id: 'warm_desk',
    displayName: 'Warm Desk',
    bgAsset: 'assets/images/desk_texture.jpg',
    cardBgAsset: 'assets/images/aramaic2.jpg',
    cardOpacity: 0.15,
    accentColor: Color(0xFFB85840),
    scaffoldFallbackColor: Color(0xFF3F2E1F),
    cardTextColor: Color(0xFF2C1F14),
  ),
  pastelLight(
    id: 'pastel_light',
    displayName: 'Pastel Light',
    bgAsset: 'assets/images/pastel1.jpg',
    cardBgAsset: 'assets/images/aramaic2.jpg',
    cardOpacity: 0.15,
    accentColor: Color(0xFF4A5A6B),
    scaffoldFallbackColor: Color(0xFF3F2E1F),
    cardTextColor: Color(0xFF1E2C3A),
  ),
  pastelDark(
    id: 'pastel_dark',
    displayName: 'Pastel Dark',
    bgAsset: 'assets/images/pastel2.jpg',
    cardBgAsset: 'assets/images/aramaic2.jpg',
    cardOpacity: 0.15,
    accentColor: Color(0xFF4A5A6B),
    scaffoldFallbackColor: Color(0xFF2A2A3A),
    cardTextColor: Color(0xFF1A2030),
  ),
  warmDesk2(
    id: 'warm_desk_2',
    displayName: 'Warm Desk II',
    bgAsset: 'assets/images/desk_texture2.jpg',
    cardBgAsset: 'assets/images/aramaic2.jpg',
    cardOpacity: 0.15,
    accentColor: Color(0xFFB85840),
    scaffoldFallbackColor: Color(0xFF3F2E1F),
    cardTextColor: Color(0xFF2C1F14),
  ),
  hebrewScript(
    id: 'hebrew_script',
    displayName: 'Hebrew Script',
    bgAsset: 'assets/images/HebrewSm.jpg',
    cardBgAsset: 'assets/images/HebrewBig.jpg',
    cardOpacity: 0.12,
    accentColor: Color(0xFFB85840),
    scaffoldFallbackColor: Color(0xFF2C1A08),
    cardTextColor: Color(0xFF2C1F14),
  ),
  smokyForest(
    id: 'smoky_forest',
    displayName: 'Smoky Forest',
    bgAsset: 'assets/images/SmokyForest.jpg',
    cardBgAsset: 'assets/images/aramaic2.jpg',
    cardOpacity: 0.12,
    accentColor: Color(0xFFB85840),
    scaffoldFallbackColor: Color(0xFF0F1F0F),
    cardTextColor: Color(0xFF1A2A1A),
  ),
  sunRays(
    id: 'sun_rays',
    displayName: 'Sun Rays',
    bgAsset: 'assets/images/SunRays1.jpg',
    cardBgAsset: 'assets/images/aramaic2.jpg',
    cardOpacity: 0.15,
    accentColor: Color(0xFFB85840),
    scaffoldFallbackColor: Color(0xFF3A2000),
    cardTextColor: Color(0xFF2C1A00),
  ),
  goldenHour(
    id: 'golden_hour',
    displayName: 'Golden Hour',
    bgAsset: 'assets/images/SunRays2.jpg',
    cardBgAsset: 'assets/images/aramaic2.jpg',
    cardOpacity: 0.15,
    accentColor: Color(0xFFB85840),
    scaffoldFallbackColor: Color(0xFF3A2800),
    cardTextColor: Color(0xFF2C2000),
  ),
  portal(
    id: 'portal',
    displayName: 'Portal',
    bgAsset: 'assets/images/Portal.jpg',
    cardBgAsset: 'assets/images/aramaic2.jpg',
    cardOpacity: 0.10,
    accentColor: Color(0xFFB85840),
    scaffoldFallbackColor: Color(0xFF0A0A1A),
    cardTextColor: Color(0xFF1A1A2A),
  ),
  starryMount(
    id: 'starry_mount',
    displayName: 'Starry Summit',
    bgAsset: 'assets/images/MountStarry.jpg',
    cardBgAsset: 'assets/images/aramaic2.jpg',
    cardOpacity: 0.10,
    accentColor: Color(0xFFB85840),
    scaffoldFallbackColor: Color(0xFF050A1A),
    cardTextColor: Color(0xFF1A2030),
  ),
  milkyWay(
    id: 'milky_way',
    displayName: 'Milky Way',
    bgAsset: 'assets/images/MountMilkyWay.jpg',
    cardBgAsset: 'assets/images/aramaic2.jpg',
    cardOpacity: 0.10,
    accentColor: Color(0xFFB85840),
    scaffoldFallbackColor: Color(0xFF03050F),
    cardTextColor: Color(0xFF1A1A2A),
  );

  // ── Future variants ────────────────────────────────────────────────────────
  // Add entries here when assets are ready, e.g.:
  //
  // pastel(
  //   id: 'pastel',
  //   displayName: 'Pastel',
  //   bgAsset: 'assets/images/bg_pastel.jpg',
  //   cardBgAsset: 'assets/images/card_pastel.jpg',
  //   cardOpacity: 0.12,
  //   accentColor: Color(0xFF7A9E7E),
  //   scaffoldFallbackColor: Color(0xFF3A4A3A),
  // ),

  const JournalTheme({
    required this.id,
    required this.displayName,
    required this.bgAsset,
    required this.cardBgAsset,
    required this.cardOpacity,
    required this.accentColor,
    required this.scaffoldFallbackColor,
    required this.cardTextColor,
  });

  final String id;
  final String displayName;
  final String bgAsset;
  final String cardBgAsset;
  final double cardOpacity;
  final Color accentColor;

  /// Dark solid colour shown on iOS over-scroll edges and as the Scaffold
  /// background behind the scrollable content.
  final Color scaffoldFallbackColor;

  /// Text and icon colour for content inside cards (adapts to card background).
  final Color cardTextColor;

  static JournalTheme fromId(String id) => JournalTheme.values.firstWhere(
    (t) => t.id == id,
    orElse: () => JournalTheme.warmDesk,
  );
}
