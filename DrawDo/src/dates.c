#define _POSIX_C_SOURCE 200809L
#include "dates.h"
#include <time.h>
#include <stdio.h>
#include <limits.h>
#include <string.h>
/* March-based 400-year cycles, following Howard Hinnant's civil-day algorithms. */
int date_day(int y, int m, int d) {
  y -= m <= 2;
  int era = y / 400, year = y % 400;
  return era * 146097 + year * 365 + year / 4 - year / 100 +
         (153 * (m > 2 ? m - 3 : m + 9) + 2) / 5 + d - 1 - 719468;
}
civil date_parts(int day) {
  int z = day + 719468, era = z / 146097, n = z % 146097;
  int year = (n - n / 1460 + n / 36524 - n / 146096) / 365;
  int ordinal = n - (year * 365 + year / 4 - year / 100), month = (5 * ordinal + 2) / 153;
  return (civil){year + 400 * era + (month >= 10), month < 10 ? month + 3 : month - 9,
                 ordinal - (153 * month + 2) / 5 + 1};
}
int date_month(int day, int offset) {
  civil c = date_parts(day);
  int n = c.year * 12 + c.month - 1 + offset;
  return date_day(n / 12, n % 12 + 1, 1);
}
int weekday(int day) { return ((day + 4) % 7 + 7) % 7; }
int date_today(void) {
  time_t t = time(NULL);
  struct tm local = {0};
  localtime_r(&t, &local);
  return date_day(local.tm_year + 1900, local.tm_mon + 1, local.tm_mday);
}
day_key date_key(int day) {
  civil c = date_parts(day);
  day_key key;
  snprintf(key.text, sizeof(key.text), "%04d-%02d-%02d", c.year, c.month, c.day);
  return key;
}
int date_parse(const char *s) {
  int y, m, d;
  if (!s || strlen(s) != 10 || sscanf(s, "%4d-%2d-%2d", &y, &m, &d) != 3 || y < 1 || m < 1 ||
      m > 12 || d < 1 || d > 31)
    return INT_MIN;
  int n = date_day(y, m, d);
  return strcmp(date_key(n).text, s) ? INT_MIN : n;
}
void date_label(int day, bool month, char out[64]) {
  static const char *months[] = {"January",   "February", "March",    "April",
                                 "May",       "June",     "July",     "August",
                                 "September", "October",  "November", "December"};
  static const char *week[] = {"Sunday",   "Monday", "Tuesday", "Wednesday",
                               "Thursday", "Friday", "Saturday"};
  civil c = date_parts(day);
  if (month)
    snprintf(out, 64, "%s %d", months[c.month - 1], c.year);
  else
    snprintf(out, 64, "%s, %s %d, %d", week[weekday(day)], months[c.month - 1], c.day, c.year);
}
