import 'package:flutter/material.dart';

/// Sabai design tokens. The values are the ones of the web prototype (`apps/web-prototype/src/theme/fontCss.js`), so both
/// apps look like one product. Screens never hardcode a colour, radius or button style: they use this theme and the shared
/// widgets in `core/widgets/`.
abstract final class SabaiSpace {
  static const double page = 16;
  static const double gap = 12;

  /// Lists and work screens on wide windows.
  static const double contentMax = 900;

  /// Forms: one readable column.
  static const double formMax = 600;

  /// Room under the last row so a floating button never covers it.
  static const double fabClearance = 96;
}

abstract final class SabaiRadius {
  static const double field = 14;
  static const double button = 16;
  static const double card = 18;
  static const double dialog = 22;
}

/// What a status means, independent of the module it comes from: the same tone always has the same colour.
enum StatusTone { neutral, info, success, warning, danger }

/// Foreground/background pairs for [StatusTone] (all at least 4.5:1).
@immutable
class SabaiStatusColors extends ThemeExtension<SabaiStatusColors> {
  const SabaiStatusColors({required this.neutral, required this.info, required this.success, required this.warning, required this.danger, required this.star});

  final ({Color fg, Color bg}) neutral;
  final ({Color fg, Color bg}) info;
  final ({Color fg, Color bg}) success;
  final ({Color fg, Color bg}) warning;
  final ({Color fg, Color bg}) danger;

  /// Rating stars.
  final Color star;

  static const light = SabaiStatusColors(
    neutral: (fg: Color(0xFF5C6A64), bg: Color(0xFFEDEAE2)),
    info: (fg: Color(0xFF1D5480), bg: Color(0xFFDCE9F4)),
    success: (fg: Color(0xFF1F6B45), bg: Color(0xFFDDEFE3)),
    warning: (fg: Color(0xFF8A5A17), bg: Color(0xFFF6E4C1)),
    danger: (fg: Color(0xFF8F2E22), bg: Color(0xFFF6DCD6)),
    star: Color(0xFFE3A23C),
  );

  static const dark = SabaiStatusColors(
    neutral: (fg: Color(0xFFB5C4BE), bg: Color(0xFF23312D)),
    info: (fg: Color(0xFF9CC8EC), bg: Color(0xFF1A2D3D)),
    success: (fg: Color(0xFF8FD6AE), bg: Color(0xFF1B3527)),
    warning: (fg: Color(0xFFF0B95C), bg: Color(0xFF3A2E17)),
    danger: (fg: Color(0xFFF2A598), bg: Color(0xFF3C201C)),
    star: Color(0xFFE3A23C),
  );

  static SabaiStatusColors of(BuildContext context) => Theme.of(context).extension<SabaiStatusColors>() ?? light;

  ({Color fg, Color bg}) tone(StatusTone t) => switch (t) {
    StatusTone.neutral => neutral,
    StatusTone.info => info,
    StatusTone.success => success,
    StatusTone.warning => warning,
    StatusTone.danger => danger,
  };

  @override
  SabaiStatusColors copyWith() => this;

  @override
  SabaiStatusColors lerp(SabaiStatusColors? other, double t) => other == null || t < 0.5 ? this : other;
}

const _lightScheme = ColorScheme(
  brightness: Brightness.light,
  primary: Color(0xFF10403D),
  onPrimary: Colors.white,
  primaryContainer: Color(0xFFE4EDEA),
  onPrimaryContainer: Color(0xFF10403D),
  secondary: Color(0xFF1C5C57),
  onSecondary: Colors.white,
  secondaryContainer: Color(0xFFEDEAE2),
  onSecondaryContainer: Color(0xFF16241F),
  tertiary: Color(0xFF8A5A17),
  onTertiary: Colors.white,
  tertiaryContainer: Color(0xFFF6E4C1),
  onTertiaryContainer: Color(0xFF4A2E06),
  error: Color(0xFFC0483A),
  onError: Colors.white,
  errorContainer: Color(0xFFF6DCD6),
  onErrorContainer: Color(0xFF8F2E22),
  surface: Colors.white,
  onSurface: Color(0xFF16241F),
  onSurfaceVariant: Color(0xFF5C6A64),
  surfaceDim: Color(0xFFEDEAE2),
  surfaceBright: Colors.white,
  surfaceContainerLowest: Colors.white,
  surfaceContainerLow: Color(0xFFFAFAF8),
  surfaceContainer: Color(0xFFF5F4F0),
  surfaceContainerHigh: Color(0xFFF1EFE9),
  surfaceContainerHighest: Color(0xFFEDEAE2),
  outline: Color(0xFF7E8A84),
  outlineVariant: Color(0xFFE4E1D8),
  inverseSurface: Color(0xFF16241F),
  onInverseSurface: Color(0xFFFAFAF8),
  inversePrimary: Color(0xFF7CC5BA),
  surfaceTint: Colors.transparent,
);

