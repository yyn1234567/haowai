import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

// app 里所有会随浅色/深色变化的颜色集中在这里
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.title,
    required this.body,
    required this.meta,
    required this.divider,
    required this.ongoingBg,
    required this.ongoingFg,
    required this.soonBg,
    required this.soonFg,
    required this.expiredBg,
    required this.expiredFg,
    required this.danger,
    required this.imagePlaceholder,
    required this.primaryButton,
    required this.primaryButtonFg,
    required this.pinnedBar,
  });

  final Color title;
  final Color body;
  final Color meta;
  final Color divider;
  final Color ongoingBg;
  final Color ongoingFg;
  final Color soonBg;
  final Color soonFg;
  final Color expiredBg;
  final Color expiredFg;
  final Color danger;
  final Color imagePlaceholder;
  final Color primaryButton;
  final Color primaryButtonFg;

  // 首页置顶公告左侧的细条：比主色深一点，浅色背景上也看得清
  final Color pinnedBar;

  static AppColors of(BuildContext context) =>
      Theme.of(context).extension<AppColors>()!;

  @override
  AppColors copyWith({
    Color? title,
    Color? body,
    Color? meta,
    Color? divider,
    Color? ongoingBg,
    Color? ongoingFg,
    Color? soonBg,
    Color? soonFg,
    Color? expiredBg,
    Color? expiredFg,
    Color? danger,
    Color? imagePlaceholder,
    Color? primaryButton,
    Color? primaryButtonFg,
    Color? pinnedBar,
  }) {
    return AppColors(
      title: title ?? this.title,
      body: body ?? this.body,
      meta: meta ?? this.meta,
      divider: divider ?? this.divider,
      ongoingBg: ongoingBg ?? this.ongoingBg,
      ongoingFg: ongoingFg ?? this.ongoingFg,
      soonBg: soonBg ?? this.soonBg,
      soonFg: soonFg ?? this.soonFg,
      expiredBg: expiredBg ?? this.expiredBg,
      expiredFg: expiredFg ?? this.expiredFg,
      danger: danger ?? this.danger,
      imagePlaceholder: imagePlaceholder ?? this.imagePlaceholder,
      primaryButton: primaryButton ?? this.primaryButton,
      primaryButtonFg: primaryButtonFg ?? this.primaryButtonFg,
      pinnedBar: pinnedBar ?? this.pinnedBar,
    );
  }

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppColors(
      title: c(title, other.title),
      body: c(body, other.body),
      meta: c(meta, other.meta),
      divider: c(divider, other.divider),
      ongoingBg: c(ongoingBg, other.ongoingBg),
      ongoingFg: c(ongoingFg, other.ongoingFg),
      soonBg: c(soonBg, other.soonBg),
      soonFg: c(soonFg, other.soonFg),
      expiredBg: c(expiredBg, other.expiredBg),
      expiredFg: c(expiredFg, other.expiredFg),
      danger: c(danger, other.danger),
      imagePlaceholder: c(imagePlaceholder, other.imagePlaceholder),
      primaryButton: c(primaryButton, other.primaryButton),
      primaryButtonFg: c(primaryButtonFg, other.primaryButtonFg),
      pinnedBar: c(pinnedBar, other.pinnedBar),
    );
  }
}

const _lightColors = AppColors(
  title: Color(0xFF1A1D21),
  body: Color(0xFF3A3F45),
  meta: Color(0xFF9AA0A6),
  divider: Color(0xFFEEEEEE),
  ongoingBg: Color(0xFFE6F5EB),
  ongoingFg: Color(0xFF2E7D4F),
  soonBg: Color(0xFFFFF1DF),
  soonFg: Color(0xFFB26A00),
  expiredBg: Color(0xFFF0F1F2),
  expiredFg: Color(0xFF9AA0A6),
  danger: Color(0xFFD93F3F),
  imagePlaceholder: Color(0xFFF2F3F4),
  primaryButton: Color(0xFF1A1D21),
  primaryButtonFg: Colors.white,
  pinnedBar: Color(0xFF1A6BD8),
);

