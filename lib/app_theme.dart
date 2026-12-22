import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'task.dart';

// ─── Bold-editorial palette (see designe.md) ─────────────────────────────────

const kPaper = Color(0xFFF5F2E9); // warm cream canvas
const kInk = Color(0xFF141414); // near-black: headlines, panels, text
const kCard = Color(0xFF1E1E1E); // cards inside ink panels
const kTeal = Color(0xFF18BFAE); // THE accent
const kTealDeep = Color(0xFF0E3B37); // dark teal pill backgrounds
const kTealPressed = Color(0xFF12A496);
const kTealInk = Color(0xFF0A6B60); // accessible teal for TEXT on cream
const kTealSoft = Color(0xFFD9F5F2); // light teal tint on cream
const kAmber = Color(0xFFE8951E); // the spark
const kAmberDeep = Color(0xFF4A3410); // dark amber pill backgrounds
const kMuted = Color(0xFF5E5A52); // warm gray on cream (AA contrast)
const kOnDark = Color(0xFFA8A8A8); // muted text on ink
const kWhite = Color(0xFFFFFFFF);
const kBorder = Color(0xFFE2DDD0); // cream hairline
const kDanger = Color(0xFFE74C3C);
const kDangerDeep = Color(0xFF4A1713);
const kDangerSoft = Color(0xFFFBE3E0); // tint on cream

// Legacy aliases — restored screens still reference the old token names.
const kOrange = kAmber; // was a separate orange; amber is the spark now
const kSky = kAmber; // secondary accent collapsed into amber
const kOnInk = kOnDark; // muted text on ink surfaces
const kOnInkSoft = Color(0x1FFFFFFF); // faint overlay on dark surfaces
const kAmberSoft = Color(0xFFFDEBCB); // amber tint on cream

// ─── Shared helpers used across pages ────────────────────────────────────────

String localized(bool arabic, String english, String arabicText) =>
    arabic ? arabicText : english;

/// "1 day" / "3 days" — proper English plural, simple Arabic plural.
String daysLabel(int n, bool arabic) => arabic
    ? '$n ${n == 1 ? 'يوم' : 'أيام'}'
    : '$n ${n == 1 ? 'day' : 'days'}';