const _darkScheme = ColorScheme(
  brightness: Brightness.dark,
  // The prototype's lighter pine: its darker one stays under 4.5:1 as text on the dark surface.
  primary: Color(0xFF3A9D91),
  onPrimary: Color(0xFF06211E),
  primaryContainer: Color(0xFF1D312C),
  onPrimaryContainer: Color(0xFFBFE3DC),
  secondary: Color(0xFF7CC5BA),
  onSecondary: Color(0xFF06211E),
  secondaryContainer: Color(0xFF23312D),
  onSecondaryContainer: Color(0xFFEDF1EE),
  tertiary: Color(0xFFF0B95C),
  onTertiary: Color(0xFF4A2E06),
  tertiaryContainer: Color(0xFF3A2E17),
  onTertiaryContainer: Color(0xFFF6E4C1),
  error: Color(0xFFE0705F),
  onError: Color(0xFF2B0D08),
  errorContainer: Color(0xFF3C201C),
  onErrorContainer: Color(0xFFF2A598),
  surface: Color(0xFF17231F),
  onSurface: Color(0xFFEDF1EE),
  onSurfaceVariant: Color(0xFF9FB2AB),
  surfaceDim: Color(0xFF0E1614),
  surfaceBright: Color(0xFF2B3B36),
  surfaceContainerLowest: Color(0xFF0E1614),
  surfaceContainerLow: Color(0xFF17231F),
  surfaceContainer: Color(0xFF1B2824),
  surfaceContainerHigh: Color(0xFF1F2D29),
  surfaceContainerHighest: Color(0xFF23312D),
  outline: Color(0xFF6B7F78),
  outlineVariant: Color(0xFF2B3B36),
  inverseSurface: Color(0xFFEDF1EE),
  onInverseSurface: Color(0xFF16241F),
  inversePrimary: Color(0xFF10403D),
  surfaceTint: Colors.transparent,
);

/// Destructive actions. Filled for the button that does it, outlined where it sits beside a main action.
abstract final class SabaiButtons {
  static ButtonStyle danger(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return FilledButton.styleFrom(backgroundColor: s.error, foregroundColor: s.onError);
  }

  static ButtonStyle dangerOutlined(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return OutlinedButton.styleFrom(foregroundColor: s.error, side: BorderSide(color: s.error, width: 1.5));
  }
}

