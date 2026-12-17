#ifndef ICARE_NAVIGATION_H
#define ICARE_NAVIGATION_H
#include "ink.h"
#include "friends-app/src/physics.h"
typedef struct task_style {
  uint32_t background, text_color, done_color, checkbox_color, add_color, check_color;
  float font_size, checkbox_size, checkbox_stroke, check_stroke;
  float margin_left, margin_right, margin_top, margin_bottom;
  float row_gap, row_height, hit_size, text_width, text_gap, text_inset;
} task_style;
extern const task_style task_defaults;

#include "layout.h"
enum { FRIENDS, TASKS, CALENDAR };
/* Stable transient subjects, independent of the shared entity sequence. */
#define PAGE_BASE UINT32_C(0xff000000)
#define CELL_BASE INT32_C(0x40000000)
/* Paint behavior is a checked token, never an address from the database. */
enum renderer {
  BACKDROP,
  FRIEND_SHEET,
  TASK_SHEET,
  MONTH_GRID,
  ADJACENT_DAY,
  OPEN_DAY,
  TOP_FADE,
  TODAY_ARROW,
  TOOL_PICKER,
  TASK_ACTIONS,
  TASK_INK,
  TASK_FLOATING,
  GRID_DRAWINGS,
  ICON_PICKER,
  HOME_DRAWINGS,
  FRIEND_PANEL,
  FRIEND_TOOL,
  FRIEND_ROWS,
  FRIEND_MOVING,
  FRIEND_DRAWINGS,
  INVITATION,
  RENDERERS
};
#define OVERLAY_BASE UINT32_C(0xfe000000)
typedef struct {
  df_watch *pages, *camera, *overlays, *visible, *positions, *dates, *check_colors, *series,
      *weekdays;
  df_watch *paint_order;
  df_edit presentation;
  /* Keep only the hit targets of the last completed frame. */
  enum renderer hits[RENDERERS];
  size_t hit_count;
  ui_scene scratch;
  bool checks_changed;
  df_index *dates_by_y;
  df_watch *grid;
  ui_canvas displayed[RENDERERS];
  ink_layer grid_ink, home_ink;
  int first, end, origin;
  float height;
} page_views;
typedef struct {
  int index, today, day, origin, visible_month, today_direction;
  float position, day_shift, progress, pull, pull_x, grid_offset, grid_velocity, main_offset;
  float jump_target, transition_from, elapsed;
  float arrow_opacity, pulled_radius;
  int arrow_direction;
  bool closing, jumping, initialized, day_open;
  ui_rect cell;
  double now, last_tap;
  ui_point tap;
  float height;
} navigation;
typedef struct {
  uint32_t id, departing;
  int mask, drag_start, initial_mask, action;
  bool weekdays, erase, copy, closing;
  float y, open, week, departure, morph;
} task_menu;
typedef struct {
  uint32_t id;
  int tool, variant[4], pressed, handle;
  ui_point grip, velocity, center, *before;
  float rotation, zoom;
  float reveal, pad, travel;
  int axis, slot;
  size_t capacity;
} instruments;
typedef struct {
  uint32_t id;
  char owner[65];
  df_store *store;
  uint32_t channel;
  double retry_at;
} contact;
typedef struct {
  contact *items;
  task_query tasks;
  task_layout layout;
  ink_cache ink;
  df_watch *drag, *metrics, *contacts, *profiles, *preferences;
  df_entities likes;
  df_watch *motion, *icon_positions;
  df_index *icons_by_y;
  df_watch *icons;
  df_entities icon_order;
  bool icons_dirty;
  int picker_index;
  float icon_bottom, icon_inset;
  world simulation;
  ui_point throw_velocity;
  bool wake;
  size_t count, capacity;
  int active, editing, focus, choice;
  int variants[3], edit_axis;
  float edit_progress, edit_travel;
  bool edit_closing;
  float reveal, scroll, limit, offset, canvas_limit;
  double next_icon_frame;
  bool invite, busy, closing;
  float transition, heart_progress, fling;
  uint32_t heart_task, moving;
  float drag_x, drag_y, drag_gap;
  int command, pending;
  char request[33];
  double sync;
  void *network;
  char name[128], notice[128], url[512], link[65], token[65];
  double notice_until, drag_expiry;
} home_state;
void caption(icare_ui *, ui_canvas, const char *, float, float, float, float, uint32_t, bool);
uint32_t task_check_color(df_store *, uint32_t id);
void paint_box(ui_canvas, const task_style *, bool, bool, uint32_t, float, float);
bool index_ink(icare_ui *, ink_cache *);
float ink_bottom(ink_cache *, int);
ui_canvas draw_ink(icare_ui *, ink_layer *, ink_cache *, ui_canvas, int, float);
bool hit_ink(ink_layer *, ui_canvas, target_pass *);
bool prepare_grid(icare_ui *);
bool prepare_cell(icare_ui *, ui_canvas, int, ui_rect);
bool prepare_day(icare_ui *, int, bool, float);
bool calendar_watch(icare_ui *);
void calendar_unwatch(icare_ui *);
void retire_previews(icare_ui *);
bool prepare_cells(icare_ui *, ui_canvas);
bool visit_cells(icare_ui *, ui_canvas, target_pass *);
bool prepare_friend(icare_ui *);
void friend_viewport(icare_ui *, ui_canvas);
void paint_months(icare_ui *, ui_canvas);
bool draw_day(icare_ui *, ui_canvas, int, float, bool);
void paint_heading(icare_ui *, ui_canvas, int, float, float);
float viewport_height(const icare_ui *);
ui_canvas full_page(const icare_ui *);
void pull_day(icare_ui *, float, float);
ui_canvas draw_home(icare_ui *, enum renderer, ui_canvas);
bool hit_home(target_pass *, ui_canvas);
void draw_tools(icare_ui *, ui_canvas);
void hit_tools(target_pass *, ui_canvas);
ui_canvas task_actions(icare_ui *);
void hit_actions(target_pass *, ui_canvas);
float day_offset(icare_ui *, int);
void nav_tick(icare_ui *, float);
void nav_page(icare_ui *, int);
bool pages_open(icare_ui *);
void pages_close(icare_ui *);
uint32_t renderer_id(uint32_t, enum renderer);
bool register_page(icare_ui *, int slot, enum renderer);
int last_page(const icare_ui *);
bool update_presentations(icare_ui *);
void nav_open(icare_ui *, int);
void nav_close(icare_ui *);
void nav_advance(icare_ui *, int);
int grid_hit(icare_ui *, ui_point);
void today_jump(icare_ui *);
ui_canvas today_arrow(icare_ui *);
void arrow_hit(target_pass *, ui_canvas);
void nav_init(icare_ui *);
bool nav_save(icare_ui *);
void nav_load(icare_ui *, const char *);
float menu_height(icare_ui *);
void menu_show(icare_ui *, uint32_t);
void menu_hide(icare_ui *);
void menu_tick(icare_ui *, float);
void menu_move(icare_ui *, ui_point);
void menu_up(icare_ui *);
void tool_move(icare_ui *, ui_point, double);
void tool_up(icare_ui *);
void tool_tick(icare_ui *, double, float);
void type_at(icare_ui *, int);
float ink_editor_y(const icare_ui *, float y, float top, float bottom);
ui_canvas ink_canvas(icare_ui *);
void home_tick(icare_ui *, float);
bool motion_open(icare_ui *);
void motion_close(icare_ui *);
bool motion_obstacles(icare_ui *);
bool motion_tick(icare_ui *, float);
void motion_release(icare_ui *, ui_point);
ui_point contact_position(icare_ui *, int);
void home_down(icare_ui *, uint32_t);
void home_up(icare_ui *);
void home_close(icare_ui *);
bool home_open(icare_ui *);
void home_submit(icare_ui *, const char *);
void home_add(icare_ui *, const char *, const char *);
void home_process(icare_ui *, void *, void *, const char *);
#endif
