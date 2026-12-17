#ifndef ICARE_STATE_H
#define ICARE_STATE_H
#include "layout.h"

/* Transient IDs have no disk or wire representation. */
enum {
  UI_FIRST = DF_TRANSIENT | 31u,
#define STATE(name, type, member) UI_##name,
#include "state_fields.def"
#undef STATE
  UI_END
};
#define UI_GESTURE (DF_TRANSIENT | 15u)
#define CAPTURED_BY (DF_TRANSIENT | 14u)
#define FRAME_TIME (DF_TRANSIENT | 8u)
#define DAY_DRAG (DF_TRANSIENT | 9u)
enum { GLIDE_START_X = DF_TRANSIENT | 10u, GLIDE_START_Y, GLIDE_START_TIME, GLIDE_DURATION };
df_watch *watch_attributes(df_store *, const uint32_t *, size_t, df_closure);
bool single_subject(df_view *, size_t fields, uint32_t *id);
df_watch *watch_clock(df_store *, df_closure);
bool clock_time(df_view *, double *);
/* A moving friend has transient coordinates on its own entity. */
enum {
  ICON_X = DF_TRANSIENT | 512u,
  ICON_Y,
  ICON_VX,
  ICON_VY,
  ICON_STILL,
  ICON_TOP,
  ICON_SLOT,
  ICON_Z
};
/* Durable device-only IDs. Preserve their numbers across releases. */
enum {
  SAVED_PAGE = DF_LOCAL | 64,
  SAVED_DAY,
  SAVED_GRID,
  SAVED_SCROLL,
  SAVED_MAIN_SCROLL,
  SAVED_CURSOR_X,
  SAVED_CURSOR_Y,
  INVITE_NAME,
  INVITE_LINK,
  INVITE_URL
};

struct state_bindings;
bool reorder_open(icare_ui *);
void reorder_close(icare_ui *);
bool captures_open(icare_ui *);
void captures_close(icare_ui *);
bool state_open(icare_ui *);
void state_close(icare_ui *);
bool state_apply(icare_ui *);
void state_write(icare_ui *, uint32_t, df_value);
bool pointer_commit(icare_ui *, ui_pointer next, ui_pointer_phase, double time);
#endif
