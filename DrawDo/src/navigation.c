#include "icare_ui.h"
static void set_nav_cell(icare_ui *ui, ui_rect v) {
  set_ui(ui, DAY_CELL_X, v.x);
  set_ui(ui, DAY_CELL_Y, v.y);
  set_ui(ui, DAY_CELL_WIDTH, v.w);
  set_ui(ui, DAY_CELL_HEIGHT, v.h);
}

static void set_list_scroll(icare_ui *ui, ui_scroll v) {
  set_ui(ui, SCROLL_VELOCITY, v.velocity);
  set_ui(ui, SCROLL_LIMIT, v.limit);
  set_list_offset(ui, v.offset);
}

static const float pi = 3.14159265f;
void caption(icare_ui *ui, ui_canvas c, const char *t, float x, float y, float w, float font,
             uint32_t color, bool dekko) {
  ui_label l;
  if (*t && ui_text_face(&l, t, font, ui->scale, w, 0, dekko))
    ui_draw_label(c, l, x - l.w / 2, y - l.h / 2, color);
}
static int months(int date, int base) {
  civil a = date_parts(date), b = date_parts(base);
  return 12 * (a.year - b.year) + a.month - b.month;
}
static float month_y(navigation *n, int d) {
  return 20 + months(d, n->origin) * n->height - n->grid_offset;
}
static float row_height(int start, float height) {
  int rows = (weekday(start) + date_month(start, 1) - start + 6) / 7;
  return (height - 120) / rows;
}
static ui_rect cell_at(icare_ui *ui, int d, float y, float h) {
  float w = (ui->page.clip.w - 44) / 7;
  return (ui_rect){22 + weekday(d) * w, y, w, h};
}
static ui_rect grid_cell(icare_ui *ui, int d) {
  int start = date_month(d, 0);
  ui_rect box = cell_at(ui, d, 0, row_height(start, ui->nav.height));
  int row = (weekday(start) + d - start) / 7;
  box.y = 122 + months(start, ui->nav.origin) * ui->nav.height + row * box.h;
  return box;
}
static ui_rect cell_rect(icare_ui *ui, int d) {
  ui_rect box = grid_cell(ui, d);
  box.y -= ui->nav.grid_offset;
  return box;
}
static ui_rect inset_cell(ui_rect r) { return (ui_rect){r.x + 2, r.y + 30, r.w - 4, r.h - 32}; }
static ui_rect miniature(icare_ui *ui, int d) { return inset_cell(cell_rect(ui, d)); }
/* Only the paper below the number needs a subscription. Clip it to the
 * scaled phone as well as the cell, including in short calendar months. */
static ui_canvas preview_canvas(icare_ui *ui, ui_canvas c, ui_rect box) {
  ui_rect a = inset_cell(box), r = ui->page.clip;
  float h = viewport_height(ui);
  float k = fminf(a.w / r.w, a.h / h);
  if (!(k > 0))
    return (ui_canvas){0};
  c = ui_transform(c, a.x + (a.w - r.w * k) / 2, a.y + k * r.y, k, 0);
  return ui_clip(c, (ui_rect){0, -r.y, r.w, h});
}
bool prepare_cell(icare_ui *ui, ui_canvas c, int day, ui_rect box) {
  if (ui->nav.day_open && ui->nav.day == day)
    return true;
  ui_canvas preview = preview_canvas(ui, c, box);
  return preview.clip.w <= 0 || preview.clip.h <= 0 ||
         prepare_day(ui, day, true, preview.a * ui->scale);
}
int grid_hit(icare_ui *ui, ui_point point) {
  uint32_t id = hit_id(ui, point, DAY_PRESS);
  return id ? (int)id - CELL_BASE : INT_MIN;
}
/* Reserve a transient key on entity zero for each civil day. A calendar
 * day exists even when it has no tasks and owns no insertion row. */
