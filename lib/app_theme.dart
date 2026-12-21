import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'task.dart';

// ─── Shared palette & localization helpers (used across all pages) ───────────

// NIMOS calm-paper palette. The ONE decorative accent is sage; everything else
// is paper, ink and gray. See designe.md for the full specification.
const kTeal = Color(0xFF7FA695); // sage accent (kept name: referenced everywhere)
const kInk = Color(0xFF3B403A); // primary text / dark surfaces (warm)
const kMuted = Color(0xFF8C918A); // secondary text (warm gray)
const kPaper = Color(0xFFF7F6F1); // warm canvas
const kDanger = Color(0xFFE74C3C);
const kOrange = Color(0xFFC36E36);

// Extended design tokens — single source of truth for the whole UI.
const kWhite = Color(0xFFFFFFFF);
const kBorder = Color(0xFFE4E3DC); // warm hairline — the primary separator
const kTealSoft = Color(0xFFEAF1ED); // sage tint (badges, checked states)
const kTealPressed = Color(0xFF6B9181);
const kDangerSoft = Color(0xFFFDECEA);
const kAmberSoft = Color(0xFFFFF4EC);
const kSky = Color(0xFFA3DAF5); // supportive accent, small markers only

/// Light text on warm-dark surfaces.
const kOnInk = Color(0xFFB9BEB6);

/// Faint white overlay for controls resting on dark surfaces.
const kOnInkSoft = Color(0x1FFFFFFF);

String localized(bool arabic, String english, String arabicText) =>
    arabic ? arabicText : english;

bool isSameDate(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

// ─── Spacing, radius & typography tokens ─────────────────────────────────────

/// 4-point spacing scale. Calm layouts are generous: prefer the larger steps.
abstract final class Gap {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;
}

/// Corner radius scale — deliberately SMALL (hairline aesthetic, no pills
/// except genuine capsules).
abstract final class AppRadius {
  static const double sm = 6;
  static const double md = 10;
  static const double lg = 14;
  static const double xl = 18;
  static const double sheet = 24;
  static const double pill = 999;
}

/// Typography scale — light weights, wide tracking on labels. System sans
/// only, no bundled fonts.
abstract final class AppText {
  static const display = TextStyle(
    fontSize: 40,
    height: 1.1,
    letterSpacing: -1,
    fontWeight: FontWeight.w400,
    color: kMuted,
  );
  static const pageTitle = TextStyle(
    fontSize: 24,
    height: 1.2,
    letterSpacing: -.3,
    fontWeight: FontWeight.w500,
    color: kInk,
  );
  static const section = TextStyle(
    fontSize: 15,
    letterSpacing: .1,
    fontWeight: FontWeight.w600,
    color: kInk,
  );
  static const body = TextStyle(fontSize: 15, height: 1.5, color: kInk);
  static const caption = TextStyle(fontSize: 13, height: 1.45, color: kMuted);
  static const label = TextStyle(
    fontSize: 11,
    letterSpacing: 1.2,
    fontWeight: FontWeight.w600,
    color: kMuted,
  );
  static const overline = TextStyle(
    fontSize: 11,
    letterSpacing: 2,
    fontWeight: FontWeight.w500,
    color: kMuted,
  );
}

/// Depth tokens — content is flat; these remain only for transient overlays
/// (dialogs, snackbars, temporary cards during the progressive rebuild).
const kShadowSoft = BoxShadow(
  color: Color(0x0A253533),
  blurRadius: 12,
  offset: Offset(0, 3),
);

const kShadowStrong = BoxShadow(
  color: Color(0x14253533),
  blurRadius: 18,
  offset: Offset(0, 6),
);

// ─── App theme ───────────────────────────────────────────────────────────────

/// The one `ThemeData` behind every screen — NIMOS calm-paper language:
/// flat surfaces, hairlines, sage accent, quiet buttons, light inputs.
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

    OutlineInputBorder outline(Color color, {double width = 1.2}) =>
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
          fontSize: 17,
          fontWeight: FontWeight.w600,
          letterSpacing: .2,
          color: kInk,
        ),
      ),

      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: kPaper,
        surfaceTintColor: Colors.transparent,
        indicatorColor: Colors.transparent,
        height: 64,
        elevation: 0,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            color: states.contains(WidgetState.selected) ? kTeal : kMuted,
            size: 22,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontSize: 10,
            letterSpacing: 1.4,
            fontWeight: FontWeight.w600,
            color: states.contains(WidgetState.selected) ? kTeal : kMuted,
          ),
        ),
      ),

      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: kTeal,
        foregroundColor: kWhite,
        elevation: 0,
        focusElevation: 0,
        highlightElevation: 0,
        shape: CircleBorder(),
      ),

      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: kTeal,
          foregroundColor: kWhite,
          disabledBackgroundColor: const Color(0xFFD8DEDA),
          disabledForegroundColor: kWhite,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 15),
          textStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            letterSpacing: .3,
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
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: kInk,
          side: const BorderSide(color: kBorder, width: 1.2),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          textStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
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
        backgroundColor: kWhite,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.xl)),
          side: BorderSide(color: kBorder),
        ),
        titleTextStyle: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          letterSpacing: .1,
          color: kInk,
        ),
        contentTextStyle: TextStyle(
          fontSize: 14,
          height: 1.5,
          color: kMuted,
        ),
      ),

      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: kWhite,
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
          fontWeight: FontWeight.w600,
          color: kTeal,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 15,
        ),
        enabledBorder: outline(kBorder),
        focusedBorder: outline(kTeal, width: 1.4),
        errorBorder: outline(kDanger),
        focusedErrorBorder: outline(kDanger, width: 1.4),
        border: outline(kBorder),
      ),

      snackBarTheme: SnackBarThemeData(
        backgroundColor: kInk,
        contentTextStyle: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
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
        selectionColor: Color(0xFFDCE9E3),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? kTeal
              : kWhite,
        ),
        checkColor: const WidgetStatePropertyAll(kWhite),
        side: const BorderSide(color: kBorder, width: 1.5),
        shape: const CircleBorder(),
      ),
      switchTheme: SwitchThemeData(
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? kTeal
              : const Color(0xFFD9D8D2),
        ),
        thumbColor: const WidgetStatePropertyAll(kWhite),
      ),
      popupMenuTheme: const PopupMenuThemeData(
        color: kWhite,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.lg)),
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
