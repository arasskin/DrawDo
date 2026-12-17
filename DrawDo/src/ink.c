#include "ink.h"
const char *tool_names[] = {"black",
                            "red",
                            "orange",
                            "green",
                            "blue",
                            "purple",
                            "eraser",
                            "highlighter-yellow",
                            "highlighter-pink",
                            "highlighter-orange",
                            "highlighter-green",
                            "highlighter-blue",
                            "text-dekko",
                            "text-regular"};
const uint32_t tool_colors[] = {0x000000ff, 0xf44336ff, 0xff9800ff, 0x4caf50ff, 0x2196f3ff,
                                0x9c27b0ff, 0x777970ff, 0xffd60042, 0xff69a542, 0xff980042,
                                0x4caf5042, 0x2196f342, 0xff,       0xff};
int tool_number(const char *name) {
  if (!name)
    return 0;
  for (int i = 0; i < TOOL_COUNT; i++)
    if (!strcmp(name, tool_names[i]))
      return i;
  return 0;
}
static void free_lines(ink_cache *ink) {
  for (size_t i = 0; i < ink->line_count; i++) {
    free(ink->lines[i].points);
  }
  for (size_t i = 0; i < ink->pages.size; ++i)
    free((ink_page *)ink->pages.items[i].value);
  ct_map_free(&ink->pages);
  free(ink->lines);
  ink->lines = NULL;
  ink->line_count = 0;
}
static void dirty(void *context, df_view *v) {
  (void)v;
  ink_cache *ink = context;
  *ink->dirty = ink->changed = true;
}
static bool parts(ink_cache *ink, uint32_t id, df_entities *out) {
  df_match q[] = {{df_var(0), DF_ATTR_KIND, df_const(df_string_z("stroke-part")), false},
                  {df_var(0), DF_ATTR_PARENT, df_const(df_int(id)), false},
                  {df_var(0), DF_ATTR_PART, df_var(1), true}};
  df_view *v = df_query_once(ink->store, (df_query_spec){q, COUNT(q), false});
  if (!v)
    return false;
  bool ok = df_view_entities(v, DF_ATTR_PART, 0, out) == DF_OK;
  df_view_release(v);
  return ok;
}
static void encode(ink_cache *ink, uint32_t id, int day, int tool, const ui_point *points, size_t n,
                   df_entities *old) {
  char page[40];
  snprintf(page, sizeof(page), "calendar/%s", date_key(day > GRID_INK ? day : date_today()).text);
  df_edit *e = &ink->edit;
  if (!old) {
    char key[33];
    random_key(key);
    df_edit_set(e, id, DF_ATTR_KIND, df_string_z("stroke"));
    df_edit_set(e, id, DF_ATTR_ID, df_string_z(key));
    df_edit_set(e, id, DF_ATTR_PAGE,
                df_string_z(day == HOME_INK   ? "home"
                            : day == GRID_INK ? "calendar"
                                              : page));
    df_edit_set(e, id, DF_ATTR_COLOR, df_string_z(tool_names[tool]));
    df_edit_set(e, id, DF_ATTR_TITLE, df_string_z(""));
    df_edit_set(e, id, DF_ATTR_DRAWING_TEXT_WIDTH, df_real(240));
    df_edit_set(e, id, DF_ATTR_DRAWING_SCALE, df_real(1));
    df_edit_set(e, id, DF_ATTR_IN_MAIN_LIST, df_bool(day == date_today()));
  }
  size_t count = (n + 3749) / 3750;
  double *buf = malloc((n < 3750 ? n : 3750) * 16);
  if (!buf) {
    e->failed = true;
    return;
  }
  for (size_t i = 0; i < count; i++) {
    uint32_t part = old && i < old->count ? old->data[i] : df_edit_create(e, ink->store);
    if (!part) {
      e->failed = true;
      break;
    }
    size_t len = n - i * 3750;
    if (len > 3750)
      len = 3750;
    for (size_t j = 0; j < len; j++) {
      ui_point p = points[i * 3750 + j];
      buf[j * 2] = p.x / (double)ink->width;
      buf[j * 2 + 1] = p.y + ink->inset;
    }
    df_edit_set(e, part, DF_ATTR_KIND, df_string_z("stroke-part"));
    df_edit_set(e, part, DF_ATTR_PARENT, df_int(id));
    df_edit_set(e, part, DF_ATTR_PART, df_int(i));
    df_edit_set(e, part, DF_ATTR_POINTS, df_bytes_value(buf, len * 16));
  }
  free(buf);
  if (old)
    for (size_t i = count; i < old->count; i++)
      df_edit_delete(e, old->data[i]);
}
bool ink_update(ink_cache *ink, uint32_t *id, int day, int tool, const ui_point *p, size_t n) {
  if (ink->shared || !n || tool < 0 || tool >= TOOL_COUNT)
    return false;
  df_entities old = {0};
  bool exists = *id != 0;
  // The active stroke is already decoded. Keep other drawings intact on pointer moves.
  ink_stroke *cached = NULL;
  if (exists && !ink->changed)
    for (size_t i = 0; i < ink->line_count; i++)
      if (ink->lines[i].id == *id) {
        cached = ink->lines + i;
        break;
      }
  if (exists && !parts(ink, *id, &old))
    return false;
  if (!exists)
    *id = df_edit_create(&ink->edit, ink->store);
  if (*id)
    encode(ink, *id, day, tool, p, n, exists ? &old : NULL);
  else
    ink->edit.failed = true;
  df_entities_free(&old);
  if (df_edit_apply(ink->store, &ink->edit) != DF_OK)
    return false;
  if (cached) {
    if (cached->points != p) {
      ui_point *copy = realloc(cached->points, n * sizeof(*copy));
      if (!copy)
        return true;
      memcpy(copy, p, n * sizeof(*copy));
      cached->points = copy;
    }
    cached->count = n;
    cached->top = INFINITY;
    cached->bottom = -INFINITY;
    cached->zoom = clamp(fact_real(ink->store, *id, DF_ATTR_DRAWING_SCALE, 1), .05, 30);
    for (size_t i = 0; i < n; i++) {
      cached->top = fminf(cached->top, p[i].y);
      cached->bottom = fmaxf(cached->bottom, p[i].y);
    }
    if (ink->moved && ink->moved != *id)
      ink->reindex = true;
    ink->moved = *id;
    ink->changed = false;
  }
  return true;
}
bool ink_remove(ink_cache *ink, uint32_t id) {
  df_entities ids = {0};
  if (ink->shared || !id || !parts(ink, id, &ids))
    return false;
  for (size_t i = 0; i < ids.count; i++)
    df_edit_delete(&ink->edit, ids.data[i]);
  df_entities_free(&ids);
  df_edit_delete(&ink->edit, id);
  return df_edit_apply(ink->store, &ink->edit) == DF_OK;
}
static bool migrate_ink(ink_cache *ink) {
  df_entities old = {0};
  bool ok = match_kind(ink->store, "list-ink", &old);
  for (size_t i = 0; ok && i < old.count; i++) {
    uint32_t id = old.data[i];
    df_slice v, b;
    if (df_store_get(ink->store, id, DF_ATTR_POINTS, &v) != DF_OK ||
        df_value_bytes(v, &b) != DF_OK || !b.size || b.size % sizeof(ui_point) ||
        b.size > 8192 * sizeof(ui_point))
      continue;
    ui_point *points = malloc(b.size);
    if (!points) {
      ok = false;
      break;
    }
    memcpy(points, b.data, b.size);
    uint32_t color = (uint32_t)fact_int(ink->store, id, DF_ATTR_COLOR, 0);
    int tool = 0;
    for (int j = 0; j < PEN_COUNT; j++)
      if (tool_colors[j] == color)
        tool = j;
    encode(ink, id, date_today(), tool, points, b.size / sizeof(*points), NULL);
    df_edit_unset(&ink->edit, id, DF_ATTR_POINTS);
    free(points);
  }
  df_entities_free(&old);
  return ok && (!ink->edit.count || df_edit_apply(ink->store, &ink->edit) == DF_OK);
}
void ink_close(ink_cache *ink) {
  if (!ink->store)
    return;
  df_watch_remove(ink->store, &ink->headers);
  df_watch_remove(ink->store, &ink->parts);
  df_edit_free(&ink->edit);
  free_lines(ink);
  *ink = (ink_cache){0};
}
bool ink_start(ink_cache *ink, df_store *store, bool *dirty_flag, float width, float inset,
               bool shared) {
  *ink = (ink_cache){
      .store = store, .dirty = dirty_flag, .width = width, .inset = inset, .shared = shared};
  if (!shared && !migrate_ink(ink))
    return false;
  df_match h[] = {{df_var(0), DF_ATTR_KIND, df_const(df_string_z("stroke")), true},
                  {df_var(0), DF_ATTR_TITLE, df_var(1), true},
                  {df_var(0), DF_ATTR_DRAWING_SCALE, df_var(2), true},
                  {df_var(0), DF_ATTR_PAGE, df_var(3), true},
                  {df_var(0), DF_ATTR_COLOR, df_var(4), true},
                  {df_var(0), DF_ATTR_DRAWING_TEXT_WIDTH, df_var(5), true},
                  {df_var(0), DF_ATTR_IN_MAIN_LIST, df_const(df_bool(true)), false}};
  df_match p[] = {{df_var(0), DF_ATTR_KIND, df_const(df_string_z("stroke-part")), false},
                  {df_var(0), DF_ATTR_POINTS, df_var(1), true},
                  {df_var(0), DF_ATTR_PARENT, df_var(2), true},
                  {df_var(0), DF_ATTR_PART, df_var(3), true}};
  ink->headers =
      df_watch_query(ink->store, (df_query_spec){h, shared ? COUNT(h) : COUNT(h) - 1, false},
                     (df_closure){dirty, ink});
  ink->parts =
      df_watch_query(ink->store, (df_query_spec){p, COUNT(p), false}, (df_closure){dirty, ink});
  return ink->headers && ink->parts;
}
bool ink_refresh(ink_cache *ink) {
  if (!ink->changed)
    return true;
  free_lines(ink);
  df_entities ids = {0}, strokes = {0};
  if (df_view_entities(ink->headers->result, 0, 0, &strokes) != DF_OK)
    goto failed;
  if (strokes.count && !(ink->lines = calloc(strokes.count, sizeof(ink_stroke))))
    goto failed;
  for (size_t i = 0; i < strokes.count; i++) {
    uint32_t id = strokes.data[i];
    const char *page = df_view_text_z(ink->headers->result, id, DF_ATTR_PAGE);
    if (!page)
      continue;
    ink_stroke *l = &ink->lines[ink->line_count++];
    l->id = id;
    l->top = INFINITY;
    l->bottom = -INFINITY;
    l->day = ink->shared                      ? MAIN_TASKS
             : !strcmp(page, "home")          ? HOME_INK
             : !strcmp(page, "calendar")      ? GRID_INK
             : !strncmp(page, "calendar/", 9) ? date_parse(page + 9)
                                              : date_today();
    l->tool = tool_number(df_view_text_z(ink->headers->result, id, DF_ATTR_COLOR));
    l->color = tool_colors[l->tool];
    l->width = clamp(fact_real(ink->store, id, DF_ATTR_DRAWING_TEXT_WIDTH, 240), 1, 2048);
    l->zoom = clamp(fact_real(ink->store, id, DF_ATTR_DRAWING_SCALE, 1), .05, 30);
    df_slice v, b;
    if (!parts(ink, id, &ids))
      goto failed;
    size_t cap = 0;
    for (size_t j = 0; j < ids.count; j++) {
      if (df_view_get(ink->parts->result, ids.data[j], DF_ATTR_POINTS, &v) != DF_OK ||
          df_value_bytes(v, &b) != DF_OK || b.size % 16 || b.size > 60000)
        continue;
      if (!ct_array_reserve(&l->points, &cap, l->count + b.size / 16, sizeof(ui_point)))
        goto failed;
      for (size_t k = 0; k < b.size; k += 16) {
        double xy[2];
        memcpy(xy, b.data + k, 16);
        if (!isfinite(xy[0]) || !isfinite(xy[1]) || fabs(xy[0]) > 100 || fabs(xy[1]) > 1e8)
          continue;
        ui_point p = {xy[0] * ink->width, xy[1] - ink->inset};
        l->points[l->count++] = p;
        l->top = fminf(l->top, p.y);
        l->bottom = fmaxf(l->bottom, p.y);
      }
    }
  }
  ink->reindex = true;
  ink->changed = false;
failed:
  df_entities_free(&ids);
  df_entities_free(&strokes);
  return !ink->changed;
}
