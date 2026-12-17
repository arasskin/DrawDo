#include "icare_ui.h"

/* Bump when line breaking or the row metrics change independently of the font. */
#define LAYOUT_FORMAT 2
/* Each geometry block has the same offsets from its X attribute. */
enum {
  Y_OFFSET = ROW_Y - ROW_X,
  WIDTH_OFFSET = ROW_WIDTH - ROW_X,
  HEIGHT_OFFSET = ROW_HEIGHT - ROW_X,
  STAMP_OFFSET = ROW_MEASUREMENT - ROW_X
};
static float number(df_view *view, uint32_t id, uint32_t attr) {
  df_slice v;
  double n;
  return df_view_get(view, id, attr, &v) == DF_OK && df_value_real(v, &n) == DF_OK ? (float)n : NAN;
}
static void dimensions_changed(void *context, df_view *view) {
  icare_ui *ui = context;
  screen_state *s = &ui->screen;
  uint32_t id;
  if (!single_subject(view, 5, &id))
    return;
  s->width = number(view, id, SCREEN_WIDTH);
  s->height = number(view, id, SCREEN_HEIGHT);
  s->scale = number(view, id, SCREEN_SCALE);
  s->font = number(view, id, SCREEN_FONT_SIZE);
  s->version = fact_int(ui->store, id, LAYOUT_VERSION, 0);
  ui->dirty = true;
}
/* Consecutive pointer deltas can arrive before a deferred viewport
 * callback. The query result itself already contains the committed offset. */
float viewport_offset(const icare_ui *ui, uint32_t attr) {
  df_view *v = ui->screen.viewport->result;
  uint32_t subject;
  return single_subject(v, 7, &subject) ? number(v, subject, attr) : 0;
}
static void viewport_changed(void *context, df_view *view) {
  icare_ui *ui = context;
  screen_state *s = &ui->screen;
  uint32_t id;
  if (!single_subject(view, 7, &id))
    return;
  s->keyboard = number(view, id, SCREEN_KEYBOARD);
  s->scroll = number(view, id, SCREEN_SCROLL);
  s->friend_scroll = number(view, id, FRIEND_SCROLL);
  ui->task_scroll.offset = s->scroll;
  ui->home.offset = s->friend_scroll;
  ui->home.scroll = number(view, id, HOME_SCROLL);
  ui->nav.grid_offset = number(view, id, CALENDAR_SCROLL);
  ui->dirty = true;
}
/* Color and repeat links are optional, so requiring them in the task
 * query would hide ordinary rows. Observe them independently. */