static uint32_t scroll_key(int day) {
  return DF_TRANSIENT | (0x10000000u + ((uint32_t)day & 0x0fffffffu));
}
float day_offset(icare_ui *ui, int day) { return fact_real(ui->store, 0, scroll_key(day), 0); }
static void remember(icare_ui *ui) {
  uint32_t key = scroll_key(ui->nav.day);
  if (ui->task_scroll.offset)
    df_edit_set(&ui->edit, 0, key, df_real(ui->task_scroll.offset));
  else
    df_edit_unset(&ui->edit, 0, key);
  ui_save(ui);
}
void nav_init(icare_ui *ui) {
  navigation *n = &ui->nav;
  if (n->initialized)
    return;
  n->initialized = true;
  int origin = date_parse(df_store_text_z(ui->store, 0, DF_ATTR_CALENDAR_GRID_ORIGIN));
  float height = fmaxf(504, .8f * viewport_height(ui));
  set_ui(ui, GRID_ORIGIN, origin);
  set_ui(ui, GRID_HEIGHT, height);
  set_grid_offset(ui, months(n->today, origin) * height);
  int pencil = tool_number(df_store_text_z(ui->store, 0, DF_ATTR_PENCIL_COLOR));
  int color = tool_number(df_store_text_z(ui->store, 0, DF_ATTR_COLOR));
  set_ui(ui, ERASER, ERASER);
  set_ui(ui, MARKER, color >= MARKER && color < TYPE ? color : MARKER);
  set_ui(ui, TYPEFACE, color >= TYPE ? color : TYPE);
  set_ui(ui, PENCIL, pencil < PEN_COUNT ? pencil : 0);
  set_ui(ui, COLOR, color);
  set_tool_grip(ui, (ui_point){48, 56});
  set_cursor(ui, (ui_point){ui->page.clip.x + ui->page.clip.w - 102,
                            ui->page.clip.y + ui->page.clip.h - 110});
  state_apply(ui);
}
void nav_page(icare_ui *ui, int i) {
  set_ui(ui, PAGE, clamp(i, FRIENDS, last_page(ui)));
  set_ui(ui, PALETTE, false);
  set_ui(ui, SELECTED_INK, 0);
  menu_hide(ui);
  set_ui(ui, INVITE, false);
  set_ui(ui, EDITING_FRIEND, -1);
  ui->dirty = true;
}
void nav_open(icare_ui *ui, int day) {
  if (day == INT_MIN || !select_day(ui, day))
    return;
  set_ui(ui, MAIN_OFFSET, ui->task_scroll.offset);
  set_ui(ui, DAY, day);
  set_ui(ui, DAY_OPEN, true);
  set_ui(ui, DAY_CLOSING, false);
  set_ui(ui, PULL_RADIUS, 0);
  set_ui(ui, DAY_PROGRESS, 0);
  set_ui(ui, DAY_ELAPSED, 0);
  set_ui(ui, DAY_TRANSITION_FROM, 0);
  set_list_scroll(ui, (ui_scroll){.offset = day_offset(ui, day)});
  set_nav_cell(ui, miniature(ui, day));
  set_ui(ui, PALETTE, false);
  set_ui(ui, SELECTED_INK, 0);
  ui->dirty = true;
}
void nav_close(icare_ui *ui) {
  navigation *n = &ui->nav;
  remember(ui);
  menu_hide(ui);
  set_ui(ui, PALETTE, false);
  set_ui(ui, SELECTED_INK, 0);
  set_ui(ui, DAY_CLOSING, true);
  set_ui(ui, DAY_ELAPSED, 0);
  set_ui(ui, DAY_TRANSITION_FROM, n->progress);
  set_nav_cell(ui, miniature(ui, n->day));
  ui->dirty = true;
}
void nav_advance(icare_ui *ui, int step) {
  navigation *n = &ui->nav;
  if (!step)
    return;
  remember(ui);
  menu_hide(ui);
  set_ui(ui, SELECTED_INK, 0);
  int day = n->day + step;
  if (!select_day(ui, day))
    return;
  set_ui(ui, DAY, day);
  set_ui(ui, DAY_SHIFT, n->day_shift + step * ui->page.clip.w);
  set_list_scroll(ui, (ui_scroll){.offset = day_offset(ui, day)});
  ui_rect r = grid_cell(ui, day);
  float offset = n->grid_offset;
  if (r.y < offset || r.y + r.h > offset + ui->page.clip.h) {
    offset = months(day, n->origin) * n->height;
    set_grid_offset(ui, offset);
  }
  r.y -= offset;
  set_nav_cell(ui, inset_cell(r));
}
void today_jump(icare_ui *ui) {
  navigation *n = &ui->nav;
  if (n->day_open) {
    int jump = ui->nav.today - n->day;
    nav_advance(ui, jump);
    set_ui(ui, DAY_SHIFT, jump < 0 ? -ui->page.clip.w : ui->page.clip.w);
  } else {
    set_ui(ui, JUMP_TARGET, months(ui->nav.today, n->origin) * n->height);
    set_ui(ui, JUMPING, true);
    set_ui(ui, GRID_VELOCITY, 0);
  }
  ui->dirty = true;
}
void arrow_hit(target_pass *pass, ui_canvas c) {
  if (pass->ui->nav.today_direction)
    offer_control(pass, TODAY_PRESS, CIRCLE, 6, (ui_rect){c.x - 26, c.y - 26, 52, 52});
}
void arrow_down(void *ctx, uint32_t id, ui_point p) {
  (void)id;
  (void)p;
  set_gesture((icare_ui *)ctx, TODAY);
}
static void draw_arrow(ui_canvas c) {
  ui_draw_line(c, (ui_point){-9, 0}, (ui_point){9, 0}, 1.6, 0x62625dff);
  ui_point head[] = {{2, -7}, {9, 0}, {2, 7}};
  ui_draw_path(c, head, 3, 1.6, 0x62625dff);
}
ui_canvas today_arrow(icare_ui *ui) {
  navigation *n = &ui->nav;
  if (n->index != CALENDAR || !n->arrow_direction || n->arrow_opacity <= 0 || ui->editing ||
      ui->palette || n->position != CALENDAR)
    return (ui_canvas){0};
  ui_rect r = ui->page.clip;
  ui_canvas c =
      ui_transform(ui->page, r.x + r.w / 2, r.y + r.h - 32, 1, (n->arrow_direction - 1) * pi / 2);
  c.opacity = n->arrow_opacity;
  draw_arrow(c);
  return c;
}
static float ease(float value, float goal, float dt, float speed, float end) {
  value += (goal - value) * (1 - expf(-speed * dt));
  return fabsf(value - goal) < end ? goal : value;
}
static void arrow_tick(icare_ui *ui, float dt, float position, float offset) {
  navigation *n = &ui->nav;
  if (position != CALENDAR && !n->arrow_opacity && !n->today_direction)
    return;
  ui_rect t = grid_cell(ui, n->today);
  t.y -= offset;
  int direction = n->day_open ? (n->day < n->today   ? 1
                                 : n->day > n->today ? 3
                                                     : 0)
                              : (t.y + 26 < 0                ? 4
                                 : t.y + 6 > ui->page.clip.h ? 2
                                                             : 0);
  if (n->closing || position != CALENDAR || ui->palette || ui->editing)
    direction = 0;
  if (direction != n->today_direction)
    set_ui(ui, TODAY_DIRECTION, direction);
  int arrow = direction && !n->arrow_opacity ? direction : n->arrow_direction;
  if (arrow != n->arrow_direction)
    set_ui(ui, ARROW_DIRECTION, arrow);
  float goal = direction && arrow == direction;
  if (n->arrow_opacity != goal) {
    set_ui(ui, ARROW_OPACITY,
           n->arrow_opacity + clamp(goal - n->arrow_opacity, -dt / .16f, dt / .16f));
    ui->dirty = true;
  }
}
/* Keep the card centered under a pull from any cell. Store its displacement
 * from the normal zoom trajectory so release continues from this exact frame. */
