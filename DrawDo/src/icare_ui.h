#ifndef ICARE_UI_H
#define ICARE_UI_H
#include "navigation.h"
#include "state.h"
#include "ui/gpu.h"
#include "text_buffers/editor.h"
#include "accessible_ui/access.h"

typedef struct task_hit {
  uint32_t id;
  size_t index;
  ui_rect row, text;
} task_hit;
/* Only the winner is published. Overrides on individual entities are optional. */
enum {
  CAPTURE_HANDLER = DF_TRANSIENT | 16u,
  CAPTURE_HEIGHT,
  HIT_Z = DF_TRANSIENT | 20u,
  HIT_PREDICATE = DF_TRANSIENT | 22u,
  HIT_HANDLER
};
enum hit_test { RECTANGLE, CIRCLE, INK_PATH, TEST_COUNT };
enum handler {
  NO_HANDLER,
  ROW_PRESS,
  HEART_PRESS,
  INK_PRESS,
  CONTACT_PRESS,
  TOOL_PRESS,
  MENU_PRESS,
  DAY_PRESS,
  TODAY_PRESS,
  PANEL_PRESS,
  BLOCK_PRESS,
  PAGE_PRESS,
  HANDLER_COUNT
};
typedef struct {
  uint32_t id;
  ui_rect bounds, text;
  enum renderer renderer;
  int height;
  enum hit_test predicate;
  enum handler handler;
  size_t index;
} interaction;
typedef void (*target_visit)(void *, interaction);
struct target_pass {
  icare_ui *ui;
  target_visit visit;
  void *context;
  enum handler background;
  enum renderer renderer;
};
void offer_target(target_pass *, interaction);
enum { ACTION_HEIGHT = 5 };
void offer_control(target_pass *, enum handler, enum hit_test, int, ui_rect);
bool visit_targets(icare_ui *, target_visit, void *);
void task_down(void *, uint32_t, ui_point);
void heart_down(void *, uint32_t, ui_point);
void friend_down(void *, uint32_t, ui_point);
void cursor_down(void *, uint32_t, ui_point);
void menu_down(void *, uint32_t, ui_point);
void arrow_down(void *, uint32_t, ui_point);
bool hit_tasks(target_pass *);
bool task_target(icare_ui *, uint32_t id, task_hit *);
interaction hit_at(icare_ui *, ui_point, enum handler);
uint32_t hit_id(icare_ui *, ui_point, enum handler);
bool stroke_contains(icare_ui *, const interaction *, ui_point);
bool dispatch_pointer(icare_ui *, ui_pointer_event);
void clear_capture(df_edit *);
void release_capture(icare_ui *);
ui_capture current_capture(const icare_ui *);
enum gesture {
  IDLE,
  TAP,
  SCROLL,
  REORDER,
  TOOL,
  DRAW,
  PALETTE,
  PAGES,
  GRID,
  DAYS,
  PULL,
  ACTION,
  WEEK,
  MENU_HELD,
  TODAY,
  INK_HANDLE,
  INVITE_PULL,
  CONTACT,
  CONTACT_EDIT,
  HOME_BUTTON,
  BLOCK
};
enum input_target { TASK_INPUT, INK_INPUT, FRIEND_INPUT, INVITE_INPUT };
typedef struct {
  task_query query;
  task_layout layout;
  ui_target image;
  float scroll, top, width, height, scale;
  uint64_t metrics, ink_revision;
  bool today, check_styles;
} day_preview;
void close_preview(icare_ui *, day_preview *);

struct icare_ui {
  df_store *store;
  df_edit edit, geometry_edit;
  struct state_bindings *state;
  df_budget budget;
  bool edit_on_release;
  ui_pointer_phase phase;
  double pointer_time;
  screen_state screen;
  size_t layout_cursor;
  bool dirty;
  char error[256];
  task_query tasks;
  ink_cache ink;
  /* Three screen heights can intersect five months. Reserve the final
   * slot for the full-size neighbor during a horizontal day swipe. */
  day_preview previews[5 * 31 + 1];
  struct {
    df_watch *viewport;
    int start, first, end, limit;
    int label, month;
    float offset, scale, width;
    bool pending, backwards, keep;
  } ahead;
  navigation nav;
  page_views views;
  task_menu menu;
  instruments tools;
  home_state home;
  enum input_target input;
  bool request_edit, editing;
  ui_rect input_rect;
  ui_point input_axis, input_tap;
  bool input_place;
  float input_content_width;
  uint32_t edit_id;
  float edit_top, edit_height;
  uint32_t check_id;
  float check_t;
  struct {
    df_watch *watch, *gesture;
  } capture;
  float bottom_inset;
  editor_rect bounds;
  float scale;
  access_tree accessibility;
  ui_scene scene;
  ui_canvas page, task_canvas;
  ui_scroll task_scroll;
  ui_pointer finger;
  task_layout layout;
  float keyboard, footer, dt;
  task_hit pressed_task;
  bool pressed_checkbox, palette, initialized, animate;
  struct {
    df_watch *glide, *main_position, *day_position;
    task_release release;
    size_t drop_index;
    float gap_center;
  } reorder;
  ui_point cursor, origin;
  int color;
  ui_point *points;
  size_t npoints, point_capacity;
};

