#define _DARWIN_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#include "icare_ui.h"
#include "accessible_ui/native.h"
#include <unistd.h>
#include <time.h>
#define CHECK(x)                                                                                   \
  do {                                                                                             \
    if (!(x)) {                                                                                    \
      fprintf(stderr, "%d: %s\n", __LINE__, #x);                                                   \
      abort();                                                                                     \
    }                                                                                              \
  } while (0)

/* Only the OS/GPU edges are fakes. Exercise the real layout, watches, and store. */
bool platform_accessibility_set(const access_snapshot *snapshot) { return snapshot != NULL; }
bool platform_accessibility_bounds(const access_snapshot *snapshot) { return snapshot != NULL; }
static size_t text_calls, renders, targets, small_titles, small_dates;
static bool reject_target;
bool ui_render_to_texture(ui_target *t, const ui_scene *s, int w, int h, float scale) {
  CHECK(!s->failed && w > 0 && h > 0 && scale > 0);
  if (reject_target)
    return false;
  if (!t->texture.view)
    ++targets;
  t->texture.view = 1000 + ++renders;
  t->width = w;
  t->height = h;
  return true;
}
void ui_destroy_texture(ui_target *t) {
  if (t->texture.view)
    --targets;
  *t = (ui_target){0};
}
void ui_draw_texture(ui_canvas c, const ui_target *t, ui_rect r) {
  CHECK(t->texture.view);
  ui_draw_sprite(c, t->texture.view, r, (ui_rect){0, 0, 1, 1}, 0xffffffff);
}
size_t ui_text_begin_temporary(void) { return 0; }
void ui_text_end_temporary(size_t pins) { CHECK(!pins); }
void ui_text_begin(void) { text_calls = 0; }
bool ui_text(ui_label *label, const char *text, float font, float scale, float w, float h) {
  text_calls++;
  CHECK(scale > 0 && w > 0 && h >= 0);
  *label = (ui_label){1, w, strlen(text) > 20 ? font * 4 : font * 1.2f,
                      fminf(w, strlen(text) * font * .5f), false};
  return true;
}
bool ui_text_face(ui_label *l, const char *t, float f, float k, float w, float h, bool alt) {
  return ui_text(l, t, f, k, w, h);
}
bool ui_text_scaled(ui_label *l, const char *t, float f, float k, float w, float h, bool alt,
                    float target) {
  CHECK(target > 0);
  if (target < k) {
    if (alt && !h && f == 14)
      ++small_dates;
    if (!alt && h && k == 1)
      ++small_titles;
  }
  return ui_text_face(l, t, f, k, w, h, alt);
}
static unsigned selections, impacts;
void platform_feedback(bool selection) {
  if (selection)
    ++selections;
  else
    ++impacts;
}
/* Single-frame test tiles in the same format as the bundled sprite sheets. */
bool platform_art(ct_bytes *b) {
  static const char *names[] = {"penguin.webp", "fish.webp",   "heart.gif",        "star.gif",
                                "movies.gif",   "dancing.gif", "settings-slow.gif"};
  uint32_t data[2 + 7 * 22] = {0, 7};
  memcpy(data, "FART", 4);
  for (int i = 0; i < 7; i++) {
    uint32_t *tile = data + 2 + i * 22;
    strcpy((char *)tile, names[i]);
    tile[8] = tile[9] = 3;
    tile[10] = tile[11] = 1;
    tile[12] = 100;
  }
  return ct_bytes_set(b, (const char *)data, sizeof(data));
}
ui_image ui_upload(const uint8_t *p, int w, int h) {
  CHECK(p && w == 3 && h == 3);
  return (ui_image){42, 42};
}
void ui_destroy_image(ui_image *i) { *i = (ui_image){0}; }
void platform_invitations(icare_ui *ui, void *identity) {}
static icare_ui ui;
static bool realtime;

// Only tests compare every field. Check that a settled frame has no
// UI writes stranded in C, including values changed through helpers.
static void check_projections(void) {
  df_store *store = ui.store;
#define verify_int(key, field) CHECK(fact_int(store, 0, key, -123456) == (int64_t)(field))
#define verify_bool(key, field) CHECK(fact_bool(store, 0, key) == (field))
#define verify_real(key, field) CHECK((float)fact_real(store, 0, key, NAN) == (float)(field))
#define verify_text(key, field) CHECK(fact_is(store, 0, key, (field)))
#define STATE(name, type, member) verify_##type(UI_##name, ui.member);
#include "state_fields.def"
#undef STATE
#undef verify_int
#undef verify_bool
#undef verify_real
#undef verify_text
  CHECK(fact_int(store, 0, UI_GESTURE, -1) == current_gesture(&ui));
  CHECK(fact_real(store, 0, CALENDAR_SCROLL, NAN) == ui.nav.grid_offset);
  CHECK(fact_real(store, 0, SCREEN_SCROLL, NAN) == ui.task_scroll.offset);
  CHECK(fact_real(store, 0, HOME_SCROLL, NAN) == ui.home.scroll);
  CHECK(fact_real(store, 0, FRIEND_SCROLL, NAN) == ui.home.offset);
}
static void build(void) {
  icare_ui_tick(&ui, ui.nav.now + 1.0 / 60, 1.f / 60);
  CHECK(screen_update(&ui, 400, 650, 2, 50));
  CHECK(icare_ui_build(&ui, (editor_rect){0, 100, 800, 1300}, 2, false));
  if (!realtime && ui.budget.remaining_us)
    check_projections();
}
static const task_hit *tap(ui_point p) {
  icare_ui_pointer_down(&ui, 1, p, 1);
  return icare_ui_pointer_up(&ui, 1, 1.1);
}
static void swipe(ui_point a, ui_point b) {
  double now = ui.nav.now;
  icare_ui_pointer_down(&ui, 1, a, now - .06);
  icare_ui_pointer_move(&ui, 1, b, now - .01);
  icare_ui_pointer_up(&ui, 1, now);
}
typedef struct {
  size_t count, at;
  task_hit hit;
} task_probe;
static void probe_task(void *ctx, interaction hit) {
  task_probe *probe = ctx;
  if (hit.handler != ROW_PRESS && hit.handler != HEART_PRESS)
    return;
  if (probe->count++ == probe->at)
    probe->hit = (task_hit){hit.id, hit.index, hit.bounds, hit.text};
}
static size_t target_count(void) {
  task_probe p = {0};
  CHECK(visit_targets(&ui, probe_task, &p));
  return p.count;
}
static task_hit target_at(size_t at) {
  task_probe p = {.at = target_count() - 1 - at};
  CHECK(visit_targets(&ui, probe_task, &p) && p.hit.id);
  return p.hit;
}
typedef struct {
  task_layout *layout;
  size_t count, first;
  float previous;
} observed_rows;
static bool observe_row(void *ctx, size_t i, ui_rect box) {
  observed_rows *seen = ctx;
  task_layout *l = seen->layout;
  CHECK(i < l->count);
  float y = fact_real(l->store, l->rows[i].id, l->base + (ROW_Y - ROW_X), NAN);
  CHECK(y >= seen->previous && box.y == layout_position(l, i));
  seen->previous = y;
  if (!seen->count++)
    seen->first = i;
  return true;
}
static observed_rows observe(task_layout *l) {
  observed_rows seen = {.layout = l, .previous = -INFINITY};
  CHECK(layout_revisit(l, UI_FORWARD, observe_row, &seen));
  return seen;
}
static size_t visible_count(void) { return observe(&ui.layout).count; }
static size_t first_visible(void) {
  observed_rows seen = observe(&ui.layout);
  CHECK(seen.count);
  return seen.first;
}
static void check_published(task_layout *l) {
  for (size_t i = 0; i < l->count; ++i) {
    float y = fact_real(l->store, l->rows[i].id, l->base + (ROW_Y - ROW_X), NAN);
    if (i >= l->after_menu)
      y += l->extra;
    CHECK(isnan(y) ? isnan(layout_position(l, i)) : layout_position(l, i) == y);
  }
  observe(l);
}
static void check_positions(task_layout *l) {
  check_published(l);
  float y = task_defaults.margin_top;
  df_entities previous = {0};
  for (size_t i = 0; i < l->count; ++i) {
    const task_row_layout *r = &l->rows[i];
    CHECK(fabsf(layout_position(l, i) - y) < .01f);
    CHECK(r->predecessor && r->predecessor->callback.context == r);
    CHECK(df_view_entities(r->predecessor->result, 0, 0, &previous) == DF_OK);
    CHECK(previous.count == (i ? 1 : 0));
    if (i)
      CHECK(previous.data[0] == l->rows[i - 1].id);
    y += r->height + task_defaults.row_gap;
    if (l->menu == r->id)
      y += l->extra;
  }
  df_entities_free(&previous);
  CHECK(fabsf(l->bottom - y) < .01f);
}
/* Fixed-metric host benchmark. Includes Datafriend, layout, scene construction
 * and accessibility. No font rasterization, GPU submission or display wait. */
static double elapsed_us(void) {
  struct timespec t;
#ifdef CLOCK_UPTIME_RAW
  clock_gettime(CLOCK_UPTIME_RAW, &t);
#else
  clock_gettime(CLOCK_MONOTONIC, &t);
#endif
  return t.tv_sec * 1e6 + t.tv_nsec * .001;
}
/* Deterministic frame time for the interaction tests. The benchmark uses the
 * host's real monotonic clock. */
static uint64_t clock_us, step_us;
uint64_t layout_now_us(void) {
  if (realtime)
    return (uint64_t)elapsed_us();
  clock_us += step_us;
  return clock_us;
}
static int compare_us(const void *a, const void *b) {
  double x = *(const double *)a, y = *(const double *)b;
  return (x > y) - (x < y);
}
/* One transient edit per input sample, including all synchronous readers.
 * No gesture handling, frame construction or display wait in this timing. */
static const uint32_t pointer_fields[] = {DF_TRANSIENT | 501u, DF_TRANSIENT | 502u,
                                          DF_TRANSIENT | 503u, DF_TRANSIENT | 504u,
                                          DF_TRANSIENT | 505u};
typedef struct {
  int64_t id, phase;
  double x, y, time;
  size_t calls;
} pointer_sample;
static void read_pointer(void *context, df_view *view) {
  if (!df_view_size(view))
    return;
  uint32_t id;
  CHECK(single_subject(view, COUNT(pointer_fields), &id));
  pointer_sample *p = context;
  df_slice v[COUNT(pointer_fields)];
  for (size_t i = 0; i < COUNT(pointer_fields); ++i)
    CHECK(df_view_get(view, id, pointer_fields[i], &v[i]) == DF_OK);
  CHECK(df_value_int(v[0], &p->id) == DF_OK && df_value_int(v[1], &p->phase) == DF_OK);
  CHECK(df_value_real(v[2], &p->x) == DF_OK && df_value_real(v[3], &p->y) == DF_OK &&
        df_value_real(v[4], &p->time) == DF_OK);
  ++p->calls;
}
static void benchmark_pointer(df_store *store, size_t readers) {
  df_watch *watches[8];
  pointer_sample samples[COUNT(watches)] = {0};
  CHECK(readers <= COUNT(watches));
  uint64_t revision = df_revision(store);
  for (size_t i = 0; i < readers; ++i) {
    watches[i] = watch_attributes(store, pointer_fields, COUNT(pointer_fields),
                                  (df_closure){read_pointer, &samples[i]});
    CHECK(watches[i]);
  }
  df_edit e = {0};
  double times[5000];
  for (size_t i = 0; i < COUNT(times); ++i) {
    int phase = i % 100 == 0 ? 0 : i % 100 == 99 ? 2 : 1;
    double x = i % 400, y = i % 650, t = i / 240.;
    double start = elapsed_us();
    CHECK(df_edit_set(&e, 0, pointer_fields[0], df_int(i / 100 + 1)));
    CHECK(df_edit_set(&e, 0, pointer_fields[1], df_int(phase)));
    CHECK(df_edit_set(&e, 0, pointer_fields[2], df_real(x)));
    CHECK(df_edit_set(&e, 0, pointer_fields[3], df_real(y)));
    CHECK(df_edit_set(&e, 0, pointer_fields[4], df_real(t)));
    CHECK(df_edit_apply(store, &e) == DF_OK);
    times[i] = elapsed_us() - start;
    for (size_t j = 0; j < readers; ++j) {
      pointer_sample p = samples[j];
      CHECK(p.calls == i + 1 && p.id == (int64_t)(i / 100 + 1) && p.phase == phase && p.x == x &&
            p.y == y && p.time == t);
    }
  }
  qsort(times, COUNT(times), sizeof(*times), compare_us);
  printf("  pointer (readers=%zu) median %.2f us p95 %.2f us p99 %.2f us\n", readers, times[2499],
         times[4749], times[4949]);
  for (size_t i = 0; i < readers; ++i)
    df_watch_remove(store, &watches[i]);
  for (size_t i = 0; i < COUNT(pointer_fields); ++i)
    CHECK(df_edit_unset(&e, 0, pointer_fields[i]));
  CHECK(df_edit_apply(store, &e) == DF_OK && df_revision(store) == revision);
  df_edit_free(&e);
}
/* Full input path, including capture, query callbacks, gesture handling,
 * and the resulting scroll facts. No screen build between input samples. */
static void benchmark_scroll_input(df_store *store) {
  double times[5000];
  uint64_t revision = df_revision(store);
  icare_ui_pointer_down(&ui, 1, (ui_point){200, 500}, 1);
  for (size_t i = 0; i < COUNT(times); ++i) {
    float distance = 10 + (i % 400 <= 200 ? i % 400 : 400 - i % 400);
    double start = elapsed_us();
    icare_ui_pointer_move(&ui, 1, (ui_point){200, 500 - distance}, 1 + (i + 1) / 240.);
    times[i] = elapsed_us() - start;
    CHECK(current_gesture(&ui) == SCROLL && fact_real(store, 0, SCREEN_SCROLL, 0) == distance);
  }
  icare_ui_pointer_up(&ui, 1, 22);
  CHECK(df_revision(store) == revision);
  qsort(times, COUNT(times), sizeof(*times), compare_us);
  printf("  scroll input median %.2f us p95 %.2f us p99 %.2f us\n", times[2499], times[4749],
         times[4949]);
  scroll_list(&ui, 0);
  build();
}
/* Exercise the camera, visibility, layout and CPU drawing together. Replay
 * the same sub-page positions so no timing depends on gesture sampling. */
static void benchmark_pages(void) {
  set_gesture(&ui, PAGES);
  for (int side = -1; side <= 1; side += 2) {
    double samples[480];
    for (int i = -96; i < (int)COUNT(samples); ++i) {
      int step = (i + 96) % 96;
      float fraction = (step <= 48 ? step : 96 - step) / 48.f;
      double start = elapsed_us();
      set_ui(&ui, PAGE_POSITION, TASKS + side * fraction);
      build();
      if (i >= 0)
        samples[i] = elapsed_us() - start;
    }
    qsort(samples, COUNT(samples), sizeof(*samples), compare_us);
    printf("  swipe %s median %.2f us p95 %.2f us\n", side < 0 ? "friends" : "calendar",
           samples[240], samples[456]);
  }
  set_ui(&ui, PAGE_POSITION, TASKS);
  set_gesture(&ui, IDLE);
  build();
}
static void benchmark(size_t count) {
  char path[] = "/tmp/icare-layout-XXXXXX";
  CHECK(mkdtemp(path));
  df_options opts = {path, "layout", DF_ASYNC, 128u << 20};
  df_buffer error = {0};
  df_store *store = df_store_open_scoped(&opts, &error);
  ui = (icare_ui){0};
  CHECK(store && icare_ui_open(&ui, store, 400, 50));
  df_edit batch = {0};
  uint32_t first = 0;
  for (size_t i = 0; i < count; i++) {
    uint32_t id = df_edit_create(&batch, store);
    if (!i)
      first = id;
    df_edit_set(&batch, id, DF_ATTR_KIND, df_string_z("task"));
    df_edit_set(&batch, id, DF_ATTR_ID, df_int(id));
    df_edit_set(&batch, id, DF_ATTR_GROUP, df_string_z("item"));
    df_edit_set(&batch, id, DF_ATTR_IN_MAIN_LIST, df_bool(true));
    df_edit_set(&batch, id, DF_ATTR_ORDER, df_int(i + 1));
    df_edit_set(&batch, id, DF_ATTR_TITLE, df_string_z("sample task"));
    df_edit_set(&batch, id, DF_ATTR_DONE, df_bool(false));
  }
  CHECK(commit_edit(store, &batch));
  double start = elapsed_us();
  build();
  double first_frame = elapsed_us() - start;
  size_t frames = 1;
  while (ui.layout.pending) {
    CHECK(ui.dirty && ++frames < 1000);
    build();
  }
  printf("%zu rows, first frame %.0f us, frames to settle %zu (%.0f us total)\n", count,
         first_frame, frames, elapsed_us() - start);
  CHECK(ui.layout.count == count + 1);
  benchmark_pointer(store, 1);
  benchmark_pointer(store, 8);
  double picks[1000];
  for (size_t i = 0; i < COUNT(picks); ++i) {
    ui_point point = {120, 190 + 80 * (i % 6)};
    double began = elapsed_us();
    interaction hit = hit_at(&ui, point, NO_HANDLER);
    picks[i] = elapsed_us() - began;
    CHECK(hit.handler == ROW_PRESS);
  }
  qsort(picks, COUNT(picks), sizeof(*picks), compare_us);
  printf("  row pick median %.2f us p95 %.2f us\n", picks[500], picks[950]);
  benchmark_scroll_input(store);
  if (count == 100)
    benchmark_pages();
  for (int mode = 0; mode < 3; mode++) {
    double samples[120];
    set_list_offset(&ui, 0);
    for (size_t i = 0; i < COUNT(samples); i++) {
      start = elapsed_us();
      if (mode == 0)
        scroll_list(&ui, i * 57);
      else
        CHECK(planner_title(store, first,
                            i % 2       ? "short"
                            : mode == 1 ? "editing"
                                        : "long enough to wrap over two lines",
                            false));
      build();
      samples[i] = elapsed_us() - start;
    }
    qsort(samples, COUNT(samples), sizeof(*samples), compare_us);
    printf("  %s median %.1f us p95 %.1f us\n",
           mode == 0   ? "scroll"
           : mode == 1 ? "edit"
                       : "wrap",
           samples[60], samples[113]);
  }
  /* The insertion row occupies index zero in this fixture. Move the first
   * real task across every other task and back. Time the two phases separately. */
  CHECK(ui.layout.rows[1].id == first);
  double save[21], paint[21];
  for (size_t i = 0; i < COUNT(save); i++) {
    size_t to = i % 2 ? 1 : count;
    start = elapsed_us();
    CHECK(task_move(store, &ui.tasks, first, to));
    double saved = elapsed_us();
    build();
    save[i] = saved - start;
    paint[i] = elapsed_us() - saved;
    CHECK(ui.layout.rows[to].id == first);
  }
  qsort(save, COUNT(save), sizeof(*save), compare_us);
  qsort(paint, COUNT(paint), sizeof(*paint), compare_us);
  printf("  end-to-end reorder medians: save %.1f us, rebuild %.1f us\n", save[COUNT(save) / 2],
         paint[COUNT(paint) / 2]);
  icare_ui_close(&ui);
  CHECK(df_store_close(store, &error) == DF_OK);
  const char *names[] = {"data.mdb", "lock.mdb", "datafriend.owner"};
  for (size_t i = 0; i < COUNT(names); i++) {
    char file[256];
    snprintf(file, sizeof(file), "%s/%s", path, names[i]);
    unlink(file);
  }
  rmdir(path);
}
// Follow the same delta packets an online friend receives, without a server.
static uint64_t replicate(df_store *source, df_store *peer, uint64_t after) {
  df_buffer delta = {0}, reply = {0};
  CHECK(df_delta(source, after, &delta) == 0);
  CHECK(df_apply_delta(peer, delta.data, delta.size, &reply) == 0);
  df_free(delta.data);
  df_free(reply.data);
  return df_revision(source);
}

static void test_calendar_ahead(df_store *store) {
  ui = (icare_ui){0};
  CHECK(icare_ui_open(&ui, store, 400, 50));
  build();
  build();
  CHECK(!targets && ui.ahead.pending && !ui.dirty);
  const uint32_t tools = OVERLAY_BASE + TOOL_PICKER;
  CHECK(hit_id(&ui, ui.cursor, TOOL_PRESS));
  df_edit registration = {0};
  CHECK(df_edit_set(&registration, tools, UI_HIT, df_bool(false)) &&
        commit_edit(store, &registration));
  // Touches still see the last presented frame until the next paint.
  CHECK(hit_id(&ui, ui.cursor, TOOL_PRESS));
  build();
  CHECK(!hit_id(&ui, ui.cursor, TOOL_PRESS) && ui.views.displayed[TOOL_PICKER].a);
  CHECK(df_edit_set(&registration, tools, UI_HIT, df_bool(true)) &&
        df_edit_set(&registration, tools, UI_PAINT_Z, df_int(-2)) &&
        commit_edit(store, &registration));
  build();
  CHECK(ui.views.hits[0] == TOOL_PICKER && hit_id(&ui, ui.cursor, TOOL_PRESS));
  CHECK(df_edit_set(&registration, tools, UI_PAINT_Z, df_int(50)) &&
        commit_edit(store, &registration));
  build();
  CHECK(ui.views.hits[ui.views.hit_count - 1] == TOOL_PICKER);
  size_t commands = ui.scene.count;
  clock_us += 4000;
  calendar_prepare_ahead(&ui, clock_us - 3000);
  CHECK(!ui.ahead.label);
  step_us = 400;
  calendar_prepare_ahead(&ui, clock_us);
  CHECK(ui.ahead.label && !targets && ui.ahead.pending);
  step_us = 0;
  calendar_prepare_ahead(&ui, clock_us);
  CHECK(!ui.ahead.pending && targets == (size_t)(ui.ahead.end - ui.ahead.first));
  CHECK(!ui.views.grid && ui.scene.count == commands);
  CHECK(grid_hit(&ui, (ui_point){164, 281}) == INT_MIN);
  // The calendar subscribes to the published viewport independently of
  // drawing. An unrelated UI edit must leave finished preparation asleep.
  CHECK(ui.ahead.viewport && ui.capture.watch && ui.reorder.main_position &&
        ui.reorder.day_position && !ui.reorder.glide);
  CHECK(current_gesture(&ui) == IDLE);
  set_gesture(&ui, TAP);
  CHECK(current_gesture(&ui) == IDLE);
  CHECK(state_apply(&ui) && current_gesture(&ui) == TAP);
  set_gesture(&ui, IDLE);
  CHECK(state_apply(&ui) && current_gesture(&ui) == IDLE);
  float original = ui.cursor.x;
  set_ui(&ui, CURSOR_X, original - 20);
  set_ui(&ui, CURSOR_X, original);
  CHECK(state_apply(&ui) && fact_real(store, 0, UI_CURSOR_X, NAN) == original);
  set_ui(&ui, CURSOR_X, original - 3);
  CHECK(ui.cursor.x == original);
  CHECK(state_apply(&ui) && ui.cursor.x == original - 3 && !ui.ahead.pending);
  build();
  CHECK(!ui.ahead.pending);
  int first = ui.ahead.first;
  float offset = ui.nav.grid_offset;
  df_edit update = {0};
  CHECK(df_edit_set(&update, 0, CALENDAR_SCROLL, df_real(offset + ui.nav.height)) &&
        commit_edit(store, &update));
  CHECK(ui.ahead.pending && ui.ahead.first > first && ui.nav.grid_offset == offset + ui.nav.height);
  CHECK(df_edit_set(&update, 0, CALENDAR_SCROLL, df_real(offset)) && commit_edit(store, &update));
  CHECK(ui.ahead.first == first && ui.ahead.backwards);
  build();
  calendar_prepare_ahead(&ui, clock_us);
  CHECK(!ui.ahead.pending);
  int day = ui.ahead.first + 1;
  if (day == ui.nav.today)
    ++day;
  day_preview *p = &ui.previews[(unsigned)day % (COUNT(ui.previews) - 1)];
  CHECK(!p->layout.active && p->query.watch && p->query.scope == day);
  uint32_t old = p->image.texture.view;
  CHECK(task_add(store, day, "hidden edit"));
  CHECK(ui.ahead.pending);
  if (ui.dirty)
    build();
  calendar_prepare_ahead(&ui, clock_us);
  CHECK(p->image.texture.view && old != p->image.texture.view);
  old = p->image.texture.view;
  size_t initial = targets;
  set_ui(&ui, PAGE_POSITION, 1.5f);
  build();
  calendar_prepare_ahead(&ui, clock_us);
  CHECK(ui.ahead.pending && targets == initial);
  nav_page(&ui, CALENDAR);
  set_ui(&ui, PAGE_POSITION, CALENDAR);
  build();
  CHECK(p->layout.active && old == p->image.texture.view);
  size_t visible = targets;
  calendar_prepare_ahead(&ui, clock_us);
  CHECK(targets > visible && !ui.ahead.pending);
  CHECK(targets == (size_t)(ui.ahead.limit - ui.ahead.start));
  set_grid_offset(&ui, ui.nav.grid_offset + ui.nav.height * 6);
  build();
  CHECK(!ui.ahead.backwards && (!p->query.watch || p->query.scope != day));
  set_grid_offset(&ui, ui.nav.grid_offset - ui.nav.height);
  build();
  CHECK(ui.ahead.backwards);
  nav_page(&ui, FRIENDS);
  set_ui(&ui, PAGE_POSITION, FRIENDS);
  build();
  CHECK(!targets && !ui.ahead.pending);
  /* Add a fourth page using an existing renderer without changing the
   * camera, its limits, or any of the original registrations. */
  uint64_t revision = df_revision(store);
  CHECK(last_page(&ui) == CALENDAR && !register_page(&ui, 5, TASK_SHEET));
  CHECK(register_page(&ui, 3, TASK_SHEET) && last_page(&ui) == 3);
  CHECK(fact_real(store, PAGE_BASE + 3, PAGE_X, -1) == 1200);
  CHECK(isnan(fact_real(store, PAGE_BASE + 3, SCREEN_X, NAN)));
  nav_page(&ui, 99);
  set_ui(&ui, PAGE_POSITION, 3);
  build();
  CHECK(ui.nav.index == 3 && ui.nav.position == 3 && ui.layout.window);
  CHECK(fact_int(store, PAGE_BASE + 3, PAGE_KIND, -1) == 3);
  CHECK(fact_int(store, PAGE_BASE + 3, UI_DRAW, -1) == TASK_SHEET);
  df_slice ink_day;
  CHECK(df_store_get(store, PAGE_BASE + 3, INK_DAY, &ink_day) == DF_ABSENT);
  CHECK(fact_real(store, PAGE_BASE + 3, SCREEN_X, NAN) == 0);
  CHECK(!ui.views.grid && isnan(fact_real(store, PAGE_BASE + CALENDAR, SCREEN_X, NAN)));
  icare_ui_pointer_down(&ui, 1, (ui_point){230, 200}, ui.nav.now);
  icare_ui_pointer_move(&ui, 1, (ui_point){30, 200}, ui.nav.now + .01);
  CHECK(current_gesture(&ui) == PAGES && ui.nav.position == 3);
  icare_ui_cancel(&ui);
  set_ui(&ui, PAGE_POSITION, 2.5f);
  CHECK(state_apply(&ui));
  CHECK(fact_real(store, PAGE_BASE + CALENDAR, SCREEN_X, NAN) == -200);
  CHECK(fact_real(store, PAGE_BASE + 3, SCREEN_X, NAN) == 200);
  CHECK(screen_update(&ui, 320, 650, 2, 50));
  CHECK(fact_real(store, PAGE_BASE + 3, PAGE_X, NAN) == 960);
  CHECK(fact_real(store, PAGE_BASE + 3, SCREEN_X, NAN) == 160);
  CHECK(fact_real(store, PAGE_BASE + CALENDAR, SCREEN_X, NAN) == -160);
  CHECK(screen_update(&ui, 400, 650, 2, 50));
  CHECK(df_revision(store) == revision);
  icare_ui_close(&ui);
  CHECK(isnan(fact_real(store, PAGE_BASE + 3, SCREEN_X, NAN)) &&
        isnan(fact_real(store, PAGE_BASE + 3, PAGE_X, NAN)));
  CHECK(!df_store_watch_count(store));
}
int main(int argc, char **argv) {
  if (argc > 1 && !strcmp(argv[1], "--benchmark")) {
    realtime = true;
    benchmark(100);
    benchmark(1000);
    benchmark(5000);
    return 0;
  }
  char path[] = "/tmp/drawdo-screen-XXXXXX";
  CHECK(mkdtemp(path));
  df_options opts = {path, "screen-test", DF_ASYNC, 16u << 20};
  df_buffer error = {0};
  df_store *store = df_store_open_scoped(&opts, &error);
  CHECK(store);
  df_track(store);
  CHECK(icare_ui_open(&ui, store, 400, 50));
  build();
  // The publisher normally uses zero. Moving the clock must not change a subscriber.
  df_edit clock_edit = {0};
  uint64_t clock_revision = df_revision(store);
  CHECK(df_edit_unset(&clock_edit, 0, FRAME_TIME) &&
        df_edit_set(&clock_edit, 2, FRAME_TIME, df_real(.125)) && commit_edit(store, &clock_edit));
  CHECK(ui.nav.now == .125 && df_revision(store) == clock_revision);
  CHECK(df_edit_unset(&clock_edit, 2, FRAME_TIME) && commit_edit(store, &clock_edit));
  build();
  CHECK(fact_real(store, 0, FRAME_TIME, -1) == ui.nav.now && df_revision(store) == clock_revision);
  ui_point first = {64, 114}, second = {64, 192};
  check_positions(&ui.layout);
  uint64_t input_revision = df_revision(store);
  /* Ordinary edits to a UI fact immediately change its component. */
  df_edit cursor = {0};
  ui_point initial = ui.cursor;
  CHECK(df_edit_set(&cursor, 0, UI_CURSOR_X, df_real(210)) &&
        df_edit_set(&cursor, 0, UI_CURSOR_Y, df_real(410)) && commit_edit(store, &cursor));
  CHECK(ui.cursor.x == 210 && ui.cursor.y == 410 && ui.dirty);
  build();
  CHECK(ui.cursor.x == 210 && ui.cursor.y == 410);
  icare_ui_pointer_down(&ui, UINTPTR_MAX, ui.cursor, 2);
  CHECK(fact_int(store, 0, UI_POINTER_PHASE, -1) == UI_POINTER_DOWN &&
        fact_int(store, 0, UI_GESTURE, -1) == TOOL && fact_bool(store, 0, UI_POINTER_ACTIVE));
  icare_ui_pointer_down(&ui, 2, first, 2.1);
  icare_ui_pointer_move(&ui, 2, first, 2.2);
  CHECK(ui.finger.id == UINTPTR_MAX && fact_real(store, 0, UI_POINTER_TIME, -1) == 2);
  /* Editing the query input alone must dispatch a gesture, including when
   * the previous frame used the entire allowance for follow-up work. */
  ui.budget.remaining_us = 0;
  df_edit sample = {0};
  CHECK(df_edit_set(&sample, 0, UI_POINTER_PHASE, df_int(UI_POINTER_MOVE)) &&
        df_edit_set(&sample, 0, UI_POINTER_TIME, df_real(2.3)) &&
        df_edit_set(&sample, 0, UI_POINTER_X, df_real(230)) &&
        df_edit_set(&sample, 0, UI_POINTER_Y, df_real(420)) &&
        df_edit_set(&sample, 0, UI_POINTER_DRAGGED, df_bool(true)) && commit_edit(store, &sample));
  CHECK(df_propagate(store));
  CHECK(fact_int(store, 0, UI_POINTER_PHASE, -1) == UI_POINTER_MOVE);
  CHECK(fact_real(store, 0, UI_POINTER_X, -1) == 230 &&
        fact_real(store, 0, UI_CURSOR_Y, -1) == 420);
  icare_ui_cancel(&ui);
  CHECK(fact_int(store, 0, UI_POINTER_PHASE, -1) == UI_POINTER_CANCEL &&
        fact_int(store, 0, UI_GESTURE, -1) == IDLE && !fact_bool(store, 0, UI_POINTER_ACTIVE));
  CHECK(df_revision(store) == input_revision);
  icare_ui_tick(&ui, 2.4, 0);
  CHECK(!df_propagate(store) && current_gesture(&ui) == IDLE && !ui.finger.active);
  set_cursor(&ui, initial);
  set_tool_velocity(&ui, (ui_point){0});
  build();
  CHECK(tap(first) && ui.pressed_task.id == task_adder(&ui.tasks));
  uint32_t a = task_add(store, current_day(&ui), "first"),
           b = task_add(store, current_day(&ui), "second");
  df_edit legacy = {0};
  CHECK(df_edit_set(&legacy, b, ROW_Y, df_real(999)) && commit_edit(store, &legacy));
  CHECK(a && b && task_add(store, current_day(&ui), "a long task with several lines"));
  for (int i = 0; i < 160; i++)
    CHECK(task_add(store, current_day(&ui), "test"));
  step_us = 1000;
  build();
  CHECK(ui.dirty && ui.layout.cursor == 3 && ui.layout.pending == ui.layout.count - 3);
  CHECK(fact_real(store, b, ROW_Y, -1) == 120 &&
        fact_real(store, ui.layout.rows[3].id, ROW_Y, -1) == -1);
  check_published(&ui.layout);
  CHECK(isnan(layout_position(&ui.layout, 3)));
  CHECK(visible_count() == 4 && target_count() == 4);
  CHECK(first_visible() == ui.layout.count - 1 && target_at(1).id == a);
  CHECK(ui.layout.bottom == 200 + 92 + task_defaults.row_gap);
  /* A second visible layout shares the same deadline. Both must advance
   * even when the first could spend the whole budget on its own. */
  task_layout *preview = &ui.previews[0].layout;
  CHECK(layout_tasks(&ui, preview, &ui.tasks, store, 400, 1, PREVIEW_ROW_X, 0, 0, 0));
  ui.budget.remaining_us = LAYOUT_BUDGET_US;
  CHECK(layout_publish(&ui) && preview->cursor == 3 && ui.layout.cursor == 3);
  ui.budget.remaining_us = LAYOUT_BUDGET_US;
  CHECK(layout_publish(&ui));
  CHECK(ui.layout.cursor == 6 && preview->cursor == 3 && ui.dirty);
  layout_close(preview);
  step_us = 0;
  build();
  CHECK(!ui.layout.pending && !ui.dirty);
  CHECK(target_count() < 15 && target_at(2).row.h > 50);
  uint32_t long_id = target_at(2).id;
  CHECK(fact_real(store, 0, SCREEN_WIDTH, 0) == 400 && fact_real(store, 0, SCREEN_SCALE, 0) == 2);
  CHECK(fact_real(store, a, ROW_X, 0) == 40 && layout_position(&ui.layout, 0) == 40);
  CHECK(layout_position(&ui.layout, 1) == 120 && fact_real(store, a, ROW_WIDTH, 0) == 260);
  CHECK(fact_real(store, long_id, ROW_HEIGHT, 0) == 92);
  df_index *positions = df_order(ui.layout.geometry->result, ROW_Y);
  df_watch *range = df_watch_range(positions, df_real(100), df_real(150), (df_closure){0});
  CHECK(range && positions == ui.layout.by_y);
  df_entities ids = {0};
  CHECK(df_view_entities(range->result, 0, 0, &ids) == DF_OK && ids.count == 1 && ids.data[0] == b);
  df_entities_free(&ids);
  uint64_t rev = df_revision(store), layout = ui.layout.revision;
  CHECK(!ui.dirty);
  CHECK(screen_update(&ui, 400, 650, 2, 50) && !ui.dirty);
  ui.keyboard = 175;
  CHECK(screen_update(&ui, 400, 650, 2, 50) && ui.dirty && ui.screen.keyboard == 175);
  ui.keyboard = 407;
  build();
  float extended = ui.task_scroll.limit;
  CHECK(fact_real(store, 0, UI_LIST_FOOTER, 0) == 447);
  scroll_list(&ui, extended);
  ui.keyboard = 0;
  build();
  CHECK(ui.task_scroll.limit == extended && ui.task_scroll.offset == extended);
  scroll_list(&ui, 74);
  build();
  CHECK(ui.layout.revision == layout && df_revision(store) == rev);
  // Scrolling no longer rebuilds a separate hit query.
  CHECK(fact_real(store, 0, SCREEN_SCROLL, 0) == 74 && df_recomputed(store) == 1);
  scroll_list(&ui, 0);
  build();
  CHECK(planner_title(store, a, "this becomes a multiple line title", false));
  build();
  check_positions(&ui.layout);
  CHECK(fact_real(store, b, ROW_Y, -1) == 162);
  CHECK(!df_view_size(range->result));
  df_watch_remove(store, &range);
  CHECK(layout_position(&ui.layout, 1) == 162 && target_at(1).row.y == 212);
  CHECK(planner_title(store, a, "first", false));
  build();
  CHECK(layout_position(&ui.layout, 1) == 120);
  /* Interrupt a reflow, edit behind its cursor and check that paint stays
   * current while local coordinates converge with no further input. */
  step_us = 1500;
  CHECK(planner_title(store, a, "this becomes a multiple line title", false));
  build();
  CHECK(ui.dirty && ui.layout.cursor == 2 && ui.layout.pending == 1);
  CHECK(fact_real(store, b, ROW_Y, -1) == 162 && fact_real(store, long_id, ROW_Y, -1) == 200);
  check_published(&ui.layout);
  CHECK(target_at(1).row.y == 212 && target_at(2).row.y == 250);
  const task_hit *overlap = tap((ui_point){130, 250});
  CHECK(overlap && overlap->id == long_id);
  CHECK(planner_title(store, a, "first", false));
  build();
  CHECK(ui.dirty && ui.layout.rows[0].dirty && ui.layout.rows[4].dirty);
  check_published(&ui.layout);
  step_us = 0;
  build();
  if (ui.dirty)
    build();
  CHECK(!ui.layout.pending && !ui.dirty && df_revision(store) == rev + 4);
  check_positions(&ui.layout);
  for (size_t i = 0; i < ui.layout.count; ++i)
    CHECK(fact_real(store, ui.layout.rows[i].id, ROW_Y, -1) == layout_position(&ui.layout, i));
  df_watch *window = ui.layout.window;
  df_view *window_result = window->result;
  uint64_t window_id = window->id;
  scroll_list(&ui, ui.task_scroll.limit);
  build();
  /* Scroll back into the lower part of a wrapped row. Its top lies above the
   * viewport and outside the previous range. */
  df_slice outside;
  CHECK(ui.layout.window == window && window->id == window_id && window->result == window_result);
  CHECK(df_view_get(window_result, long_id, ROW_Y, &outside) == DF_ABSENT);
  scroll_list(&ui, layout_position(&ui.layout, 2) + 60);
  build();
  CHECK(visible_count() && first_visible() == 2 && visible_count() < ui.layout.count);
  CHECK(ui.layout.window == window && window->id == window_id && window->result == window_result);
  CHECK(df_view_get(window_result, long_id, ROW_Y, &outside) == DF_OK);
  CHECK(target_at(0).id == long_id && target_at(0).row.y == -10);
  scroll_list(&ui, 0);
  build();
  // Even if callbacks yield, two consecutive moves accumulate in the query.
  ui.budget.remaining_us = 0;
  icare_ui_pointer_down(&ui, 1, (ui_point){200, 500}, 1);
  icare_ui_pointer_move(&ui, 1, (ui_point){200, 480}, 1.01);
  icare_ui_pointer_move(&ui, 1, (ui_point){200, 451}, 1.02);
  CHECK(current_gesture(&ui) == SCROLL && fact_real(store, 0, SCREEN_SCROLL, 0) == 49);
  icare_ui_cancel(&ui);
  CHECK(current_gesture(&ui) == IDLE);
  build();
  CHECK(ui.task_scroll.offset == 49);
  scroll_list(&ui, 0);
  build();
  CHECK(task_defaults.check_color != task_defaults.background);
  // The stroke paints over a task, but the task has greater interaction height.
  uint32_t overlay = 0;
  ui_point crossing = {130, 114};
  ui_point pen[] = {ui_local(ink_canvas(&ui), (ui_point){100, 114}),
                    ui_local(ink_canvas(&ui), (ui_point){160, 114})};
  CHECK(ink_update(&ui.ink, &overlay, current_day(&ui), 0, pen, 2));
  build();
  CHECK(hit_id(&ui, crossing, INK_PRESS) == overlay);
  CHECK(hit_at(&ui, crossing, INK_PRESS).height < hit_at(&ui, crossing, ROW_PRESS).height);
  CHECK(hit_id(&ui, crossing, NO_HANDLER) == a);
  // Swapping Y order leaves paint order alone. Changing only paint Z
  // reorders the two strokes but cannot raise either above the task for taps.
  uint32_t upper = 0;
  ui_point across[] = {{130, 24}, {130, 100}};
  CHECK(ink_update(&ui.ink, &upper, current_day(&ui), MARKER, across, 2));
  build();
  CHECK(fact_real(store, upper, INK_TOP, 0) < fact_real(store, overlay, INK_TOP, 0));
  CHECK(hit_id(&ui, crossing, INK_PRESS) == upper);
  df_watch *drawing_window = ui.layout.ink.window;
  across[0].y = 70;
  CHECK(ink_update(&ui.ink, &upper, current_day(&ui), MARKER, across, 2));
  build();
  CHECK(ui.layout.ink.window == drawing_window);
  CHECK(fact_real(store, upper, INK_TOP, 0) > fact_real(store, overlay, INK_TOP, 0));
  CHECK(hit_id(&ui, crossing, INK_PRESS) == upper);
  ui.dirty = false;
  uint64_t before_z = df_revision(store);
  CHECK(df_edit_set(&ui.edit, upper, INK_Z, df_int(-1)) && ui_save(&ui) && ui.dirty);
  CHECK(hit_id(&ui, crossing, INK_PRESS) == overlay);
  build();
  CHECK(df_revision(store) == before_z && hit_id(&ui, crossing, INK_PRESS) == overlay);
  CHECK(hit_id(&ui, crossing, NO_HANDLER) == a);
  across[0].y = 1200;
  across[1].y = 1260;
  CHECK(ink_update(&ui.ink, &upper, current_day(&ui), MARKER, across, 2));
  build();
  CHECK(hit_id(&ui, crossing, INK_PRESS) == overlay);
  CHECK(df_view_get(drawing_window->result, upper, INK_TOP, &outside) == DF_ABSENT);
  scroll_list(&ui, 1180);
  build();
  CHECK(ui.layout.ink.window == drawing_window);
  CHECK(hit_id(&ui, (ui_point){130, 73}, INK_PRESS) == upper);
  CHECK(fact_int(store, upper, INK_Z, 1) == -1);
  CHECK(ink_remove(&ui.ink, upper));
  CHECK(ink_remove(&ui.ink, overlay));
  scroll_list(&ui, 0);
  build();
  CHECK(!ui.layout.ink.geometry && !ui.layout.ink.window);
  // Input reads live geometry without publishing facts, measuring labels,
  // changing the viewport subscription or waiting for another paint.
  size_t subscriptions = df_store_watch_count(store), labels = text_calls;
  CHECK(df_edit_set(&ui.edit, a, ROW_X, df_real(80)) && ui_save(&ui));
  CHECK(!hit_id(&ui, first, ROW_PRESS) && hit_id(&ui, (ui_point){100, 114}, ROW_PRESS) == a);
  CHECK(df_edit_set(&ui.edit, a, ROW_X, df_real(40)) && ui_save(&ui));
  CHECK(hit_id(&ui, first, ROW_PRESS) == a && text_calls == labels);
  CHECK(ui.layout.window == window && df_store_watch_count(store) == subscriptions);
  CHECK(fact_int(store, a, HIT_HANDLER, -1) == -1);
  // Mutating a target's predicate, height or callback changes arbitration without a paint.
  uint64_t before_pick = df_revision(store);
  ui_point corner = {41, 91};
  CHECK(hit_id(&ui, corner, NO_HANDLER) == a);
  df_edit hit_edit = {0};
  CHECK(df_edit_set(&hit_edit, a, HIT_PREDICATE, df_int(CIRCLE)) && commit_edit(store, &hit_edit));
  CHECK(hit_id(&ui, corner, NO_HANDLER) != a);
  CHECK(df_edit_set(&hit_edit, a, HIT_PREDICATE, df_int(RECTANGLE)) &&
        df_edit_set(&hit_edit, a, HIT_Z, df_int(-1)) && commit_edit(store, &hit_edit));
  CHECK(hit_id(&ui, corner, NO_HANDLER) != a);
  CHECK(df_edit_set(&hit_edit, a, HIT_Z, df_int(3)) &&
        df_edit_set(&hit_edit, a, HIT_HANDLER, df_int(BLOCK_PRESS)) &&
        commit_edit(store, &hit_edit));
  icare_ui_pointer_down(&ui, 7, first, ui.nav.now);
  CHECK(current_gesture(&ui) == BLOCK && current_capture(&ui).id == a &&
        current_capture(&ui).group == BLOCK_PRESS);
  CHECK(fact_int(store, 0, CAPTURE_HANDLER, 0) == BLOCK_PRESS);
  icare_ui_cancel(&ui);
  build();
  CHECK(df_revision(store) == before_pick && hit_at(&ui, first, NO_HANDLER).handler == BLOCK_PRESS);
  CHECK(df_edit_unset(&hit_edit, a, HIT_HANDLER) && df_edit_unset(&hit_edit, a, HIT_Z) &&
        df_edit_unset(&hit_edit, a, HIT_PREDICATE) && commit_edit(store, &hit_edit));
  df_slice owner_fact;
  uint32_t owner_id;
  icare_ui_pointer_down(&ui, 7, first, ui.nav.now);
  CHECK(current_capture(&ui).id == a && ui.pressed_task.id == a && ui.pressed_checkbox &&
        df_store_get(store, 0, CAPTURED_BY, &owner_fact) == DF_OK &&
        df_value_entity(owner_fact, &owner_id) == DF_OK && owner_id == a);
  icare_ui_cancel(&ui);
  CHECK(!current_capture(&ui).id && df_store_get(store, 0, CAPTURED_BY, &owner_fact) == DF_ABSENT &&
        df_store_get(store, 0, CAPTURE_HANDLER, &owner_fact) == DF_ABSENT &&
        df_store_get(store, 0, CAPTURE_HEIGHT, &owner_fact) == DF_ABSENT);
  df_edit_free(&hit_edit);
  CHECK(tap((ui_point){120, 114})->id == a);
  size_t watches = df_store_watch_count(store);
  size_t other_watches = watches - ui.layout.count - (ui.layout.window != NULL);
  bool done;
  CHECK(!tap(first) && task_read(&ui.tasks, a, &done) && done);
  /* Resetting query projections after a failed edit must never repeat the tap. */
  df_edit invalid = {0};
  CHECK(df_edit_set(&invalid, 0, DF_SCOPE_MASK | 1, df_int(1)));
  CHECK(df_edit_apply(store, &invalid) == DF_ERROR);
  df_edit_free(&invalid);
  CHECK(task_read(&ui.tasks, a, &done) && done);
  build();
  char mirror_path[] = "/tmp/icare-glide-XXXXXX";
  CHECK(mkdtemp(mirror_path));
  df_store *mirror =
      df_store_open_scoped(&(df_options){mirror_path, "screen-test", DF_ASYNC, 16u << 20}, &error);
  CHECK(mirror);
  df_watch *mirror_motion =
      watch_attributes(mirror, (uint32_t[]){DF_ATTR_TASK_DRAG}, 1, (df_closure){0});
  CHECK(mirror_motion);
  swipe(second, (ui_point){69, 98});
  CHECK(task_ids(&ui.tasks)->data[0] == b && task_ids(&ui.tasks)->data[1] == a);
  CHECK(ui.reorder.release.id == b && fact_int(store, 0, UI_RELEASE_ID, 0) == b);
  CHECK(ui.reorder.glide && df_store_watch_count(store) == watches + 1);
  double released = fact_real(store, b, GLIDE_START_TIME, -1);
  CHECK(released == ui.nav.now && fact_real(store, b, GLIDE_DURATION, 0) == .24);
  uint64_t synced = replicate(store, mirror, 0);
  task_position start = read_position(mirror_motion->result, DF_ATTR_TASK_DRAG, 50, true);
  CHECK(start.id == b && start.x == 45 && start.y == 26);
  CHECK(df_store_get(mirror, 0, CAPTURE_HANDLER, &owner_fact) == DF_ABSENT);
  CHECK(fact_real(mirror, 0, FRAME_TIME, -1) == -1 &&
        fact_real(mirror, b, GLIDE_START_TIME, -1) == -1);
  build();
  build();
  CHECK(ui.reorder.release.progress > 0 && ui.reorder.release.progress < 1);
  task_hit landing = target_at(target_count() - 1);
  CHECK(landing.id == b && landing.row.x > 40 && landing.row.x < 45 && landing.row.y < 90 &&
        landing.row.y > 76);
  // Skipping frames should immediately sample halfway through the 240 ms ease-out.
  CHECK(df_edit_set(&clock_edit, 0, FRAME_TIME, df_real(released + .12)) &&
        commit_edit(store, &clock_edit));
  synced = replicate(store, mirror, synced);
  task_position halfway = read_position(mirror_motion->result, DF_ATTR_TASK_DRAG, 50, true);
  CHECK(halfway.id == b && halfway.x == 40.625f && halfway.y == 38.25f);
  CHECK(fact_int(mirror, b, DF_ATTR_ORDER, -1) == fact_int(store, b, DF_ATTR_ORDER, -2));
  icare_ui_tick(&ui, released + .25, .001f);
  replicate(store, mirror, synced);
  CHECK(!ui.reorder.glide && df_store_watch_count(store) == watches);
  CHECK(!read_position(mirror_motion->result, DF_ATTR_TASK_DRAG, 50, true).id);
  CHECK(fact_real(store, b, GLIDE_DURATION, -1) == -1);
  df_watch_remove(mirror, &mirror_motion);
  CHECK(df_store_close(mirror, &error) == DF_OK);
  build();
  CHECK(!ui.reorder.release.id && target_at(0).id == b && target_at(0).row.y == 90);
  swipe(first, (ui_point){90, 230});
  CHECK(task_ids(&ui.tasks)->data[0] == a && task_ids(&ui.tasks)->data[1] == b);
  for (int i = 0; i < 16; i++)
    build();
  // Grabbing a gliding task cancels its clock subscription before the next sample.
  swipe(first, (ui_point){106, 116});
  build();
  CHECK(ui.reorder.glide && ui.reorder.release.id == a);
  task_hit pickup = target_at(target_count() - 1);
  ui_point grab = {pickup.row.x + 24, pickup.row.y + 24};
  icare_ui_pointer_down(&ui, 4, grab, ui.nav.now);
  icare_ui_pointer_move(&ui, 4, (ui_point){grab.x + 15, grab.y}, ui.nav.now + .01);
  CHECK(!ui.reorder.glide && current_gesture(&ui) == REORDER &&
        fact_real(store, a, GLIDE_DURATION, -1) == -1);
  icare_ui_cancel(&ui);
  build();
  CHECK(fact_is(store, 0, DF_ATTR_TASK_DRAG, "") && df_store_watch_count(store) == watches);
  icare_ui_pointer_down(&ui, 1, first, 0);
  icare_ui_pointer_move(&ui, 1, (ui_point){90, 680}, .1);
  build();
  CHECK(current_gesture(&ui) == REORDER && ui.reorder.drop_index > 4);
  CHECK(fact_real(store, 0, UI_GAP_CENTER, 0) == ui.reorder.gap_center &&
        ui.reorder.gap_center > 65);
  scroll_list(&ui, 3000);
  build();
  CHECK(ui.layout.pinned == 0 && visible_count() && first_visible() > 0 &&
        layout_position(&ui.layout, 0) == 40);
  CHECK(ui.pressed_task.id == a && df_store_watch_count(store) == watches);
  // Even with the row offscreen the original pointer retains ownership.
  CHECK(current_capture(&ui).id == a && current_capture(&ui).group == ROW_PRESS &&
        !task_target(&ui, a, &(task_hit){0}) &&
        fact_int(store, 0, CAPTURE_HANDLER, 0) == ROW_PRESS &&
        df_store_get(store, 0, CAPTURED_BY, &owner_fact) == DF_OK);
  icare_ui_pointer_move(&ui, 1, (ui_point){110, 410}, .2);
  CHECK(current_gesture(&ui) == REORDER && ui.pressed_task.id == a && current_capture(&ui).id == a);
  icare_ui_cancel(&ui);
  build();
  CHECK(df_store_watch_count(store) == watches && task_ids(&ui.tasks)->data[0] == a);
  scroll_list(&ui, ui.task_scroll.limit);
  build();
  CHECK(target_count() && target_at(target_count() - 1).id == task_adder(&ui.tasks));
  CHECK(target_at(0).index > 150 && text_calls < 15);
  CHECK(df_store_watch_count(store) == watches);
  swipe((ui_point){240, 180}, (ui_point){240, 440});
  CHECK(ui.task_scroll.velocity < 0);
  build();
  CHECK(ui.task_scroll.offset < ui.task_scroll.limit - 260);

  build();
  CHECK(task_adder(&ui.tasks) && ui.layout.count == task_ids(&ui.tasks)->count);
  // Hold the camera between pages. Only the left calendar columns have
  // entered the phone. Their row subscriptions should survive the swipe.
  df_watch *strip = ui.views.visible;
  CHECK(strip && !ui.views.grid && ui.layout.window);
  CHECK(displayed(&ui, TASK_SHEET));
  CHECK(ui.layout.window && target_count());
  double began = ui.nav.now;
  icare_ui_pointer_down(&ui, 1, (ui_point){330, 200}, began);
  icare_ui_pointer_move(&ui, 1, (ui_point){130, 205}, began + .01);
  build();
  CHECK(current_gesture(&ui) == PAGES && ui.nav.position == 1.5f);
  CHECK(fact_real(store, PAGE_BASE + TASKS, PAGE_X, NAN) == 400 &&
        fact_real(store, PAGE_BASE + TASKS, SCREEN_X, NAN) == -200 &&
        fact_real(store, PAGE_BASE + CALENDAR, SCREEN_X, NAN) == 200 &&
        fact_real(store, PAGE_BASE + CALENDAR, SCREEN_Y, NAN) == 0 &&
        isnan(fact_real(store, PAGE_BASE + FRIENDS, SCREEN_X, NAN)));
  CHECK(displayed(&ui, MONTH_GRID) && ui.layout.window);
  CHECK(ui.views.visible == strip && target_count());
  CHECK(!hit_id(&ui, (ui_point){250, 281}, DAY_PRESS));
  CHECK(!hit_id(&ui, (ui_point){250, 281}, ROW_PRESS));
  int visible_day = INT_MIN;
  uint64_t day_watch = 0;
  size_t half = 0;
  for (size_t i = 0; i + 1 < COUNT(ui.previews); i++) {
    task_layout *l = &ui.previews[i].layout;
    if (!l->active)
      continue;
    CHECK(weekday(l->scope) <= 3);
    if (l->window) {
      CHECK(l->window && l->camera.a && l->scope != MAIN_TASKS);
      day_watch = l->window->id;
      visible_day = l->scope;
    }
    ++half;
  }
  CHECK(half && day_watch);
  df_watch *grid = ui.views.grid;
  icare_ui_pointer_up(&ui, 1, began + .03);
  for (int i = 0; i < 40; i++)
    build();
  CHECK(ui.views.grid == grid && !ui.layout.window);
  CHECK(ui.views.visible == strip);
  size_t slot = (unsigned)visible_day % (COUNT(ui.previews) - 1);
  CHECK(ui.previews[slot].layout.window && ui.previews[slot].layout.window->id == day_watch);
  CHECK(ui.nav.position == CALENDAR && fact_int(store, 0, UI_PAGE, -1) == CALENDAR);
  size_t preview_watches = 0;
  for (size_t i = 0; i < COUNT(ui.previews); i++) {
    task_layout *l = &ui.previews[i].layout;
    if (ui.previews[i].query.watch)
      preview_watches += 2 + l->count + (l->window != NULL);
  }
  CHECK(preview_watches && df_store_watch_count(store) == watches + preview_watches);
  size_t cached = renders;
  CHECK(targets > 0);
  build();
  CHECK(renders == cached);
  day_preview *today = &ui.previews[(unsigned)ui.nav.today % (COUNT(ui.previews) - 1)];
  CHECK(today->layout.active && today->today && today->image.texture.view);
  CHECK(small_dates && small_titles);
  CHECK(today->layout.raster_scale == today->scale && today->layout.scale == 1);
  CHECK(today->layout.raster_scale < 1 && ui.layout.raster_scale == ui.screen.scale);
  uint32_t old_view = today->image.texture.view;
  CHECK(planner_title(store, a, "renamed", false));
  build();
  CHECK(renders == ++cached && today->image.texture.view != old_view);
  CHECK(planner_title(store, a, "first", false));
  build();
  CHECK(renders == ++cached);
  bool was_done = fact_bool(store, a, DF_ATTR_DONE);
  CHECK(task_toggle(store, a, "blue"));
  build();
  CHECK(renders == ++cached);
  CHECK(task_toggle(store, a, "blue"));
  build();
  CHECK(renders == ++cached && fact_bool(store, a, DF_ATTR_DONE) == was_done);
  // Color and repeat can change without a title, position or completion edit.
  df_edit patch = {0};
  df_edit_set(&patch, a, DF_ATTR_COLOR, df_string_z("green"));
  CHECK(commit_edit(store, &patch));
  build();
  CHECK(renders == ++cached);
  uint32_t rule = df_edit_create(&patch, store);
  df_edit_set(&patch, rule, DF_ATTR_REPEAT_WEEKDAYS, df_int(5));
  df_edit_set(&patch, a, DF_ATTR_REPEAT_SERIES, df_int(rule));
  CHECK(commit_edit(store, &patch));
  build();
  CHECK(renders == ++cached);
  df_edit_delete(&patch, rule);
  df_edit_unset(&patch, a, DF_ATTR_REPEAT_SERIES);
  CHECK(commit_edit(store, &patch));
  build();
  CHECK(renders == ++cached);
  // Moving a stroke horizontally leaves its Y index unchanged.
  uint32_t stroke_id = 0;
  ui_point mini_points[] = {{10, 75}, {50, 85}};
  CHECK(ink_update(&ui.ink, &stroke_id, ui.nav.today, 0, mini_points, 2));
  build();
  CHECK(renders == ++cached);
  mini_points[0].x += 30;
  CHECK(ink_update(&ui.ink, &stroke_id, ui.nav.today, 0, mini_points, 2));
  build();
  CHECK(renders == ++cached);
  CHECK(ink_remove(&ui.ink, stroke_id));
  build();
  CHECK(renders == ++cached);
  // Even without a GPU surface the same data views can still paint directly.
  reject_target = true;
  today->query.paint_changed = true;
  build();
  CHECK(!today->image.texture.view && today->layout.window && renders == cached);
  reject_target = false;
  build();
  CHECK(today->image.texture.view && renders == ++cached);
  // A small grid scroll reuses the whole paper, even at the clipped edge.
  old_view = today->image.texture.view;
  set_grid_offset(&ui, ui.nav.grid_offset + 3);
  build();
  CHECK(today->image.texture.view == old_view);
  set_grid_offset(&ui, ui.nav.grid_offset - 3);
  build();
  CHECK(today->image.texture.view == old_view);
  // A disjoint jump reuses the grid watch and retires both the old
  // date coordinates and their preview subscriptions.
  float saved_offset = ui.nav.grid_offset;
  int original_day = grid_hit(&ui, (ui_point){164, 281});
  CHECK(original_day != INT_MIN);
  set_grid_offset(&ui, ui.nav.grid_offset + ui.nav.height * 5);
  build();
  CHECK(ui.views.grid == grid && ui.views.visible == strip);
  CHECK(grid_hit(&ui, (ui_point){164, 281}) > original_day + 120);
  CHECK(fact_real(store, CELL_BASE + original_day, CELL_Y, -1) == -1);
  CHECK(df_view_size(ui.views.dates->result) <= 2 * 3 * 31);
  CHECK(fact_real(store, CELL_BASE + original_day, CELL_HEIGHT, -1) == -1);
  CHECK(fact_real(store, CELL_BASE + ui.views.first, CELL_HEIGHT, -1) > 0);
  size_t full_count = 0;
  for (size_t i = 0; i + 1 < COUNT(ui.previews); ++i) {
    task_layout *l = &ui.previews[i].layout;
    if (l->active) {
      CHECK(l->scope >= ui.views.first && l->scope < ui.views.end);
      ++full_count;
    } else
      CHECK(!ui.previews[i].query.watch && !l->window);
  }
  CHECK(full_count > half && targets == full_count);
  set_grid_offset(&ui, saved_offset);
  build();
  CHECK(grid_hit(&ui, (ui_point){164, 281}) == original_day);
  int d = grid_hit(&ui, (ui_point){164, 281});
  CHECK(d != INT_MIN && !target_count());
  CHECK(hit_at(&ui, (ui_point){164, 281}, NO_HANDLER).handler == DAY_PRESS);
  tap((ui_point){164, 281});
  build();
  CHECK(fact_bool(store, 0, UI_DAY_OPEN) && fact_int(store, 0, UI_DAY, 0) == d);
  CHECK(hit_at(&ui, (ui_point){164, 281}, NO_HANDLER).handler == BLOCK_PRESS);
  CHECK(ui.nav.progress > 0 && ui.nav.progress < 1 &&
        fact_real(store, 0, UI_DAY_PROGRESS, 0) == ui.nav.progress);
  for (int i = 0; i < 40; i++)
    build();
  CHECK(ui.nav.day == d && current_day(&ui) == d && ui.nav.progress == 1);
  CHECK(targets && !ui.views.grid && !displayed(&ui, MONTH_GRID) && ui.layout.window);
  CHECK(displayed(&ui, OPEN_DAY) && !displayed(&ui, TASK_SHEET));
  size_t retained_watches = 0;
  for (size_t i = 0; i + 1 < COUNT(ui.previews); i++) {
    task_layout *l = &ui.previews[i].layout;
    CHECK(!l->active);
    if (ui.previews[i].query.watch)
      retained_watches += 2 + l->count + (l->window != NULL);
  }
  CHECK(df_store_watch_count(store) ==
        other_watches + ui.layout.count + (ui.layout.window != NULL) + retained_watches);
  icare_ui_pointer_down(&ui, 1, (ui_point){190, 190}, 1);
  icare_ui_pointer_move(&ui, 1, (ui_point){195, 255}, 1.1);
  build();
  CHECK(current_gesture(&ui) == PULL && ui.nav.progress < 1 && ui.nav.day_open && !ui.nav.closing);
  CHECK(ui.views.grid && ui.layout.window);
  CHECK(fact_real(store, 0, UI_PULL_RADIUS, 0) > 0);
  icare_ui_pointer_up(&ui, 1, 1.3);
  for (int i = 0; i < 28; i++)
    build();
  CHECK(ui.nav.progress == 1 && ui.nav.pull == 0 && ui.nav.day_open);
  set_list_offset(&ui, 77);
  swipe((ui_point){210, 240}, (ui_point){10, 245});
  CHECK(day_offset(&ui, d) == 77 && day_offset(&ui, d + 1) == 0);
  for (int i = 0; i < 40; i++)
    build();
  CHECK(current_day(&ui) == d + 1);
  if (ui.nav.day != ui.nav.today) {
    int direction = ui.nav.arrow_direction;
    CHECK(ui.nav.arrow_opacity == 1 && direction == (ui.nav.day < ui.nav.today ? 1 : 3));
    ui_point arrow = {200, 668};
    CHECK((ui.views.displayed[TODAY_ARROW].a || ui.views.displayed[TODAY_ARROW].b) &&
          hit_at(&ui, arrow, NO_HANDLER).renderer == TODAY_ARROW);
    tap(arrow);
    build();
    CHECK(!hit_id(&ui, arrow, TODAY_PRESS));
    CHECK(ui.nav.arrow_direction == direction && ui.nav.arrow_opacity > 0 &&
          ui.nav.arrow_opacity < 1);
    for (int i = 0; i < 35; i++)
      build();
    CHECK(ui.nav.arrow_opacity == 0 && current_day(&ui) == ui.nav.today);
    CHECK(!ui.views.displayed[TODAY_ARROW].a && !ui.views.displayed[TODAY_ARROW].b);
  }
  // A same-slot drag in a calendar day never changes the published list.
  scroll_list(&ui, 0);
  build();
  CHECK(target_count());
  ui_point box = {target_at(0).row.x + 24, target_at(0).row.y + 24};
  uint64_t local_rev = df_revision(store);
  swipe(box, (ui_point){box.x + 35, box.y});
  build();
  build();
  CHECK(ui.reorder.glide &&
        read_position(ui.reorder.day_position->result, DAY_DRAG, 50, false).id &&
        fact_is(store, 0, DF_ATTR_TASK_DRAG, ""));
  for (int i = 0; i < 16; i++)
    build();
  CHECK(!ui.reorder.glide && df_revision(store) == local_rev && fact_is(store, 0, DAY_DRAG, ""));
  swipe((ui_point){182, 180}, (ui_point){182, 429});
  for (int i = 0; i < 40; i++)
    build();
  CHECK(!ui.nav.day && ui.tasks.scope == MAIN_TASKS);
  nav_page(&ui, TASKS);
  for (int i = 0; i < 40; i++)
    build();
  scroll_list(&ui, 0);
  build();
  icare_ui_pointer_down(&ui, 1, (ui_point){133, 115}, .1);
  icare_ui_tick(&ui, .6, .05);
  icare_ui_pointer_up(&ui, 1, .61);
  for (int i = 0; i < 16; i++)
    build();
  CHECK(ui.menu.id == a && fact_int(store, 0, UI_MENU_TASK, -1) == a);
  CHECK(displayed(&ui, TASK_ACTIONS) &&
        hit_at(&ui, (ui_point){257, 150}, NO_HANDLER).renderer == TASK_ACTIONS);
  // Actions keep their own interaction, even when placed before the rows
  // in paint order and when the rows decline all touches.
  uint32_t sheet = PAGE_BASE + TASKS;
  uint32_t actions = renderer_id(sheet, TASK_ACTIONS);
  df_edit layers = {0};
  CHECK(df_edit_set(&layers, actions, UI_PAINT_Z, df_int(-2)) &&
        df_edit_set(&layers, sheet, UI_HIT, df_bool(false)) && commit_edit(store, &layers));
  build();
  CHECK(ui.views.hits[0] == TASK_ACTIONS && !target_count());
  CHECK(hit_at(&ui, (ui_point){257, 150}, NO_HANDLER).renderer == TASK_ACTIONS);
  CHECK(df_edit_unset(&layers, sheet, UI_CAMERA) && commit_edit(store, &layers));
  build();
  CHECK(!displayed(&ui, TASK_SHEET) && !ui.layout.window &&
        hit_at(&ui, (ui_point){257, 150}, NO_HANDLER).renderer == TASK_ACTIONS);
  CHECK(df_edit_set(&layers, sheet, UI_CAMERA, df_entity(sheet)) &&
        df_edit_set(&layers, actions, UI_PAINT_Z, df_int(1)) &&
        df_edit_set(&layers, sheet, UI_HIT, df_bool(true)) && commit_edit(store, &layers));
  build();
  tap((ui_point){257, 150});
  for (int i = 0; i < 18; i++)
    build();
  CHECK(ui.menu.weekdays && ui.layout.extra > 54);
  CHECK(fact_real(store, b, ROW_Y, -1) + ui.layout.extra == layout_position(&ui.layout, 1));
  scroll_list(&ui, 24);
  build();
  CHECK(hit_at(&ui, (ui_point){257, 120}, NO_HANDLER).renderer == TASK_ACTIONS);
  CHECK(!hit_id(&ui, (ui_point){257, 230}, MENU_PRESS));
  scroll_list(&ui, 0);
  build();
  check_positions(&ui.layout);
  icare_ui_pointer_down(&ui, 1, (ui_point){53, 204}, 1);
  icare_ui_pointer_move(&ui, 1, (ui_point){275, 204}, 1.11);
  CHECK(ui.menu.mask == 127);
  icare_ui_pointer_move(&ui, 1, (ui_point){90, 204}, 1.22);
  CHECK(ui.menu.mask == 65); // Sunday and Monday
  icare_ui_pointer_up(&ui, 1, 1.3);
  CHECK(task_mask(store, a) == 65);
  menu_hide(&ui);
  build();
  unsigned before_hold = impacts;
  CHECK(displayed(&ui, TASK_ACTIONS) && !hit_id(&ui, (ui_point){257, 150}, MENU_PRESS));
  CHECK(!tap(ui.cursor) && ui.palette && fact_bool(store, 0, UI_PALETTE));
  build();
  CHECK(ui.tools.reveal > 0 && ui.tools.reveal < 1 && ui.tools.pad > 0);
  for (int i = 0; i < 18; i++)
    build();
  CHECK(fact_real(store, 0, UI_PICKER_REVEAL, -1) == 1);
  CHECK(!displayed(&ui, TASK_ACTIONS) &&
        hit_at(&ui, (ui_point){12, 12}, NO_HANDLER).renderer == TOOL_PICKER);
  tap((ui_point){ui.cursor.x, ui.cursor.y + 44});
  CHECK(ui.color == 1 && selections == 1);
  swipe(ui.cursor, (ui_point){ui.cursor.x - 60, ui.cursor.y});
  CHECK(ui.color == ERASER && selections == 2);
  swipe(ui.cursor, (ui_point){ui.cursor.x, ui.cursor.y + 60});
  CHECK(ui.color == ERASER && selections == 2 && !ui.tools.travel);
  swipe(ui.cursor, (ui_point){ui.cursor.x + 60, ui.cursor.y});
  CHECK(ui.color == 1 && selections == 3);
  tap(ui.cursor);
  CHECK(!ui.palette);
  icare_ui_pointer_down(&ui, 1, ui.cursor, 1);
  icare_ui_tick(&ui, 1.31, .01f);
  CHECK(current_gesture(&ui) == TOOL && impacts == before_hold);
  icare_ui_tick(&ui, 1.4, .01f);
  CHECK(impacts == before_hold + 1);
  CHECK(current_gesture(&ui) == DRAW && fact_int(store, 0, UI_GESTURE, -1) == DRAW);
  icare_ui_pointer_move(&ui, 1, (ui_point){160, 220}, 1.5);
  icare_ui_tick(&ui, 1.55, .01f);
  icare_ui_pointer_up(&ui, 1, 1.6);
  build();
  CHECK(impacts == before_hold + 1);
  CHECK(ui.ink.line_count == 1 && ui.ink.lines[0].count == 2 &&
        ui.ink.lines[0].color == tool_colors[1]);
  // The editor takes focus while the finger is still held. Native keyboard
  // events can consume the real finger-up, so a new gesture must work without it.
  set_ui(&ui, COLOR, TYPE);
  set_ui(&ui, TYPEFACE, TYPE);
  build();
  icare_ui_pointer_down(&ui, 1, ui.cursor, 2);
  icare_ui_tick(&ui, 2.4, .01f);
  // A slow stroke write can use the frame budget before editor callbacks run.
  if (!ui.budget.remaining_us)
    icare_ui_tick(&ui, 2.41, .01f);
  CHECK(ui.request_edit && ui.input == INK_INPUT && ui.tools.id);
  CHECK(impacts == before_hold + 2);
  CHECK(!ui.finger.active && !fact_bool(store, 0, UI_POINTER_ACTIVE) &&
        current_gesture(&ui) == IDLE);
  uint32_t new_text_id = ui.tools.id;
  set_ui(&ui, REQUEST_EDIT, false);
  set_ui(&ui, SELECTED_INK, 0);
  CHECK(ink_remove(&ui.ink, new_text_id));
  set_ui(&ui, COLOR, 1);
  ui.bottom_inset = 34;
  build();
  ui_point tool_before = ui.cursor;
  swipe(tool_before, (ui_point){175, 4});
  build();
  CHECK(ui.cursor.y < 10);
  icare_ui_pointer_down(&ui, 2, ui.cursor, 3);
  CHECK(current_gesture(&ui) == TOOL && ui.finger.active);
  icare_ui_pointer_move(&ui, 2, (ui_point){175, 729}, 3.1);
  icare_ui_pointer_up(&ui, 2, 3.3);
  build();
  CHECK(ui.cursor.y == 729);
  CHECK(impacts == before_hold + 2);
  icare_ui_pointer_down(&ui, 3, ui.cursor, 4);
  CHECK(current_gesture(&ui) == TOOL && ui.finger.active);
  icare_ui_cancel(&ui);
  set_cursor(&ui, tool_before);
  ui.bottom_inset = 0;
  build();
  // A 1.5x drawing rotated by atan2(3,4). A tap at local (6,8)
  // maps to (0,15) from its origin, even on a scrolled page.
  ui_point points[] = {{120, 240}, {144, 258}, {102, 264}};
  uint32_t text_id = 0;
  CHECK(ink_update(&ui.ink, &text_id, current_day(&ui), TYPE, points, 3));
  df_edit_set(&ui.edit, text_id, DF_ATTR_TITLE, df_string_z("Rotate me"));
  CHECK(ui_save(&ui));
  build();
  ui_point origin = ui_global(ink_canvas(&ui), points[0]);
  CHECK(!tap((ui_point){origin.x, origin.y + 15}));
  CHECK(ui.request_edit && ui.input == INK_INPUT && ui.tools.id == text_id && ui.input_place);
  CHECK(hit_at(&ui, (ui_point){origin.x, origin.y + 15}, INK_PRESS).predicate == INK_PATH);
  CHECK(fabsf(ui.input_rect.y - origin.y) < .001f && ui.input_rect.w == 240);
  CHECK(fabs(fact_real(store, 0, UI_INPUT_AXIS_X, 0) - 1.2f) < .001f &&
        fabs(fact_real(store, 0, UI_INPUT_AXIS_Y, 0) - .9f) < .001f);
  CHECK(fabsf(ui.input_tap.x - 6) < .001f && fabsf(ui.input_tap.y - 8) < .001f);
  set_ui(&ui, INPUT_CONTENT_WIDTH, 100);
  set_ui(&ui, EDIT_HEIGHT, 30);
  CHECK(state_apply(&ui));
  CHECK(fabsf(ink_editor_y(&ui, 300, 50, 400) - 274) < .001f);
  set_ui(&ui, INPUT_AXIS_X, -1.2f);
  set_ui(&ui, INPUT_AXIS_Y, -.9f);
  CHECK(state_apply(&ui));
  CHECK(fabsf(ink_editor_y(&ui, 100, 50, 400) - 176) < .001f);
  set_ui(&ui, REQUEST_EDIT, false);
  set_ui(&ui, SELECTED_INK, 0);
  CHECK(ink_remove(&ui.ink, text_id));
  build();
  // Mirror a friend from an isolated, local store with a different screen width.
  char peer_path[] = "/tmp/icare-peer-XXXXXX";
  CHECK(mkdtemp(peer_path));
  const char *owner = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
  home_add(&ui, owner, "Alex");
  CHECK(ui.home.count == 1);
  contact *f = ui.home.items;
  f->store = df_store_open_scoped(&(df_options){peer_path, owner, DF_ASYNC, 16u << 20}, &error);
  CHECK(f->store && planner_start(f->store, date_today(), 360, 36));
  uint32_t shared = task_add(f->store, date_today(), "shared task");
  task_query peer = {0};
  bool changed = false;
  CHECK(watch_tasks(&peer, f->store, MAIN_TASKS, &changed));
  CHECK(shared && planner_title(f->store, task_adder(&peer), "typing", false));
  unwatch_tasks(&peer, f->store);
  df_edit profile = {0};
  ui.dirty = false;
  CHECK(df_edit_set(&profile, f->id, DF_ATTR_ASSET, df_string_z("square:red")) &&
        commit_edit(store, &profile) && ui.dirty);
  nav_page(&ui, FRIENDS);
  for (int i = 0; i < 40; i++)
    build();
  swipe((ui_point){40, 100}, (ui_point){42, 280});
  for (int i = 0; i < 20; i++)
    build();
  CHECK(ui.home.invite && ui.home.scroll == 0 && ui.home.reveal == 1);
  CHECK(displayed(&ui, INVITATION) && !ui.views.displayed[TOOL_PICKER].a &&
        hit_at(&ui, (ui_point){150, 295}, NO_HANDLER).renderer == FRIEND_PANEL);
  swipe((ui_point){240, 210}, (ui_point){240, 65});
  for (int i = 0; i < 20; i++)
    build();
  CHECK(!ui.home.invite && !ui.home.reveal);
  CHECK(!displayed(&ui, INVITATION));
  icare_ui_pointer_down(&ui, 1, (ui_point){150, 295}, 1);
  icare_ui_tick(&ui, 1.5, .016f);
  icare_ui_pointer_up(&ui, 1, 1.52);
  for (int i = 0; i < 18; i++)
    build();
  CHECK(ui.home.editing == 0 && ui.home.edit_progress == 1);
  CHECK(displayed(&ui, ICON_PICKER));
  CHECK(!hit_id(&ui, (ui_point){150, 295}, CONTACT_PRESS));
  tap((ui_point){246, 295});
  for (int i = 0; i < 20; i++)
    build();
  CHECK(fact_is(store, f->id, DF_ATTR_ASSET, "heart.gif"));
  bool sprite = false;
  for (size_t j = 0; j < ui.scene.length; j++) {
    ui_batch batch = ui.scene.batches[j];
    if (batch.texture != 42)
      continue;
    for (size_t k = 0; k < batch.count; k += 6) {
      ui_vertex v = ui.scene.vertices[batch.first + k];
      CHECK(isfinite(v.x) && isfinite(v.y) && fabsf(v.x) < 500 && fabsf(v.y) < 800);
      if (fabsf(v.x - 110) < .1f && fabsf(v.y - 255) < .1f)
        sprite = true;
    }
  }
  CHECK(sprite);
  tap((ui_point){150, 295});
  for (int i = 0; i < 20; i++)
    build();
  CHECK(ui.home.editing == -1);
  CHECK(!displayed(&ui, ICON_PICKER));
  CHECK(!tap((ui_point){150, 295}) && ui.home.active == 0);
  // Cached rows and the animated friend icon work before network attachment.
  CHECK(!f->channel);
  uint64_t peer_rev = df_revision(f->store);
  build();
  CHECK(df_revision(f->store) == peer_rev && fact_real(f->store, shared, ROW_WIDTH, 0) == 260);
  CHECK(target_count() == 1 && target_at(0).id == shared);
  CHECK(displayed(&ui, FRIEND_PANEL) && displayed(&ui, FRIEND_ROWS) && target_at(0).id == shared);
  CHECK(displayed(&ui, FRIEND_TOOL) && !ui.views.displayed[TOOL_PICKER].a &&
        !hit_id(&ui, ui.cursor, TOOL_PRESS));
  ui.dirty = false;
  df_edit drag = {0};
  df_edit_set(&drag, 0, DF_ATTR_TASK_DRAG, df_string_z("{}"));
  CHECK(commit_edit(f->store, &drag) && ui.dirty);
  CHECK(fact_real(store, 0, UI_FRIEND_TRANSITION, 0) > 0 && ui.home.transition < 1);
  for (int i = 0; i < 20; i++)
    build();
  double icon_frame = ui.home.next_icon_frame;
  ui.dirty = false;
  icare_ui_tick(&ui, icon_frame + .01, 1.f / 60);
  CHECK(ui.dirty && ui.home.next_icon_frame > icon_frame && ui.home.active == 0);
  build();
  ui_rect heart = target_at(0).row;
  CHECK(heart.x > 300 && heart.w == 44 && heart.h == 44);
  tap((ui_point){heart.x + 10, heart.y + 10});
  df_entities likes = {0};
  CHECK(match_kind(store, "preference", &likes) && likes.count == 1);
  CHECK(fact_bool(store, likes.data[0], DF_ATTR_LIKED) &&
        fact_is(store, likes.data[0], DF_ATTR_OWNER, owner));
  df_entities_free(&likes);
  build();
  CHECK(ui.home.heart_task == shared && ui.home.heart_progress > 0 && ui.home.heart_progress < 1);
  CHECK(fact_int(store, 0, UI_HEART_TASK, 0) == shared);
  char motion[192];
  for (int sample = 0; sample < 2; sample++) {
    snprintf(motion, sizeof(motion), "{\"task\":%u,\"x\":%d,\"y\":%d,\"time\":%lld}", shared,
             40 + sample * 90, 76 + sample * 80, (long long)time(NULL) * 1000);
    df_edit motion_edit = {0};
    CHECK(df_edit_set(&motion_edit, 0, DF_ATTR_TASK_DRAG, df_string_z(motion)) &&
          commit_edit(f->store, &motion_edit));
    build();
  }
  CHECK(ui.home.moving == shared && ui.home.drag_x > 40 && ui.home.drag_x < 130 &&
        ui.home.drag_y > 40 && ui.home.drag_y < 120 && ui.home.drag_gap > 0 && ui.animate);
  CHECK(fact_real(store, 0, UI_REMOTE_DRAG_Y, 0) == ui.home.drag_y);
  df_edit stop = {0};
  CHECK(df_edit_set(&stop, 0, DF_ATTR_TASK_DRAG, df_string_z("")) && commit_edit(f->store, &stop));
  build();
  CHECK(!ui.home.moving && target_count());
  for (int i = 0; i < 80; i++)
    CHECK(task_add(f->store, date_today(), "friend row"));
  build();
  set_friend_offset(&ui, ui.home.limit);
  build();
  CHECK(target_count() && target_at(0).index > 60 && text_calls < 28);
  CHECK(!ink_remove(&ui.home.ink, shared));
  tap((ui_point){181, 299});
  CHECK(ui.home.closing && fact_bool(store, 0, UI_FRIEND_CLOSING));
  for (int i = 0; i < 20; i++)
    build();
  CHECK(ui.home.active == -1 && fact_int(store, 0, UI_ACTIVE_FRIEND, -2) == -1);
  CHECK(!displayed(&ui, FRIEND_TOOL) && ui.views.displayed[TOOL_PICKER].a);
  build();
  CHECK(!df_store_watch_count(f->store));
  uint64_t resting = df_revision(store);
  swipe((ui_point){150, 295}, (ui_point){205, 295});
  CHECK(fact_real(store, f->id, ICON_X, 0) == 205 && fact_real(store, f->id, DF_ATTR_X, 0) == 150);
  build();
  CHECK(contact_position(&ui, 0).x > 205 && df_revision(store) == resting);
  for (int i = 0; i < 180 && df_view_size(ui.home.motion->result); i++)
    build();
  CHECK(!df_view_size(ui.home.motion->result) && df_revision(store) == resting + 1);
  CHECK(fact_real(store, f->id, DF_ATTR_X, 0) > 205 && fact_real(store, f->id, DF_ATTR_X, 0) < 311);
  const char *neighbor = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
  home_add(&ui, neighbor, "Sam");
  CHECK(ui.home.count == 2);
  f = ui.home.items;
  build();
  for (int i = 0; i < 180 && df_view_size(ui.home.motion->result); i++)
    build();
  ui_point one = contact_position(&ui, 0), two = contact_position(&ui, 1);
  CHECK(!df_view_size(ui.home.motion->result) && hypotf(one.x - two.x, one.y - two.y) > 120);
  // Two overlapping icons, with Y order opposite to their paint order.
  uint32_t sam = ui.home.items[1].id;
  CHECK(df_edit_set(&ui.edit, f->id, DF_ATTR_X, df_real(150)) &&
        df_edit_set(&ui.edit, f->id, DF_ATTR_Y, df_real(320)) &&
        df_edit_set(&ui.edit, sam, DF_ATTR_X, df_real(150)) &&
        df_edit_set(&ui.edit, sam, DF_ATTR_Y, df_real(310)) && ui_save(&ui));
  build();
  df_watch *icons = ui.home.icons;
  CHECK(icons && hit_id(&ui, (ui_point){150, 295}, CONTACT_PRESS) == sam);
  CHECK(df_edit_set(&ui.edit, sam, ICON_Z, df_int(-1)) && ui_save(&ui));
  build();
  CHECK(hit_id(&ui, (ui_point){150, 295}, CONTACT_PRESS) == f->id);
  CHECK(df_edit_set(&ui.edit, sam, DF_ATTR_Y, df_real(1320)) && ui_save(&ui));
  build();
  CHECK(df_view_get(icons->result, sam, ICON_TOP, &outside) == DF_ABSENT);
  CHECK(hit_id(&ui, (ui_point){150, 295}, CONTACT_PRESS) == f->id && ui.home.canvas_limit > 600);
  set_home_scroll(&ui, 690);
  build();
  CHECK(ui.home.icons == icons &&
        df_view_get(icons->result, f->id, ICON_TOP, &outside) == DF_ABSENT);
  CHECK(hit_id(&ui, (ui_point){150, 605}, CONTACT_PRESS) == sam);
  set_home_scroll(&ui, 0);
  df_edit remove_friend = {0};
  CHECK(df_edit_delete(&remove_friend, ui.home.items[1].id));
  CHECK(df_edit_delete(&remove_friend, f->id) && commit_edit(store, &remove_friend));
  CHECK(ui.home.count == 0);
  char legacy_file[512];
  snprintf(legacy_file, sizeof(legacy_file), "%s/navigation", path);
  FILE *old = fopen(legacy_file, "w");
  CHECK(old && fprintf(old, "1 -2147483648 56 18 190 370\nAlex\n\n\n") > 0);
  CHECK(!fclose(old));
  uint64_t before_restore = df_revision(store);
  nav_load(&ui, path);
  CHECK(ui.cursor.x == 190 && ui.task_scroll.offset == 18 && !strcmp(ui.home.name, "Alex"));
  CHECK(fact_int(store, 0, SAVED_PAGE, -1) == TASKS && fact_is(store, 0, INVITE_NAME, "Alex"));
  set_ui(&ui, CURSOR_X, 231);
  CHECK(state_apply(&ui));
  CHECK(nav_save(&ui) && df_revision(store) == before_restore);
  CHECK(!unlink(legacy_file));
  icare_ui_close(&ui);
  CHECK(!df_store_watch_count(store));
  CHECK(df_store_close(store, &error) == DF_OK);
  store = df_store_open_scoped(&opts, &error);
  ui = (icare_ui){0};
  df_slice expired;
  CHECK(store && df_store_get(store, 0, UI_POINTER_PHASE, &expired) == DF_ABSENT);
  CHECK(df_store_get(store, 0, UI_GESTURE, &expired) == DF_ABSENT);
  CHECK(day_offset(&(icare_ui){.store = store}, d) == 0);
  CHECK(icare_ui_open(&ui, store, 400, 50));
  ui.page.clip = (ui_rect){0, 50, 400, 650};
  nav_init(&ui);
  nav_load(&ui, path);
  CHECK(ui.cursor.x == 231 && ui.cursor.y == 370 && ui.task_scroll.offset == 18 &&
        ui.nav.grid_offset == 56 && !strcmp(ui.home.name, "Alex") && !ui.finger.active);
  CHECK(ink_refresh(&ui.ink) && ui.ink.line_count == 1 && task_ids(&ui.tasks)->data[0] == a);
  df_slice value;
  CHECK(df_store_get(store, 0, SCREEN_SCROLL, &value) == DF_ABSENT);
  CHECK(fact_real(store, 0, SCREEN_WIDTH, 0) == 400 &&
        fact_real(store, long_id, ROW_HEIGHT, 0) == 92);
  set_list_offset(&ui, 2000);
  build();
  CHECK(visible_count() && first_visible() > 2 && ui.layout.rows[2].height == 92);
  CHECK(screen_update(&ui, 300, 650, 2, 50) && ui.dirty);
  CHECK(icare_ui_build(&ui, (editor_rect){0, 100, 600, 1300}, 2, false));
  CHECK(visible_count() && first_visible() > 2 && ui.layout.rows[2].height == 50 &&
        fact_real(store, a, ROW_WIDTH, 0) == 244);
  set_list_offset(&ui, 0);
  build();
  CHECK(ui.layout.rows[2].height == 92);
  set_list_offset(&ui, 2000);
  CHECK(planner_title(store, long_id, "short", false));
  build();
  CHECK(visible_count() && first_visible() > 2 && ui.layout.rows[2].height == 50);
  check_positions(&ui.layout);
  CHECK(planner_title(store, a, "one", false) && planner_title(store, a, "two", false));
  build();
  CHECK(ui.layout.edited == 0);
  CHECK(planner_title(store, a, "first", false) && planner_title(store, b, "second!", false));
  build();
  CHECK(ui.layout.edited == ui.layout.count);
  /* Changes at different distances above the visible window. */
  size_t indices[] = {0, 1, 2, 3, 7, 8, 31, 62, 63, 64, 127, 129, 162};
  for (size_t j = 0; j < COUNT(indices); j++) {
    size_t i = indices[j];
    uint32_t id = ui.layout.rows[i].id;
    CHECK(planner_title(store, id, "a task long enough to wrap", false));
    build();
    CHECK(ui.layout.edited == i && ui.layout.rows[i].height == 92);
    check_positions(&ui.layout);
  }
  /* Reorder while neighboring positions are changing. */
  step_us = 1000;
  CHECK(planner_title(store, b, "short", false));
  build();
  CHECK(ui.dirty);
  CHECK(task_move(store, &ui.tasks, a, 150));
  step_us = 0;
  build();
  CHECK(ui.layout.rows[150].id == a && ui.layout.rows[150].height == 92);
  while (ui.layout.pending) {
    CHECK(ui.dirty);
    build();
  }
  CHECK(fact_real(store, a, ROW_Y, -1) == layout_position(&ui.layout, 150));
  check_positions(&ui.layout);
  /* Gaps and duplicate order values use the ID tie-breaker. */
  df_edit sparse = {0};
  CHECK(df_edit_set(&sparse, a, DF_ATTR_ORDER, df_int(2000)) &&
        df_edit_set(&sparse, b, DF_ATTR_ORDER, df_int(2000)) && commit_edit(store, &sparse));
  build();
  CHECK(planner_title(store, b, "shorter", false));
  build();
  CHECK(ui.layout.edited < ui.layout.count && ui.layout.rows[ui.layout.edited].id == b &&
        ui.layout.rows[ui.layout.edited].height == 50);
  check_positions(&ui.layout);
  /* Deleting a middle row should release one anchor and retarget its successor. */
  size_t subscribed = df_store_watch_count(store);
  uint32_t removed = ui.layout.rows[15].id;
  df_edit deletion = {0};
  CHECK(df_edit_delete(&deletion, removed) && commit_edit(store, &deletion));
  build();
  CHECK(!ui.dirty && df_store_watch_count(store) + 1 == subscribed);
  check_positions(&ui.layout);
  /* Resume a calendar page and preserve the independent main-list offset. */
  nav_page(&ui, CALENDAR);
  set_list_offset(&ui, 132);
  CHECK(state_apply(&ui));
  nav_open(&ui, d);
  set_list_offset(&ui, 53);
  CHECK(nav_save(&ui));
  icare_ui_close(&ui);
  CHECK(df_store_close(store, &error) == DF_OK);
  store = df_store_open_scoped(&opts, &error);
  ui = (icare_ui){0};
  CHECK(store && icare_ui_open(&ui, store, 400, 50));
  ui.page.clip = (ui_rect){0, 50, 400, 650};
  nav_init(&ui);
  nav_load(&ui, path);
  CHECK(ui.nav.index == CALENDAR && ui.nav.day_open && current_day(&ui) == d);
  CHECK(ui.nav.main_offset == 132 && ui.task_scroll.offset == 53);
  CHECK(fact_int(store, 0, UI_DAY, -1) == d && fact_bool(store, 0, UI_DAY_OPEN));
  icare_ui_close(&ui);
  test_calendar_ahead(store);
  CHECK(df_store_close(store, &error) == DF_OK);
  const char *names[] = {"data.mdb", "lock.mdb", "datafriend.owner"};
  for (size_t i = 0; i < COUNT(names); i++) {
    char file[256];
    snprintf(file, sizeof(file), "%s/%s", path, names[i]);
    unlink(file);
    snprintf(file, sizeof(file), "%s/%s", peer_path, names[i]);
    unlink(file);
    snprintf(file, sizeof(file), "%s/%s", mirror_path, names[i]);
    unlink(file);
  }
  rmdir(path);
  rmdir(peer_path);
  rmdir(mirror_path);
  return 0;
}