void pull_day(icare_ui *ui, float dx, float dy) {
  navigation *n = &ui->nav;
  ui_rect r = ui->page.clip;
  float h = viewport_height(ui), k = fminf(n->cell.w / r.w, n->cell.h / h);
  float pull = clamp(dy / (h * .45f), 0, 1);
  float shrink = .4f * pull;
  float progress = 1 - shrink / (1 - k);
  set_ui(ui, DAY_PROGRESS, progress);
  set_ui(ui, DAY_PULL_X,
         .75f * dx * minimum(1, pull * 10) + shrink * r.w / 2 -
             (n->cell.x + (n->cell.w - r.w * k) / 2) * (1 - progress));
  set_ui(ui, DAY_PULL, .28f * fmaxf(dy, 0) + shrink * h / 2 - (n->cell.y + r.y) * (1 - progress));
  set_ui(ui, PULL_RADIUS, 28 * fminf(1, pull * 3));
}
void nav_tick(icare_ui *ui, float dt) {
  navigation *n = &ui->nav;
  if (!n->initialized)
    return;
  enum gesture gesture = current_gesture(ui);
  float position = n->position, offset = n->grid_offset;
  if (gesture != PAGES && position != n->index) {
    position = ease(position, n->index, dt, 20, .001);
    set_ui(ui, PAGE_POSITION, position);
  }
  if (gesture != DAYS && n->day_shift != 0)
    set_ui(ui, DAY_SHIFT, ease(n->day_shift, 0, dt, 19, .3));
  if (n->jumping) {
    offset = ease(offset, n->jump_target, dt, 12, .25);
    if (offset == n->jump_target)
      set_ui(ui, JUMPING, false);
    ui->dirty = true;
  }
  if (n->grid_velocity) {
    offset += n->grid_velocity * dt;
    float velocity = n->grid_velocity * expf(-4 * dt);
    set_ui(ui, GRID_VELOCITY, fabsf(velocity) < 5 ? 0 : velocity);
    ui->dirty = true;
  }
  offset = clamp(offset, -1200 * n->height, 1200 * n->height);
  if (offset != n->grid_offset)
    set_grid_offset(ui, offset);
  if (fabsf(position - CALENDAR) < 1) {
    int first = date_month(n->origin, (int)floorf(offset / n->height));
    if (first != n->visible_month) {
      set_ui(ui, VISIBLE_MONTH, first);
      planner_range(ui->store, first, date_month(first, 2) - 1);
    }
  }
  if (n->day_open && gesture != PULL && (n->closing || n->progress < 1)) {
    float elapsed = n->elapsed + dt;
    set_ui(ui, DAY_ELAPSED, elapsed);
    bool returning = !n->closing && n->transition_from > 0;
    float duration = n->closing ? .46f : returning ? .36f : .56f;
    float u = clamp(elapsed / duration, 0, 1);
    float eased = n->closing && n->transition_from == 1 ? ease_both(u) : ease_out(u);
    float goal = n->closing ? 0 : 1;
    float next = n->transition_from + (goal - n->transition_from) * eased;
    bool finished = u == 1 || next == goal;
    float remaining =
        finished || n->progress == goal ? 0 : clamp((next - goal) / (n->progress - goal), 0, 1);
    set_ui(ui, DAY_PROGRESS, finished ? goal : next);
    set_ui(ui, DAY_PULL, n->pull * remaining);
    set_ui(ui, DAY_PULL_X, n->pull_x * remaining);
    set_ui(ui, PULL_RADIUS, n->pulled_radius * remaining);
    if (finished && n->closing) {
      set_ui(ui, DAY, 0);
      set_ui(ui, DAY_OPEN, false);
      set_ui(ui, DAY_CLOSING, false);
      select_day(ui, MAIN_TASKS);
      set_list_scroll(ui, (ui_scroll){.offset = n->main_offset});
    }
    ui->dirty = true;
  }
  arrow_tick(ui, dt, position, offset);
}
void paint_heading(icare_ui *ui, ui_canvas c, int d, float scroll, float raster_scale) {
  if (scroll > ui->page.clip.y + 40)
    return;
  c = ui_transform(c, 0, -scroll, 1, 0);
  char text[64];
  date_label(d, false, text);
  float x = ui->page.clip.w / 2;
  ui_label l;
  if (!ui_text_scaled(&l, text, 14, ui->scale, ui->page.clip.w - 40, 0, true, raster_scale))
    return;
  if (d == ui->nav.today) {
    ui_canvas mark = ui_transform(c, x, 18.6f, 1, .012f * ((d % 5) - 2));
    float w = l.w / 2 + 5, half = fminf(7, l.h * .325f);
    float wobble = sinf(d * .37f);
    ui_point strip[] = {{-w + 1.5f, -half + 1},
                        {w, -half + 1 + wobble},
                        {w - 1.5f, half + 1},
                        {-w, half + 1 - wobble}};
    ui_draw_convex(mark, strip, 4, tool_colors[MARKER + 1]);
  }
  ui_draw_label(c, l, x - l.w / 2, 18.6f - l.h / 2, 0x90908aff);
}
static size_t preview_slot(icare_ui *ui, int d, bool mini) {
  size_t last = COUNT(ui->previews) - 1;
  return mini ? (unsigned)d % last : last;
}
static bool prepare_layout(icare_ui *ui, int d, bool mini, float raster_scale, bool *dirty) {
  day_preview *p = &ui->previews[preview_slot(ui, d, mini)];
  task_query *q = &p->query;
  if (q->watch && q->scope != d)
    close_preview(ui, p);
  q->dirty = dirty;
  if (!watch_tasks(q, ui->store, d, dirty) ||
      !layout_tasks(ui, &p->layout, q, ui->store, ui->screen.width, mini ? 1 : ui->screen.scale,
                    mini ? PREVIEW_ROW_X : DAY_ROW_X, 0, 0, day_offset(ui, d)))
    return false;
  // Measurements stay independent of the miniature's pixel density.
  p->layout.raster_scale = raster_scale;
  return true;
}
bool prepare_day(icare_ui *ui, int d, bool mini, float raster_scale) {
  return prepare_layout(ui, d, mini, raster_scale, &ui->dirty);
}
static int first_month(navigation *n, float inset) {
  return date_month(n->origin, (int)floorf((n->grid_offset - 20 - inset) / n->height));
}
/* Days have a stable subject even without any tasks. Keep only the months
 * intersecting the phone. Scrolling within them moves the camera alone. */
