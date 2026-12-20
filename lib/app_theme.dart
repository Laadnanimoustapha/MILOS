import 'package:flutter/material.dart';

import 'task.dart';

// ─── Shared palette & localization helpers (used across all pages) ───────────

const kTeal = Color(0xFF4CAF9E);
const kInk = Color(0xFF253533);
const kMuted = Color(0xFF82908D);
const kPaper = Color(0xFFF5F8F7);
const kDanger = Color(0xFFE74C3C);
const kOrange = Color(0xFFC36E36);

// Extended design tokens — single source of truth for the whole UI.
const kWhite = Color(0xFFFFFFFF);
const kBorder = Color(0xFFE9EFED);
const kTealSoft = Color(0xFFE8F5F2); // tinted teal surface (chips, badges)
const kTealPressed = Color(0xFF3E9187);
const kDangerSoft = Color(0xFFFDECEA);
const kAmberSoft = Color(0xFFFFF4EC);
const kSky = Color(0xFFA3DAF5); // supportive accent, small markers only

String localized(bool arabic, String english, String arabicText) =>
    arabic ? arabicText : english;

bool isSameDate(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

// ─── Spacing, radius & typography tokens ─────────────────────────────────────

/// 4-point spacing scale. Use instead of magic numbers so rhythm matches
/// across every screen.
abstract final class Gap {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;
}

/// Corner radius scale for working surfaces.
abstract final class AppRadius {
  static const double sm = 10;
  static const double md = 14;
  static const double lg = 18;
  static const double xl = 22;
  static const double sheet = 26;
  static const double pill = 999;
}

/// Typography scale. System sans-serif only — no bundled fonts.
abstract final class AppText {
  static const display = TextStyle(
    fontSize: 40,
    height: 1,
    letterSpacing: -1.6,
    fontWeight: FontWeight.w800,
    color: kInk,
  );
  static const pageTitle = TextStyle(
    fontSize: 24,
    height: 1.15,
    letterSpacing: -.6,
    fontWeight: FontWeight.w800,
    color: kInk,
  );
  static const section = TextStyle(
    fontSize: 17,
    letterSpacing: -.2,
    fontWeight: FontWeight.w700,
    color: kInk,
  );
  static const body = TextStyle(fontSize: 14, height: 1.35, color: kInk);
  static const caption = TextStyle(fontSize: 12, height: 1.35, color: kMuted);
  static const label = TextStyle(
    fontSize: 11,
    letterSpacing: .6,
    fontWeight: FontWeight.w700,
    color: kMuted,
  );
  static const overline = TextStyle(
    fontSize: 10,
    letterSpacing: 1.4,
    fontWeight: FontWeight.w700,
    color: kMuted,
  );
}

// ─── App theme ───────────────────────────────────────────────────────────────

/// The one `ThemeData` behind every screen: dialogs, bottom sheets, text
/// fields, buttons, nav bar and progress indicators all inherit from here,
/// so pages only compose content instead of re-styling primitives.
abstract final class MilosTheme {
  static ThemeData light() {
    final scheme = ColorScheme.fromSeed(
      seedColor: kTeal,
      brightness: Brightness.light,
    ).copyWith(
      primary: kTeal,
      onPrimary: kWhite,
      secondary: kSky,
      surface: kPaper,
      onSurface: kInk,
      surfaceContainerHighest: kWhite,
      error: kDanger,
    );

    OutlineInputBorder border(Color color, {double width = 1.4}) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: color, width: width),
        );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: kPaper,
      fontFamily: 'Roboto',

      appBarTheme: const AppBarThemeData(
        backgroundColor: kPaper,
        surfaceTintColor: Colors.transparent,
        foregroundColor: kInk,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          letterSpacing: -.3,
          color: kInk,
        ),
      ),

      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: kWhite,
        surfaceTintColor: Colors.transparent,
        indicatorColor: kTealSoft,
        height: 68,
        elevation: 0,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontSize: 11,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w700
                : FontWeight.w600,
            color: states.contains(WidgetState.selected) ? kTeal : kMuted,
          ),
        ),
      ),

      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: kTeal,
        foregroundColor: kWhite,
        elevation: 4,
        focusElevation: 0,
        highlightElevation: 6,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.md)),
        ),
      ),

      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: kTeal,
          foregroundColor: kWhite,
          disabledBackgroundColor: const Color(0xFFBFD9D4),
          disabledForegroundColor: kWhite,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 15),
          textStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            letterSpacing: .1,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: kTeal,
          textStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: kInk,
          side: const BorderSide(color: kBorder, width: 1.4),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          textStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: kMuted),
      ),

      cardTheme: const CardThemeData(
        color: kWhite,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.lg)),
          side: BorderSide(color: kBorder),
        ),
      ),

      dialogTheme: const DialogThemeData(
        backgroundColor: kWhite,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.xl)),
        ),
        titleTextStyle: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w700,
          letterSpacing: -.2,
          color: kInk,
        ),
        contentTextStyle: TextStyle(
          fontSize: 14,
          height: 1.4,
          color: kMuted,
        ),
      ),

      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: kWhite,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.sheet),
          ),
        ),
      ),

      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: kWhite,
        isDense: true,
        hintStyle: const TextStyle(fontSize: 14, color: kMuted),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 15,
        ),
        enabledBorder: border(kBorder),
        focusedBorder: border(kTeal, width: 1.6),
        errorBorder: border(kDanger),
        focusedErrorBorder: border(kDanger, width: 1.6),
        border: border(kBorder),
      ),

      snackBarTheme: SnackBarThemeData(
        backgroundColor: kInk,
        contentTextStyle: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: kWhite,
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
      ),

      dividerTheme: const DividerThemeData(
        color: kBorder,
        thickness: 1,
        space: 1,
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: kTeal),
      textSelectionTheme: const TextSelectionThemeData(
        cursorColor: kTeal,
        selectionHandleColor: kTeal,
        selectionColor: Color(0xFFBFE6E0),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? kTeal
              : kWhite,
        ),
        checkColor: const WidgetStatePropertyAll(kWhite),
        side: const BorderSide(color: kBorder, width: 1.6),
        shape: const CircleBorder(),
      ),
      switchTheme: SwitchThemeData(
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? kTeal
              : const Color(0xFFD7DFDD),
        ),
        thumbColor: const WidgetStatePropertyAll(kWhite),
      ),
      popupMenuTheme: const PopupMenuThemeData(
        color: kWhite,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.md)),
          side: BorderSide(color: kBorder),
        ),
        textStyle: TextStyle(fontSize: 14, color: kInk),
      ),
      timePickerTheme: const TimePickerThemeData(
        backgroundColor: kWhite,
        hourMinuteColor: kTealSoft,
        dayPeriodColor: kTealSoft,
        dialBackgroundColor: kTealSoft,
        dialHandColor: kTeal,
        dialTextColor: kInk,
        entryModeIconColor: kTeal,
      ),
    );
  }
}