static void checkbox_changed(void *context, df_view *view) {
  icare_ui *ui = context;
  (void)view;
  ui->views.checks_changed = true;
  ui->dirty = true;
}
bool screen_open(icare_ui *ui) {
  const uint32_t layout[] = {SCREEN_WIDTH, SCREEN_HEIGHT, SCREEN_SCALE, SCREEN_FONT_SIZE,
                             LAYOUT_VERSION};
  const uint32_t paint[] = {SCREEN_TOP,      SCREEN_BOTTOM, SCREEN_KEYBOARD, SCREEN_SCROLL,
                            CALENDAR_SCROLL, HOME_SCROLL,   FRIEND_SCROLL};
  ui->screen.dimensions =
      watch_attributes(ui->store, layout, COUNT(layout), (df_closure){dimensions_changed, ui});
  ui->screen.viewport =
      watch_attributes(ui->store, paint, COUNT(paint), (df_closure){viewport_changed, ui});
  page_views *v = &ui->views;
  v->dates = watch_attributes(ui->store, (uint32_t[]){CELL_Y, CELL_HEIGHT}, 2, (df_closure){0});
  df_closure checkbox = {checkbox_changed, ui};
  df_match colors[] = {{df_var(0), DF_ATTR_KIND, df_const(df_string_z("task")), false},
                       {df_var(0), DF_ATTR_COLOR, df_var(1), true}};
  v->check_colors =
      df_watch_query(ui->store, (df_query_spec){colors, COUNT(colors), false}, checkbox);
  v->series = watch_attributes(ui->store, (uint32_t[]){DF_ATTR_REPEAT_SERIES}, 1, checkbox);
  v->weekdays = watch_attributes(ui->store, (uint32_t[]){DF_ATTR_REPEAT_WEEKDAYS}, 1, checkbox);
  if (!ui->screen.dimensions || !ui->screen.viewport || !v->dates || !v->check_colors ||
      !v->series || !v->weekdays)
    return false;
  v->dates_by_y = df_order(v->dates->result, CELL_Y);
  return v->dates_by_y != NULL;
}
void screen_close(icare_ui *ui) {
  close_ink_layer(&ui->views.grid_ink);
  close_ink_layer(&ui->views.home_ink);

  df_watch_remove(ui->store, &ui->views.grid);
  df_watch_remove(ui->store, &ui->views.check_colors);
  df_watch_remove(ui->store, &ui->views.series);
  df_watch_remove(ui->store, &ui->views.weekdays);
  ui_free_scene(&ui->views.scratch);
  df_watch_remove(ui->store, &ui->views.dates);
  df_watch_remove(ui->store, &ui->screen.dimensions);
  df_watch_remove(ui->store, &ui->screen.viewport);
  df_edit_free(&ui->geometry_edit);
}
static bool set_number(df_store *store, df_edit *e, uint32_t id, uint32_t a, float n) {
  if (fact_real(store, id, a, NAN) == n)
    return false;
  df_edit_set(e, id, a, df_real(n));
  return true;
}
static void set_offset(icare_ui *ui, uint32_t attr, float *field, float value) {
  /* Before the first viewport, these are the initial values for screen_update. */
  if (!ui->screen.viewport || !df_view_size(ui->screen.viewport->result))
    *field = value;
  else
    state_write(ui, attr, df_real(value));
}
void set_list_offset(icare_ui *ui, float value) {
  set_offset(ui, SCREEN_SCROLL, &ui->task_scroll.offset, value);
}
void set_grid_offset(icare_ui *ui, float value) {
  set_offset(ui, CALENDAR_SCROLL, &ui->nav.grid_offset, value);
}
void set_home_scroll(icare_ui *ui, float value) {
  set_offset(ui, HOME_SCROLL, &ui->home.scroll, value);
}
void set_friend_offset(icare_ui *ui, float value) {
  set_offset(ui, FRIEND_SCROLL, &ui->home.offset, value);
}
void scroll_list(icare_ui *ui, float offset) {
  ui_scroll next = ui->task_scroll;
  ui_scroll_to(&next, offset);
  set_list_offset(ui, next.offset);
  if (next.velocity != ui->task_scroll.velocity)
    set_ui(ui, SCROLL_VELOCITY, next.velocity);
}
bool screen_update(icare_ui *ui, float width, float height, float scale, float top) {
  df_edit *e = &ui->geometry_edit;
  df_store *store = ui->store;
  set_number(store, e, 0, SCREEN_WIDTH, width);
  set_number(store, e, 0, SCREEN_HEIGHT, height);
  set_number(store, e, 0, SCREEN_SCALE, scale);
  set_number(store, e, 0, SCREEN_FONT_SIZE, task_defaults.font_size);
  if (ui->screen.version != LAYOUT_FORMAT)
    df_edit_set(e, 0, LAYOUT_VERSION, df_int(LAYOUT_FORMAT));
  set_number(store, e, 0, SCREEN_TOP, top);
  set_number(store, e, 0, SCREEN_BOTTOM, ui->bottom_inset);
  set_number(store, e, 0, SCREEN_KEYBOARD, ui->keyboard);
  if (!df_view_size(ui->screen.viewport->result)) {
    df_edit_set(e, 0, SCREEN_SCROLL, df_real(ui->task_scroll.offset));
    df_edit_set(e, 0, CALENDAR_SCROLL, df_real(ui->nav.grid_offset));
    df_edit_set(e, 0, HOME_SCROLL, df_real(ui->home.scroll));
    df_edit_set(e, 0, FRIEND_SCROLL, df_real(ui->home.offset));
  }
  return (!e->count && !e->failed) || df_edit_apply(store, e) == DF_OK;
}
static void geometry_changed(void *context, df_view *view) {
  (void)view;
  task_layout *l = context;
  l->bounds_valid = false;
  task_query *q = l->query;
  q->paint_changed = true;
  *q->dirty = true;
}
void layout_close(task_layout *l) {
  for (size_t i = 0; i < l->count; ++i)
    df_watch_remove(l->store, &l->rows[i].predecessor);
  close_ink_layer(&l->ink);
  df_watch_remove(l->store, &l->window);
  df_watch_remove(l->store, &l->geometry);
  free(l->rows);
  *l = (task_layout){0};
}
static bool watch_geometry(task_layout *l, task_query *q, df_store *store, uint32_t base) {
  if (l->geometry && l->store == store && l->scope == q->scope && l->base == base)
    return true;
  layout_close(l);
  l->store = store;
  l->scope = q->scope;
  l->query = q;
  l->base = base;
  day_key key;
  df_match fields[] = {task_scope(q->scope, &key),
                       {df_var(0), DF_ATTR_KIND, df_const(df_string_z("task")), false},
                       {df_var(0), base, df_var(1), true},
                       {df_var(0), base + WIDTH_OFFSET, df_var(2), true},
                       {df_var(0), base + HEIGHT_OFFSET, df_var(3), true},
                       {df_var(0), base + Y_OFFSET, df_var(4), true},
                       {df_var(0), DF_ATTR_ORDER, df_var(5), true},
                       /* Match the task view even during partial remote imports. */
                       {df_var(0), DF_ATTR_GROUP, df_var(6), false},
                       {df_var(0), DF_ATTR_TITLE, df_var(7), false},
                       {df_var(0), DF_ATTR_DONE, df_var(8), false},
                       {df_var(0), DF_ATTR_ID, df_var(9), false}};
  l->geometry = df_watch_query(store, (df_query_spec){fields, COUNT(fields), false},
                               (df_closure){geometry_changed, l});
  if (!l->geometry)
    return false;
  l->order = df_order(l->geometry->result, DF_ATTR_ORDER);
  l->by_y = df_order(l->geometry->result, base + Y_OFFSET);
  return l->order && l->by_y;
}
static int64_t signature(task_layout *l, uint32_t id) {
  const char *text = df_store_text_z(l->store, id, DF_ATTR_TITLE);
  return (int64_t)((l->metrics ^ (text ? df_hash_bytes(text, strlen(text)) : 0)) & INT64_MAX);
}
static void mark_row(task_layout *l, size_t i) {
  if (i < l->count && !l->rows[i].dirty) {
    l->rows[i].dirty = true;
    if (!l->pending)
      l->cursor = i;
    ++l->pending;
  }
}
static void predecessor_changed(void *context, df_view *view) {
  (void)view;
  task_row_layout *r = context;
  task_layout *l = r->layout;
  mark_row(l, (size_t)(r - l->rows));
}