bool prepare_grid(icare_ui *ui) {
  navigation *n = &ui->nav;
  page_views *v = &ui->views;
  int first = first_month(n, ui->page.clip.y);
  int end = first;
  while (month_y(n, end) < ui->page.clip.h + ui->bottom_inset)
    end = date_month(end, 1);
  bool reset = n->origin != v->origin || n->height != v->height;
  if (!reset && first == v->first && end == v->end)
    return true;
  df_edit *e = &ui->geometry_edit;
  for (int d = v->first; d < v->end; ++d)
    if (d < first || d >= end) {
      df_edit_unset(e, CELL_BASE + d, CELL_Y);
      df_edit_unset(e, CELL_BASE + d, CELL_HEIGHT);
    }
  for (int d = first; d < end; ++d)
    if (reset || d < v->first || d >= v->end) {
      ui_rect box = grid_cell(ui, d);
      df_edit_set(e, CELL_BASE + d, CELL_Y, df_real(box.y));
      df_edit_set(e, CELL_BASE + d, CELL_HEIGHT, df_real(box.h));
    }
  if (df_edit_apply(ui->store, e) != DF_OK)
    return false;
  v->first = first;
  v->end = end;
  v->origin = n->origin;
  v->height = n->height;
  return true;
}
static ui_rect calendar_cell(icare_ui *ui, df_view *view, uint32_t id) {
  df_slice value;
  double y, h;
  if (df_view_get(view, id, CELL_Y, &value) != DF_OK || df_value_real(value, &y) != DF_OK ||
      df_view_get(view, id, CELL_HEIGHT, &value) != DF_OK || df_value_real(value, &h) != DF_OK)
    return (ui_rect){0};
  return cell_at(ui, (int)id - CELL_BASE, (float)y, (float)h);
}
void close_preview(icare_ui *ui, day_preview *p) {
  ui_destroy_texture(&p->image);
  layout_close(&p->layout);
  unwatch_tasks(&p->query, ui->store);
}
/* Project an edge in grid coordinates to the first day in the row, or
 * the exclusive end of that row. Gaps between months contain no days. */
static int day_edge(int origin, float height, float y, bool end) {
  int offset = (int)floorf((y - 20) / height);
  int month = date_month(origin, offset);
  float row = (y - (122 + offset * height)) / row_height(month, height);
  int day = month - weekday(month) + 7 * (int)(end ? ceilf(row) : floorf(row));
  return day < month ? month : minimum(day, date_month(month, 1));
}
static const uint32_t viewport_fields[] = {
    UI_PAGE,    UI_PAGE_POSITION, UI_GRID_ORIGIN, UI_GRID_HEIGHT, CALENDAR_SCROLL,
    SCREEN_TOP, SCREEN_BOTTOM,    SCREEN_WIDTH,   SCREEN_HEIGHT,  SCREEN_SCALE,
    UI_TODAY,   UI_DAY,           UI_DAY_OPEN};
