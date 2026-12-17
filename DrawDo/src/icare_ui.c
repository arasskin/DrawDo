#include "icare_ui.h"
const task_style task_defaults = {.background = 0xffffffff,
                                  .text_color = 0xff,
                                  .done_color = 0xff,
                                  .checkbox_color = 0x92968eff,
                                  .add_color = 0x9e9e9eff,
                                  .check_color = 0xd63832ff,
                                  .font_size = 20,
                                  .checkbox_size = 26,
                                  .checkbox_stroke = 1.2,
                                  .check_stroke = 1.65,
                                  .margin_left = 40,
                                  .margin_right = 16,
                                  .margin_top = 40,
                                  .margin_bottom = 16,
                                  .row_gap = 30,
                                  .row_height = 50,
                                  .hit_size = 48,
                                  .text_width = 200,
                                  .text_gap = 12,
                                  .text_inset = 12};
int current_day(const icare_ui *ui) {
  return ui->tasks.scope == MAIN_TASKS ? ui->nav.today : ui->tasks.scope;
}
bool select_day(icare_ui *ui, int scope) {
  if (scope != MAIN_TASKS && !planner_prepare(ui->store, scope))
    return false;
  if (ui->reorder.glide)
    stop_glide(ui);
  return watch_tasks(&ui->tasks, ui->store, scope, &ui->dirty);
}
bool icare_ui_open(icare_ui *ui, df_store *store, float width, float inset) {
  if (!df_store_is_scoped(store)) {
    snprintf(ui->error, sizeof(ui->error), "iCare requires device-local attribute storage");
    return false;
  }
  ui->store = store;
  ui->nav.today = date_today();
  ui->nav.index = TASKS;
  ui->nav.position = TASKS;
  if (fact_int(store, 0, DF_ATTR_SCHEMA_VERSION, 0) > 9) {
    snprintf(ui->error, sizeof(ui->error), "Database created by a newer version");
    return false;
  }
  if (screen_open(ui) && planner_start(store, ui->nav.today, width, inset) &&
      ink_start(&ui->ink, store, &ui->dirty, width, inset, false) && select_day(ui, MAIN_TASKS) &&
      home_open(ui) && state_open(ui) && captures_open(ui) && reorder_open(ui) && pages_open(ui) &&
      calendar_watch(ui))
    return true;
  snprintf(ui->error, sizeof(ui->error), "Cannot open planner: %s", df_store_error(store));
  return false;
}
bool ui_save(icare_ui *ui) {
  if (df_edit_apply(ui->store, &ui->edit) == DF_OK)
    return true;
  snprintf(ui->error, sizeof(ui->error), "Cannot save: %s", df_store_error(ui->store));
  return false;
}
static access_rect pixels(ui_rect r, float scale) {
  return (access_rect){r.x * scale, r.y * scale, r.w * scale, r.h * scale};
}
uint32_t task_check_color(df_store *store, uint32_t id) {
  const char *color = df_store_text_z(store, id, DF_ATTR_COLOR);
  return color && *color ? tool_colors[tool_number(color)] : task_defaults.check_color;
}
static task_hit row_hit(icare_ui *ui, size_t index, ui_rect box) {
  const task_style *s = &task_defaults;
  task_row_layout *row = &ui->layout.rows[index];
  float tx = fmaxf(s->hit_size, s->checkbox_size) + s->text_gap;
  float width = box.w - tx;
  ui_point p = ui_global(ui->task_canvas, (ui_point){box.x, box.y});
  float k = ui->task_canvas.a;
  bool add = task_is_adder(&ui->tasks, row->id);
  return (task_hit){row->id,
                    index,
                    {p.x, p.y, k * (tx + (add ? fminf(55, width) : width)), k * box.h},
                    {p.x + k * tx, p.y + k * s->text_inset, k * width,
                     k * fmaxf(s->font_size * 1.3f, row->label.h)}};
}
static bool paint_row(icare_ui *ui, size_t index, ui_rect box, bool lifted, bool editing) {
  const task_style *style = &task_defaults;
  uint32_t id = ui->layout.rows[index].id;
  bool done;
  const char *text = task_read(&ui->tasks, id, &done);
  if (!text)
    return false;
  bool add = task_is_adder(&ui->tasks, id);
  float checkbox_hit_size = fmaxf(style->hit_size, style->checkbox_size);
  float tx = checkbox_hit_size + style->text_gap;
  float width = box.w - tx, height = box.h;
  ui_label label = ui->layout.rows[index].label;
  if (width <= 0)
    return true;
  ui_canvas c = ui_transform(ui->task_canvas, box.x, box.y, 1, 0);
  ui_point p = ui_global(c, (ui_point){0});
  if (p.y + height * c.a <= c.clip.y || p.y >= c.clip.y + c.clip.h)
    return true;
  task_menu *a = &ui->menu;
  float repeat = id && id == a->id ? a->morph : (id && task_mask(ui->store, id) != 0);
  uint32_t check = task_check_color(ui->store, id);
  paint_box(ui_transform(c, checkbox_hit_size / 2, 2 + checkbox_hit_size / 2, 1, 0), style, add,
            done, check, repeat, id && id == ui->check_id ? ui->check_t : 1);
  ui_draw_label(c, label, tx, style->text_inset, done ? style->done_color : style->text_color);
  if (lifted)
    return true;
  if (id && a->departing == id) {
    if (a->erase) {
      for (int j = 0; j < 6; j++)
        for (int k = 0; k < 36; k++) {
          unsigned v = (unsigned)(j * 36 + k + 1) * 2654435761u;
          v ^= v >> 11;
          v *= 2246822519u;
          if ((v % 1000) * .001f < a->departure)
            ui_draw_rect(c, (ui_rect){k * 11 - 1, j * height / 6, 12, height / 6 + 1},
                         style->background);
        }
    } else {
      float shift = ease_both(a->departure) * 1.05f * ui->page.clip.w;
      if (!a->copy)
        ui_draw_rect(c, (ui_rect){0, 0, tx + width, height}, style->background);
      ui_rect moving = box;
      moving.x += shift;
      paint_row(ui, index, moving, true, true);
    }
  }
  if (editing || ui->palette)
    return true;
  task_hit hit = row_hit(ui, index, box);
  access_tree *tree = &ui->accessibility;
  if (add)
    return access_add(tree, 1, pixels(hit.row, ui->scale), "New task", "", ACCESS_BUTTON);

  hit.row.w = checkbox_hit_size;
  return access_add(tree, (uint64_t)id * 2 + 2, pixels(hit.row, ui->scale), text, "",
                    ACCESS_CHECKBOX | (done ? ACCESS_CHECKED : 0)) &&
         access_add(tree, (uint64_t)id * 2 + 3, pixels(hit.text, ui->scale), text, "Edit task",
                    ACCESS_BUTTON);
}
static task_position list_position(icare_ui *ui) {
  bool main = ui->tasks.scope == MAIN_TASKS;
  df_watch *motion = main ? ui->reorder.main_position : ui->reorder.day_position;
  return read_position(motion->result, main ? DF_ATTR_TASK_DRAG : DAY_DRAG, ui->page.clip.y, false);
}
static void offer_row(target_pass *targets, size_t i, ui_rect box) {
  task_hit hit = row_hit(targets->ui, i, box);
  if (hit.text.w > 0)
    offer_target(targets, (interaction){.id = hit.id,
                                        .bounds = hit.row,
                                        .text = hit.text,
                                        .height = 3,
                                        .handler = ROW_PRESS,
                                        .index = i});
}
static bool task_row(task_layout *l, size_t i, ui_rect box, target_pass *targets) {
  icare_ui *ui = l->ui;
  if (l->pinned == i)
    return true;
  if (l->pinned < l->count && current_gesture(ui) == REORDER)
    box.y +=
        reorder_shift(box.y + box.h / 2, ui->reorder.gap_center,
                      ui->pressed_task.row.h + task_defaults.row_gap, i > ui->pressed_task.index);
  else if (ui->reorder.release.id && l->pinned < l->count)
    box.y += release_shift(&ui->reorder.release, l->pinned, i, box,
                           layout_box(l, l->pinned).h + task_defaults.row_gap);
  if (targets) {
    offer_row(targets, i, box);
    return true;
  }
  return paint_row(ui, i, box, false, l->editing);
}
static bool floating_row(icare_ui *ui, target_pass *targets) {
  task_layout *l = &ui->layout;
  if (l->pinned >= l->count)
    return true;
  task_position position = list_position(ui);
  if (l->rows[l->pinned].id != position.id)
    return true;
  ui_rect box = layout_box(l, l->pinned);
  box.x = position.x;
  box.y = position.y;
  if (!targets)
    return paint_row(ui, l->pinned, box, current_gesture(ui) == REORDER, l->editing);
  if (current_gesture(ui) != REORDER)
    offer_row(targets, l->pinned, box);
  return true;
}
bool hit_tasks(target_pass *pass) {
  icare_ui *ui = pass->ui;
  if (!ui->nav.day_open && ui->nav.index != TASKS)
    return true;
  if (pass->renderer == TASK_FLOATING)
    return floating_row(ui, pass);
  return hit_rows(&ui->layout, task_row, pass);
}
static void finish_list(icare_ui *ui, ui_canvas page) {
  if (ui->layout.pinned < ui->layout.count && current_gesture(ui) == REORDER)
    task_drop_at(ui, task_drop_center(ui));
  if (!floating_row(ui, NULL))
    ui->scene.failed = true;
  if (!ui->layout.editing && !ui->palette && ui->task_scroll.limit > 0 &&
      !access_add(&ui->accessibility, SCROLL_ID, pixels(ui->page.clip, ui->scale), "Tasks", "",
                  ACCESS_SCROLL))
    ui->scene.failed = true;
  if (ui->nav.day_open)
    paint_heading(ui, page, ui->nav.day, ui->screen.scroll, ui->scale);
}
/* Layout changes consumed by this draw do not need a second frame. */
bool apply_layout(icare_ui *ui) {
  bool redraw = ui->dirty;
  bool ok = state_apply(ui);
  ui->dirty = redraw;
  return ok;
}
static bool bind_list(icare_ui *ui, ui_canvas page, bool editing) {
  const task_style *style = &task_defaults;
  task_layout *l = &ui->layout;
  if (!layout_bounds(ui, l))
    return false;
  /* Keep the drawing space reached during editing when the keyboard closes. */
  float footer = fmaxf(fmaxf(ui->footer, 400), ui->screen.keyboard + ui->bottom_inset + 40);
  if (footer != ui->footer)
    set_ui(ui, LIST_FOOTER, footer);
  float full = fmaxf(l->bottom, ink_bottom(&ui->ink, current_day(ui))) + footer;
  ui_scroll next = ui->task_scroll;
  next.limit = fmaxf(0, full - ui->screen.height - ui->bottom_inset);
  if (next.limit != ui->task_scroll.limit)
    set_ui(ui, SCROLL_LIMIT, next.limit);
  float offset = ui->screen.scroll;
  task_menu *menu = &ui->menu;
  if (menu->id && !menu->closing && l->after_menu && l->after_menu <= l->count &&
      (menu->open < 1 || (menu->weekdays && menu->week < 1)) &&
      (current_gesture(ui) == IDLE || current_gesture(ui) == MENU_HELD)) {
    ui_rect row = layout_box(l, l->after_menu - 1);
    float end = row.y + row.h + menu_height(ui) + style->margin_bottom;
    offset = fmaxf(offset, end - ui->screen.height);
  }
  ui_scroll_to(&next, offset);
  if (next.offset != ui->task_scroll.offset)
    set_list_offset(ui, next.offset);
  if (next.velocity != ui->task_scroll.velocity)
    set_ui(ui, SCROLL_VELOCITY, next.velocity);
  if (!apply_layout(ui))
    return false;
  ui->task_canvas = ui_transform(page, 0, -ui->task_scroll.offset, 1, 0);
  if (current_gesture(ui) == REORDER && (ui->pressed_task.index >= l->count ||
                                         l->rows[ui->pressed_task.index].id != ui->pressed_task.id))
    icare_ui_cancel(ui);
  bool dragging = current_gesture(ui) == REORDER;
  task_position position = list_position(ui);
  if (!layout_viewport(ui, l, ui->task_canvas, position.id))
    return false;
  if (ui->reorder.release.id && l->pinned >= l->count)
    stop_glide(ui);
  float center = dragging ? task_drop_center(ui) : 0;
  if (dragging) {
    float gap =
        ui->reorder.gap_center + (center - ui->reorder.gap_center) * (1 - expf(-24 * ui->dt));
    if (gap != ui->reorder.gap_center) {
      set_ui(ui, GAP_CENTER, gap);
      if (!apply_layout(ui))
        return false;
    }
    if (fabsf(center - gap) > .25f)
      ui->animate = true;
  }
  l->editing = editing;
  l->page = page;
  return true;
}
float viewport_height(const icare_ui *ui) {
  return ui->page.clip.y + ui->page.clip.h + ui->bottom_inset;
}
/* Layout uses safe-area coordinates. Drawing and touch span the whole display. */
ui_canvas full_page(const icare_ui *ui) {
  ui_canvas c = ui->page;
  c.clip.y = 0;
  c.clip.h = viewport_height(ui);
  return c;
}
static ui_canvas page_at(icare_ui *ui, float dx) {
  ui_rect r = ui->page.clip;
  return ui_clip(ui_transform(full_page(ui), r.x + dx, r.y, 1, 0),
                 (ui_rect){0, -r.y, r.w, viewport_height(ui)});
}
static ui_canvas day_card(icare_ui *ui, bool paint) {
  navigation *n = &ui->nav;
  ui_rect r = ui->page.clip;
  float t = n->progress, height = viewport_height(ui);
  float k = fminf(n->cell.w / r.w, n->cell.h / height);
  float size = k + t * (1 - k);
  float x = r.x + (n->cell.x + (n->cell.w - r.w * k) / 2) * (1 - t) + n->pull_x + n->day_shift;
  float y = (n->cell.y + r.y) * (1 - t) + n->pull;
  ui_rect box = {0, 0, r.w * size, height * size};
  ui_canvas paper = ui_clip(ui_transform(full_page(ui), x, y, 1, 0), box);
  if (!paint)
    return ui_transform(paper, 0, r.y * size, size, 0);
  paper.opacity = ease_out(t);
  float radius = n->pulled_radius > 0 ? n->pulled_radius : 4 * (1 - t) + 22 * sinf(t * 3.14159265f);
  if (t >= 1)
    ui_draw_rect(paper, box, 0xffffffff);
  else {
    ui_point corners[37];
    for (int i = 0; i < 4; i++)
      for (int j = 0; j <= 8; j++) {
        float a = (i + j / 8.f) * 1.57079633f;
        corners[9 * i + j] =
            (ui_point){(i == 0 || i == 3 ? box.w - radius : radius) + radius * cosf(a),
                       (i < 2 ? box.h - radius : radius) + radius * sinf(a)};
      }
    corners[36] = corners[0];
    ui_draw_convex(paper, corners, 36, 0xffffffff);
    paper.opacity *= 1 - t;
    ui_draw_path(paper, corners, 37, .65f, 0xcecec7ff);
  }
  paper.opacity = 1;
  return ui_transform(paper, 0, r.y * size, size, 0);
}
static bool prepare_list(icare_ui *ui) {
  return layout_tasks(ui, &ui->layout, &ui->tasks, ui->store, ui->screen.width, ui->screen.scale,
                      ui->tasks.scope == MAIN_TASKS ? ROW_X : DAY_ROW_X, ui->menu.id,
                      menu_height(ui), ui->screen.scroll);
}
static bool friends_prepare(icare_ui *ui, float x) {
  if (ui->home.layout.active)
    return true;
  if (!prepare_friend(ui))
    return false;
  ui->home.layout.page = page_at(ui, x);
  return true;
}
static bool tasks_prepare(icare_ui *ui, float x) {
  if (ui->layout.active)
    return true;
  if (!prepare_list(ui))
    return false;
  ui->layout.page = ui->nav.day_open ? day_card(ui, false) : page_at(ui, x);
  return true;
}
static ui_canvas calendar_camera(icare_ui *ui, float x) {
  return ui_transform(page_at(ui, x), 0, -ui->nav.grid_offset, 1, 0);
}
static bool month_prepare(icare_ui *ui, float x) {
  return prepare_grid(ui) && prepare_cells(ui, calendar_camera(ui, x));
}
static int neighbor(icare_ui *ui) { return ui->nav.day + (ui->nav.day_shift > 0 ? -1 : 1); }
static bool neighbor_prepare(icare_ui *ui, float x) {
  (void)x;
  return prepare_day(ui, neighbor(ui), false, ui->screen.scale);
}
static ui_canvas background_draw(icare_ui *ui, float x, enum renderer r) {
  (void)x;
  (void)r;
  return full_page(ui);
}
static ui_canvas friends_draw(icare_ui *ui, float x, enum renderer r) {
  return draw_home(ui, r, page_at(ui, x));
}
static ui_canvas tasks_draw(icare_ui *ui, float x, enum renderer r) {
  (void)x;
  task_layout *l = &ui->layout;
  if (r == OPEN_DAY)
    day_card(ui, true);
  if (r == TASK_INK)
    return draw_ink(ui, &l->ink, &ui->ink, ui->task_canvas, current_day(ui), ui->scale);
  if (r == TASK_ACTIONS)
    return task_actions(ui);
  if (r == TASK_FLOATING) {
    finish_list(ui, l->page);
    return l->page;
  }
  if (!draw_rows(l, task_row))
    ui->scene.failed = true;
  return l->camera;
}
static ui_canvas neighbor_draw(icare_ui *ui, float x, enum renderer r) {
  (void)x;
  (void)r;
  int d = neighbor(ui);
  ui_canvas c = page_at(ui, ui->nav.day_shift + (d - ui->nav.day) * ui->page.clip.w);
  if (!draw_day(ui, c, d, day_offset(ui, d), false))
    ui->scene.failed = true;
  return (ui_canvas){0};
}
static ui_canvas month_draw(icare_ui *ui, float x, enum renderer r) {
  page_views *v = &ui->views;
  ui_canvas c = calendar_camera(ui, x);
  if (r == GRID_DRAWINGS)
    return draw_ink(ui, &v->grid_ink, &ui->ink, c, GRID_INK, ui->scale);
  paint_months(ui, page_at(ui, x));
  if (!visit_cells(ui, c, NULL))
    ui->scene.failed = true;
  return c;
}
static ui_canvas fade_draw(icare_ui *ui, float x, enum renderer kind) {
  (void)x;
  (void)kind;
  ui_rect r = ui->page.clip;
  ui_draw_gradient(full_page(ui), (ui_rect){r.x, 0, r.w, r.y}, 0xffffffff, 0xffffff00);
  return (ui_canvas){0};
}
static ui_canvas today_draw(icare_ui *ui, float x, enum renderer r) {
  (void)x;
  (void)r;
  return today_arrow(ui);
}
static ui_canvas tools_draw(icare_ui *ui, float x, enum renderer r) {
  (void)x;
  (void)r;
  ui_canvas c = full_page(ui);
  draw_tools(ui, c);
  return c;
}
/* Only executable behavior lives in C. Membership, order and position are
 * facts. A query cannot supply an arbitrary function pointer. */
