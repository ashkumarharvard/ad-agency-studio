import 'package:material_ui/material_ui.dart';

/// Brand palette: hues from the AdForge logo, neutrals and structure from the style guide.
abstract final class Brand {
  static const navy = Color(0xFF0B3A80);
  static const navyDark = Color(0xFF072A5E);
  static const sky = Color(0xFF1090D0);
  static const gold = Color(0xFFF0C000);
  static const goldText = Color(0xFF7A5E00);
  static const ink = Color(0xFF1E1E1E);
  static const charcoal = Color(0xFF4B4B4B);
  static const greige = Color(0xFFE0DCD4);
  static const midGreige = Color(0xFFEFEDE7);
  static const cream = Color(0xFFF9F7EE);

  static const serif = 'EB Garamond';
  static const sans = 'Inter';

  /// The guide calls for angular controls; a small radius keeps touch targets legible.
  static const radius = 4.0;
  static final shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(radius),
  );

  /// Persistent navigation sits on dark navy with a gold selection indicator.
  static const navForeground = Colors.white;
  static const navMuted = Color(0xCCFFFFFF);

  static const logo = 'assets/brand/logo.png';
  static const logoMark = 'assets/brand/logo_mark.png';

  static ThemeData theme() {
    final scheme = ColorScheme.fromSeed(seedColor: navy).copyWith(
      primary: navy,
      onPrimary: Colors.white,
      primaryContainer: const Color(0xFFD7E3F6),
      onPrimaryContainer: navyDark,
      secondary: const Color(0xFF0A6FA6),
      onSecondary: Colors.white,
      secondaryContainer: const Color(0xFFD3ECF8),
      onSecondaryContainer: const Color(0xFF04344F),
      tertiary: goldText,
      onTertiary: Colors.white,
      tertiaryContainer: gold,
      onTertiaryContainer: ink,
      surface: const Color(0xFFFCFBF8),
      onSurface: ink,
      onSurfaceVariant: charcoal,
      surfaceContainerLowest: Colors.white,
      surfaceContainerLow: cream,
      surfaceContainer: midGreige,
      surfaceContainerHigh: const Color(0xFFE8E5DE),
      surfaceContainerHighest: greige,
      outline: const Color(0xFF857F74),
      outlineVariant: const Color(0xFFD6D1C7),
    );
    final base = ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      fontFamily: sans,
    );
    final t = base.textTheme;
    TextStyle? serifStyle(TextStyle? s, {FontWeight w = FontWeight.w600}) =>
        s?.copyWith(fontFamily: serif, fontWeight: w, color: ink);
    final text = t.copyWith(
      displayLarge: serifStyle(t.displayLarge),
      displayMedium: serifStyle(t.displayMedium),
      displaySmall: serifStyle(t.displaySmall),
      headlineLarge: serifStyle(t.headlineLarge),
      headlineMedium: serifStyle(t.headlineMedium),
      headlineSmall: serifStyle(t.headlineSmall),
      titleLarge: serifStyle(t.titleLarge, w: FontWeight.w700),
      titleMedium: t.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      titleSmall: t.titleSmall?.copyWith(fontWeight: FontWeight.w600),
      labelLarge: t.labelLarge?.copyWith(
        fontWeight: FontWeight.w600,
        letterSpacing: 0.3,
      ),
    );
    final buttonShape = WidgetStatePropertyAll<OutlinedBorder>(shape);
    final navLabel = TextStyle(
      fontFamily: sans,
      fontSize: 12,
      fontWeight: FontWeight.w600,
    );
    return base.copyWith(
      textTheme: text,
      scaffoldBackgroundColor: scheme.surface,
      appBarTheme: AppBarTheme(
        backgroundColor: navyDark,
        foregroundColor: navForeground,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: text.titleLarge?.copyWith(color: navForeground),
        iconTheme: const IconThemeData(color: navForeground),
        actionsIconTheme: const IconThemeData(color: navForeground),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: navyDark,
        surfaceTintColor: Colors.transparent,
        indicatorColor: gold,
        indicatorShape: shape,
        iconTheme: WidgetStateProperty.resolveWith(
          (s) => IconThemeData(
            color: s.contains(WidgetState.selected) ? ink : navMuted,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (s) => navLabel.copyWith(
            color: s.contains(WidgetState.selected) ? navForeground : navMuted,
          ),
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: navyDark,
        indicatorColor: gold,
        indicatorShape: shape,
        selectedIconTheme: const IconThemeData(color: ink),
        unselectedIconTheme: const IconThemeData(color: navMuted),
        selectedLabelTextStyle: navLabel.copyWith(color: navForeground),
        unselectedLabelTextStyle: navLabel.copyWith(color: navMuted),
      ),
      navigationDrawerTheme: NavigationDrawerThemeData(
        backgroundColor: navyDark,
        surfaceTintColor: Colors.transparent,
        indicatorColor: gold,
        indicatorShape: shape,
        iconTheme: WidgetStateProperty.resolveWith(
          (s) => IconThemeData(
            color: s.contains(WidgetState.selected) ? ink : navMuted,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (s) => TextStyle(
            fontFamily: sans,
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: s.contains(WidgetState.selected) ? ink : navForeground,
          ),
        ),
      ),
      drawerTheme: const DrawerThemeData(
        backgroundColor: navyDark,
        shape: RoundedRectangleBorder(),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(shape: buttonShape),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ButtonStyle(shape: buttonShape),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(shape: buttonShape),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          shape: buttonShape,
          foregroundColor: const WidgetStatePropertyAll(goldText),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(shape: buttonShape),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: gold,
        foregroundColor: ink,
        shape: shape,
      ),
      chipTheme: ChipThemeData(shape: shape),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(radius)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radius),
          borderSide: BorderSide(color: scheme.outline),
        ),
      ),
      dialogTheme: DialogThemeData(
        shape: shape,
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
      ),
      snackBarTheme: SnackBarThemeData(
        shape: shape,
        behavior: SnackBarBehavior.floating,
        backgroundColor: ink,
        actionTextColor: gold,
      ),
      popupMenuTheme: PopupMenuThemeData(shape: shape, color: Colors.white),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          shape: buttonShape,
          backgroundColor: const WidgetStatePropertyAll(Colors.white),
        ),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: navy,
        indicatorColor: gold,
        unselectedLabelColor: charcoal,
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant),
      // Desktop scrollbars stay visible so users can tell a pane scrolls.
      scrollbarTheme: ScrollbarThemeData(
        thumbVisibility: const WidgetStatePropertyAll(true),
        thickness: const WidgetStatePropertyAll(8),
        radius: const Radius.circular(4),
        thumbColor: WidgetStateProperty.resolveWith(
          (s) =>
              s.contains(WidgetState.dragged) || s.contains(WidgetState.hovered)
              ? charcoal
              : charcoal.withValues(alpha: 0.5),
        ),
      ),
      listTileTheme: ListTileThemeData(shape: shape),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: ink,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

/// The AdForge lightning mark on a cream tile, readable on the navy navigation.
class BrandMark extends StatelessWidget {
  final double size;
  const BrandMark({super.key, this.size = 40});

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    padding: EdgeInsets.all(size * 0.08),
    decoration: BoxDecoration(
      color: Brand.cream,
      borderRadius: BorderRadius.circular(Brand.radius),
    ),
    child: Image.asset(Brand.logoMark, fit: BoxFit.contain),
  );
}