// Read one published viewport, independent of the delivery order of the
// other queries. GPU resources are only retired after the next visible walk.
static void calendar_changed(void *context, df_view *view) {
  icare_ui *ui = context;
  df_store *s = ui->store;
  uint32_t id;
  if (!single_subject(view, COUNT(viewport_fields), &id))
    return;
  float height = fact_real(s, id, UI_GRID_HEIGHT, 0);
  if (height <= 120)
    return;
  int origin = (int)fact_int(s, id, UI_GRID_ORIGIN, 0);
  int page = (int)fact_int(s, id, UI_PAGE, FRIENDS);
  float position = fact_real(s, id, UI_PAGE_POSITION, 0);
  bool grid = page == CALENDAR || fabsf(position - CALENDAR) < 1;
  float inset = fact_real(s, id, SCREEN_TOP, 0);
  float offset = fact_real(s, id, CALENDAR_SCROLL, 0);
  float top = offset - inset,
        h = inset + fact_real(s, id, SCREEN_HEIGHT, 0) + fact_real(s, id, SCREEN_BOTTOM, 0);
  float width = fact_real(s, id, SCREEN_WIDTH, 0), scale = fact_real(s, id, SCREEN_SCALE, 0);
  if (ui->ahead.offset != offset)
    ui->ahead.backwards = offset < ui->ahead.offset;
  ui->ahead.offset = offset;
  ui->ahead.first = day_edge(origin, height, top, false);
  ui->ahead.end = day_edge(origin, height, top + h, true);
  ui->ahead.start = grid ? day_edge(origin, height, top - h, false) : ui->ahead.first;
  ui->ahead.limit = grid ? day_edge(origin, height, top + 2 * h, true) : ui->ahead.end;
  ui->ahead.keep = grid || page == TASKS;
  ui->ahead.pending = ui->ahead.keep;
  int month = date_month(origin, (int)floorf((top - 20) / height));
  if (!ui->ahead.keep || ui->ahead.month != month || ui->ahead.width != width ||
      ui->ahead.scale != scale) {
    ui->ahead.month = month;
    ui->ahead.width = width;
    ui->ahead.scale = scale;
    ui->ahead.label = 0;
  }
}
bool calendar_watch(icare_ui *ui) {
  ui->ahead.viewport = watch_attributes(ui->store, viewport_fields, COUNT(viewport_fields),
                                        (df_closure){calendar_changed, ui});
  return ui->ahead.viewport != NULL;
}
void calendar_unwatch(icare_ui *ui) { df_watch_remove(ui->store, &ui->ahead.viewport); }
void retire_previews(icare_ui *ui) {
  if (ui->ahead.keep && (ui->views.checks_changed || ui->ink.changed))
    ui->ahead.pending = true;
  for (size_t i = 0; i < COUNT(ui->previews); i++) {
    day_preview *p = &ui->previews[i];
    if (!p->query.watch)
      continue;
    p->check_styles |= ui->views.checks_changed;
    if (p->layout.active)
      continue;
    int d = p->query.scope;
    if (!ui->ahead.keep || i + 1 == COUNT(ui->previews) || d < ui->ahead.start ||
        d >= ui->ahead.limit)
      close_preview(ui, p);
    else {
      p->query.dirty = &ui->ahead.pending;
      if (p->query.paint_changed || p->layout.ink.changed ||
          p->ink_revision != ink_revision(&ui->ink, d) || p->scroll != day_offset(ui, d))
        ui->ahead.pending = true;
    }
  }
}
static bool check_matches(void *context, size_t i, ui_rect box) {
  (void)box;
  task_layout *l = context;
  task_row_layout *row = &l->rows[i];
  return row->check_color == task_check_color(l->store, row->id) &&
         row->repeat == (task_mask(l->store, row->id) != 0);
}
static bool preview_row(task_layout *p, size_t i, ui_rect box, target_pass *targets) {
  (void)targets;
  const task_style *f = &task_defaults;
  task_row_layout *row = &p->rows[i];
  uint32_t id = row->id;
  bool done;
  if (!task_read(p->query, id, &done))
    return true;
  row->check_color = task_check_color(p->store, id);
  row->repeat = task_mask(p->store, id) != 0;
  paint_box(ui_transform(p->camera, box.x + f->hit_size / 2, box.y + 2 + f->hit_size / 2, 1, 0), f,
            task_is_adder(p->query, id), done, row->check_color, row->repeat, 1);
  ui_draw_label(p->camera, row->label, box.x + f->hit_size + f->text_gap, box.y + f->text_inset,
                f->text_color);
  return true;
}
static void preview_adder(task_layout *l, ui_canvas c) {
  const task_style *f = &task_defaults;
  if (!l->adder && l->bottom - l->scroll < l->ui->page.clip.h + l->ui->bottom_inset)
    paint_box(
        ui_transform(c, f->margin_left + f->hit_size / 2, l->bottom + 2 + f->hit_size / 2, 1, 0), f,
        true, false, 0, 0, 0);
}
/* Miniatures and the neighboring day are noninteractive drawing targets.
 * They read their own row and ink windows directly. */