bool isSameDate(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

// ─── Spacing, radius & typography tokens ─────────────────────────────────────

abstract final class Gap {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;
}

abstract final class AppRadius {
  static const double sm = 10;
  static const double md = 14;
  static const double lg = 20;
  static const double xl = 28;
  static const double sheet = 32;
  static const double pill = 999;
}

abstract final class AppText {
  static const display = TextStyle(
    fontSize: 46,
    height: 1.0,
    letterSpacing: -1.5,
    fontWeight: FontWeight.w800,
    color: kInk,
  );
  static const stat = TextStyle(
    fontSize: 34,
    height: 1.05,
    letterSpacing: -1,
    fontWeight: FontWeight.w800,
    color: kInk,
  );
  static const headline = TextStyle(
    fontSize: 22,
    height: 1.15,
    letterSpacing: -.4,
    fontWeight: FontWeight.w800,
    color: kInk,
  );
  static const pageTitle = headline; // legacy alias
  static const overline = TextStyle(
    fontSize: 12,
    letterSpacing: 1.6,
    fontWeight: FontWeight.w700,
    color: kMuted,
  );
  static const body = TextStyle(
    fontSize: 15,
    height: 1.45,
    fontWeight: FontWeight.w500,
    color: kInk,
  );
  static const caption = TextStyle(
    fontSize: 13,
    height: 1.4,
    fontWeight: FontWeight.w500,
    color: kMuted,
  );
  static const label = TextStyle(
    fontSize: 11,
    letterSpacing: 1.2,
    fontWeight: FontWeight.w700,
    color: kMuted,
  );
}

// ─── App theme ───────────────────────────────────────────────────────────────

abstract final class MilosTheme {
  static ThemeData light() {
    final scheme = ColorScheme.fromSeed(
      seedColor: kTeal,
      brightness: Brightness.light,
    ).copyWith(
      primary: kTeal,
      onPrimary: kInk,
      secondary: kAmber,
      surface: kPaper,
      onSurface: kInk,
      surfaceContainerHighest: kWhite,
      error: kDanger,
    );

    OutlineInputBorder outline(Color color, {double width = 1.4}) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: color, width: width),
        );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: kPaper,
      fontFamily: 'Roboto',

      appBarTheme: AppBarThemeData(
        backgroundColor: kPaper,
        surfaceTintColor: Colors.transparent,
        foregroundColor: kInk,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        systemOverlayStyle: SystemUiOverlayStyle.dark,
        iconTheme: const IconThemeData(color: kInk),
        titleTextStyle: const TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w800,
          letterSpacing: -.3,
          color: kInk,
        ),
      ),

      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: kPaper,
        surfaceTintColor: Colors.transparent,
        indicatorColor: Colors.transparent,
        height: 66,
        elevation: 0,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            color: states.contains(WidgetState.selected) ? kInk : kMuted,
            size: 23,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontSize: 11,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w800
                : FontWeight.w500,
            color: states.contains(WidgetState.selected) ? kInk : kMuted,
          ),
        ),
      ),

      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: kTeal,
        foregroundColor: kInk, // black plus on teal — the signature combo
        elevation: 0,
        focusElevation: 0,
        highlightElevation: 0,
        shape: CircleBorder(),
      ),

      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: kTeal,
          foregroundColor: kInk,
          disabledBackgroundColor: const Color(0xFFCFCCC3),
          disabledForegroundColor: kMuted,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 15),
          textStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w800,
            letterSpacing: .2,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: kTealInk,
          textStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w800,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: kInk,
          side: const BorderSide(color: kInk, width: 1.5),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          textStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: kInk),
      ),

      cardTheme: const CardThemeData(
        color: kPaper,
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
        backgroundColor: kPaper,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.xl)),
          side: BorderSide(color: kInk, width: 1.5),
        ),
        titleTextStyle: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w800,
          letterSpacing: -.3,
          color: kInk,
        ),
        contentTextStyle: TextStyle(
          fontSize: 14,
          height: 1.5,
          fontWeight: FontWeight.w500,
          color: kMuted,
        ),
      ),

      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: kPaper,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        showDragHandle: true,
        dragHandleColor: kBorder,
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
        labelStyle: const TextStyle(fontSize: 14, color: kMuted),
        floatingLabelStyle: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w800,
          color: kTealPressed,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 15,
        ),
        enabledBorder: outline(kBorder),
        focusedBorder: outline(kInk, width: 1.6),
        errorBorder: outline(kDanger),
        focusedErrorBorder: outline(kDanger, width: 1.6),
        border: outline(kBorder),
      ),

      snackBarTheme: SnackBarThemeData(
        backgroundColor: kInk,
        contentTextStyle: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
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
        cursorColor: kTealPressed,
        selectionHandleColor: kTealPressed,
        selectionColor: Color(0xFFBFEFEA),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? kTeal
              : kWhite,
        ),
        checkColor: const WidgetStatePropertyAll(kInk),
        side: const BorderSide(color: kInk, width: 1.5),
        shape: const CircleBorder(),
      ),
      switchTheme: SwitchThemeData(
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? kTeal
              : const Color(0xFFB5AFA1),
        ),
        thumbColor: const WidgetStatePropertyAll(kInk),
      ),
      popupMenuTheme: const PopupMenuThemeData(
        color: kWhite,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.lg)),
          side: BorderSide(color: kInk, width: 1.5),
        ),
        textStyle: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: kInk,
        ),
      ),
      timePickerTheme: const TimePickerThemeData(
        backgroundColor: kPaper,
        hourMinuteColor: kTealSoft,
        dayPeriodColor: kTealSoft,
        dialBackgroundColor: kTealSoft,
        dialHandColor: kTealPressed,
        dialTextColor: kInk,
        entryModeIconColor: kTealPressed,
      ),
    );
  }
}

// ─── Date name tables & labels (shared) ──────────────────────────────────────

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

/// "MONDAY, APRIL 28" / "الاثنين، 28 أبريل"
String longDateLabel(DateTime date, bool arabic) => arabic
    ? '${weekdaysAr[date.weekday - 1]}، ${date.day} ${monthsAr[date.month - 1]}'
    : '${weekdaysLongEn[date.weekday - 1]}, ${monthsLongEn[date.month - 1]} ${date.day}';

/// "Mon, Apr 28" / "الاثنين، 28 أبريل"
String shortDateLabel(DateTime date, bool arabic) => arabic
    ? '${weekdaysAr[date.weekday - 1]}، ${date.day} ${monthsAr[date.month - 1]}'
    : '${weekdaysShortEn[date.weekday - 1]}, ${monthsShortEn[date.month - 1]} ${date.day}';

/// Picker-style medium date label used in forms.
String dateLabel(BuildContext context, DateTime date, bool arabic) {
  if (!arabic) return MaterialLocalizations.of(context).formatMediumDate(date);
  return '${date.day} ${monthsAr[date.month - 1]} ${date.year}';
}

// ─── Importance metadata ──────────────────────────────────────────────────────

const importanceLabels = {
  TaskImportance.normal: 'NORMAL',
  TaskImportance.necessary: 'IMPORTANT',
  TaskImportance.superNecessary: 'HIGH',
};
const importanceColors = {
  TaskImportance.normal: kTeal,
  TaskImportance.necessary: Color(0xFF3988A0),
  TaskImportance.superNecessary: kAmber,
};
const superReminderIntervals = [5, 10, 15, 30, 60];