/* All readers of a layout can request it. The first one prepares the
 * geometry once, including when the row renderer itself is absent. */
static bool (*const prepare[RENDERERS])(icare_ui *, float) = {
    [FRIEND_ROWS] = friends_prepare,     [FRIEND_MOVING] = friends_prepare,
    [FRIEND_DRAWINGS] = friends_prepare, [TASK_SHEET] = tasks_prepare,
    [TASK_ACTIONS] = tasks_prepare,      [TASK_FLOATING] = tasks_prepare,
    [TASK_INK] = tasks_prepare,          [OPEN_DAY] = tasks_prepare,
    [MONTH_GRID] = month_prepare,        [ADJACENT_DAY] = neighbor_prepare};
static ui_canvas (*const draw[RENDERERS])(icare_ui *, float, enum renderer) = {
    [BACKDROP] = background_draw,   [FRIEND_SHEET] = friends_draw,
    [TASK_SHEET] = tasks_draw,      [MONTH_GRID] = month_draw,
    [ADJACENT_DAY] = neighbor_draw, [OPEN_DAY] = tasks_draw,
    [TOP_FADE] = fade_draw,         [TODAY_ARROW] = today_draw,
    [TOOL_PICKER] = tools_draw,     [TASK_INK] = tasks_draw,
    [TASK_ACTIONS] = tasks_draw,    [TASK_FLOATING] = tasks_draw,
    [GRID_DRAWINGS] = month_draw,   [ICON_PICKER] = friends_draw,
    [HOME_DRAWINGS] = friends_draw, [FRIEND_PANEL] = friends_draw,
    [FRIEND_TOOL] = friends_draw,   [FRIEND_ROWS] = friends_draw,
    [FRIEND_MOVING] = friends_draw, [FRIEND_DRAWINGS] = friends_draw,
    [INVITATION] = friends_draw};