bool draw_day(icare_ui *ui, ui_canvas c, int d, float scroll, bool mini) {
  task_layout *l = &ui->previews[preview_slot(ui, d, mini)].layout;
  if (!layout_bounds(ui, l) || !layout_viewport(ui, l, ui_transform(c, 0, -scroll, 1, 0), 0))
    return false;
  if (!draw_rows(l, preview_row))
    return false;
  preview_adder(l, l->camera);
  draw_ink(ui, &l->ink, &ui->ink, l->camera, d, l->raster_scale);
  paint_heading(ui, c, d, l->scroll, l->raster_scale);
  return !c.scene->failed;
}
/* The texture covers the whole miniature, even while only a corner
 * intersects the phone. Scrolling the grid changes the composite alone. */
static bool render_preview(icare_ui *ui, int d, float scale) {
  day_preview *p = &ui->previews[preview_slot(ui, d, true)];
  task_layout *l = &p->layout;
  ui_rect r = ui->page.clip;
  float height = viewport_height(ui);
  uint64_t ink = ink_revision(&ui->ink, d);
  bool today = d == ui->nav.today;
  if (l->scope != d)
    return false;
  if (!p->image.texture.view || p->query.paint_changed || l->ink.changed ||
      p->metrics != l->metrics || p->ink_revision != ink || p->today != today ||
      p->scroll != l->scroll || p->width != r.w || p->height != height || p->top != r.y ||
      p->scale != scale || (p->check_styles && !layout_revisit(l, UI_FORWARD, check_matches, l))) {
    ui_scene *scene = &ui->views.scratch;
    ui_canvas paper = ui_begin_scene(scene, (ui_rect){0, 0, r.w, height});
    paper = ui_transform(paper, 0, r.y, 1, 0);
    if (!draw_day(ui, paper, d, l->scroll, true))
      return false;
    if (!ui_render_to_texture(&p->image, scene, (int)ceilf(r.w * scale), (int)ceilf(height * scale),
                              scale)) {
      ui_destroy_texture(&p->image);
      return true;
    }
    {
      p->query.paint_changed = false;
      l->ink.changed = false;
    }
    p->scroll = l->scroll;
    p->metrics = l->metrics;
    p->ink_revision = ink;
    p->today = today;
    p->width = r.w;
    p->height = height;
    p->top = r.y;
    p->scale = scale;
  }
  p->check_styles = false;
  return true;
}

static bool paint_preview(icare_ui *ui, ui_canvas c, int d) {
  day_preview *p = &ui->previews[preview_slot(ui, d, true)];
  float scale = c.a * ui->scale;
  if (!p->layout.active || !render_preview(ui, d, scale))
    return false;
  if (!p->image.texture.view) {
    // Fall back to the live views if no render target is available.
    return draw_day(ui, c, d, p->layout.scroll, true);
  }
  ui_draw_texture(c, &p->image,
                  (ui_rect){0, -ui->page.clip.y, p->image.width / scale, p->image.height / scale});
  return true;
}
/* Prime the same labels caption() will request. Keep this work independent
 * of the grid's visible watch and the current screen's display list. */
enum {
  MONTH_LABELS = 3,
  DATE_LABEL_START = MONTH_LABELS + 5, // Five distinct letters in SMTWTFS.
  LABEL_COUNT = DATE_LABEL_START + 31,
  PREPARE_US = 1500,
  SKIP_AFTER_US = 2500,
  RENDER_RESERVE_US = 300
};
static void warm_caption(icare_ui *ui, int i) {
  char text[64];
  float width = ui->page.clip.w, font;
  if (i < MONTH_LABELS) {
    date_label(date_month(ui->ahead.month, i), true, text);
    font = 24;
  } else if (i < DATE_LABEL_START) {
    snprintf(text, sizeof(text), "%c", "SMTWF"[i - MONTH_LABELS]);
    width = 40;
    font = 10;
  } else {
    snprintf(text, sizeof(text), "%d", i - DATE_LABEL_START + 1);
    width = (width - 44) / 7;
    font = 13;
  }
  ui_label label;
  ui_text(&label, text, font, ui->scale, width, 0);
}
/* Return false to yield. A background layout never joins the interactive
 * tree or writes quads to the retained scene. */
