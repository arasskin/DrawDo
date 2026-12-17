#define _DARWIN_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#include "ink.h"
#include <unistd.h>
#define CHECK(x)                                                                                   \
  do {                                                                                             \
    if (!(x)) {                                                                                    \
      fprintf(stderr, "failed %d: %s\n", __LINE__, #x);                                            \
      abort();                                                                                     \
    }                                                                                              \
  } while (0)
int main(void) {
  task_query q = {0};
  bool dirty = false;
  ink_cache ink = {0};
  char path[] = "/tmp/icare-native-XXXXXX";
  CHECK(mkdtemp(path));
  df_options options = {path, "native-test", DF_ASYNC, 32u << 20};
  df_buffer error = {0};
  df_store *s = df_store_open(&options, &error);
  CHECK(s);
  int d = date_today();
  df_edit e = {0};
  uint32_t first = df_edit_create(&e, s), stroke = df_edit_create(&e, s);
  ui_point line[] = {{11, 90}, {56, 77}};
  df_edit_set(&e, first, DF_ATTR_KIND, df_string_z("task"));
  df_edit_set(&e, first, DF_ATTR_ORDER, df_int(0));
  df_edit_set(&e, first, DF_ATTR_TITLE, df_string_z("Sketch"));
  df_edit_set(&e, first, DF_ATTR_DONE, df_bool(false));
  df_edit_set(&e, stroke, DF_ATTR_KIND, df_string_z("list-ink"));
  df_edit_set(&e, stroke, DF_ATTR_COLOR, df_int(0x2196f3ff));
  df_edit_set(&e, stroke, DF_ATTR_POINTS, df_bytes_value(line, sizeof(line)));
  CHECK(commit_edit(s, &e) && planner_start(s, d, 400, 60));
  CHECK(watch_tasks(&q, s, MAIN_TASKS, &dirty) && ink_start(&ink, s, &dirty, 400, 60, false));
  CHECK(task_adder(&q) && task_ids(&q)->count == 2 && task_ids(&q)->data[0] == first);
  CHECK(fact_is(s, first, DF_ATTR_SCHEDULED_DATE, date_key(d).text));
  ink_refresh(&ink);
  CHECK(ink.line_count == 1 && ink.lines[0].count == 2 && ink.lines[0].day == d &&
        ink.lines[0].points[1].x == 56);
  uint32_t drawing = 0;
  CHECK(ink_update(&ink, &drawing, d, MARKER + 1, line, 1));
  ink_refresh(&ink);
  CHECK(ink_update(&ink, &drawing, d, MARKER + 1, line, 2) && !ink.changed);
  CHECK(ink.line_count == 2 && ink.lines[1].count == 2 && ink.lines[1].points[1].x == 56);
  CHECK(ink_remove(&ink, drawing));
  ink_refresh(&ink);
  CHECK(ink.line_count == 1);
  CHECK(planner_title(s, task_adder(&q), "draft", false) &&
        fact_is(s, task_adder(&q), DF_ATTR_TITLE, "draft"));
  CHECK(planner_title(s, task_adder(&q), "", false));
  CHECK(planner_repeat(s, first, 127) && planner_range(s, d, d + 10));
  CHECK(planner_prepare(s, d + 3) && watch_tasks(&q, s, d + 3, &dirty) && task_ids(&q)->count == 2);
  uint32_t third = task_ids(&q)->data[0];
  CHECK(third != first && task_mask(s, third) == 127);
  CHECK(planner_repeat(s, third, 0) && task_mask(s, first) == 127);
  CHECK(planner_prepare(s, d + 4) && watch_tasks(&q, s, d + 4, &dirty) && task_ids(&q)->count == 1);
  CHECK(planner_prepare(s, d + 2) && watch_tasks(&q, s, d + 2, &dirty) && task_ids(&q)->count == 2);
  CHECK(planner_title(s, task_ids(&q)->data[0], "", true) && planner_range(s, d, d + 10) &&
        task_ids(&q)->count == 1);
  CHECK(watch_tasks(&q, s, MAIN_TASKS, &dirty));
  CHECK(planner_tomorrow(s, first, true) && task_ids(&q)->count == 2);
  CHECK(planner_tomorrow(s, first, false) && task_ids(&q)->count == 1);
  CHECK(planner_prepare(s, d + 1) && watch_tasks(&q, s, d + 1, &dirty) && task_ids(&q)->count == 4);
  CHECK(date_parse("2024-02-29") + 1 == date_parse("2024-03-01"));
  CHECK(date_parse("2023-02-29") == INT_MIN);
  CHECK(weekday(date_parse("2026-12-15")) == 2);
  ink_close(&ink);
  unwatch_tasks(&q, s);
  CHECK(df_store_close(s, &error) == DF_OK);
  s = df_store_open(&options, &error);
  CHECK(s && watch_tasks(&q, s, MAIN_TASKS, &dirty));
  CHECK(q.scope == MAIN_TASKS && task_ids(&q)->count == 1 &&
        task_ids(&q)->data[0] == task_adder(&q));
  dirty = false;
  df_edit remote = {0};
  df_edit_set(&remote, task_adder(&q), DF_ATTR_TITLE, df_string_z("typing"));
  CHECK(df_edit_apply(s, &remote) == DF_OK && dirty);
  dirty = false;
  df_edit_set(&remote, 0, DF_ATTR_TASK_DRAG, df_string_z("{}"));
  CHECK(df_edit_apply(s, &remote) == DF_OK && !dirty);
  df_edit_free(&remote);
  ink_close(&ink);
  unwatch_tasks(&q, s);
  CHECK(df_store_close(s, &error) == DF_OK);
  df_free(error.data);
  const char *names[] = {"data.mdb", "lock.mdb", "datafriend.owner"};
  for (size_t i = 0; i < COUNT(names); i++) {
    char file[256];
    snprintf(file, sizeof(file), "%s/%s", path, names[i]);
    unlink(file);
  }
  rmdir(path);
}
