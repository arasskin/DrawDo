#ifndef ICARE_INK_H
#define ICARE_INK_H
#include "planner.h"
#include "ui/ui.h"
#include "containers/map.h"
#define INK_DAY (DF_TRANSIENT | 528u)
#define INK_TOP (DF_TRANSIENT | 529u)
#define INK_SLOT (DF_TRANSIENT | 530u)
#define INK_Z (DF_TRANSIENT | 531u)
#define HOME_INK INT_MIN
#define GRID_INK (INT_MIN + 1)
typedef struct {
  uint32_t id, color;
  ui_point *points;
  size_t count;
  float top, bottom, previous_bottom;
  ui_rect bounds;
  int day, tool;
  float zoom, width;
  float text_width, text_height;
} ink_stroke;
typedef struct {
  df_store *store;
  df_watch *headers, *parts;
  bool changed, *dirty, shared;
  float width, inset;
  ink_stroke *lines;
  size_t line_count;
  /* Transient presentation bounds, updated once per edit or resize. */
  ct_map pages;
  uint64_t revision;
  bool reindex;
  uint32_t moved;
  float height, scale;
  df_edit edit;
} ink_cache;
typedef struct {
  float bottom, extent;
  uint64_t revision;
} ink_page;
bool ink_start(ink_cache *, df_store *, bool *dirty, float width, float inset, bool shared);
void ink_close(ink_cache *);
uint64_t ink_revision(ink_cache *, int day);
bool ink_update(ink_cache *, uint32_t *id, int day, int tool, const ui_point *, size_t);
bool ink_remove(ink_cache *, uint32_t id);
bool ink_refresh(ink_cache *);
int tool_number(const char *);
extern const char *tool_names[];
extern const uint32_t tool_colors[];
enum { PEN_COUNT = 6, ERASER = 6, MARKER = 7, TYPE = 12, TOOL_COUNT = 14 };
#endif
