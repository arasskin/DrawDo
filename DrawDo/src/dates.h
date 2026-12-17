#ifndef ICARE_DATES_H
#define ICARE_DATES_H
#include <stdbool.h>
/* Calendar arithmetic uses civil days since 1970-01-01, independent of DST. */
typedef struct {
  int year, month, day;
} civil;
int date_day(int year, int month, int day);
civil date_parts(int day);
int date_today(void);
int date_month(int day, int offset);
int weekday(int day); /* Sunday = 0 */
int date_parse(const char *);
typedef struct {
  char text[16];
} day_key;
day_key date_key(int);
void date_label(int day, bool month, char out[64]);
#endif
