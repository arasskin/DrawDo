#define _POSIX_C_SOURCE 200809L
#include "icare_ui.h"
#include <time.h>

static void set_nav_tap(icare_ui *ui, ui_point v) {
  set_ui(ui, TAP_X, v.x);
  set_ui(ui, TAP_Y, v.y);
}

static void set_release(icare_ui *ui, task_release v) {
  set_ui(ui, RELEASE_ID, v.id);
  set_ui(ui, RELEASE_FROM, v.from);
  set_ui(ui, RELEASE_GAP, v.gap);
  set_ui(ui, RELEASE_PROGRESS, v.progress);
}

static float dist(ui_point p, ui_point q) { return hypotf(p.x - q.x, p.y - q.y); }
void icare_ui_cancel(icare_ui *ui) {
  if (!ui->state)
    return;
  dispatch_pointer(ui, (ui_pointer_event){UI_POINTER_CANCEL, ui->finger.id, ui->finger.last,
                                          fmax(ui->nav.now, ui->pointer_time)});
}
static void cancel_gesture(icare_ui *ui) {
  if (ui->reorder.glide || current_gesture(ui) == REORDER)
    stop_glide(ui);
  if (current_gesture(ui) == WEEK)
    set_ui(ui, MENU_MASK, ui->menu.initial_mask);
  if (current_gesture(ui) == PULL) {
    set_ui(ui, DAY_TRANSITION_FROM, ui->nav.progress);
    set_ui(ui, DAY_ELAPSED, 0);
  }
  set_ui(ui, SCROLL_VELOCITY, 0);
  ui->npoints = 0;
  set_ui(ui, SELECTED_INK, 0);
}
void icare_ui_pointer_down(icare_ui *ui, uintptr_t id, ui_point p, double now) {
  if (ui->initialized)
    dispatch_pointer(ui, (ui_pointer_event){UI_POINTER_DOWN, id, p, now});
}
typedef struct {
  float center;
  size_t index;
  bool found;
} drop_search;
static bool drop_row(void *ctx, size_t i, ui_rect box) {
  drop_search *d = ctx;
  if (!d->found) {
    d->found = d->center <= box.y + box.h / 2;
    d->index = i + !d->found;
  }
  return true;
}
float task_drop_center(const icare_ui *ui) {
  return ui->finger.last.y - ui->finger.start.y + ui->pressed_task.row.y +
         ui->pressed_task.row.h / 2 - ui->page.clip.y + ui->task_scroll.offset;
}
/* Resolve the final position even when an entire drag fits between frames. */
size_t task_drop_at(icare_ui *ui, float center) {
  drop_search d = {center, ui->pressed_task.index, false};
  if (!layout_revisit(&ui->layout, UI_FORWARD, drop_row, &d))
    return ui->reorder.drop_index;
  size_t index = d.index - (d.index > ui->pressed_task.index);
  if (index != ui->reorder.drop_index)
    set_ui(ui, DROP_INDEX, index);
  return index;
}
static void position_changed(void *context, df_view *view) {
  (void)view;
  ((icare_ui *)context)->dirty = true;
}

bool reorder_open(icare_ui *ui) {
  df_edit_set(&ui->edit, 0, DAY_DRAG, df_string_z(""));
  if (!ui_save(ui))
    return false;
  ui->reorder.main_position = watch_attributes(ui->store, (uint32_t[]){DF_ATTR_TASK_DRAG}, 1,
                                               (df_closure){position_changed, ui});
  ui->reorder.day_position =
      watch_attributes(ui->store, (uint32_t[]){DAY_DRAG}, 1, (df_closure){position_changed, ui});
  return ui->reorder.main_position && ui->reorder.day_position;
}
void reorder_close(icare_ui *ui) {
  df_watch_remove(ui->store, &ui->reorder.main_position);
  df_watch_remove(ui->store, &ui->reorder.day_position);
  df_watch_remove(ui->store, &ui->reorder.glide);
}
static uint32_t position_attribute(const icare_ui *ui) {
  return ui->tasks.scope == MAIN_TASKS ? DF_ATTR_TASK_DRAG : DAY_DRAG;
}

static task_position held_position(const icare_ui *ui, float offset) {
  ui_rect row = ui->pressed_task.row;
  return (task_position){ui->pressed_task.id, row.x + ui->finger.last.x - ui->finger.start.x,
                         row.y + ui->finger.last.y - ui->finger.start.y + offset - ui->page.clip.y};
}

