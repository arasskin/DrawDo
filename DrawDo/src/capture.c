#include "icare_ui.h"
#include "ui/visibility.h"
#include <assert.h>

static void set_pressed_task(icare_ui *ui, task_hit v) {
  set_ui(ui, PRESSED_TASK, v.id);
  set_ui(ui, PRESSED_INDEX, v.index);
  set_ui(ui, PRESSED_X, v.row.x);
  set_ui(ui, PRESSED_Y, v.row.y);
  set_ui(ui, PRESSED_WIDTH, v.row.w);
  set_ui(ui, PRESSED_HEIGHT, v.row.h);
  set_ui(ui, PRESSED_TEXT_X, v.text.x);
  set_ui(ui, PRESSED_TEXT_Y, v.text.y);
  set_ui(ui, PRESSED_TEXT_WIDTH, v.text.w);
  set_ui(ui, PRESSED_TEXT_HEIGHT, v.text.h);
}

static enum handler background(icare_ui *ui) {
  navigation *n = &ui->nav;
  home_state *h = &ui->home;
  if (n->closing || (n->day_open && n->progress < 1) || ui->menu.departing)
    return BLOCK_PRESS;
  if (n->index == FRIENDS && (h->active >= 0 || h->editing >= 0 || h->invite))
    return PANEL_PRESS;
  return PAGE_PRESS;
}
void offer_target(target_pass *pass, interaction hit) {
  icare_ui *ui = pass->ui;
  if (pass->background == BLOCK_PRESS && hit.handler != BLOCK_PRESS)
    return;
  if (pass->background == PANEL_PRESS && hit.handler != PANEL_PRESS &&
      (hit.handler != HEART_PRESS || ui->home.active < 0 || ui->home.closing))
    return;
  ui_rect r = hit.bounds, clip = full_page(ui).clip;
  if (!(r.w > 0 && r.h > 0) || r.x + r.w <= clip.x || r.y + r.h <= clip.y ||
      r.x >= clip.x + clip.w || r.y >= clip.y + clip.h)
    return;
  hit.renderer = pass->renderer;
  pass->visit(pass->context, hit);
}
void offer_control(target_pass *pass, enum handler handler, enum hit_test test, int height,
                   ui_rect box) {
  offer_target(pass, (interaction){.id = UINT32_MAX - handler,
                                   .bounds = box,
                                   .height = height,
                                   .predicate = test,
                                   .handler = handler});
}
static bool targets_for(target_pass *pass, ui_canvas c) {
  icare_ui *ui = pass->ui;
  switch (pass->renderer) {
  case BACKDROP:
    if (pass->background == BLOCK_PRESS)
      offer_control(pass, BLOCK_PRESS, RECTANGLE, 10, c.clip);
    else if (pass->background == PAGE_PRESS)
      offer_control(pass, PAGE_PRESS, RECTANGLE, 0, c.clip);
    break;
  case TASK_SHEET:
  case OPEN_DAY:
  case TASK_FLOATING:
    return hit_tasks(pass);
  case FRIEND_SHEET:
  case FRIEND_ROWS:
  case FRIEND_PANEL:
    return hit_home(pass, c);
  case MONTH_GRID:
    return visit_cells(ui, c, pass);
  case GRID_DRAWINGS:
    return hit_ink(&ui->views.grid_ink, c, pass);
  case TASK_INK:
    return hit_ink(&ui->layout.ink, c, pass);
  case HOME_DRAWINGS:
    return hit_ink(&ui->views.home_ink, c, pass);
  case TOOL_PICKER:
    hit_tools(pass, c);
    break;
  case TODAY_ARROW:
    arrow_hit(pass, c);
    break;
  case TASK_ACTIONS:
    hit_actions(pass, c);
    break;
  default:
    break;
  }
  return true;
}
/* Read only the ranges and transforms from the last displayed frame.
 * A point is optional because accessibility enumerates all targets. */
static bool targets(icare_ui *ui, target_visit visit, void *ctx, const ui_point *point) {
  target_pass pass = {.ui = ui, .visit = visit, .context = ctx, .background = background(ui)};
  for (size_t i = ui->views.hit_count; i-- > 0;) {
    pass.renderer = ui->views.hits[i];
    ui_canvas c = ui->views.displayed[pass.renderer];
    ui_rect r = c.clip;
    if (point &&
        (point->x < r.x || point->x >= r.x + r.w || point->y < r.y || point->y >= r.y + r.h))
      continue;
    if (!targets_for(&pass, c))
      return false;
  }
  return true;
}
bool visit_targets(icare_ui *ui, target_visit visit, void *ctx) {
  return targets(ui, visit, ctx, NULL);
}
static int64_t integer(df_view *v, uint32_t id, uint32_t attr) {
  df_slice value;
  int64_t i;
  return df_view_get(v, id, attr, &value) == DF_OK && df_value_int(value, &i) == DF_OK ? i : -1;
}
typedef struct {
  uint32_t id;
  task_hit *out;
  bool found;
} task_search;
static void find_task(void *ctx, interaction hit) {
  task_search *s = ctx;
  if (hit.id == s->id && hit.handler == ROW_PRESS) {
    *s->out = (task_hit){hit.id, hit.index, hit.bounds, hit.text};
    s->found = true;
  }
}
bool task_target(icare_ui *ui, uint32_t id, task_hit *out) {
  task_search s = {id, out, false};
  return id && visit_targets(ui, find_task, &s) && s.found;
}