// ─── Single source of truth for date name tables (was duplicated 3×) ─────────

const weekdaysLongEn = [
  'MONDAY',
  'TUESDAY',
  'WEDNESDAY',
  'THURSDAY',
  'FRIDAY',
  'SATURDAY',
  'SUNDAY',
];
const monthsLongEn = [
  'JANUARY',
  'FEBRUARY',
  'MARCH',
  'APRIL',
  'MAY',
  'JUNE',
  'JULY',
  'AUGUST',
  'SEPTEMBER',
  'OCTOBER',
  'NOVEMBER',
  'DECEMBER',
];
const weekdaysShortEn = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const monthsShortEn = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];
const weekdaysAr = [
  'الاثنين',
  'الثلاثاء',
  'الأربعاء',
  'الخميس',
  'الجمعة',
  'السبت',
  'الأحد',
];
const monthsAr = [
  'يناير',
  'فبراير',
  'مارس',
  'أبريل',
  'ماي',
  'يونيو',
  'يوليو',
  'غشت',
  'شتنبر',
  'أكتوبر',
  'نونبر',
  'دجنبر',
];

/// Long header label, e.g. "MONDAY, NOVEMBER 30" / "الاثنين، 30 نونبر".
String longDateLabel(DateTime date, bool arabic) => arabic
    ? '${weekdaysAr[date.weekday - 1]}، ${date.day} ${monthsAr[date.month - 1]}'
    : '${weekdaysLongEn[date.weekday - 1]}, ${monthsLongEn[date.month - 1]} ${date.day}';

/// Short section label, e.g. "Mon, Jan 5" / "الاثنين، 5 يناير".
String shortDateLabel(DateTime date, bool arabic) => arabic
    ? '${weekdaysAr[date.weekday - 1]}، ${date.day} ${monthsAr[date.month - 1]}'
    : '${weekdaysShortEn[date.weekday - 1]}, ${monthsShortEn[date.month - 1]} ${date.day}';

/// Picker-style medium date label used in forms and task tiles.
String dateLabel(BuildContext context, DateTime date, bool arabic) {
  if (!arabic) return MaterialLocalizations.of(context).formatMediumDate(date);
  return '${date.day} ${monthsAr[date.month - 1]} ${date.year}';
}

// ─── Importance metadata ──────────────────────────────────────────────────────

const importanceLabels = {
  TaskImportance.normal: 'NORMAL',
  TaskImportance.necessary: 'NECESSARY',
  TaskImportance.superNecessary: 'SUPER NECESSARY',
};
const importanceColors = {
  TaskImportance.normal: kTeal,
  TaskImportance.necessary: Color(0xFF3988A0),
  TaskImportance.superNecessary: kOrange,
};
const superReminderIntervals = [5, 10, 15, 30, 60];
