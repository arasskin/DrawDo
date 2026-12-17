#include "icare_ui.h"

/* The page kind is the slot in the strip. Overlay subjects live outside
 * that sequence, so they never contribute to its scroll limits. */
static void register_renderer(df_edit *e, uint32_t id, uint32_t camera, enum renderer draw, int z,
                              bool hit) {
  if (camera)
    df_edit_set(e, id, UI_CAMERA, df_entity(camera));
  df_edit_set(e, id, UI_DRAW, df_int(draw));
  df_edit_set(e, id, UI_PAINT_Z, df_int(z));
  df_edit_set(e, id, UI_HIT, df_bool(hit));
}

static void place(df_edit *e, uint32_t id, float x) {
  df_edit_set(e, id, SCREEN_X, df_real(x));
  df_edit_set(e, id, SCREEN_Y, df_real(0));
}
static void hide(df_edit *e, uint32_t id) {
  df_edit_unset(e, id, SCREEN_X);
  df_edit_unset(e, id, SCREEN_Y);
}
static void unregister_renderer(df_edit *e, uint32_t id) {
  hide(e, id);
  df_edit_unset(e, id, UI_CAMERA);
  df_edit_unset(e, id, UI_DRAW);
  df_edit_unset(e, id, UI_PAINT_Z);
  df_edit_unset(e, id, UI_HIT);
}
static void overlay(df_edit *e, enum renderer r, int z, bool hit) {
  uint32_t id = OVERLAY_BASE + r;
  register_renderer(e, id, id, r, z, hit);
  if (r == TOP_FADE || r == BACKDROP)
    place(e, id, 0);
}

int last_page(const icare_ui *ui) { return (int)df_view_size(ui->views.pages->result) - 1; }
/* Registration IDs are distinct from the shared coordinate subject.
 * An optional renderer joins the query when it acquires a camera. */
uint32_t renderer_id(uint32_t camera, enum renderer r) {
  uint32_t slot = camera == OVERLAY_BASE + OPEN_DAY ? 65536 : camera - PAGE_BASE;
  return UINT32_C(0xfd000000) + slot * RENDERERS + r;
}
static void task_renderers(df_edit *e, uint32_t camera, int z) {
  register_renderer(e, renderer_id(camera, TASK_ACTIONS), 0, TASK_ACTIONS, z + 1, true);
  register_renderer(e, renderer_id(camera, TASK_INK), camera, TASK_INK, z + 2, true);
  register_renderer(e, renderer_id(camera, TASK_FLOATING), camera, TASK_FLOATING, z + 3, true);
}
static void page(df_edit *e, int slot, enum renderer draw) {
  uint32_t id = PAGE_BASE + slot;
  df_edit_set(e, id, PAGE_KIND, df_int(slot));
  register_renderer(e, id, id, draw, 0, true);
  if (draw == TASK_SHEET)
    task_renderers(e, id, 0);
  if (draw == MONTH_GRID)
    register_renderer(e, renderer_id(id, GRID_DRAWINGS), id, GRID_DRAWINGS, 1, true);
  if (draw == FRIEND_SHEET) {
    register_renderer(e, renderer_id(id, ICON_PICKER), 0, ICON_PICKER, 1, false);
    register_renderer(e, renderer_id(id, HOME_DRAWINGS), id, HOME_DRAWINGS, 2, true);
    register_renderer(e, renderer_id(id, FRIEND_PANEL), 0, FRIEND_PANEL, 3, true);
    register_renderer(e, renderer_id(id, FRIEND_TOOL), 0, FRIEND_TOOL, 4, false);
    register_renderer(e, renderer_id(id, FRIEND_ROWS), 0, FRIEND_ROWS, 5, true);
    register_renderer(e, renderer_id(id, FRIEND_MOVING), 0, FRIEND_MOVING, 6, false);
    register_renderer(e, renderer_id(id, FRIEND_DRAWINGS), 0, FRIEND_DRAWINGS, 7, false);
    register_renderer(e, renderer_id(id, INVITATION), 0, INVITATION, 8, false);
  }
}
bool register_page(icare_ui *ui, int slot, enum renderer draw) {
  if (slot < 0 || slot != last_page(ui) + 1 || slot >= 65536 || draw < 0 || draw >= RENDERERS)
    return false;
  df_edit e = {0};
  page(&e, slot, draw);
  return commit_edit(ui->store, &e);
}

static bool publish(icare_ui *ui) {
  df_edit *e = &ui->views.presentation;
  if (!e->count && !e->failed)
    return true;
  if (df_edit_apply(ui->store, e) == DF_OK)
    return true;
  snprintf(ui->error, sizeof(ui->error), "Cannot publish visible components");
  return false;
}

/* Only the camera knows how pages are arranged. It does not dispatch
 * application code. The same strip handles dragging, settling and restore. */