/* Both local and remote lists derive the gap from one animated center.
 * No row has to retain animation state when it leaves the watched range. */
float reorder_shift(float row_center, float gap_center, float lift, bool after) {
  float sign = after ? 1 : -1;
  float phase = clamp(.5f + sign * (gap_center - row_center) / lift, 0, 1);
  return -sign * lift * ease_both(phase);
}
// Recover the row's position at lift-off from the committed order. This
// lets even a fast flick finish opening the gap without storing a row array.
float release_shift(const task_release *r, size_t to, size_t i, ui_rect row, float lift) {
  bool after = to > r->from ? i >= r->from : i > r->from;
  float old = i >= r->from && i < to ? lift : i > to && i <= r->from ? -lift : 0;
  float shift = reorder_shift(row.y + old + row.h / 2, r->gap, lift, after);
  return (old + shift) * (1 - ease_out(r->progress));
}
float layout_position(const task_layout *l, size_t i) {
  return number(l->geometry->result, l->rows[i].id, l->base + Y_OFFSET) +
         (i >= l->after_menu ? l->extra : 0);
}
ui_rect layout_box(const task_layout *l, size_t i) {
  uint32_t id = l->rows[i].id, base = l->base;
  df_view *v = l->geometry->result;
  return (ui_rect){number(v, id, base), layout_position(l, i), number(v, id, base + WIDTH_OFFSET),
                   number(v, id, base + HEIGHT_OFFSET)};
}
/* Orders are usually dense. After deletions, use Datafriend's sort order
 * (integer, then entity ID, missing orders last) without an inverse map. */