typedef struct {
  icare_ui *ui;
  ui_hit_query query;
  enum handler only;
  interaction winner;
} hit_search;
static bool matches(icare_ui *ui, const interaction *hit, ui_point p) {
  ui_rect r = hit->bounds;
  switch (hit->predicate) {
  case RECTANGLE:
    return true;
  case CIRCLE:
    return hypotf(p.x - r.x - r.w / 2, p.y - r.y - r.h / 2) <= fminf(r.w, r.h) / 2;
  case INK_PATH:
    return stroke_contains(ui, hit, p);
  default:
    return false;
  }
}
static void consider(void *ctx, interaction hit) {
  hit_search *s = ctx;
  ui_rect r = hit.bounds;
  ui_point p = s->query.point;
  if (p.x < r.x || p.x >= r.x + r.w || p.y < r.y || p.y >= r.y + r.h)
    return;
  /* Only local entity-backed candidates can override the defaults. */
  if (hit.handler == ROW_PRESS || hit.handler == DAY_PRESS || hit.handler == CONTACT_PRESS ||
      hit.handler == INK_PRESS) {
    df_store *db = s->ui->store;
    hit.handler = fact_int(db, hit.id, HIT_HANDLER, hit.handler);
    hit.height = fact_int(db, hit.id, HIT_Z, hit.height);
    hit.predicate = fact_int(db, hit.id, HIT_PREDICATE, hit.predicate);
  }
  if (!hit.handler || hit.handler >= HANDLER_COUNT || (s->only && hit.handler != s->only) ||
      (s->winner.id && hit.height < s->winner.height) || !matches(s->ui, &hit, p))
    return;
  if (ui_offer_hit(&s->query, hit.id, hit.handler, hit.height))
    s->winner = hit;
}
static bool pick(hit_search *s, ui_point p) {
  s->query.point = p;
  if (!targets(s->ui, consider, s, &p))
    return false;
  assert(!s->query.tied && "Ambiguous capture at the winning height");
  return true;
}
interaction hit_at(icare_ui *ui, ui_point p, enum handler only) {
  hit_search s = {.ui = ui, .only = only};
  return pick(&s, p) ? s.winner : (interaction){0};
}
uint32_t hit_id(icare_ui *ui, ui_point p, enum handler only) { return hit_at(ui, p, only).id; }

bool dispatch_pointer(icare_ui *ui, ui_pointer_event event) {
  ui_pointer next = ui->finger;
  hit_search s = {.ui = ui};
  if (event.phase == UI_POINTER_DOWN && (next.active || !pick(&s, event.point)))
    return false;
  if (!ui_dispatch_pointer(&next, event, 6, &s.query))
    return false;
  if (event.phase == UI_POINTER_DOWN) {
    ui_capture winner = s.query.winner;
    state_write(ui, CAPTURED_BY, df_entity(winner.id));
    state_write(ui, CAPTURE_HANDLER, df_int(winner.group));
    state_write(ui, CAPTURE_HEIGHT, df_int(winner.height));
    interaction hit = s.winner;
    bool row = hit.handler == ROW_PRESS || hit.handler == HEART_PRESS;
    set_ui(ui, PRESSED_CHECKBOX, hit.handler == ROW_PRESS && next.start.x < hit.text.x);
    set_pressed_task(ui, row ? (task_hit){hit.id, hit.index, hit.bounds, hit.text} : (task_hit){0});
  } else if (event.phase == UI_POINTER_MOVE && event.time - ui->finger.moved > .001) {
    enum gesture gesture = current_gesture(ui);
    if (gesture == TOOL || gesture == CONTACT)
      next.moved = event.time;
  }
  return pointer_commit(ui, next, event.phase, event.time);
}
void clear_capture(df_edit *e) {
  df_edit_unset(e, 0, CAPTURED_BY);
  df_edit_unset(e, 0, CAPTURE_HANDLER);
  df_edit_unset(e, 0, CAPTURE_HEIGHT);
}