ThemeData buildSabaiTheme([Brightness brightness = Brightness.light]) {
  final dark = brightness == Brightness.dark;
  final scheme = dark ? _darkScheme : _lightScheme;
  final paper = dark ? const Color(0xFF0E1614) : const Color(0xFFFAFAF8);
  final base = ThemeData(useMaterial3: true, colorScheme: scheme);
  final text = base.textTheme.copyWith(
    headlineMedium: base.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
    headlineSmall: base.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
    titleLarge: base.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
    titleMedium: base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
    titleSmall: base.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
    bodySmall: base.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
  );

  const buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(SabaiRadius.button)));
  const buttonSize = Size(64, 48);
  const buttonPadding = EdgeInsets.symmetric(horizontal: 20, vertical: 12);
  final buttonText = text.labelLarge?.copyWith(fontSize: 15, fontWeight: FontWeight.w700);
  OutlineInputBorder field(Color c, [double w = 1.5]) =>
      OutlineInputBorder(borderRadius: BorderRadius.circular(SabaiRadius.field), borderSide: BorderSide(color: c, width: w));

  return base.copyWith(
    scaffoldBackgroundColor: paper,
    textTheme: text,
    extensions: [dark ? SabaiStatusColors.dark : SabaiStatusColors.light],
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      centerTitle: false,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: text.titleLarge?.copyWith(fontSize: 19, color: scheme.onSurface),
      shape: Border(bottom: BorderSide(color: scheme.outlineVariant)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: buttonSize, padding: buttonPadding, shape: buttonShape, textStyle: buttonText),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: buttonSize,
        padding: buttonPadding,
        shape: buttonShape,
        textStyle: buttonText,
        foregroundColor: scheme.primary,
      ).copyWith(
        side: WidgetStateProperty.resolveWith(
          (s) => BorderSide(color: s.contains(WidgetState.disabled) ? scheme.outlineVariant : scheme.primary, width: 1.5),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: buttonSize,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        shape: buttonShape,
        textStyle: buttonText?.copyWith(fontSize: 14),
        foregroundColor: scheme.primary,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(foregroundColor: scheme.primary)),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: scheme.primary,
      foregroundColor: scheme.onPrimary,
      elevation: 2,
      shape: buttonShape,
      extendedTextStyle: buttonText,
    ),
    cardTheme: CardThemeData(
      color: scheme.surface,
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 6),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(SabaiRadius.card),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: scheme.primary,
      titleTextStyle: text.bodyLarge?.copyWith(fontWeight: FontWeight.w600, color: scheme.onSurface),
      subtitleTextStyle: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
      leadingAndTrailingTextStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w700, color: scheme.primary),
    ),
    expansionTileTheme: const ExpansionTileThemeData(shape: Border(), collapsedShape: Border()),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, thickness: 1, space: 1),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: field(scheme.outline),
      enabledBorder: field(scheme.outline),
      disabledBorder: field(scheme.outlineVariant),
      focusedBorder: field(scheme.primary, 2),
      errorBorder: field(scheme.error),
      focusedErrorBorder: field(scheme.error, 2),
      prefixIconColor: scheme.onSurfaceVariant,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: scheme.surface,
      selectedColor: scheme.primary,
      checkmarkColor: scheme.onPrimary,
      showCheckmark: false,
      side: BorderSide(color: scheme.outlineVariant, width: 1.5),
      shape: const StadiumBorder(),
      labelStyle: text.labelLarge?.copyWith(
        fontWeight: FontWeight.w600,
        color: WidgetStateColor.resolveWith((s) => s.contains(WidgetState.disabled)
            ? scheme.onSurface.withValues(alpha: 0.38)
            : s.contains(WidgetState.selected)
                ? scheme.onPrimary
                : scheme.onSurface),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        minimumSize: buttonSize,
        shape: buttonShape,
        side: BorderSide(color: scheme.outline, width: 1.5),
        selectedBackgroundColor: scheme.primary,
        selectedForegroundColor: scheme.onPrimary,
        textStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surface,
      elevation: 3,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(SabaiRadius.dialog)),
      titleTextStyle: text.titleLarge?.copyWith(fontSize: 19, color: scheme.onSurface),
      contentTextStyle: text.bodyMedium?.copyWith(color: scheme.onSurface),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surface,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: SabaiSpace.formMax),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(SabaiRadius.dialog))),
    ),
    // Fixed, not floating: a floating bar covers the reply box and the pinned buttons.
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.fixed),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surface,
      elevation: 0,
      indicatorColor: scheme.primaryContainer,
      iconTheme: WidgetStateProperty.resolveWith(
          (s) => IconThemeData(color: s.contains(WidgetState.selected) ? scheme.onPrimaryContainer : scheme.onSurfaceVariant)),
      labelTextStyle: WidgetStateProperty.resolveWith((s) {
        final on = s.contains(WidgetState.selected);
        return text.labelMedium?.copyWith(fontWeight: on ? FontWeight.w700 : FontWeight.w500, color: on ? scheme.onSurface : scheme.onSurfaceVariant);
      }),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: scheme.surface,
      indicatorColor: scheme.primaryContainer,
      selectedIconTheme: IconThemeData(color: scheme.onPrimaryContainer),
      unselectedIconTheme: IconThemeData(color: scheme.onSurfaceVariant),
      selectedLabelTextStyle: text.labelMedium?.copyWith(fontWeight: FontWeight.w700, color: scheme.onSurface),
      unselectedLabelTextStyle: text.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: scheme.primary,
      unselectedLabelColor: scheme.onSurfaceVariant,
      indicatorColor: scheme.primary,
      dividerColor: Colors.transparent,
      labelStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w700),
      unselectedLabelStyle: text.labelLarge,
    ),
  );
}