static bool warm_day(icare_ui *ui, int d, uint64_t deadline) {
  day_preview *p = &ui->previews[preview_slot(ui, d, true)];
  task_layout *l = &p->layout;
  if (l->active)
    return true;
  ui_rect cell = inset_cell(grid_cell(ui, d));
  float k = fminf(cell.w / ui->page.clip.w, cell.h / viewport_height(ui));
  if (!(k > 0))
    return true;
  if (!prepare_layout(ui, d, true, k * ui->scale, &ui->ahead.pending)) {
    close_preview(ui, p);
    return true;
  }
  l->active = false;
  if (l->pending) {
    bool worked = false;
    if (!layout_publish_one(ui, l, &deadline, &worked)) {
      close_preview(ui, p);
      return true;
    }
    if (l->pending)
      return false;
  }
  // Don't start another native label or GPU pass right at the deadline.
  if (layout_now_us() + RENDER_RESERVE_US >= deadline)
    return false;
  if (!render_preview(ui, d, k * ui->scale))
    close_preview(ui, p);
  return true;
}
static void warm_range(icare_ui *ui, uint64_t deadline) {
  while (ui->ahead.label < LABEL_COUNT) {
    if (layout_now_us() >= deadline)
      return;
    warm_caption(ui, ui->ahead.label++);
  }
  int first = ui->ahead.first, end = ui->ahead.end;
  /* The task list exposes Sunday first. Prepare the approaching columns
   * first on a page swipe, then the neighboring rows in scroll order. */
  for (int col = 0; col < 7; col++)
    for (int d = first + (7 + col - weekday(first)) % 7; d < end; d += 7)
      if (layout_now_us() + RENDER_RESERVE_US >= deadline || !warm_day(ui, d, deadline))
        return;
  // The outer band can wait until a horizontal swipe has settled.
  if (ui->nav.position > (float)TASKS && ui->nav.position < (float)CALENDAR)
    return;
  for (int pass = 0; pass < 2; pass++) {
    bool previous = ui->ahead.backwards != (pass == 1);
    int d = previous ? first - 1 : end;
    for (; d >= ui->ahead.start && d < ui->ahead.limit; d += previous ? -1 : 1)
      if (layout_now_us() + RENDER_RESERVE_US >= deadline || !warm_day(ui, d, deadline))
        return;
  }
  ui->ahead.pending = false;
}
void calendar_prepare_ahead(icare_ui *ui, uint64_t frame_start) {
  if (!ui->ahead.keep || !ui->ahead.pending || ui->dirty || ui->editing || ui->request_edit ||
      ui->scene.failed ||
      (ui->finger.active && current_gesture(ui) != GRID && current_gesture(ui) != PAGES) ||
      ui->budget.remaining_us < 500)
    return;
  uint64_t start = layout_now_us();
  if (start >= frame_start + SKIP_AFTER_US)
    return;
  uint64_t deadline = start + minimum(ui->budget.remaining_us, PREPARE_US);
  size_t pins = ui_text_begin_temporary();
  warm_range(ui, deadline);
  ui_text_end_temporary(pins);
}
void paint_months(icare_ui *ui, ui_canvas c) {
  navigation *n = &ui->nav;
  ui_rect r = ui->page.clip;
  for (int start = ui->views.first; start < ui->views.end; start = date_month(start, 1)) {
    float y = month_y(n, start);
    char label[64];
    date_label(start, true, label);
    if (y + 60 >= -r.y)
      caption(ui, c, label, r.w / 2, y + 40, r.w, 24, 0x62625dff, false);
    for (int i = 0; i < 7; i++) {
      char name[2] = {"SMTWTFS"[i], 0};
      caption(ui, c, name, 22 + (i + .5f) * (r.w - 44) / 7, y + 82, 40, 10, 0x969691ff, false);
    }
  }
}
static void paint_cell(icare_ui *ui, uint32_t id, ui_canvas c, ui_rect b) {
  int d = (int)id - CELL_BASE;
  navigation *n = &ui->nav;
  int day = date_parts(d).day;
  ui_draw_rect(c, (ui_rect){b.x, b.y, b.w, .65}, 0xcecec7ff);
  float x = b.x + b.w / 2;
  if (d == ui->nav.today) {
    ui_point p[38];
    for (int k = 0; k < 38; k++) {
      float a = k * pi / 18 + .83f * (d % 7),
            radius = 9.8f + .37f * sinf(a * 3 + d % 11) + .28f * cosf(a * 5);
      p[k] = (ui_point){x + cosf(a) * radius, b.y + 16 + sinf(a) * radius * .94f};
    }
    ui_draw_path(c, p, 38, 1.12f, 0xd63832ff);
  }
  char digits[3] = {(char)('0' + day / 10), (char)('0' + day % 10), 0};
  const char *label = digits + (day < 10);
  caption(ui, c, label, x, b.y + 16, b.w, 13, 0x343430ff, false);
  if (n->day_open && n->day == d)
    return;
  ui_canvas preview = preview_canvas(ui, c, b);
  if (preview.clip.w > 0 && preview.clip.h > 0 && !paint_preview(ui, preview, d))
    ui->scene.failed = true;
}
static bool cells(icare_ui *ui, ui_canvas c, bool prepare, target_pass *pass) {
  if (!ui->views.grid)
    return true;
  df_view *visible = ui->views.grid->result;
  ui_range_cursor cursor;
  if (!ui_range_begin(&cursor, visible, pass ? UI_REVERSE : UI_FORWARD))
    return false;
  uint32_t id;
  while (ui_range_next(&cursor, &id)) {
    ui_rect b = calendar_cell(ui, visible, id);
    if (!ui_intersects(c, b))
      continue;
    if (prepare) {
      if (!prepare_cell(ui, c, (int)id - CELL_BASE, b))
        return false;
    } else if (pass) {
      ui_point p = ui_global(c, (ui_point){b.x, b.y});
      offer_target(
          pass, (interaction){
                    .id = id, .bounds = {p.x, p.y, b.w, b.h}, .height = 3, .handler = DAY_PRESS});
    } else
      paint_cell(ui, id, c, b);
  }
  return !c.scene->failed;
}
bool prepare_cells(icare_ui *ui, ui_canvas c) {
  return ui_project_range(&ui->views.grid, ui->views.dates_by_y, c, UI_BY_Y,
                          (ui->nav.height - 120) / 4) &&
         cells(ui, c, true, NULL);
}
bool visit_cells(icare_ui *ui, ui_canvas c, target_pass *pass) {
  if (pass && (ui->nav.day_open || ui->nav.index != CALENDAR))
    return true;
  return cells(ui, c, false, pass);
}
bool nav_save(icare_ui *ui) {
  navigation *n = &ui->nav;
  if (!n->initialized)
    return true;
  if (!state_apply(ui))
    return false;
  bool open = n->day_open && !n->closing;
  float main = n->day_open ? n->main_offset : ui->task_scroll.offset;
  df_edit *e = &ui->edit;
  df_edit_set(e, 0, SAVED_PAGE, df_int(n->index));
  df_edit_set(e, 0, SAVED_DAY, df_int(open ? n->day : INT_MIN));
  df_edit_set(e, 0, SAVED_GRID, df_real(n->grid_offset));
  df_edit_set(e, 0, SAVED_SCROLL, df_real(open ? ui->task_scroll.offset : main));
  df_edit_set(e, 0, SAVED_MAIN_SCROLL, df_real(main));
  df_edit_set(e, 0, SAVED_CURSOR_X, df_real(ui->cursor.x));
  df_edit_set(e, 0, SAVED_CURSOR_Y, df_real(ui->cursor.y));
  df_edit_set(e, 0, INVITE_NAME, df_string_z(ui->home.name));
  df_edit_set(e, 0, INVITE_LINK, df_string_z(ui->home.link));
  df_edit_set(e, 0, INVITE_URL, df_string_z(ui->home.url));
  return ui_save(ui);
}
/* Read-only migration from builds that wrote a separate navigation file. */
static void import_navigation(icare_ui *ui, const char *dir) {
  char path[4096];
  snprintf(path, sizeof(path), "%s/navigation", dir);
  FILE *f = fopen(path, "r");
  if (!f)
    return;
  int i, d;
  float y, scroll, x1, y1;
  if (fscanf(f, "%d %d %f %f %f %f", &i, &d, &y, &scroll, &x1, &y1) == 6 && i >= 0 &&
      i <= last_page(ui) && isfinite(y) && isfinite(scroll) && isfinite(x1) && isfinite(y1)) {
    set_ui(ui, PAGE, i);
    set_ui(ui, PAGE_POSITION, i);
    set_grid_offset(ui, clamp(y, -1200 * ui->nav.height, 1200 * ui->nav.height));
    if (i == CALENDAR && d > -700000 && d < 2500000) {
      nav_open(ui, d);
      set_ui(ui, DAY_PROGRESS, 1);
    }
    set_list_offset(ui, scroll);
    set_cursor(ui, (ui_point){x1, y1});
    home_state *h = &ui->home;
    if (fgetc(f) == '\n' && fgets(h->name, sizeof(h->name), f)) {
      h->name[strcspn(h->name, "\r\n")] = 0;
      char id[68], url[512];
      if (fgets(id, sizeof(id), f) && fgets(url, sizeof(url), f)) {
        id[strcspn(id, "\r\n")] = 0;
        url[strcspn(url, "\r\n")] = 0;
        const char *prefix = "https://alexanderosherrasskinklosky.com/invite/";
        if (strlen(id) == 64 && strspn(id, "0123456789abcdef") == 64 &&
            !strncmp(url, prefix, strlen(prefix)) && strlen(url) == strlen(prefix) + 64 &&
            strspn(url + strlen(prefix), "0123456789abcdef") == 64) {
          strcpy(h->link, id);
          strcpy(h->url, url);
        }
      }
    }
  }
  fclose(f);
  nav_save(ui);
}

