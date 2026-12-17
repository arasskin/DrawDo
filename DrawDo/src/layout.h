#ifndef ICARE_LAYOUT_H
#define ICARE_LAYOUT_H
#include "tasks.h"
#include "ink.h"
#include "ui/gpu.h"
#include "ui/visibility.h"
typedef struct icare_ui icare_ui;

/* Entity zero holds logical screen metrics. A task can have separate geometry
 * on the published list, in a calendar day and in its miniature. */
enum {
  SCREEN_WIDTH = DF_LOCAL | 1,
  SCREEN_HEIGHT,
  SCREEN_SCALE,
  SCREEN_FONT_SIZE,
  LAYOUT_VERSION,
  ROW_X = DF_LOCAL | 16,
  ROW_Y,
  ROW_WIDTH,
  ROW_HEIGHT,
  ROW_MEASUREMENT,
  DAY_ROW_X = DF_LOCAL | 32,
  PREVIEW_ROW_X = DF_LOCAL | 48
};
#define SCREEN_TOP (DF_TRANSIENT | 1u)
#define SCREEN_BOTTOM (DF_TRANSIENT | 2u)
#define SCREEN_KEYBOARD (DF_TRANSIENT | 3u)
#define SCREEN_SCROLL (DF_TRANSIENT | 4u)
#define CALENDAR_SCROLL (DF_TRANSIENT | 5u)
#define HOME_SCROLL (DF_TRANSIENT | 6u)
#define FRIEND_SCROLL (DF_TRANSIENT | 7u)
enum {
  PAGE_X = DF_TRANSIENT | 520u,
  CELL_Y,
  CELL_HEIGHT,
  /* Ink geometry owns 528..531. Reserve a separate block for registrations. */
  PAGE_KIND = DF_TRANSIENT | 544u,
  SCREEN_X,
  SCREEN_Y,
  UI_PAINT_Z,
  UI_DRAW,
  UI_CAMERA,
  UI_HIT
};

typedef struct {
  df_watch *dimensions, *viewport;
  float width, height, scale, font, keyboard, scroll, friend_scroll;
  int version;
} screen_state;

typedef struct {
  uint32_t id;
  bool dirty, measure_title;
  /* Optional attributes last painted into a day miniature. */
  bool repeat;
  uint32_t check_color;
  struct task_layout *layout;
  df_watch *predecessor;
  float height;
  ui_label label;
} task_row_layout;
typedef struct {
  int day;
  icare_ui *ui;
  ink_cache *ink;
  bool interactive, changed;
  float raster_scale;
  df_watch *geometry;
  df_store *store;
  df_index *by_y;
  df_watch *window;
  df_entities ordered;
} ink_layer;
void close_ink_layer(ink_layer *);
typedef struct target_pass target_pass;
typedef struct task_layout task_layout;
typedef bool (*row_action)(task_layout *, size_t, ui_rect, target_pass *);
struct task_layout {
  task_row_layout *rows;
  size_t capacity, count, after_menu;
  size_t edited, pinned;
  size_t cursor, pending;
  bool active, bounds_valid;
  uint64_t revision;
  uint32_t menu, adder;
  float width, scale, raster_scale, extra, bottom;
  uint64_t metrics;
  df_watch *geometry;
  df_index *order;
  df_index *by_y;
  df_watch *window;
  ui_canvas camera, page;
  icare_ui *ui;
  task_query *query;
  bool editing;
  ink_layer ink;
  float scroll;
  df_store *store;
  uint32_t base;
  int scope;
};
enum { LAYOUT_BUDGET_US = 3000 };
uint64_t layout_now_us(void);
bool layout_publish(icare_ui *);
bool layout_publish_one(icare_ui *, task_layout *, uint64_t *deadline, bool *worked);
bool screen_open(icare_ui *);
void screen_close(icare_ui *);
float viewport_offset(const icare_ui *, uint32_t attr);
bool screen_update(icare_ui *, float width, float height, float scale, float top);
bool layout_tasks(icare_ui *, task_layout *, task_query *, df_store *, float width, float scale,
                  uint32_t base, uint32_t menu, float extra, float scroll);
void layout_close(task_layout *);
typedef struct {
  uint32_t id;
  size_t from;
  float gap, progress;
} task_release;
float release_shift(const task_release *, size_t to, size_t index, ui_rect row, float lift);
typedef struct {
  uint32_t id;
  float x, y;
} task_position;
float reorder_shift(float row_center, float gap_center, float lift, bool after);
float layout_position(const task_layout *, size_t index);
bool layout_bounds(icare_ui *, task_layout *);
typedef bool (*row_visit)(void *, size_t index, ui_rect box);
bool layout_viewport(icare_ui *, task_layout *, ui_canvas, uint32_t pinned);
bool layout_revisit(task_layout *, ui_direction, row_visit, void *);
bool draw_rows(task_layout *, row_action);
bool hit_rows(task_layout *, row_action, target_pass *);
ui_rect layout_box(const task_layout *, size_t);
#endif
