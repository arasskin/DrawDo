#include "icare_ui.h"

/* A handler operates on the typed projection of a query. Changes are staged
 * together, then the watch supplies the values read by the next handler.
 * Keep the views small so motion never refreshes unrelated components. */
typedef struct {
  icare_ui *ui;
  df_watch *watch;
  uint32_t first, end;
} projection;
static const uint32_t boundaries[] = {UI_POINTER_ID, UI_ORIGIN_X, UI_PAGE,          UI_TODAY,
                                      UI_MENU_TASK,  UI_CURSOR_X, UI_ACTIVE_FRIEND, UI_INVITE,
                                      UI_INPUT,      UI_END};
struct state_bindings {
  projection groups[COUNT(boundaries) - 1];
  df_edit edit;
  df_watch *invitation, *clock;
  df_edit frame;
};

// Bind a common subject, leaving the storage location to the writer.
df_watch *watch_attributes(df_store *store, const uint32_t *attrs, size_t n, df_closure callback) {
  df_match clauses[32];
  if (!n || n > COUNT(clauses))
    return NULL;
  for (size_t i = 0; i < n; i++)
    clauses[i] = (df_match){df_var(0), attrs[i], df_var((int)i + 1), true};
  return df_watch_query(store, (df_query_spec){clauses, n, false}, callback);
}

// Each match projects exactly n facts. Reject ambiguous singleton projections.
// Datafriend's fact key packs the subject above the 32-bit attribute.
bool single_subject(df_view *v, size_t n, uint32_t *id) {
  uint64_t key;
  if (!v || !df_view_valid(v) || df_view_size(v) != n || !df_view_at(v, 0, &key))
    return false;
  *id = (uint32_t)(key >> 32);
  return true;
}

df_watch *watch_clock(df_store *store, df_closure callback) {
  return watch_attributes(store, (uint32_t[]){FRAME_TIME}, 1, callback);
}

bool clock_time(df_view *view, double *seconds) {
  uint32_t id;
  df_slice value;
  return single_subject(view, 1, &id) && df_view_get(view, id, FRAME_TIME, &value) == DF_OK &&
         df_value_real(value, seconds) == DF_OK && isfinite(*seconds);
}

void icare_ui_tick(icare_ui *ui, double now, float dt) {
  ui->budget.remaining_us = LAYOUT_BUDGET_US;
  if (!state_apply(ui))
    return;
  df_propagate(ui->store);
  if (ui->home.ink.store)
    df_propagate(ui->home.ink.store);
  ui->dt = dt;
  // Clock subscribers can synchronously edit the app and its interaction state.
  df_edit *frame = &ui->state->frame;
  df_edit_set(frame, 0, FRAME_TIME, df_real(now));
  if (df_edit_apply(ui->store, frame) != DF_OK)
    snprintf(ui->error, sizeof(ui->error), "Cannot publish frame time");
}

static void receive(void *context, df_view *v) {
  projection *group = context;
  icare_ui *ui = group->ui;
  ui_pointer previous = ui->finger;
  ui_pointer_phase phase = ui->phase;
  double time = ui->pointer_time;
  uint32_t subject;
  if (!single_subject(v, group->end - group->first, &subject))
    goto invalid;
  for (uint32_t key = group->first; key < group->end; key++) {
    df_slice value, text;
    int64_t i;
    double n;
    bool b;
    if (df_view_get(v, subject, key, &value) != DF_OK)
      goto invalid;
    switch (key) {
#define read_int(field)                                                                            \
  if (df_value_int(value, &i) != DF_OK)                                                            \
    goto invalid;                                                                                  \
  field = (__typeof__(field))i
#define read_real(field)                                                                           \
  if (df_value_real(value, &n) != DF_OK || !isfinite(n))                                           \
    goto invalid;                                                                                  \
  field = n
#define read_bool(field)                                                                           \
  if (df_value_bool(value, &b) != DF_OK)                                                           \
    goto invalid;                                                                                  \
  field = b
#define read_text(field)                                                                           \
  if (df_value_text(value, &text) != DF_OK || text.size >= sizeof(field))                          \
    goto invalid;                                                                                  \
  memcpy(field, text.data, text.size);                                                             \
  field[text.size] = 0
#define STATE(name, type, member)                                                                  \
  case UI_##name:                                                                                  \
    read_##type(ui->member);                                                                       \
    break;
#include "state_fields.def"
#undef STATE
#undef read_int
#undef read_real
#undef read_bool
#undef read_text
    }
  }
  ui->dirty = true;
  /* A rollback can refresh the same sample. Dispatch only a new input. */
  if (group->first == UI_POINTER_ID && ui->initialized &&
      (phase != ui->phase || time != ui->pointer_time || previous.id != ui->finger.id ||
       previous.last.x != ui->finger.last.x || previous.last.y != ui->finger.last.y))
    pointer_changed(ui, previous);
  return;
invalid:
  snprintf(ui->error, sizeof(ui->error), "Invalid interaction state");
}