const _darkColors = AppColors(
  title: Color(0xFFE8EAED),
  body: Color(0xFFC9CDD2),
  meta: Color(0xFF8A9096),
  divider: Color(0xFF2A2E33),
  ongoingBg: Color(0xFF163323),
  ongoingFg: Color(0xFF7BD69A),
  soonBg: Color(0xFF3A2A12),
  soonFg: Color(0xFFF0B464),
  expiredBg: Color(0xFF1E2125),
  expiredFg: Color(0xFF6F757B),
  danger: Color(0xFFF07171),
  imagePlaceholder: Color(0xFF1E2125),
  primaryButton: Color(0xFF3E9BDF),
  primaryButtonFg: Colors.white,
  pinnedBar: Color(0xFF3F8BD8),
);

const _seed = Color(0xFF3E9BDF);
const _darkSurface = Color(0xFF121417);

ThemeData _buildTheme(Brightness brightness, AppColors colors) {
  final surface = brightness == Brightness.light ? Colors.white : _darkSurface;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: _seed,
        brightness: brightness,
        surface: surface,
      ).copyWith(
        surface: surface,
        onSurface: colors.title,
        onSurfaceVariant: colors.meta,
        outlineVariant: colors.divider,
      );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    extensions: [colors],
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: colors.title,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        color: colors.title,
      ),
    ),
    dividerTheme: DividerThemeData(
      color: colors.divider,
      thickness: 1,
      space: 1,
    ),
    listTileTheme: ListTileThemeData(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      titleTextStyle: TextStyle(fontSize: 15, color: colors.title),
      subtitleTextStyle: TextStyle(fontSize: 12, color: colors.meta),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colors.imagePlaceholder,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      hintStyle: TextStyle(
        fontSize: 14,
        color: colors.meta.withValues(alpha: 0.35),
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: BorderSide(color: scheme.primary.withValues(alpha: 0.55)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: brightness == Brightness.light
          ? const Color(0xFF2B2F33)
          : const Color(0xFF2A2E33),
      contentTextStyle: const TextStyle(
        fontSize: 14,
        color: Colors.white,
        height: 1.4,
      ),
      actionTextColor: const Color(0xFF8CC7F0),
      elevation: 3,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 4,
      insetPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      titleTextStyle: TextStyle(
        fontSize: 19,
        fontWeight: FontWeight.w600,
        color: colors.title,
      ),
      contentTextStyle: TextStyle(
        fontSize: 14,
        height: 1.6,
        color: colors.body,
      ),
    ),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      headerBackgroundColor: colors.imagePlaceholder,
      headerForegroundColor: colors.title,
    ),
    timePickerTheme: TimePickerThemeData(
      backgroundColor: scheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      hourMinuteShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
      ),
      dayPeriodShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 42),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 40),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
      ),
    ),
    // FAB 和实心主按钮用同一个颜色，App 里只保留一个「主操作」色
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: colors.primaryButton,
      foregroundColor: colors.primaryButtonFg,
      elevation: 2,
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: _seed,
      selectionColor: _seed.withValues(alpha: 0.25),
      selectionHandleColor: _seed,
    ),
  );
}

final lightTheme = _buildTheme(Brightness.light, _lightColors);
final darkTheme = _buildTheme(Brightness.dark, _darkColors);

// 深色模式设置：默认跟随系统，用户改过就记在 SharedPreferences
class ThemeController extends ValueNotifier<ThemeMode> {
  ThemeController() : super(ThemeMode.system);

  static const _key = 'theme_mode';

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      value = switch (prefs.getString(_key)) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
    } catch (_) {
      value = ThemeMode.system;
    }
  }

  Future<void> setMode(ThemeMode mode) async {
    if (value == mode) return;
    value = mode;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, switch (mode) {
        ThemeMode.light => 'light',
        ThemeMode.dark => 'dark',
        ThemeMode.system => 'system',
      });
    } catch (_) {}
  }

  static String label(ThemeMode mode) => switch (mode) {
    ThemeMode.system => '跟随系统',
    ThemeMode.light => '浅色',
    ThemeMode.dark => '深色',
  };
}

final themeController = ThemeController();