static void project(icare_ui *ui, df_view *view) {
  uint32_t subject;
  if (!single_subject(view, 4, &subject))
    return;
  df_store *db = ui->store;
  float width = fact_real(db, subject, SCREEN_WIDTH, 0);
  if (!(width > 0))
    return;
  float position = fact_real(db, subject, UI_PAGE_POSITION, 0);
  bool covered =
      fact_bool(db, subject, UI_DAY_OPEN) && fact_real(db, subject, UI_DAY_PROGRESS, 0) >= 1;
  float camera = position * width;
  df_edit *e = &ui->views.presentation;
  int last = last_page(ui);
  for (int i = 0; i <= last; i++) {
    uint32_t id = PAGE_BASE + i;
    float origin = i * width;
    if (fact_real(db, id, PAGE_X, NAN) != origin)
      df_edit_set(e, id, PAGE_X, df_real(origin));
    float x = origin - camera;
    double previous = fact_real(db, id, SCREEN_X, NAN);
    if (!covered && x > -width && x < width) {
      if (isnan(previous))
        place(e, id, x);
      else if (previous != x)
        df_edit_set(e, id, SCREEN_X, df_real(x));
    } else if (!isnan(previous))
      hide(e, id);
  }
}
static void camera_changed(void *context, df_view *view) {
  icare_ui *ui = context;
  if (!ui->views.pages)
    return;
  project(ui, view);
  publish(ui);
}
static void overlays_changed(void *, df_view *);
static void slots_changed(void *context, df_view *view) {
  (void)view;
  icare_ui *ui = context;
  if (ui->views.camera)
    camera_changed(ui, ui->views.camera->result);
  if (ui->views.overlays)
    overlays_changed(ui, ui->views.overlays->result);
}
static void show(icare_ui *ui, enum renderer r, bool visible) {
  uint32_t id = OVERLAY_BASE + r;
  bool shown = isfinite(fact_real(ui->store, id, SCREEN_X, NAN));
  if (shown == visible)
    return;
  if (visible)
    place(&ui->views.presentation, id, 0);
  else
    hide(&ui->views.presentation, id);
}
static void enable(icare_ui *ui, uint32_t camera, enum renderer r, bool on) {
  uint32_t id = renderer_id(camera, r);
  df_slice value;
  if ((df_store_get(ui->store, id, UI_CAMERA, &value) == DF_OK) == on)
    return;
  if (on)
    df_edit_set(&ui->views.presentation, id, UI_CAMERA, df_entity(camera));
  else
    df_edit_unset(&ui->views.presentation, id, UI_CAMERA);
}
static const uint32_t overlay_fields[] = {UI_MENU_TASK,       UI_INVITE_REVEAL,  UI_DAY_OPEN,
                                          UI_DAY_SHIFT,       UI_EDITING,        UI_ACTIVE_FRIEND,
                                          UI_INVITE,          UI_EDITING_FRIEND, UI_PALETTE,
                                          UI_ARROW_DIRECTION, UI_ARROW_OPACITY,  UI_PAGE};