void state_write(icare_ui *ui, uint32_t key, df_value value) {
  if (ui->state)
    df_edit_set(&ui->state->edit, 0, key, value);
}
bool state_apply(icare_ui *ui) {
  if (!ui->state)
    return false;
  df_edit *edit = &ui->state->edit;
  if ((!edit->count && !edit->failed) || df_edit_apply(ui->store, edit) == DF_OK)
    return true;
  /* Datafriend replays the last good projections on transaction failure. */
  snprintf(ui->error, sizeof(ui->error), "Cannot update interaction state: %s",
           df_store_error(ui->store));
  return false;
}

/* Release handlers still need their target. Retire it together with the gesture. */
void release_capture(icare_ui *ui) {
  clear_capture(&ui->state->edit);
  set_gesture(ui, IDLE);
}

/* The pointer watch owns gesture dispatch. */
bool pointer_commit(icare_ui *ui, ui_pointer next, ui_pointer_phase phase, double time) {
  df_edit *e = &ui->state->edit;
  df_edit_set(e, 0, UI_POINTER_ID, df_int((int64_t)next.id));
  df_edit_set(e, 0, UI_POINTER_PHASE, df_int(phase));
  df_edit_set(e, 0, UI_POINTER_TIME, df_real(time));
  df_edit_set(e, 0, UI_POINTER_X, df_real(next.last.x));
  df_edit_set(e, 0, UI_POINTER_Y, df_real(next.last.y));
  df_edit_set(e, 0, UI_POINTER_START_X, df_real(next.start.x));
  df_edit_set(e, 0, UI_POINTER_START_Y, df_real(next.start.y));
  df_edit_set(e, 0, UI_POINTER_BEGAN, df_real(next.began));
  df_edit_set(e, 0, UI_POINTER_MOVED, df_real(next.moved));
  df_edit_set(e, 0, UI_POINTER_VELOCITY, df_real(next.velocity));
  df_edit_set(e, 0, UI_POINTER_ACTIVE, df_bool(next.active));
  df_edit_set(e, 0, UI_POINTER_DRAGGED, df_bool(next.dragged));
  return state_apply(ui);
}

static void invitation_changed(void *context, df_view *v) {
  icare_ui *ui = context;
  home_state *h = &ui->home;
  uint32_t id;
  if (!single_subject(v, 3, &id))
    return;
  fact_text(ui->store, id, INVITE_NAME, h->name, sizeof(h->name));
  fact_text(ui->store, id, INVITE_LINK, h->link, sizeof(h->link));
  fact_text(ui->store, id, INVITE_URL, h->url, sizeof(h->url));
  ui->dirty = true;
}
// Seed one complete tuple for each watch. Subsequent edits only name
// individual facts changed by the handler.
static bool seed_state(icare_ui *ui) {
  df_edit *e = &ui->state->edit;
  clear_capture(e);
  df_edit_set(e, 0, UI_GESTURE, df_int(IDLE));
#define df_text df_string_z
#define STATE(name, type, member) df_edit_set(e, 0, UI_##name, df_##type(ui->member));
#include "state_fields.def"
#undef STATE
#undef df_text
  if (!df_view_size(ui->state->invitation->result)) {
    df_edit_set(e, 0, INVITE_NAME, df_string_z(ui->home.name));
    df_edit_set(e, 0, INVITE_URL, df_string_z(ui->home.url));
    df_edit_set(e, 0, INVITE_LINK, df_string_z(ui->home.link));
  }
  return state_apply(ui);
}
bool state_open(icare_ui *ui) {
  ui->state = calloc(1, sizeof(*ui->state));
  if (!ui->state)
    return false;
  ui->budget.remaining_us = LAYOUT_BUDGET_US;
  df_store_set_budget(ui->store, &ui->budget);
  ui->state->clock = watch_clock(ui->store, (df_closure){frame_changed, ui});
  const uint32_t invite[] = {INVITE_NAME, INVITE_LINK, INVITE_URL};
  ui->state->invitation =
      watch_attributes(ui->store, invite, COUNT(invite), (df_closure){invitation_changed, ui});
  if (!ui->state->invitation || !seed_state(ui))
    return false;
  for (size_t i = 0; i < COUNT(ui->state->groups); i++) {
    projection *p = &ui->state->groups[i];
    *p = (projection){ui, NULL, boundaries[i], boundaries[i + 1]};
    uint32_t keys[32];
    size_t count = p->end - p->first;
    if (count > COUNT(keys))
      return false;
    for (size_t j = 0; j < count; j++)
      keys[j] = p->first + (uint32_t)j;
    p->watch = watch_attributes(ui->store, keys, count, (df_closure){receive, p});
    if (!p->watch || ui->error[0])
      return false;
  }
  return true;
}
void state_close(icare_ui *ui) {
  if (!ui->state)
    return;
  for (size_t i = 0; i < COUNT(ui->state->groups); ++i)
    df_watch_remove(ui->store, &ui->state->groups[i].watch);
  df_watch_remove(ui->store, &ui->state->clock);
  df_edit_free(&ui->state->frame);
  df_store_set_budget(ui->store, NULL);
  df_watch_remove(ui->store, &ui->state->invitation);
  df_edit_free(&ui->state->edit);
  free(ui->state);
  ui->state = NULL;
}
