#include "planner.h"

static void changed(void *context, df_view *view) {
  task_query *q = context;
  q->order_changed |= df_view_order_changed(view, DF_ATTR_ORDER, 0);
  /* A completion edit needs paint only. */
  if (q->order_changed || df_view_order_changed(view, DF_ATTR_TITLE, DF_ATTR_GROUP)) {
    /* Several edits to the same title can arrive before one frame. */
    uint32_t id;
    if (!df_view_single_change(view, DF_ATTR_TITLE, &id))
      id = 0;
    if (id != q->title_edit)
      q->title_since = q->layout_revision;
    q->title_edit = id;
    ++q->layout_revision;
  }
  q->paint_changed = true;
  *q->dirty = true;
}
void unwatch_tasks(task_query *q, df_store *store) {
  df_watch_remove(store, &q->watch);
  df_entities_free(&q->ids);
  *q = (task_query){0};
}
df_match task_scope(int scope, day_key *date) {
  if (scope == MAIN_TASKS)
    return (df_match){df_var(0), DF_ATTR_IN_MAIN_LIST, df_const(df_bool(true)), false};
  *date = date_key(scope);
  return (df_match){df_var(0), DF_ATTR_SCHEDULED_DATE, df_const(df_string_z(date->text)), false};
}
bool watch_tasks(task_query *q, df_store *store, int scope, bool *dirty) {
  if (q->watch && q->scope == scope)
    return true;
  day_key date;
  df_match clauses[] = {
      /* Datafriend routes changes using the first literal predicate. */
      task_scope(scope, &date),
      {df_var(0), DF_ATTR_KIND, df_const(df_string_z("task")), false},
      {df_var(0), DF_ATTR_ORDER, df_var(1), true},
      {df_var(0), DF_ATTR_GROUP, df_var(2), true},
      {df_var(0), DF_ATTR_TITLE, df_var(3), true},
      {df_var(0), DF_ATTR_DONE, df_var(4), true},
      {df_var(0), DF_ATTR_ID, df_var(5), false},
  };
  /* Registration delivers the first result synchronously. */
  bool *old = q->dirty;
  q->dirty = dirty;
  df_watch *next =
      df_watch_query(store, (df_query_spec){clauses, COUNT(clauses), false}, (df_closure){changed, q});
  if (!next) {
    q->dirty = old;
    return false;
  }
  df_watch_remove(store, &q->watch);
  q->watch = next;
  q->scope = scope;
  q->title_edit = 0;
  ++q->layout_revision;
  q->order_changed = true;
  return true;
}
const df_entities *task_ids(task_query *q) {
  if (!q->watch)
    return NULL;
  if (q->order_changed) {
    if (df_view_entities(q->watch->result, DF_ATTR_ORDER, 0, &q->ids) != DF_OK)
      return NULL;
    q->order_changed = false;
    ++q->order_revision;
  }
  return &q->ids;
}
const char *task_read(const task_query *q, uint32_t id, bool *done) {
  if (!q->watch)
    return NULL;
  df_view *view = q->watch->result;
  df_slice v;
  if (df_view_get(view, id, DF_ATTR_DONE, &v) != DF_OK || df_value_bool(v, done) != DF_OK)
    return NULL;
  return df_view_text_z(view, id, DF_ATTR_TITLE);
}
bool task_is_adder(const task_query *q, uint32_t id) {
  df_slice v, t;
  return q->watch && df_view_get(q->watch->result, id, DF_ATTR_GROUP, &v) == DF_OK &&
         df_value_text(v, &t) == DF_OK && t.size == 3 && !memcmp(t.data, "add", 3);
}
uint32_t task_adder(task_query *q) {
  const df_entities *ids = task_ids(q);
  if (ids)
    for (size_t i = 0; i < ids->count; i++)
      if (task_is_adder(q, ids->data[i]))
        return ids->data[i];
  return 0;
}
bool task_toggle(df_store *store, uint32_t id, const char *color) {
  df_slice value;
  bool done;
  if (!fact_is(store, id, DF_ATTR_GROUP, "item") ||
      df_store_get(store, id, DF_ATTR_DONE, &value) != DF_OK ||
      df_value_bool(value, &done) != DF_OK)
    return false;
  df_edit edit = {0};
  df_edit_set(&edit, id, DF_ATTR_DONE, df_bool(!done));
  if (!done) {
    char key[33];
    random_key(key);
    df_edit_set(&edit, id, DF_ATTR_COLOR, df_string_z(color));
    df_edit_set(&edit, id, DF_ATTR_COMPLETION_ID, df_string_z(key));
  }
  return commit_edit(store, &edit);
}
bool task_move(df_store *store, task_query *q, uint32_t id, size_t to) {
  const df_entities *ids = task_ids(q);
  if (!ids || to >= ids->count)
    return false;
  size_t from = 0;
  while (from < ids->count && ids->data[from] != id)
    ++from;
  if (from == ids->count)
    return false;
  if (from == to)
    return true;
  df_edit edit = {0};
  /* Rotate existing ranks to preserve gaps left by deleted tasks. */
  size_t lo = from < to ? from : to, hi = from > to ? from : to;
  for (size_t i = lo; i <= hi; i++) {
    df_slice value;
    if (df_view_get(q->watch->result, ids->data[i], DF_ATTR_ORDER, &value) != DF_OK) {
      df_edit_free(&edit);
      return false;
    }
    uint32_t target = i == to ? id : ids->data[from < to ? i + 1 : i - 1];
    df_edit_set(&edit, target, DF_ATTR_ORDER, df_encoded(value.data, value.size));
  }
  return commit_edit(store, &edit);
}