/* Each setter only appends to the Datafriend edit. The query callbacks
 * own the C projections, including during a gesture. */
#define field_int int64_t
#define field_real double
#define field_bool bool
#define field_text const char *
#define df_text df_string_z
#define STATE(name, type, member)                                                                  \
  static inline void set_##name(icare_ui *ui, field_##type value) {                                \
    state_write(ui, UI_##name, df_##type(value));                                                  \
  }
#include "state_fields.def"
#undef STATE
#undef df_text
#undef field_int
#undef field_real
#undef field_bool
#undef field_text
#define set_ui(ui, key, value) set_##key((ui), (value))
enum gesture current_gesture(const icare_ui *);
void home_move(icare_ui *, ui_point, enum gesture);
static inline void set_gesture(icare_ui *ui, enum gesture gesture) {
  state_write(ui, UI_GESTURE, df_int(gesture));
}
bool apply_layout(icare_ui *);
void scroll_list(icare_ui *, float offset);
void set_list_offset(icare_ui *, float);
void set_grid_offset(icare_ui *, float);
void set_home_scroll(icare_ui *, float);
void set_friend_offset(icare_ui *, float);
static inline void set_tool_velocity(icare_ui *ui, ui_point v) {
  set_ui(ui, TOOL_VX, v.x);
  set_ui(ui, TOOL_VY, v.y);
}
static inline void set_cursor(icare_ui *ui, ui_point v) {
  set_ui(ui, CURSOR_X, v.x);
  set_ui(ui, CURSOR_Y, v.y);
}
static inline void set_tool_grip(icare_ui *ui, ui_point v) {
  set_ui(ui, GRIP_X, v.x);
  set_ui(ui, GRIP_Y, v.y);
}
static inline void set_input_rect(icare_ui *ui, ui_rect v) {
  set_ui(ui, INPUT_X, v.x);
  set_ui(ui, INPUT_Y, v.y);
  set_ui(ui, INPUT_WIDTH, v.w);
  set_ui(ui, INPUT_HEIGHT, v.h);
}
static inline void set_origin(icare_ui *ui, ui_point v) {
  set_ui(ui, ORIGIN_X, v.x);
  set_ui(ui, ORIGIN_Y, v.y);
}
#define SCROLL_ID UINT64_C(0x300000000)
bool icare_ui_open(icare_ui *, df_store *, float width, float inset);
bool ui_save(icare_ui *);
int current_day(const icare_ui *);
bool select_day(icare_ui *, int scope);
bool icare_ui_build(icare_ui *, editor_rect, float, bool editing);
void calendar_prepare_ahead(icare_ui *, uint64_t frame_start);
void icare_ui_close(icare_ui *);
void frame_changed(void *, df_view *);
void stop_glide(icare_ui *);
task_position read_position(df_view *, uint32_t attr, float inset, bool remote);
void pointer_changed(icare_ui *, ui_pointer previous);
void icare_ui_pointer_down(icare_ui *, uintptr_t, ui_point, double);
void icare_ui_pointer_move(icare_ui *, uintptr_t, ui_point, double);
const task_hit *icare_ui_pointer_up(icare_ui *, uintptr_t, double);
float task_drop_center(const icare_ui *);
size_t task_drop_at(icare_ui *, float center);
void icare_ui_cancel(icare_ui *);
void icare_ui_tick(icare_ui *, double now, float dt);

static inline bool displayed(const icare_ui *ui, enum renderer r) {
  const ui_canvas *c = &ui->views.displayed[r];
  return c->a || c->b;
}
#endif