/* Decode one frame in paint order. No borrowed Datafriend range survives
 * a layout write. Each renderer reads its own transform and range. */
static bool present(icare_ui *ui) {
  page_views *v = &ui->views;
  df_view *visible = v->visible->result;
  enum renderer order[RENDERERS];
  float offset[RENDERERS];
  bool hit[RENDERERS];
  size_t count = 0;
  ui_range_cursor cursor;
  if (!ui_range_begin(&cursor, v->paint_order->result, UI_FORWARD))
    return false;
  uint32_t id;
  while (ui_range_next(&cursor, &id)) {
    df_slice value;
    int64_t token;
    double x;
    if (df_view_get(visible, id, UI_DRAW, &value) != DF_OK ||
        df_value_int(value, &token) != DF_OK || token < 0 || token >= RENDERERS || !draw[token])
      return false;

    uint32_t camera;
    if (df_view_get(visible, id, UI_CAMERA, &value) != DF_OK ||
        df_value_entity(value, &camera) != DF_OK)
      return false;
    df_status placement = df_view_get(v->positions->result, camera, SCREEN_X, &value);
    if (placement == DF_ABSENT)
      continue;
    if (placement != DF_OK || df_value_real(value, &x) != DF_OK || !isfinite(x))
      return false;

    if (count == COUNT(order) || df_view_get(visible, id, UI_HIT, &value) != DF_OK ||
        df_value_bool(value, &hit[count]) != DF_OK)
      return false;
    order[count] = (enum renderer)token;
    offset[count++] = (float)x;
  }
  for (size_t i = 0; i < count; i++) {
    enum renderer r = order[i];
    if (prepare[r] && !prepare[r](ui, offset[i]))
      return false;
  }
  retire_previews(ui);
  if (!ui->layout.active)
    close_ink_layer(&ui->layout.ink);
  if (!ui->home.layout.active)
    close_ink_layer(&ui->home.layout.ink);
  if (!layout_publish(ui))
    return false;
  if (ui->home.layout.active)
    friend_viewport(ui, ui->home.layout.page);
  if (ui->layout.active) {
    bool moving = ui->nav.day_open ? ui->nav.progress < 1 || ui->nav.day_shift != 0
                                   : ui->layout.page.x != ui->page.clip.x;
    if (!bind_list(ui, ui->layout.page, ui->editing || moving))
      return false;
  }
  v->hit_count = 0;
  memset(v->displayed, 0, sizeof(v->displayed));
  for (size_t i = 0; i < count; ++i) {
    enum renderer r = order[i];
    ui_canvas c = draw[r](ui, offset[i], r);
    if (ui->scene.failed)
      return false;
    if (!(c.a || c.b) || !(c.clip.w > 0 && c.clip.h > 0))
      continue;
    v->displayed[r] = c;
    if (hit[i])
      v->hits[v->hit_count++] = r;
  }
  if (!displayed(ui, TASK_SHEET) && !displayed(ui, OPEN_DAY))
    df_watch_remove(ui->layout.store, &ui->layout.window);
  if (!displayed(ui, FRIEND_ROWS))
    df_watch_remove(ui->home.layout.store, &ui->home.layout.window);
  if (!displayed(ui, FRIEND_SHEET))
    df_watch_remove(ui->store, &ui->home.icons);
  if (!displayed(ui, MONTH_GRID))
    df_watch_remove(ui->store, &v->grid);
  if (!displayed(ui, HOME_DRAWINGS))
    close_ink_layer(&v->home_ink);
  if (!displayed(ui, GRID_DRAWINGS))
    close_ink_layer(&v->grid_ink);
  return !ui->scene.failed;
}
bool icare_ui_build(icare_ui *ui, editor_rect bounds, float scale, bool editing) {
  ui->layout.active = ui->home.layout.active = false;
  for (size_t i = 0; i < COUNT(ui->previews); ++i)
    ui->previews[i].layout.active = false;
  ui->bounds = bounds;
  ui->scale = scale;
  ui->animate = false;
  if (editing != ui->editing)
    set_ui(ui, EDITING, editing);
  ui_text_begin();
  access_begin(&ui->accessibility);
  ui_rect r = {bounds.x / scale, bounds.y / scale, bounds.w / scale, bounds.h / scale};
  ui->page = ui_begin_scene(&ui->scene, r);
  nav_init(ui);
  if (!apply_layout(ui))
    return false;
  ui->initialized = true;
  ui_point cursor = {clamp(ui->cursor.x, r.x, r.x + r.w),
                     clamp(ui->cursor.y, 0, viewport_height(ui))};
  if (cursor.x != ui->cursor.x || cursor.y != ui->cursor.y) {
    set_cursor(ui, cursor);
    if (!apply_layout(ui))
      return false;
  }
  if (ui->ink.changed && (!ink_refresh(&ui->ink) || !motion_obstacles(ui)))
    return false;
  if (!index_ink(ui, &ui->ink) || (ui->home.ink.store && !index_ink(ui, &ui->home.ink)))
    return false;
  if (!update_presentations(ui) || !present(ui))
    return false;
  ui->views.checks_changed = false;
  return apply_layout(ui) && !ui->scene.failed && access_end(&ui->accessibility);
}
void icare_ui_close(icare_ui *ui) {
  if (ui->reorder.glide || current_gesture(ui) == REORDER)
    stop_glide(ui);
  if (ui->state) {
    calendar_unwatch(ui);
    reorder_close(ui);
    captures_close(ui);
    state_close(ui);
  }
  pages_close(ui);
  access_free(&ui->accessibility);
  ui_free_scene(&ui->scene);
  layout_close(&ui->layout);
  screen_close(ui);
  free(ui->points);
  free(ui->tools.before);
  home_close(ui);
  ink_close(&ui->ink);
  unwatch_tasks(&ui->tasks, ui->store);
  for (size_t i = 0; i < COUNT(ui->previews); i++) {
    close_preview(ui, &ui->previews[i]);
  }
  df_edit_free(&ui->edit);
}
