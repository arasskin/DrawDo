#define _DARWIN_C_SOURCE
#include "planner.h"

const char *fact_text(df_store *store, uint32_t id, uint32_t a, char *out, size_t cap) {
  df_slice v, t;
  if (df_store_get(store, id, a, &v) == DF_OK && df_value_text(v, &t) == DF_OK && t.size < cap) {
    memcpy(out, t.data, t.size);
    out[t.size] = 0;
  } else
    out[0] = 0;
  return out;
}
bool fact_is(df_store *store, uint32_t id, uint32_t a, const char *value) {
  df_slice v, t;
  return df_store_get(store, id, a, &v) == DF_OK && df_value_text(v, &t) == DF_OK &&
         t.size == strlen(value) && !memcmp(t.data, value, t.size);
}
int64_t fact_int(df_store *store, uint32_t id, uint32_t a, int64_t def) {
  df_slice v;
  int64_t n;
  return df_store_get(store, id, a, &v) == DF_OK && df_value_int(v, &n) == DF_OK ? n : def;
}
double fact_real(df_store *store, uint32_t id, uint32_t a, double def) {
  df_slice v;
  double n;
  return df_store_get(store, id, a, &v) == DF_OK && df_value_real(v, &n) == DF_OK && isfinite(n)
             ? n
             : def;
}
bool fact_bool(df_store *store, uint32_t id, uint32_t a) {
  df_slice v;
  bool n;
  return df_store_get(store, id, a, &v) == DF_OK && df_value_bool(v, &n) == DF_OK && n;
}
bool match_kind(df_store *store, const char *kind, df_entities *ids) {
  df_match q = {df_var(0), DF_ATTR_KIND, df_const(df_string_z(kind)), true};
  df_view *v = df_query_once(store, (df_query_spec){&q, 1, false});
  if (!v)
    return false;
  bool ok = df_view_entities(v, 0, 0, ids) == DF_OK;
  df_view_release(v);
  return ok;
}
void random_key(char out[33]) {
  unsigned char b[16];
  arc4random_buf(b, sizeof(b));
  for (int i = 0; i < 16; i++)
    snprintf(out + 2 * i, 3, "%02x", b[i]);
}
bool commit_edit(df_store *store, df_edit *edit) {
  bool ok = df_edit_apply(store, edit) == DF_OK;
  df_edit_free(edit);
  return ok;
}
static int date_of(df_store *store, uint32_t id, uint32_t attr) {
  return date_parse(df_store_text_z(store, id, attr));
}
#define SET(id, a, v) df_edit_set(edit, id, DF_ATTR_##a, v)
#define STR(id, a, v) SET(id, a, df_string_z(v))
#define NUM(id, a, v) SET(id, a, df_int(v))
#define DATE(id, a, d) STR(id, a, date_key(d).text)
static void stamp(df_edit *edit, uint32_t id, int day, int today, bool add) {
  char key[33];
  random_key(key);
  STR(id, ID, key);
  STR(id, GROUP, add ? "add" : "item");
  DATE(id, SCHEDULED_DATE, day);
  SET(id, IN_MAIN_LIST, df_bool(day == today));
  if (!add)
    STR(id, HEART_KEY, key);
}
/* Only commands need temporary enumerations. No full calendar index lives in the app. */
static bool matching(df_store *store, uint32_t attr, df_value value, uint32_t order,
                     df_entities *ids) {
  df_match q[] = {{df_var(0), DF_ATTR_KIND, df_const(df_string_z("task")), false},
                  {df_var(0), attr, df_const(value), true},
                  {df_var(0), DF_ATTR_ORDER, df_var(1), true}};
  df_view *v = df_query_once(store, (df_query_spec){q, COUNT(q), false});
  if (!v)
    return false;
  bool ok = df_view_entities(v, order, 0, ids) == DF_OK;
  df_view_release(v);
  return ok;
}
static bool tasks_on(df_store *store, int day, df_entities *ids) {
  return matching(store, DF_ATTR_SCHEDULED_DATE, df_string_z(date_key(day).text), DF_ATTR_ORDER,
                  ids);
}
static uint32_t input_row(df_store *store, const df_entities *ids) {
  for (size_t i = 0; i < ids->count; i++)
    if (fact_is(store, ids->data[i], DF_ATTR_GROUP, "add"))
      return ids->data[i];
  return 0;
}
static void rank_insert(df_store *store, df_edit *edit, int day, uint32_t id, bool add,
                        bool clear) {
  df_entities ids = {0};
  if (!tasks_on(store, day, &ids)) {
    edit->failed = true;
    df_entities_free(&ids);
    return;
  }
  uint32_t input = input_row(store, &ids);
  size_t at = ids.count;
  for (size_t i = 0; !add && i < ids.count; i++)
    if (ids.data[i] == input)
      at = i;
  if (at == 0 && ids.count > 1)
    at = 1;
  for (size_t i = 0; i < ids.count; i++) {
    int64_t rank = i + (i >= at);
    if (fact_int(store, ids.data[i], DF_ATTR_ORDER, -1) != rank)
      NUM(ids.data[i], ORDER, rank);
  }
  NUM(id, ORDER, at);
  if (clear && input)
    STR(input, TITLE, "");
  df_entities_free(&ids);
}
static uint32_t create_task(df_store *store, df_edit *edit, int day, const char *title, bool add,
                            bool clear) {
  uint32_t id = df_edit_create(edit, store);
  if (!id) {
    edit->failed = true;
    return 0;
  }
  stamp(edit, id, day, date_of(store, 0, DF_ATTR_MAIN_LIST_DAY), add);
  STR(id, KIND, "task");
  STR(id, TITLE, title);
  SET(id, DONE, df_bool(false));
  rank_insert(store, edit, day, id, add, clear);
  return id;
}
uint32_t task_add(df_store *store, int day, const char *text) {
  text += strspn(text, " \t\r\n");
  if (!*text)
    return 0;
  df_edit edit = {0};
  uint32_t id = create_task(store, &edit, day, text, false, true);
  return commit_edit(store, &edit) ? id : 0;
}
bool planner_start(df_store *store, int today, float width, float inset) {
  if (fact_int(store, 0, DF_ATTR_SCHEMA_VERSION, 0) > 9)
    return false;
  df_edit batch = {0}, *edit = &batch;
  if (!fact_bool(store, 0, DF_ATTR_APP_INITIALIZED)) {
    STR(0, KIND, "settings");
    NUM(0, PARENT, 0);
    STR(0, COLOR, "black");
    SET(0, APP_INITIALIZED, df_bool(true));
    const char *assets[] = {"penguin.webp", "fish.webp",   "heart.gif",        "star.gif",
                            "movies.gif",   "dancing.gif", "settings-slow.gif"};
    for (size_t i = 0; i < COUNT(assets); i++) {
      uint32_t id = df_edit_create(edit, store);
      if (!id) {
        df_edit_free(edit);
        return false;
      }
      STR(id, KIND, "asset");
      STR(id, ASSET, assets[i]);
      NUM(id, ORDER, i);
    }
  }
  STR(0, TASK_DRAG, "");
  NUM(0, SCHEMA_VERSION, 9);
  if (date_of(store, 0, DF_ATTR_CALENDAR_GRID_ORIGIN) == INT_MIN)
    DATE(0, CALENDAR_GRID_ORIGIN, date_month(today, 0));
  SET(0, MAIN_LIST_WIDTH, df_real(width));
  SET(0, MAIN_LIST_TOP_INSET, df_real(inset));
  SET(0, MAIN_LIST_TEXT_SCALE, df_real(1));
  bool rollover = date_of(store, 0, DF_ATTR_MAIN_LIST_DAY) != today;
  DATE(0, MAIN_LIST_DAY, today);
  if (rollover) {
    df_entities tasks = {0}, strokes = {0};
    if (!match_kind(store, "task", &tasks) || !match_kind(store, "stroke", &strokes))
      edit->failed = true;
    for (size_t i = 0; i < tasks.count; i++) {
      uint32_t id = tasks.data[i];
      int day = date_of(store, id, DF_ATTR_SCHEDULED_DATE);
      if (day == INT_MIN)
        stamp(edit, id, today, today, false);
      else if (fact_bool(store, id, DF_ATTR_IN_MAIN_LIST) != (day == today))
        SET(id, IN_MAIN_LIST, df_bool(day == today));
    }
    char page[32];
    snprintf(page, sizeof(page), "calendar/%s", date_key(today).text);
    for (size_t i = 0; i < strokes.count; i++) {
      uint32_t id = strokes.data[i];
      bool main = fact_is(store, id, DF_ATTR_PAGE, page);
      if (fact_bool(store, id, DF_ATTR_IN_MAIN_LIST) != main)
        SET(id, IN_MAIN_LIST, df_bool(main));
    }
    df_entities_free(&tasks);
    df_entities_free(&strokes);
  }
  return commit_edit(store, edit) && planner_prepare(store, today);
}
bool planner_prepare(df_store *store, int day) {
  if (!planner_range(store, day, day))
    return false;
  df_entities ids = {0};
  bool ok = tasks_on(store, day, &ids);
  if (ok && !input_row(store, &ids)) {
    df_edit batch = {0};
    create_task(store, &batch, day, "", true, false);
    ok = commit_edit(store, &batch);
  }
  df_entities_free(&ids);
  return ok;
}
static uint32_t repeat_series(df_store *store, uint32_t id) {
  int64_t series = fact_int(store, id, DF_ATTR_REPEAT_SERIES, 0);
  return series > 0 && series <= UINT32_MAX ? (uint32_t)series : 0;
}
int task_mask(df_store *store, uint32_t id) {
  uint32_t rule = repeat_series(store, id);
  return rule ? (int)fact_int(store, rule, DF_ATTR_REPEAT_WEEKDAYS, 0) : 0;
}
static void occurrence(df_edit *edit, uint32_t id, uint32_t rule, int day) {
  NUM(id, REPEAT_SERIES, rule);
  DATE(id, REPEAT_DATE, day);
}
static void skip(df_edit *edit, uint32_t id, uint32_t rule, int day) {
  if (!id) {
    edit->failed = true;
    return;
  }
  STR(id, KIND, "task-repeat-skip");
  occurrence(edit, id, rule, day);
}
bool planner_title(df_store *store, uint32_t id, const char *text, bool submit) {
  if (!id || !fact_is(store, id, DF_ATTR_KIND, "task"))
    return false;
  df_edit batch = {0}, *edit = &batch;
  uint32_t rule = repeat_series(store, id);
  if (!*text && submit && !fact_is(store, id, DF_ATTR_GROUP, "add")) {
    int d = date_of(store, id, DF_ATTR_REPEAT_DATE);
    df_edit_delete(edit, id);
    if (rule && d != INT_MIN)
      skip(edit, id, rule, d);
  } else {
    STR(id, TITLE, text);
    if (rule && *text) {
      df_entities series = {0};
      df_slice old, title;
      int today = date_of(store, 0, DF_ATTR_MAIN_LIST_DAY);
      if (!matching(store, DF_ATTR_REPEAT_SERIES, df_int(rule), 0, &series))
        edit->failed = true;
      if (df_store_get(store, rule, DF_ATTR_TITLE, &old) == DF_OK) {
        for (size_t i = 0; i < series.count; i++) {
          uint32_t other = series.data[i];
          int d = date_of(store, other, DF_ATTR_SCHEDULED_DATE);
          if (other != id && d > today && date_of(store, other, DF_ATTR_REPEAT_DATE) == d &&
              !fact_bool(store, other, DF_ATTR_DONE) &&
              df_store_get(store, other, DF_ATTR_TITLE, &title) == DF_OK &&
              old.size == title.size && !memcmp(old.data, title.data, old.size))
            STR(other, TITLE, text);
        }
      }
      df_entities_free(&series);
      STR(rule, TITLE, text);
    }
  }
  return commit_edit(store, edit);
}
bool planner_tomorrow(df_store *store, uint32_t id, bool copy) {
  if (!fact_is(store, id, DF_ATTR_GROUP, "item"))
    return false;
  int day = date_of(store, id, DF_ATTR_SCHEDULED_DATE);
  if (day == INT_MIN)
    return false;
  day++;
  df_edit batch = {0}, *edit = &batch;
  if (copy) {
    df_slice title;
    if (df_store_get(store, id, DF_ATTR_TITLE, &title) != DF_OK)
      return false;
    uint32_t other = create_task(store, edit, day, "", false, false);
    SET(other, TITLE, df_encoded(title.data, title.size));
  } else {
    rank_insert(store, edit, day, id, false, false);
    DATE(id, SCHEDULED_DATE, day);
    SET(id, IN_MAIN_LIST, df_bool(day == date_of(store, 0, DF_ATTR_MAIN_LIST_DAY)));
  }
  return commit_edit(store, edit);
}
static bool scheduled(int mask, int day) { return mask & (1 << ((weekday(day) + 6) % 7)); }
static uint32_t root(df_store *store, uint32_t rule) {
  return rule ? (uint32_t)fact_int(store, rule, DF_ATTR_REPEAT_ROOT, rule) : 0;
}
bool planner_repeat(df_store *store, uint32_t id, int mask) {
  if (mask < 0 || mask > 127 || !fact_is(store, id, DF_ATTR_GROUP, "item"))
    return false;
  int day = date_of(store, id, DF_ATTR_SCHEDULED_DATE);
  uint32_t previous = repeat_series(store, id), family = root(store, previous);
  if (!previous && !mask)
    return true;
  df_edit batch = {0}, *edit = &batch;
  df_entities rules = {0}, skips = {0}, tasks = {0};
  if (!match_kind(store, "task-repeat", &rules) || !match_kind(store, "task-repeat-skip", &skips))
    goto fail;
  if (!match_kind(store, "task", &tasks))
    goto fail;
  bool reuse = previous && date_of(store, previous, DF_ATTR_REPEAT_START_DATE) == day;
  for (size_t i = 0; reuse && i < tasks.count; i++)
    if (date_of(store, tasks.data[i], DF_ATTR_SCHEDULED_DATE) < day &&
        fact_int(store, tasks.data[i], DF_ATTR_REPEAT_SERIES, 0) == previous)
      reuse = false;
  uint32_t rule = reuse ? previous : df_edit_create(edit, store);
  if (!rule)
    goto fail;
  for (size_t i = 0; i < rules.count; i++) {
    uint32_t old = rules.data[i];
    if (root(store, old) != family)
      continue;
    int end = date_of(store, old, DF_ATTR_REPEAT_END_DATE),
        start = date_of(store, old, DF_ATTR_REPEAT_START_DATE);
    if (old == rule)
      df_edit_unset(edit, rule, DF_ATTR_REPEAT_END_DATE);
    else if (end == INT_MIN || end > day)
      DATE(old, REPEAT_END_DATE, start > day ? start : day);
  }
  for (size_t i = 0; i < tasks.count; i++) {
    uint32_t item = tasks.data[i], r = repeat_series(store, item);
    int scheduled_day = date_of(store, item, DF_ATTR_SCHEDULED_DATE);
    if (scheduled_day < day || (item != id && (!r || root(store, r) != family)))
      continue;
    int original = date_of(store, item, DF_ATTR_REPEAT_DATE);
    if (original == INT_MIN)
      original = scheduled_day;
    if (item != id && original == scheduled_day && !fact_bool(store, item, DF_ATTR_DONE) &&
        !scheduled(mask, original)) {
      df_edit_delete(edit, item);
      continue;
    }
    if (r && r != rule && original < day)
      skip(edit, df_edit_create(edit, store), r, original);
    if (item == id && original != day && original >= day)
      skip(edit, df_edit_create(edit, store), rule, original);
    occurrence(edit, item, rule, item == id ? day : original);
  }
  for (size_t i = 0; i < skips.count; i++) {
    uint32_t item = skips.data[i];
    if (family && root(store, repeat_series(store, item)) == family &&
        date_of(store, item, DF_ATTR_REPEAT_DATE) >= day)
      NUM(item, REPEAT_SERIES, rule);
  }
  df_slice title;
  if (df_store_get(store, id, DF_ATTR_TITLE, &title) != DF_OK)
    goto fail;
  STR(rule, KIND, "task-repeat");
  SET(rule, TITLE, df_encoded(title.data, title.size));
  NUM(rule, REPEAT_WEEKDAYS, mask);
  DATE(rule, REPEAT_START_DATE, day);
  NUM(rule, REPEAT_ROOT, family ? family : rule);
  df_entities_free(&tasks);
  df_entities_free(&rules);
  df_entities_free(&skips);

  int today = date_of(store, 0, DF_ATTR_MAIN_LIST_DAY);
  return commit_edit(store, edit) && planner_range(store, today, today);
fail:
  df_entities_free(&tasks);
  df_entities_free(&rules);
  df_entities_free(&skips);
  df_edit_free(edit);
  return false;
}
bool planner_range(df_store *store, int first, int last) {
  df_edit batch = {0}, *edit = &batch;
  df_entities rules = {0}, skips = {0}, tasks = {0};
  bool ok = false;
  if (!match_kind(store, "task-repeat", &rules))
    goto done;
  if (!rules.count) {
    ok = true;
    goto done;
  }
  if (!match_kind(store, "task-repeat-skip", &skips))
    goto done;
  for (size_t i = 0; i < rules.count; i++) {
    uint32_t rule = rules.data[i];
    int mask = (int)(fact_int(store, rule, DF_ATTR_REPEAT_WEEKDAYS, 0) & 127);
    if (!mask)
      continue;
    int start = date_of(store, rule, DF_ATTR_REPEAT_START_DATE),
        end = date_of(store, rule, DF_ATTR_REPEAT_END_DATE);
    df_slice title;
    if (start == INT_MIN || df_store_get(store, rule, DF_ATTR_TITLE, &title) != DF_OK)
      continue;
    if (!matching(store, DF_ATTR_REPEAT_SERIES, df_int(rule), 0, &tasks))
      goto done;
    for (int d = first > start ? first : start; d <= last && (end == INT_MIN || d < end); d++) {
      if (!scheduled(mask, d))
        continue;
      bool found = false;
      for (int k = 0; k < 2 && !found; k++) {
        df_entities *items = k ? &skips : &tasks;
        for (size_t j = 0; j < items->count; j++) {
          uint32_t id = items->data[j];
          if (fact_int(store, id, DF_ATTR_REPEAT_SERIES, 0) == rule &&
              date_of(store, id, DF_ATTR_REPEAT_DATE) == d) {
            found = true;
            break;
          }
        }
      }
      if (!found) {
        uint32_t id = create_task(store, edit, d, "", false, false);
        if (!id)
          goto done;
        SET(id, TITLE, df_encoded(title.data, title.size));
        occurrence(edit, id, rule, d);
      }
    }
    if (edit->count && df_edit_apply(store, edit) != DF_OK)
      goto done;
  }
  ok = true;
done:
  df_entities_free(&tasks);
  df_entities_free(&rules);
  df_entities_free(&skips);
  df_edit_free(edit);
  return ok;
}
