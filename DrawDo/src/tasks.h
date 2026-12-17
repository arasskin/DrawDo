#ifndef ICARE_TASKS_H
#define ICARE_TASKS_H
#include "base.h"
#include "attributes.h"
#include "datafriend/db.h"
#include "dates.h"
#include <limits.h>

/* A scope is either the owner's published list or one civil day. */
#define MAIN_TASKS INT_MIN
typedef struct {
  df_watch *watch;
  df_entities ids; /* Datafriend's reusable sort scratch, valid until the next change. */
  bool *dirty, order_changed, paint_changed;
  uint64_t order_revision, layout_revision, title_since;
  uint32_t title_edit;
  int scope;
} task_query;

df_match task_scope(int scope, day_key *date);
bool watch_tasks(task_query *, df_store *, int scope, bool *dirty);
void unwatch_tasks(task_query *, df_store *);
const df_entities *task_ids(task_query *);
const char *task_read(const task_query *, uint32_t id, bool *done);
bool task_is_adder(const task_query *, uint32_t id);
uint32_t task_adder(task_query *);
bool task_move(df_store *, task_query *, uint32_t id, size_t to);
bool task_toggle(df_store *, uint32_t id, const char *color);
#endif