static void project_overlays(icare_ui *ui, df_view *view) {
  uint32_t s;
  if (!single_subject(view, COUNT(overlay_fields), &s))
    return;
  df_store *db = ui->store;
  bool open = fact_bool(db, s, UI_DAY_OPEN);
  bool editing = fact_bool(db, s, UI_EDITING);
  bool friend_open = fact_int(db, s, UI_ACTIVE_FRIEND, -1) >= 0;
  bool picker = fact_int(db, s, UI_EDITING_FRIEND, -1) >= 0;
  bool invite = fact_bool(db, s, UI_INVITE);
  bool menu = fact_int(db, s, UI_MENU_TASK, 0) != 0;
  enable(ui, OVERLAY_BASE + OPEN_DAY, TASK_ACTIONS, menu && open);
  int last = last_page(ui);
  for (int i = 0; i <= last; ++i) {
    uint32_t camera = PAGE_BASE + i;
    int64_t draw = fact_int(db, camera, UI_DRAW, -1);
    if (draw == TASK_SHEET)
      enable(ui, camera, TASK_ACTIONS, menu && !open);
    if (draw != FRIEND_SHEET)
      continue;
    enable(ui, camera, ICON_PICKER, picker);
    enable(ui, camera, FRIEND_PANEL, friend_open || invite || picker);
    enable(ui, camera, FRIEND_TOOL, friend_open && !editing);
    enable(ui, camera, FRIEND_ROWS, friend_open);
    enable(ui, camera, FRIEND_MOVING, friend_open);
    enable(ui, camera, FRIEND_DRAWINGS, friend_open);
    enable(ui, camera, INVITATION, fact_real(db, s, UI_INVITE_REVEAL, 0) > 0);
  }
  show(ui, OPEN_DAY, open);
  show(ui, ADJACENT_DAY, open && fact_real(db, s, UI_DAY_SHIFT, 0) != 0);
  show(ui, TOOL_PICKER, !editing && !friend_open && !invite && !picker);
  show(ui, TODAY_ARROW,
       !editing && fact_int(db, s, UI_PAGE, -1) == CALENDAR && !fact_bool(db, s, UI_PALETTE) &&
           fact_int(db, s, UI_ARROW_DIRECTION, 0) && fact_real(db, s, UI_ARROW_OPACITY, 0) > 0);
}
static void overlays_changed(void *context, df_view *view) {
  icare_ui *ui = context;
  project_overlays(ui, view);
  publish(ui);
}
static void visible_changed(void *context, df_view *view) {
  (void)view;
  ((icare_ui *)context)->dirty = true;
}
bool update_presentations(icare_ui *ui) {
  /* A nested camera notification may have yielded. Read its committed
   * inputs before drawing so that paint and hit testing agree. */
  if (ui->budget.remaining_us)
    return true;
  project(ui, ui->views.camera->result);
  project_overlays(ui, ui->views.overlays->result);
  return publish(ui);
}
bool pages_open(icare_ui *ui) {
  page_views *v = &ui->views;
  df_store *db = ui->store;
  df_edit *e = &v->presentation;
  page(e, FRIENDS, FRIEND_SHEET);
  page(e, TASKS, TASK_SHEET);
  page(e, CALENDAR, MONTH_GRID);
  overlay(e, BACKDROP, -1, true);
  overlay(e, ADJACENT_DAY, 10, false);
  overlay(e, OPEN_DAY, 20, true);
  task_renderers(e, OVERLAY_BASE + OPEN_DAY, 20);
  overlay(e, TOP_FADE, 30, false);
  overlay(e, TODAY_ARROW, 40, true);
  overlay(e, TOOL_PICKER, 50, true);
  if (!publish(ui))
    return false;
  v->pages = watch_attributes(db, (uint32_t[]){PAGE_KIND}, 1, (df_closure){slots_changed, ui});
  if (!v->pages)
    return false;
  const uint32_t camera[] = {SCREEN_WIDTH, UI_PAGE_POSITION, UI_DAY_OPEN, UI_DAY_PROGRESS};
  v->camera = watch_attributes(db, camera, COUNT(camera), (df_closure){camera_changed, ui});
  v->overlays = watch_attributes(db, overlay_fields, COUNT(overlay_fields),
                                 (df_closure){overlays_changed, ui});
  /* SCREEN_X and SCREEN_Y enter and leave together. While swiping only
   * X changes, so keep the ordering join independent of its value. */
  v->positions = watch_attributes(db, (uint32_t[]){SCREEN_X}, 1, (df_closure){visible_changed, ui});
  df_match visible[] = {{df_var(0), UI_CAMERA, df_var(1), true},
                        {df_var(1), SCREEN_Y, df_var(2), false},
                        {df_var(0), UI_PAINT_Z, df_var(3), true},
                        {df_var(0), UI_DRAW, df_var(4), true},
                        {df_var(0), UI_HIT, df_var(5), true}};
  v->visible = df_watch_query(db, (df_query_spec){visible, COUNT(visible), false},
                              (df_closure){visible_changed, ui});
  if (!v->camera || !v->overlays || !v->visible || !v->positions)
    return false;
  df_index *z = df_order(v->visible->result, UI_PAINT_Z);
  if (!z)
    return false;
  v->paint_order = df_watch_range(z, df_int(INT_MIN), df_int(INT_MAX), (df_closure){0});
  return v->paint_order != NULL;
}
void pages_close(icare_ui *ui) {
  page_views *v = &ui->views;
  df_watch_remove(ui->store, &v->camera);
  df_watch_remove(ui->store, &v->overlays);
  df_watch_remove(ui->store, &v->paint_order);
  df_watch_remove(ui->store, &v->visible);
  df_watch_remove(ui->store, &v->positions);
  int last = v->pages ? last_page(ui) : -1;
  df_watch_remove(ui->store, &v->pages);
  if (ui->store && last >= 0) {
    df_edit_clear(&v->presentation);
    for (int i = 0; i <= last; i++) {
      uint32_t id = PAGE_BASE + i;
      df_edit_unset(&v->presentation, id, PAGE_KIND);
      df_edit_unset(&v->presentation, id, PAGE_X);
    }
    /* Include currently hidden registrations, which have no UI_CAMERA. */
    df_match entry = {df_var(0), UI_DRAW, df_var(1), true};
    df_view *all = df_query_once(ui->store, (df_query_spec){&entry, 1, false});
    df_entities ids = {0};
    if (all && df_view_entities(all, 0, 0, &ids) == DF_OK)
      for (size_t i = 0; i < ids.count; ++i)
        unregister_renderer(&v->presentation, ids.data[i]);
    df_entities_free(&ids);
    if (all)
      df_view_release(all);
    publish(ui);
  }
  df_edit_free(&v->presentation);
  memset(v->displayed, 0, sizeof(v->displayed));
  v->hit_count = 0;
}