static size_t row_index(const task_layout *l, uint32_t id) {
  if (!id)
    return l->count;
  df_slice v;
  int64_t order = 0;
  bool missing =
      df_store_get(l->store, id, DF_ATTR_ORDER, &v) != DF_OK || df_value_int(v, &order) != DF_OK;
  if (!missing && order >= 0 && (uint64_t)order < l->count && l->rows[order].id == id)
    return (size_t)order;
  size_t lo = 0, hi = l->count;
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    uint32_t other = l->rows[mid].id;
    if (other == id)
      return mid;
    int64_t rank = 0;
    bool absent = df_store_get(l->store, other, DF_ATTR_ORDER, &v) != DF_OK ||
                  df_value_int(v, &rank) != DF_OK;
    if (absent != missing ? missing : (rank < order || (rank == order && other < id)))
      lo = mid + 1;
    else
      hi = mid;
  }
  return l->count;
}
static bool rebuild(icare_ui *ui, task_layout *l, task_query *q, const df_entities *ids) {
  if (!ct_array_reserve(&l->rows, &l->capacity, ids->count, sizeof(*l->rows)))
    return false;
  /* A closure refers to its row. Rebind retained watches after array growth
   * and retire observers for rows that left their slot. */
  for (size_t i = 0; i < l->count; ++i) {
    task_row_layout *r = &l->rows[i];
    if (!r->predecessor)
      continue;
    if (i >= ids->count || r->id != ids->data[i])
      df_watch_remove(l->store, &r->predecessor);
    else
      r->predecessor->callback.context = r;
  }
  const task_style *f = &task_defaults;
  uint32_t b = l->base;
  for (size_t i = 0; i < ids->count; i++) {
    task_row_layout *r = l->rows + i;
    uint32_t id = ids->data[i];
    if (i >= l->count || r->id != id)
      *r = (task_row_layout){.id = id, .layout = l};
    /* Older local caches can still have a valid height without a Y fact. */
    float h = fact_real(l->store, id, b + HEIGHT_OFFSET, NAN);
    r->height = h > f->row_height && h <= ui->screen.height + f->text_inset + 1 &&
                        fact_int(l->store, id, b + STAMP_OFFSET, -1) == signature(l, id)
                    ? h
                    : f->row_height;
    r->dirty = true;
  }
  l->cursor = 0;
  l->pending = ids->count;
  l->count = ids->count;
  l->adder = task_adder(q);
  return true;
}
bool layout_tasks(icare_ui *ui, task_layout *l, task_query *q, df_store *store, float width,
                  float scale, uint32_t base, uint32_t menu, float extra, float scroll) {
  if (!watch_geometry(l, q, store, base))
    return false;
  const df_entities *ids = task_ids(q);
  if (!ids)
    return false;
  const task_style *f = &task_defaults;
  float available = width - f->margin_left - f->margin_right - f->hit_size - f->text_gap;
  float text_width = fminf(f->text_width, available);
  float inputs[] = {text_width, scale, ui->screen.height, ui->screen.font,
                    (float)ui->screen.version};
  uint64_t metrics = df_hash_bytes(inputs, sizeof(inputs));
  bool reset = metrics != l->metrics || ids->count != l->count;
  l->edited = ids->count;
  if (!reset && l->revision != q->layout_revision) {
    if (q->title_edit && l->revision >= q->title_since)
      l->edited = row_index(l, q->title_edit);
    reset = l->edited == ids->count;
  }
  if (reset) {
    l->metrics = metrics;
    l->width = text_width;
    l->scale = scale;
    if (!rebuild(ui, l, q, ids))
      return false;
  }
  if (l->edited < l->count) {
    l->rows[l->edited].measure_title = true;
    mark_row(l, l->edited);
  }
  l->raster_scale = scale;
  l->revision = q->layout_revision;
  if (reset || menu != l->menu || extra != l->extra)
    l->bounds_valid = false;
  if (reset || menu != l->menu)
    l->after_menu = row_index(l, menu) + 1;
  l->menu = menu;
  l->extra = extra;
  l->scroll = scroll;
  l->ui = ui;
  l->active = true;
  return true;
}
static bool measure(icare_ui *ui, task_layout *l, size_t i) {
  task_row_layout *r = &l->rows[i];
  const char *title = df_store_text_z(l->store, r->id, DF_ATTR_TITLE);
  r->label = (ui_label){0};
  if (!title)
    return false;
  if (*title && l->width > 0 &&
      !ui_text_scaled(&r->label, title, ui->screen.font, l->scale, l->width, ui->screen.height,
                      false, l->raster_scale))
    return false;
  float h = fmaxf(task_defaults.row_height, task_defaults.text_inset + r->label.h);
  if (r->height != h) {
    r->height = h;
    mark_row(l, i);
    *l->query->dirty = true;
  }
  return true;
}
static float max_row_height(const icare_ui *ui) {
  return fmaxf(task_defaults.row_height, ui->screen.height + task_defaults.text_inset + 1);
}
/* The farthest bottom need not belong to the last task in logical order.
 * Only rows within one maximum height of the end can extend the content. */