void nav_load(icare_ui *ui, const char *dir) {
  df_store *s = ui->store;
  int64_t page = fact_int(s, 0, SAVED_PAGE, -1);
  if (page == -1) {
    import_navigation(ui, dir);
  } else if (page >= FRIENDS && page <= last_page(ui)) {
    navigation *n = &ui->nav;
    set_ui(ui, PAGE, page);
    set_ui(ui, PAGE_POSITION, page);
    set_grid_offset(ui, clamp(fact_real(s, 0, SAVED_GRID, n->grid_offset), -1200 * n->height,
                              1200 * n->height));
    int64_t day = fact_int(s, 0, SAVED_DAY, INT_MIN);
    if (page == CALENDAR && day > -700000 && day < 2500000) {
      set_list_offset(ui, fact_real(s, 0, SAVED_MAIN_SCROLL, 0));
      nav_open(ui, (int)day);
      set_ui(ui, DAY_PROGRESS, 1);
    }
    set_list_offset(ui, fact_real(s, 0, SAVED_SCROLL, 0));
    set_ui(ui, CURSOR_X, fact_real(s, 0, SAVED_CURSOR_X, ui->cursor.x));
    set_ui(ui, CURSOR_Y, fact_real(s, 0, SAVED_CURSOR_Y, ui->cursor.y));
  }
  state_apply(ui);
}
