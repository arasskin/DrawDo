#include "icare_ui.h"

/* The solver borrows a snapshot for one tick. A moving icon lives in the
 * transient projection. Its shared position changes only when it settles. */
static void changed(void *context, df_view *view) {
  (void)view;
  icare_ui *ui = context;
  ui->home.icons_dirty = ui->dirty = true;
}
bool motion_open(icare_ui *ui) {
  df_match q[] = {{df_var(0), ICON_X, df_var(1), true},
                  {df_var(0), ICON_Y, df_var(2), true},
                  {df_var(0), ICON_VX, df_var(3), true},
                  {df_var(0), ICON_VY, df_var(4), true},
                  {df_var(0), ICON_STILL, df_var(5), true},
                  {df_var(0), DF_ATTR_KIND, df_const(df_string_z("friend")), false}};
  ui->home.simulation.config = physics_defaults();
  ui->home.motion =
      df_watch_query(ui->store, (df_query_spec){q, COUNT(q), false}, (df_closure){changed, ui});
  return ui->home.motion != NULL;
}
void motion_close(icare_ui *ui) {
  df_watch_remove(ui->store, &ui->home.motion);
  physics_free(&ui->home.simulation);
}
static double read_motion(icare_ui *ui, uint32_t id, uint32_t attr, double fallback) {
  df_slice v;
  double value;
  return df_view_get(ui->home.motion->result, id, attr, &v) == DF_OK &&
                 df_value_real(v, &value) == DF_OK && isfinite(value)
             ? value
             : fallback;
}
ui_point contact_position(icare_ui *ui, int index) {
  if (current_gesture(ui) == CONTACT && index == ui->home.focus && ui->finger.dragged) {
    float dx = ui->finger.last.x - ui->finger.start.x;
    float dy = ui->finger.last.y - ui->finger.start.y;
    return (ui_point){clamp(ui->origin.x + dx, 40, ui->page.clip.w - 40),
                      fmaxf(ui->ink.inset + 65, ui->origin.y + dy)};
  }
  uint32_t id = ui->home.items[index].id;
  return (ui_point){read_motion(ui, id, ICON_X, fact_real(ui->store, id, DF_ATTR_X, 150)),
                    read_motion(ui, id, ICON_Y, fact_real(ui->store, id, DF_ATTR_Y, 320))};
}
static void stage_pose(df_edit *edit, const body *b) {
  if (b->sleeping) {
    df_edit_set(edit, b->id, DF_ATTR_X, df_real(b->x));
    df_edit_set(edit, b->id, DF_ATTR_Y, df_real(b->y));
    for (uint32_t a = ICON_X; a <= ICON_STILL; a++)
      df_edit_unset(edit, b->id, a);
    return;
  }
  df_edit_set(edit, b->id, ICON_X, df_real(b->x));
  df_edit_set(edit, b->id, ICON_Y, df_real(b->y));
  df_edit_set(edit, b->id, ICON_VX, df_real(b->vx));
  df_edit_set(edit, b->id, ICON_VY, df_real(b->vy));
  df_edit_set(edit, b->id, ICON_STILL, df_real(b->still));
}
void motion_release(icare_ui *ui, ui_point p) {
  home_state *h = &ui->home;
  ui_point v = ui->pointer_time - ui->finger.moved > .08 ? (ui_point){0} : h->throw_velocity;
  body released = {.id = h->items[h->focus].id, .x = p.x, .y = p.y, .vx = v.x, .vy = v.y};
  stage_pose(&ui->edit, &released);
  ui_save(ui);
}
bool motion_obstacles(icare_ui *ui) {
  world *w = &ui->home.simulation;
  size_t n = 0;
  for (size_t i = 0; i < ui->ink.line_count; i++) {
    ink_stroke *l = ui->ink.lines + i;
    if (l->day != HOME_INK || !l->count || l->tool >= TYPE)
      continue;
    /* Retain every fourth sample and the endpoint, in home content coordinates. */
    for (size_t j = 0;; j += 4) {
      size_t end = j + 4 < l->count ? j + 4 : l->count - 1;
      ui_point a = l->points[j], b = l->points[end];
      segment s = {a.x, a.y + ui->ink.inset, b.x, b.y + ui->ink.inset};
      if (!ct_array_reserve(&w->segments, &w->segment_capacity, n + 1, sizeof(s)))
        return false;
      if (n >= w->segment_count || memcmp(&s, w->segments + n, sizeof(s)))
        set_ui(ui, ICON_WAKE, true);
      w->segments[n++] = s;
      if (end == l->count - 1)
        break;
    }
  }
  if (w->segment_count != n)
    set_ui(ui, ICON_WAKE, true);
  w->segment_count = n;
  return true;
}
bool motion_tick(icare_ui *ui, float dt) {
  home_state *h = &ui->home;
  world *w = &h->simulation;
  bool holding = current_gesture(ui) == CONTACT;
  if (!holding && !h->wake && !df_view_size(h->motion->result))
    return true;
  ui_rect r = ui->page.clip;
  w->left = fminf(90, r.w / 2);
  w->right = r.w - w->left;
  w->top = r.y + 130;
  w->bottom =
      fmaxf(w->top, viewport_height(ui) + (h->count > 6 ? 180 * ((h->count - 6) / 2) : 0) - 240);
  w->count = 0;
  for (size_t i = 0; i < h->count; i++) {
    uint32_t id = h->items[i].id;
    ui_point p = contact_position(ui, (int)i);
    double still = read_motion(ui, id, ICON_STILL, -1);
    if (!physics_add(w, id, p.x, p.y, !h->wake && still < 0))
      return false;
    body *b = w->bodies + i;
    b->dragging = holding && (int)i == h->focus;
    if (still >= 0) {
      b->still = h->wake ? 0 : clamp(still, 0, w->config.sleep_steps);
      b->vx = read_motion(ui, id, ICON_VX, 0);
      b->vy = read_motion(ui, id, ICON_VY, 0);
    }
  }
  /* The step mutates the shared bodies but keeps its new clock local. */
  world step = *w;
  physics_step(&step, dt);
  if (step.remainder != w->remainder)
    set_ui(ui, ICON_TIME, step.remainder);
  bool staged = false;
  for (size_t i = 0; i < w->count; i++) {
    body *b = w->bodies + i;
    if (!b->dragging && (b->changed || !b->sleeping)) {
      stage_pose(&ui->edit, b);
      staged = true;
    }
  }
  if (h->wake)
    set_ui(ui, ICON_WAKE, false);
  w->count = 0;
  return !staged || ui_save(ui);
}