bool layout_bounds(icare_ui *ui, task_layout *l) {
  float height = max_row_height(ui);
  /* df_index_at requires an active range before we can read the last row. */
  if (!l->window && !ui_window(&l->window, l->by_y, l->scroll, l->scroll + ui->screen.height,
                               height + l->extra, (df_closure){0}))
    return false;
  /* The end of the list depends on geometry and the open menu, never on
   * the camera. A yielded callback must not leave a stale bound in use. */
  if (l->bounds_valid && ui->budget.remaining_us)
    return true;
  l->bounds_valid = ui->budget.remaining_us != 0;
  l->bottom = task_defaults.margin_top;
  for (int64_t rank = -1;; --rank) {
    uint32_t id;
    df_status status = df_index_at(l->by_y, rank, &id);
    if (status != DF_OK)
      return status == DF_ABSENT;
    float y = number(l->geometry->result, id, l->base + Y_OFFSET);
    if (y + height + l->extra + task_defaults.row_gap <= l->bottom)
      return true;
    float end = y + number(l->geometry->result, id, l->base + HEIGHT_OFFSET);
    if (l->extra && row_index(l, id) + 1 >= l->after_menu)
      end += l->extra;
    l->bottom = fmaxf(l->bottom, end + task_defaults.row_gap);
  }
}
bool layout_viewport(icare_ui *ui, task_layout *l, ui_canvas canvas, uint32_t pinned) {
  l->pinned = row_index(l, pinned);
  if (l->pinned < l->count && !isfinite(layout_position(l, l->pinned)))
    l->pinned = l->count;
  if (l->pinned < l->count) {
    if (!measure(ui, l, l->pinned))
      return false;
    /* Rows can slide into view by the height of the lifted task. The
     * painter still uses the original scissor, including during a swipe. */
    float lift = (layout_box(l, l->pinned).h + task_defaults.row_gap) * canvas.a;
    canvas.clip.y -= lift;
    canvas.clip.h += 2 * lift;
  }
  l->camera = canvas;
  return true;
}
/* Read the small range result directly. Resolve the row index after
 * clipping unless an open menu changes its Y position. */
