import 'package:flutter/material.dart';

import 'task.dart';

// ─── Shared palette & localization helpers (used across all pages) ───────────

const kTeal = Color(0xFF4CAF9E);
const kInk = Color(0xFF253533);
const kMuted = Color(0xFF82908D);
const kPaper = Color(0xFFF5F8F7);
const kDanger = Color(0xFFE74C3C);
const kOrange = Color(0xFFC36E36);

String localized(bool arabic, String english, String arabicText) =>
    arabic ? arabicText : english;

bool isSameDate(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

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