// Preserve Flutter's list coordinates (including the sender's top inset).
// Only the wire expiry uses wall time. Animation time is monotonic.
static void publish_position(icare_ui *ui, task_position p) {
  char value[192] = "";
  if (p.id) {
    struct timespec time;
    clock_gettime(CLOCK_REALTIME, &time);
    snprintf(value, sizeof(value), "{\"task\":%u,\"x\":%.3f,\"y\":%.3f,\"time\":%lld}", p.id, p.x,
             p.y + ui->page.clip.y, (long long)time.tv_sec * 1000 + time.tv_nsec / 1000000);
  }
  df_edit_set(&ui->edit, 0, position_attribute(ui), df_string_z(value));
  ui_save(ui);
}

task_position read_position(df_view *v, uint32_t attribute, float inset, bool remote) {
  uint32_t subject;
  task_position p = {0};
  if (!single_subject(v, 1, &subject))
    return p;
  const char *value = df_view_text_z(v, subject, attribute);
  long long stamp;
  if (!value || !*value ||
      sscanf(value, "{\"task\":%u,\"x\":%f,\"y\":%f,\"time\":%lld}", &p.id, &p.x, &p.y, &stamp) !=
          4 ||
      !isfinite(p.x) || !isfinite(p.y) || fabsf(p.x) > 10000 || fabsf(p.y) > 1000000 ||
      (remote && fabs((double)time(NULL) - stamp * .001) > 5))
    return (task_position){0};
  p.y -= inset;
  return p;
}

void stop_glide(icare_ui *ui) {
  df_watch_remove(ui->store, &ui->reorder.glide);
  uint32_t id = ui->reorder.release.id;
  if (id) {
    df_edit_unset(&ui->edit, id, GLIDE_START_X);
    df_edit_unset(&ui->edit, id, GLIDE_START_Y);
    df_edit_unset(&ui->edit, id, GLIDE_START_TIME);
    df_edit_unset(&ui->edit, id, GLIDE_DURATION);
    set_release(ui, (task_release){0});
  }
  publish_position(ui, (task_position){0});
}

static void glide(void *context, df_view *clock) {
  icare_ui *ui = context;
  double now;
  // Registration also delivers the previous frame, before the watch is installed.
  if (!ui->reorder.glide || !clock_time(clock, &now))
    return;
  uint32_t id = ui->reorder.release.id;
  double start = fact_real(ui->store, id, GLIDE_START_TIME, NAN);
  double duration = fact_real(ui->store, id, GLIDE_DURATION, 0);
  if (!isfinite(start) || duration <= 0 || now >= start + duration ||
      !fact_is(ui->store, id, DF_ATTR_KIND, "task")) {
    stop_glide(ui);
    state_apply(ui);
    return;
  }
  // The first clock sample can precede layout of the committed order.
  task_layout *layout = &ui->layout;
  if (now <= start || layout->revision != ui->tasks.layout_revision ||
      layout->pinned >= layout->count || layout->rows[layout->pinned].id != id)
    return;
  ui_rect target = layout_box(layout, layout->pinned);
  if (!isfinite(target.x) || !isfinite(target.y))
    return;
  float progress = (float)((now - start) / duration);
  set_ui(ui, RELEASE_PROGRESS, progress);
  float k = 1 - ease_out(progress);
  float x = fact_real(ui->store, id, GLIDE_START_X, target.x);
  float y = fact_real(ui->store, id, GLIDE_START_Y, target.y);
  publish_position(
      ui, (task_position){id, target.x + (x - target.x) * k, target.y + (y - target.y) * k});
  state_apply(ui);
}

static void start_glide(icare_ui *ui) {
  task_position p = held_position(ui, ui->task_scroll.offset);
  set_release(ui, (task_release){
                      .id = p.id, .from = ui->pressed_task.index, .gap = ui->reorder.gap_center});
  df_edit_set(&ui->edit, p.id, GLIDE_START_X, df_real(p.x));
  df_edit_set(&ui->edit, p.id, GLIDE_START_Y, df_real(p.y));
  df_edit_set(&ui->edit, p.id, GLIDE_START_TIME, df_real(ui->pointer_time));
  df_edit_set(&ui->edit, p.id, GLIDE_DURATION, df_real(.24));
  publish_position(ui, p);
  ui->reorder.glide = watch_clock(ui->store, (df_closure){glide, ui});
  if (!ui->reorder.glide)
    stop_glide(ui);
}