static bool next_row(task_layout *l, ui_range_cursor *cursor, size_t *index, ui_rect *box) {
  df_view *v = l->window->result;
  uint32_t id, b = l->base;
  while (ui_range_next(cursor, &id)) {
    ui_rect r = {number(v, id, b), number(v, id, b + Y_OFFSET), number(v, id, b + WIDTH_OFFSET),
                 number(v, id, b + HEIGHT_OFFSET)};
    size_t i = 0;
    if (l->extra) {
      i = row_index(l, id);
      if (i >= l->after_menu)
        r.y += l->extra;
    }
    if (!ui_intersects(l->camera, r))
      continue;
    if (!l->extra)
      i = row_index(l, id);
    if (i >= l->count)
      continue;
    *index = i;
    *box = r;
    return true;
  }
  return false;
}
bool draw_rows(task_layout *l, row_action draw) {
  ui_range_cursor cursor;
  if (!ui_project_range(&l->window, l->by_y, l->camera, UI_BY_Y,
                        max_row_height(l->ui) + l->extra) ||
      !ui_range_begin(&cursor, l->window->result, UI_FORWARD))
    return false;
  size_t i;
  ui_rect box;
  while (next_row(l, &cursor, &i, &box)) {
    if (i != l->pinned && !measure(l->ui, l, i))
      return false;
    if (!draw(l, i, box, NULL))
      return false;
  }
  return true;
}
bool hit_rows(task_layout *l, row_action hit, target_pass *targets) {
  if (!l->window)
    return true;
  ui_range_cursor cursor;
  if (!ui_range_begin(&cursor, l->window->result, UI_REVERSE))
    return false;
  size_t i;
  ui_rect box;
  while (next_row(l, &cursor, &i, &box))
    if (!hit(l, i, box, targets))
      return false;
  return true;
}
bool layout_revisit(task_layout *l, ui_direction order, row_visit visit, void *ctx) {
  if (!l->window)
    return true;
  ui_range_cursor cursor;
  if (!ui_range_begin(&cursor, l->window->result, order))
    return false;
  size_t i;
  ui_rect box;
  while (next_row(l, &cursor, &i, &box))
    if (!visit(ctx, i, box))
      return false;
  return true;
}
static float row_width(const task_layout *l) {
  return l->width + task_defaults.hit_size + task_defaults.text_gap;
}
/* At the start of a run the previous row is already committed. A new
 * anchor only joins the order index on its first geometry write. */
static float start_y(task_layout *l, size_t i) {
  if (!i)
    return task_defaults.margin_top;
  uint32_t prev = l->rows[i - 1].id;
  df_watch *w = l->rows[i].predecessor;
  df_view *v = w && df_view_size(w->result) ? w->result : l->geometry->result;
  return number(v, prev, l->base + Y_OFFSET) + number(v, prev, l->base + HEIGHT_OFFSET) +
         task_defaults.row_gap;
}
static bool stage_row(task_layout *l, task_row_layout *r, float y, df_edit *edit) {
  uint32_t id = r->id, b = l->base;
  set_number(l->store, edit, id, b, task_defaults.margin_left);
  set_number(l->store, edit, id, b + WIDTH_OFFSET, row_width(l));
  bool moved = set_number(l->store, edit, id, b + Y_OFFSET, y);
  moved |= set_number(l->store, edit, id, b + HEIGHT_OFFSET, r->height);
  if (r->height > task_defaults.row_height) {
    int64_t stamp = signature(l, id);
    if (fact_int(l->store, id, b + STAMP_OFFSET, -1) != stamp)
      df_edit_set(edit, id, b + STAMP_OFFSET, df_int(stamp));
  }
  return moved;
}