void task_down(void *ctx, uint32_t id, ui_point p) {
  (void)p;
  icare_ui *ui = ctx;
  /* Capture and row geometry come from the same pointer edit. Their
   * subscriptions may be delivered in either order. */
  uint32_t pointer;
  if (!single_subject(ui->capture.watch->result, 3, &pointer) ||
      fact_int(ui->store, pointer, UI_PRESSED_TASK, 0) != id ||
      fact_real(ui->store, pointer, UI_PRESSED_TEXT_WIDTH, 0) <= 0)
    set_gesture(ui, BLOCK);
}
void friend_down(void *ctx, uint32_t id, ui_point p) {
  (void)p;
  home_down(ctx, id);
}
void heart_down(void *ctx, uint32_t id, ui_point p) {
  (void)id;
  (void)p;
  home_down(ctx, 0);
}
static ui_capture read_capture(df_view *view, uint32_t *pointer) {
  df_slice value;
  uint32_t id;
  if (!single_subject(view, 3, pointer) ||
      df_view_get(view, *pointer, CAPTURED_BY, &value) != DF_OK ||
      df_value_entity(value, &id) != DF_OK)
    return (ui_capture){0};
  int64_t handler = integer(view, *pointer, CAPTURE_HANDLER);
  int64_t height = integer(view, *pointer, CAPTURE_HEIGHT);
  if (handler <= 0 || handler >= HANDLER_COUNT || height < INT_MIN || height > INT_MAX)
    return (ui_capture){0};
  return (ui_capture){.id = id, .group = (uint32_t)handler, .height = (int)height};
}
ui_capture current_capture(const icare_ui *ui) {
  uint32_t pointer;
  return ui->capture.watch ? read_capture(ui->capture.watch->result, &pointer) : (ui_capture){0};
}
static void acquired(void *context, df_view *view) {
  icare_ui *ui = context;
  uint32_t pointer;
  ui_capture winner = read_capture(view, &pointer);
  if (!ui->initialized || !winner.id || current_gesture(ui) != IDLE)
    return;
  ui_point p = {fact_real(ui->store, pointer, UI_POINTER_START_X, 0),
                fact_real(ui->store, pointer, UI_POINTER_START_Y, 0)};
  set_gesture(ui, TAP);
  set_ui(ui, SCROLL_VELOCITY, 0);
  set_ui(ui, GRID_VELOCITY, 0);
  set_ui(ui, JUMPING, false);
  set_tool_velocity(ui, (ui_point){0});
  set_ui(ui, INPUT, TASK_INPUT);
  if (ui->menu.id && !ui->menu.closing) {
    if (displayed(ui, TASK_ACTIONS) && winner.height < ACTION_HEIGHT)
      menu_hide(ui);
  }
  /* The handler token travels with the capture, even if this notification
   * runs after the pointer-down call has returned. */
  static void (*const begin[HANDLER_COUNT])(void *, uint32_t, ui_point) = {
      [ROW_PRESS] = task_down,     [HEART_PRESS] = heart_down, [CONTACT_PRESS] = friend_down,
      [PANEL_PRESS] = friend_down, [TOOL_PRESS] = cursor_down, [MENU_PRESS] = menu_down,
      [TODAY_PRESS] = arrow_down};
  if (begin[winner.group])
    begin[winner.group](ui, winner.id, p);
  else if (winner.group == BLOCK_PRESS)
    set_gesture(ui, BLOCK);
  state_apply(ui);
}

enum gesture current_gesture(const icare_ui *ui) {
  df_watch *watch = ui->capture.gesture;
  uint32_t subject;
  if (!watch || !single_subject(watch->result, 1, &subject))
    return IDLE;
  int64_t value = integer(watch->result, subject, UI_GESTURE);
  return value >= IDLE && value <= BLOCK ? (enum gesture)value : IDLE;
}
static void gesture_changed(void *ctx, df_view *view) {
  (void)view;
  ((icare_ui *)ctx)->dirty = true;
}
bool captures_open(icare_ui *ui) {
  ui->capture.gesture =
      watch_attributes(ui->store, (uint32_t[]){UI_GESTURE}, 1, (df_closure){gesture_changed, ui});
  const uint32_t attrs[] = {CAPTURED_BY, CAPTURE_HANDLER, CAPTURE_HEIGHT};
  ui->capture.watch = watch_attributes(ui->store, attrs, COUNT(attrs), (df_closure){acquired, ui});
  return ui->capture.watch && ui->capture.gesture;
}
void captures_close(icare_ui *ui) {
  df_watch_remove(ui->store, &ui->capture.gesture);
  df_watch_remove(ui->store, &ui->capture.watch);
  df_edit e = {0};
  clear_capture(&e);
  df_edit_apply(ui->store, &e);
  df_edit_free(&e);
}