void icare_ui_pointer_move(icare_ui *ui, uintptr_t id, ui_point p, double now) {
  dispatch_pointer(ui, (ui_pointer_event){UI_POINTER_MOVE, id, p, now});
}
static void move_gesture(icare_ui *ui, ui_pointer previous) {
  ui_point p = ui->finger.last, prev = previous.last, start = ui->finger.start;
  double now = ui->pointer_time;
  float dt = now - previous.moved;
  navigation *n = &ui->nav;
  float dx = p.x - start.x, dy = p.y - start.y;
  enum gesture gesture = current_gesture(ui);
  if (gesture == TAP && ui->finger.dragged) {
    if (ui->pressed_checkbox) {
      if (ui->reorder.glide)
        stop_glide(ui);
      gesture = REORDER;
      set_ui(ui, DROP_INDEX, ui->pressed_task.index);
      set_ui(ui, GAP_CENTER,
             ui->pressed_task.row.y + ui->pressed_task.row.h / 2 - ui->page.clip.y +
                 ui->task_scroll.offset);
    } else if (fabsf(dx) > fabsf(dy))
      gesture = n->day_open ? DAYS : PAGES;
    else if (n->index == FRIENDS && dy > 0 && ui->home.scroll <= 0)
      gesture = INVITE_PULL;
    else if (n->index == CALENDAR && !n->day_open)
      gesture = GRID;
    else if (n->day_open && dy > 0 && ui->task_scroll.offset <= 0)
      gesture = PULL;
    else
      gesture = SCROLL;
    set_gesture(ui, gesture);
    prev = start;
  }
  switch (gesture) {
  case PAGES:
    set_ui(ui, PAGE_POSITION, clamp(n->index - dx / ui->page.clip.w, 0, last_page(ui)));
    break;
  case DAYS:
    set_ui(ui, DAY_SHIFT, clamp(dx, -ui->page.clip.w, ui->page.clip.w));
    break;
  case PULL:
    pull_day(ui, dx, dy);
    break;
  case GRID:
    set_grid_offset(ui, viewport_offset(ui, CALENDAR_SCROLL) + prev.y - p.y);
    break;
  case SCROLL:
    if (n->index == FRIENDS) {
      float offset = viewport_offset(ui, HOME_SCROLL);
      set_home_scroll(ui, clamp(offset + prev.y - p.y, 0, fmaxf(ui->home.canvas_limit, offset)));
    } else
      scroll_list(ui, viewport_offset(ui, SCREEN_SCROLL) + prev.y - p.y);
    break;
  case REORDER:
    publish_position(ui, held_position(ui, ui->task_scroll.offset));
    break;
  case WEEK:
    menu_move(ui, p);
    break;
  case TOOL:
  case DRAW:
  case PALETTE:
  case INK_HANDLE:
    if (gesture == TOOL && dt > .001f) {
      set_tool_velocity(ui, (ui_point){clamp((p.x - prev.x) / dt, -1400, 1400),
                                       clamp((p.y - prev.y) / dt, -1400, 1400)});
    }
    tool_move(ui, p, now);
    break;
  case CONTACT:
    if (dt > .001f) {
      ui_point *v = &ui->home.throw_velocity;
      float k = 1 - expf(-35 * dt);
      set_ui(ui, ICON_VX, v->x + k * (clamp((p.x - prev.x) / dt, -3000, 3000) - v->x));
      set_ui(ui, ICON_VY, v->y + k * (clamp((p.y - prev.y) / dt, -3000, 3000) - v->y));
    }
    break;
  case INVITE_PULL:
  case CONTACT_EDIT:
  case HOME_BUTTON:
    home_move(ui, p, gesture);
    break;
  default:
    break;
  }
}
const task_hit *icare_ui_pointer_up(icare_ui *ui, uintptr_t id, double now) {
  ui->edit_on_release = false;
  if (!dispatch_pointer(ui, (ui_pointer_event){UI_POINTER_UP, id, ui->finger.last, now}))
    return NULL;
  return ui->edit_on_release ? &ui->pressed_task : NULL;
}
static int captured_line(icare_ui *ui, ui_capture capture) {
  if (capture.group == INK_PRESS)
    for (size_t i = 0; i < ui->ink.line_count; ++i)
      if (ui->ink.lines[i].id == capture.id)
        return (int)i;
  return -1;
}
static void end_gesture(icare_ui *ui) {
  double now = ui->pointer_time;
  navigation *n = &ui->nav;
  ui_point p = ui->finger.last;
  float dx = p.x - ui->finger.start.x, dy = p.y - ui->finger.start.y;
  int step =
      (fabsf(dx) > ui->page.clip.w * .28f || (fabsf(dx) > 32 && now - ui->finger.began < .26))
          ? (dx > 0 ? -1 : 1)
          : 0;
  switch (current_gesture(ui)) {
  case TAP: {
    if (ui->pressed_task.id && !fact_is(ui->store, ui->pressed_task.id, DF_ATTR_KIND, "task"))
      break;
    ui_capture capture = current_capture(ui);
    int line = captured_line(ui, capture);
    if (line >= 0 && ui->ink.lines[line].tool >= TYPE)
      type_at(ui, line);
    else if (ui->pressed_checkbox && !task_is_adder(&ui->tasks, ui->pressed_task.id)) {
      task_toggle(ui->store, ui->pressed_task.id, tool_names[ui->tools.variant[0]]);
      set_ui(ui, CHECK_TASK, ui->pressed_task.id);
      set_ui(ui, CHECK_PROGRESS, 0);
    } else if (ui->pressed_task.row.w)
      ui->edit_on_release = true;
    else if (n->day_open)
      nav_close(ui);
    else if (n->index == CALENDAR)
      nav_open(ui, capture.group == DAY_PRESS ? (int)capture.id - CELL_BASE : grid_hit(ui, p));
    else if (n->last_tap && now - n->last_tap < .36 && dist(n->tap, p) < 34) {
      set_cursor(ui, p);
      set_ui(ui, LAST_TAP, 0);
    } else {
      set_ui(ui, LAST_TAP, now);
      set_nav_tap(ui, p);
    }
    break;
  }
  case PAGES:
    nav_page(ui, n->index + step);
    break;
  case DAYS:
    nav_advance(ui, step);
    break;
  case PULL:
    if (dy > fminf(180, viewport_height(ui) * .2f) || (dy > 30 && ui->finger.velocity < -750))
      nav_close(ui);
    else {
      set_ui(ui, DAY_TRANSITION_FROM, n->progress);
      set_ui(ui, DAY_ELAPSED, 0);
    }
    break;
  case GRID:
    set_ui(ui, GRID_VELOCITY, clamp(ui->finger.velocity, -5000, 5000));
    break;
  case SCROLL:
    if (n->index != FRIENDS)
      set_ui(ui, SCROLL_VELOCITY, clamp(ui->finger.velocity, -4000, 4000));
    break;
  case TODAY:
    today_jump(ui);
    break;
  case ACTION:
  case WEEK:
    menu_up(ui);
    break;
  case REORDER:
    if (task_move(ui->store, &ui->tasks, ui->pressed_task.id,
                  task_drop_at(ui, task_drop_center(ui))))
      start_glide(ui);
    else
      stop_glide(ui);
    break;
  case TOOL:
  case DRAW:
  case PALETTE:
  case INK_HANDLE:
    if (!ui->finger.dragged || now - ui->finger.moved > .06)
      set_tool_velocity(ui, (ui_point){0});
    tool_up(ui);
    break;
  case INVITE_PULL:
  case CONTACT:
  case CONTACT_EDIT:
  case HOME_BUTTON:
    home_up(ui);
    break;
  default:
    break;
  }
}
void pointer_changed(icare_ui *ui, ui_pointer previous) {
  switch (ui->phase) {
  case UI_POINTER_DOWN:
    return; // The winning capture query starts the gesture.
  case UI_POINTER_MOVE:
    move_gesture(ui, previous);
    break;
  case UI_POINTER_UP:
    end_gesture(ui);
    release_capture(ui);
    break;
  case UI_POINTER_CANCEL:
    cancel_gesture(ui);
    release_capture(ui);
    break;
  case UI_POINTER_IDLE:
    return;
  }
  if (!state_apply(ui))
    ui->edit_on_release = false;
}
void frame_changed(void *context, df_view *clock) {
  icare_ui *ui = context;
  double now;
  if (!clock_time(clock, &now) || now == ui->nav.now)
    return;
  ui->nav.now = now;
  if (!ui->initialized)
    return;
  float dt = ui->dt;
  nav_tick(ui, dt);
  menu_tick(ui, dt);
  tool_tick(ui, now, dt);
  home_tick(ui, dt);
  if (current_gesture(ui) == TAP && now - ui->finger.began >= .45) {
    if (ui->pressed_task.id && !task_is_adder(&ui->tasks, ui->pressed_task.id)) {
      menu_show(ui, ui->pressed_task.id);
      set_gesture(ui, MENU_HELD);
    } else {
      int line = captured_line(ui, current_capture(ui));
      if (line >= 0) {
        set_ui(ui, SELECTED_INK, ui->ink.lines[line].id);
        set_ui(ui, INK_ROTATION, 0);
        set_gesture(ui, MENU_HELD);
        ui->dirty = true;
      }
    }
  }
  ui_scroll next = ui->task_scroll;
  if (current_gesture(ui) == REORDER) {
    float y = ui->finger.last.y - ui->page.clip.y;
    float edge = clamp(y - ui->page.clip.h + 60, 0, 60) - clamp(60 - y, 0, 60);
    if (edge) {
      ui_scroll_to(&next, next.offset + edge * 9 * dt);
      if (next.offset != ui->task_scroll.offset)
        publish_position(ui, held_position(ui, next.offset));
      ui->dirty = true;
    }
  }
  if (ui_step(&next, dt) || ui->animate)
    ui->dirty = true;
  if (next.velocity != ui->task_scroll.velocity)
    set_ui(ui, SCROLL_VELOCITY, next.velocity);
  if (next.offset != ui->task_scroll.offset)
    set_list_offset(ui, next.offset);
  state_apply(ui);
}
