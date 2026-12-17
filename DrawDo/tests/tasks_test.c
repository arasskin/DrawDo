#define _DARWIN_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#include "planner.h"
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
  char path[] = "/tmp/icare-native-XXXXXX";
  CHECK(mkdtemp(path));
  df_options options = {path, "native-test", DF_ASYNC, 32u << 20};
  df_buffer error = {0};
  df_store *s = df_store_open(&options, &error);
  CHECK(s);
  int d = date_today();
  CHECK(planner_start(s, d, 400, 60));
  CHECK(watch_tasks(&q, s, MAIN_TASKS, &dirty) && dirty);
  CHECK(task_ids(&q)->count == 1 && task_adder(&q));
  df_watch *watch = q.watch;
  dirty = false;
  CHECK(watch_tasks(&q, s, MAIN_TASKS, &dirty) && q.watch == watch && !dirty);
  CHECK(planner_prepare(s, d + 1));
  CHECK(!dirty);
  uint32_t later = task_add(s, d + 1, "Tomorrow");
  CHECK(later);
  CHECK(!dirty);
  task_query tomorrow = {0};
  bool changed = false;
  CHECK(watch_tasks(&tomorrow, s, d + 1, &changed) && changed);
  CHECK(task_ids(&tomorrow)->count == 2);
  changed = false;
  char title[8193];
  memset(title, 'z', sizeof(title));
  memcpy(title, "✓", 3);
  title[8192] = 0;
  uint32_t now = task_add(s, d, title);
  CHECK(now && dirty && !changed);
  bool done;
  const char *text = task_read(&q, now, &done);
  CHECK(text && !strcmp(text, title) && !done && text == df_store_text_z(s, now, DF_ATTR_TITLE));
  CHECK(task_ids(&q)->count == 2);
  uint64_t order = q.order_revision;
  dirty = false;
  CHECK(planner_title(s, now, "live edit", false) && dirty);
  CHECK(!strcmp(task_read(&q, now, &done), "live edit"));
  CHECK(task_ids(&q)->count == 2 && q.order_revision == order);
  dirty = false;
  CHECK(task_toggle(s, now, "blue") && dirty && task_read(&q, now, &done) && done);
  CHECK(fact_is(s, now, DF_ATTR_COLOR, "blue"));
  CHECK(task_ids(&q)->count == 2 && q.order_revision == order);
  CHECK(task_move(s, &q, now, 1));
  CHECK(task_ids(&q)->data[1] == now && q.order_revision != order);
  df_edit e = {0};
  df_edit_set(&e, later, DF_ATTR_IN_MAIN_LIST, df_bool(true));
  CHECK(commit_edit(s, &e));
  CHECK(task_ids(&q)->count == 3 && task_ids(&tomorrow)->count == 2);
  CHECK(task_read(&q, later, &done) && !done);
  CHECK(planner_title(s, later, "", true) && !task_read(&q, later, &done));
  CHECK(task_ids(&tomorrow)->count == 1 && task_ids(&q)->count == 2);
  CHECK(df_store_watch_count(s) == 2);
  unwatch_tasks(&tomorrow, s);
  unwatch_tasks(&q, s);
  CHECK(df_store_watch_count(s) == 0);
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