/* Carry the previous bottom through one small transaction. On commit the
 * predecessor watches invalidate the next row outside the transaction. */
static bool publish_run(icare_ui *ui, task_layout *l, df_edit *edit, uint64_t *deadline,
                        size_t *scanned) {
  size_t first = l->cursor, end = first;
  float y = 0;
  bool moved = false;
  /* Datafriend updates indexes incrementally for edits of up to 32 entities. */
  while (end < l->count && end - first < 32 && *scanned < l->count) {
    task_row_layout *r = &l->rows[end];
    if (!r->dirty && !moved)
      break;
    uint64_t now = layout_now_us();
    if (!*deadline)
      *deadline = now + ui->budget.remaining_us;
    if (now >= *deadline)
      break;
    if (end == first) {
      y = start_y(l, first);
      if (!isfinite(y))
        return false;
    }
    if ((r->measure_title || (y + r->height >= l->scroll && y < l->scroll + ui->screen.height)) &&
        !measure(ui, l, end))
      return false;
    r->measure_title = false;
    moved = stage_row(l, r, y, edit);
    y += r->height + task_defaults.row_gap;
    ++end;
    ++*scanned;
  }
  if ((edit->count || edit->failed) && df_edit_apply(l->store, edit) != DF_OK)
    return false;
  for (size_t i = first; i < end; i++) {
    task_row_layout *r = &l->rows[i];
    if (!r->predecessor) {
      r->predecessor =
          df_watch_relative(l->order, r->id, -1, -1, (df_closure){predecessor_changed, r});
      if (!r->predecessor)
        return false;
    }
    if (r->dirty) {
      r->dirty = false;
      --l->pending;
    }
  }
  l->cursor = end == l->count ? 0 : end;
  return true;
}
bool layout_publish_one(icare_ui *ui, task_layout *l, uint64_t *deadline, bool *worked) {
  size_t scanned = 0;
  while (scanned < l->count && l->pending) {
    if (!l->rows[l->cursor].dirty) {
      ++scanned;
      if (++l->cursor == l->count)
        l->cursor = 0;
      continue;
    }
    size_t before = scanned;
    if (!publish_run(ui, l, &ui->geometry_edit, deadline, &scanned))
      return false;
    if (scanned == before)
      break;
    *worked = true;
  }
  return true;
}
bool layout_publish(icare_ui *ui) {
  /* One monotonic deadline shared by the list, friend and all visible days. */
  const size_t count = COUNT(ui->previews) + 2;
  uint64_t deadline = 0;
  size_t start = ui->layout_cursor;
  bool more = false;
  for (size_t n = 0; n < count; ++n) {
    size_t slot = (start + n) % count;
    task_layout *l = slot == 0   ? &ui->layout
                     : slot == 1 ? &ui->home.layout
                                 : &ui->previews[slot - 2].layout;
    if (!l->active || !l->pending)
      continue;
    bool worked = false;
    if (!layout_publish_one(ui, l, &deadline, &worked))
      return false;
    if (l->pending) {
      more = true;
      /* Rotate between busy lists. An untouched list gets first turn next frame. */
      ui->layout_cursor = worked ? (slot + 1) % count : slot;
      break;
    }
  }
  /* The current frame will draw all facts published so far. Ask for another
   * frame only when a component still has work. */
  if (deadline) {
    uint64_t now = layout_now_us();
    uint64_t left = now < deadline ? deadline - now : 0;
    if (left < ui->budget.remaining_us)
      ui->budget.remaining_us = left;
  }
  ui->dirty = more;
  return true;
}
