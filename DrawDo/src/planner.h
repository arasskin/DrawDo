#ifndef ICARE_PLANNER_H
#define ICARE_PLANNER_H
#include "tasks.h"
const char *fact_text(df_store *, uint32_t, uint32_t, char *, size_t);
int64_t fact_int(df_store *, uint32_t, uint32_t, int64_t);
double fact_real(df_store *, uint32_t, uint32_t, double);
bool fact_bool(df_store *, uint32_t, uint32_t);
bool fact_is(df_store *, uint32_t, uint32_t, const char *);
bool match_kind(df_store *, const char *, df_entities *);
bool commit_edit(df_store *, df_edit *);
void random_key(char out[33]);
bool planner_start(df_store *, int today, float width, float inset);
bool planner_prepare(df_store *, int day);
bool planner_range(df_store *, int first, int last);
bool planner_repeat(df_store *, uint32_t id, int mask);
int task_mask(df_store *, uint32_t id);
uint32_t task_add(df_store *, int day, const char *title);
bool planner_tomorrow(df_store *, uint32_t id, bool copy);
bool planner_title(df_store *, uint32_t id, const char *title, bool submit);
#endif
