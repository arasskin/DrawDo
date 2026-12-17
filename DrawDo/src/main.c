#define _POSIX_C_SOURCE 200809L
#include <time.h>
#include "icare_ui.h"
#include "platform.h"
#include "present.h"
#include "loop.h"
#include "datafriend/network.h"
#include "text_buffers/native.h"
#include "sokol/sokol_app.h"
#include "sokol/sokol_gfx.h"
#include "sokol/sokol_glue.h"
#include "sokol/sokol_log.h"
/* One owner thread orchestrates the database, native mailboxes and cached scene. */
static struct {
  icare_ui ui;
  presentation replacement;
  df_store *store;
  df_network *network;
  void *identity;
  editor_session editor;
  const char *directory;
  double next_check;
  bool ready, foreground, graphics;
} app;
uint64_t layout_now_us(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (uint64_t)t.tv_sec * 1000000 + t.tv_nsec / 1000;
}
static double now(void) { return layout_now_us() * 1e-6; }
static void fail(const char *message) {
  app.ready = false;
  loop_watch((df_network_watch){-1, 0, UINT64_MAX});
  platform_error(message);
}
static float measure_ink_input(icare_ui *ui, const char *text, bool dekko) {
  ui_label label = {0};
  if (*text)
    ui_text_face(&label, text, 20, ui->scale, ui->input_rect.w, ui->page.clip.h, dekko);
  set_ui(ui, INPUT_CONTENT_WIDTH, label.content_width + 2);
  return fmaxf(30, label.h + 2);
}
static void update_text(const char *text, bool submit) {
  icare_ui *ui = &app.ui;
  uint32_t id = app.ui.edit_id;
  if (ui->input == TASK_INPUT) {
    if (task_is_adder(&ui->tasks, id) && submit) {
      if (!task_add(ui->store, current_day(ui), text))
        planner_title(ui->store, id, "", false);
    } else
      planner_title(ui->store, id, text, submit);
  } else if (ui->input == INK_INPUT) {
    if (!*text && submit)
      ink_remove(&ui->ink, id);
    else {
      df_edit_set(&ui->edit, id, DF_ATTR_TITLE, df_string_z(text));
      ui_save(ui);
    }
    if (submit)
      set_ui(ui, SELECTED_INK, 0);
    else
      set_ui(ui, EDIT_HEIGHT, measure_ink_input(ui, text, app.editor.options.font_name != NULL));
  } else
    home_submit(ui, text);
  ui->dirty = true;
}
static void submitted(void *context, const char *text) {
  (void)context;
  update_text(text, true);
}
static void poll_editor(void) {
  editor_session *e = &app.editor;
  bool active = e->active;
  editor_poll(e);
  if (active && !(e->events & (EDITOR_SUBMITTED | EDITOR_ERROR)) && !e->buffer.composing &&
      (e->events & (EDITOR_TEXT | EDITOR_CANCELLED)))
    update_text(ct_bytes_string(&e->buffer.bytes), !e->active);
}
static void finish_editor(void) {
  editor_session *e = &app.editor;
  poll_editor();
  if (e->active)
    update_text(ct_bytes_string(&e->buffer.bytes), true);
  editor_cancel(e);
  app.ui.dirty = true;
}
static void edit_extra(void) {
  icare_ui *ui = &app.ui;
  if (!ui->request_edit)
    return;
  set_ui(ui, REQUEST_EDIT, false);
  ui_rect r = ui->input_rect;
  float k = ui->scale;
  const char *color = NULL;
  const char *value = ui->home.name;
  bool ink = ui->input == INK_INPUT;
  if (ink) {
    set_ui(&app.ui, EDIT_ID, ui->tools.id);
    value = df_store_text_z(app.store, ui->tools.id, DF_ATTR_TITLE);
    if (!value)
      return;
    color = df_store_text_z(app.store, ui->tools.id, DF_ATTR_COLOR);
  } else if (ui->input == FRIEND_INPUT) {
    if (ui->home.editing < 0)
      return;
    value = df_store_text_z(ui->store, ui->home.items[ui->home.editing].id, DF_ATTR_NAME);
    if (!value)
      value = "";
  }
  bool dekko = ink && tool_number(color) == TYPE;
  if (ink) {
    r.h = measure_ink_input(ui, value, dekko);
    r.w = floorf(r.w * k) / k;
  }
  editor_options options = {.bounds = {r.x * k, r.y * k, r.w * k, r.h * k},
                            .font_pixels = (ink                         ? 20
                                            : ui->input == FRIEND_INPUT ? 19
                                                                        : 18) *
                                           k,
                            .foreground = 0x000000ff,
                            .background = ink ? 0 : 0xffffffff,
                            .axis_x = ink ? ui->input_axis.x : 0,
                            .axis_y = ink ? ui->input_axis.y : 0,
                            .place_at_point = ink && ui->input_place,
                            .point_x = ink ? ui->input_tap.x * k : 0,
                            .point_y = ink ? ui->input_tap.y * k : 0,
                            .multiline = ink,
                            .submit_on_return = true,
                            .font_name = dekko ? "Dekko" : NULL,
                            .label = ink                         ? "Drawing text"
                                     : ui->input == FRIEND_INPUT ? "Friend name"
                                                                 : "Your name"};
  set_ui(&app.ui, EDIT_TOP,
         r.y + ui_local(ink_canvas(ui), (ui_point){ui->page.clip.x, ui->page.clip.y}).y);
  set_ui(&app.ui, EDIT_HEIGHT, r.h);
  if (!editor_open(&app.editor, value, options, submitted, NULL))
    set_ui(ui, SELECTED_INK, 0);
  app.ui.dirty = true;
}
static void edit(const task_hit *hit, float x, float y, bool point) {
  if (app.editor.active || app.editor.retained)
    return;
  set_ui(&app.ui, INPUT, TASK_INPUT);
  const task_style *style = &task_defaults;
  bool done;
  const char *title = task_read(&app.ui.tasks, hit->id, &done);
  if (!title)
    return;
  float scale = app.ui.scale;
  editor_options options = {.bounds = {hit->text.x * scale, hit->text.y * scale,
                                       hit->text.w * scale, hit->text.h * scale},
                            .font_pixels = style->font_size * scale,
                            .foreground = done ? style->done_color : style->text_color,
                            .background = style->background,
                            .multiline = true,
                            .live = false,
                            .submit_on_return = true,
                            .retain_on_submit = true,
                            .label =
                                hit->id != task_adder(&app.ui.tasks) ? "Task title" : "New task",
                            .place_at_point = point,
                            .point_x = x - hit->text.x * scale,
                            .point_y = y - hit->text.y * scale};
  set_ui(&app.ui, EDIT_ID, hit->id);
  set_ui(&app.ui, EDIT_TOP, hit->text.y + app.ui.task_scroll.offset);
  set_ui(&app.ui, EDIT_HEIGHT, hit->text.h);
  set_ui(&app.ui, SCROLL_VELOCITY, 0);
  if (!editor_open(&app.editor, title, options, submitted, NULL))
    fail("Cannot open task editor");
  app.ui.dirty = true;
}
static void process(void) {
  if (!app.ready || !app.foreground)
    return;
  bool editing = app.editor.active;
  poll_editor();
  if (editing != app.editor.active)
    app.ui.dirty = true;
  if (app.editor.events & EDITOR_ERROR) {
    fail("Native text editor failed");
    return;
  }
  access_event event;
  while (access_poll(&event)) {
    const access_node *node = access_find(&app.ui.accessibility, event.id);
    if (node && node->id == SCROLL_ID &&
        (event.action == ACCESS_FORWARD || event.action == ACCESS_BACKWARD)) {
      scroll_list(&app.ui, app.ui.task_scroll.offset +
                               app.ui.page.clip.h * (event.action == ACCESS_FORWARD ? .8f : -.8f));
      set_ui(&app.ui, SCROLL_VELOCITY, 0);
      app.ui.dirty = true;
      continue;
    }
    if (!node || node->flags & ACCESS_DISABLED || event.action != ACCESS_ACTIVATE ||
        app.editor.active || app.editor.retained)
      continue;
    uint32_t id = event.id == 1 ? task_adder(&app.ui.tasks) : (uint32_t)((event.id - 2) / 2);
    task_hit hit;
    if (task_target(&app.ui, id, &hit)) {
      if (node->flags & ACCESS_CHECKBOX)
        task_toggle(app.store, id, tool_names[app.ui.tools.variant[0]]);
      else
        edit(&hit, 0, 0, false);
    }
  }
  if (app.ui.nav.initialized) {
    home_process(&app.ui, app.identity, app.network, app.directory);
    if (!state_apply(&app.ui)) {
      fail(app.ui.error);
      return;
    }
  }
  df_network_pump(app.network, 1500);
  if (app.ui.error[0]) {
    fail(app.ui.error);
    return;
  }
  if (!loop_watch(df_network_prepare(app.network)))
    fail("Cannot watch network events");
}
static bool open_data(const char *directory) {
  df_buffer error = {0};
  const char *alias = ICARE_IDENTITY;
  app.identity = df_identity_open((const uint8_t *)alias, strlen(alias), 0, &error);
  if (!app.identity)
    goto failed;
  char owner[65], path[4096];
  const uint8_t *key = df_identity_public(app.identity);
  for (size_t i = 0; i < 32; ++i)
    snprintf(owner + i * 2, 3, "%02x", key[i]);
  if (strlen(directory) + 80 >= sizeof(path)) {
    fail("Application path too long");
    goto done;
  }
  // Datafriend checks the stored namespace against the Keychain public key.
  snprintf(path, sizeof(path), "%s" ICARE_OWNER_PATH, directory);
  app.store = df_store_open_scoped(&(df_options){path, owner, DF_ASYNC, 64u << 20}, &error);
  if (!app.store)
    goto failed;
#ifdef ICARE_IOS_UPGRADE
  if (fact_int(app.store, 0, DF_ATTR_SCHEMA_VERSION, 0) != 9 ||
      !fact_bool(app.store, 0, DF_ATTR_APP_INITIALIZED)) {
    fail("Expected an initialized iCare version 9 database. Sync has not started.");
    goto done;
  }
#endif
  snprintf(path, sizeof(path), "%s/public-key.txt", directory);
  FILE *file = fopen(path, "w");
  if (!file) {
    fail("Cannot export namespace public key");
    goto done;
  }
  bool written = fprintf(file, "%s\n", owner) > 0;
  if (fclose(file) || !written) {
    fail("Cannot export namespace public key");
    goto done;
  }
  app.directory = directory;
  editor_rect r = platform_bounds();
  float k = platform_scale();
  if (!icare_ui_open(&app.ui, app.store, r.w / k, r.y / k)) {
    fail(app.ui.error);
    goto done;
  }
  app.network = df_network_open("147.182.181.182", 7777, &error);
  if (!app.network || !df_network_push(app.network, app.store, app.identity, &error))
    goto failed;
  df_free(error.data);
  return true;
failed: {
  char message[512];
  snprintf(message, sizeof(message), "Cannot open iCare Native: %.*s",
           (int)minimum(error.size, 450), error.data ? (const char *)error.data : "");
  fail(message);
}
done:
  df_free(error.data);
  return false;
}
static void init(void) {
  sg_setup(&(sg_desc){.environment = sglue_environment(),
                      .logger.func = slog_func,
                      .image_pool_size = 704,
                      .view_pool_size = 864});
  const char *directory = platform_init();
  if (!directory)
    return;
  if (!loop_open(process)) {
    platform_error("Cannot initialize application loop");
    return;
  }
  app.foreground = true;
  app.graphics = ui_gpu_open();
  if (!app.graphics) {
    fail("Cannot initialize renderer");
    return;
  }
  editor_native_notify(loop_wake);
  access_notify(loop_wake);
  app.ready = open_data(directory);
  process();
}
static void frame(void) {
  uint64_t frame_start = layout_now_us();
  if (!app.editor.retained)
    present_reset(&app.replacement);
  else if (present_ready(&app.replacement)) {
    editor_release(&app.editor);
    present_reset(&app.replacement);
    app.ui.dirty = true;
  }
  float scale = platform_scale();
  editor_rect bounds = platform_bounds();
  if (app.ready) {
    icare_ui *ui = &app.ui;
    ui->bottom_inset = (sapp_heightf() - bounds.y - bounds.h) / scale;
    if (!ui->nav.initialized) {
      ui->page.clip =
          (ui_rect){bounds.x / scale, bounds.y / scale, bounds.w / scale, bounds.h / scale};
      nav_init(ui);
      nav_load(ui, app.directory);
      loop_wake();
    }
    if (ui->ink.width != bounds.w / scale || ui->ink.inset != bounds.y / scale) {
      ui->ink.width = bounds.w / scale;
      ui->ink.inset = bounds.y / scale;
      ui->ink.changed = true;
      df_edit_set(&app.ui.edit, 0, DF_ATTR_MAIN_LIST_WIDTH, df_real(ui->ink.width));
      df_edit_set(&app.ui.edit, 0, DF_ATTR_MAIN_LIST_TOP_INSET, df_real(ui->ink.inset));
      ui_save(&app.ui);
    }
    if (now() >= app.next_check) {
      app.next_check = now() + 15;
      int today = date_today();
      if (today != ui->nav.today && !app.editor.active) {
        set_ui(ui, TODAY, today);
        if (!planner_start(ui->store, today, ui->ink.width, ui->ink.inset))
          fail("Cannot change day");
        ui->dirty = ui->ink.changed = true;
      }
      loop_wake();
    }
    icare_ui_tick(ui, now(), (float)minimum(.05, sapp_frame_duration()));
    edit_extra();
    if (!state_apply(ui)) {
      fail(ui->error);
      return;
    }
    editor_session *editor = &app.editor;
    float keyboard = editor->active ? platform_keyboard() / scale : 0;
    ui->keyboard = keyboard;
    if (editor->active) {
      float top = bounds.y / scale + 6;
      float bottom = (bounds.y + bounds.h) / scale - keyboard - 12;
      float height = fminf(app.ui.edit_height, fmaxf(24, bottom - top));
      float *offset = ui->nav.index == FRIENDS                         ? &ui->home.scroll
                      : ui->nav.index == CALENDAR && !ui->nav.day_open ? &ui->nav.grid_offset
                                                                       : &ui->task_scroll.offset;
      float y = app.ui.edit_top - *offset;
      float target = clamp(y, top, bottom - height);
      if (ui->input == INK_INPUT) {
        height = ui->edit_height;
        target = ink_editor_y(ui, y, top, bottom);
        // A bounded list cannot scroll above its first row. Do not keep
        // pushing the tool every frame when the note is in the top inset.
        if (offset != &ui->nav.grid_offset)
          target = fminf(target, ui->edit_top);
      }
      if (target != y) {
        if (ui->input == INK_INPUT)
          set_ui(ui, CURSOR_Y, ui->cursor.y + (target - y));
        float next = *offset + y - target;
        if (offset == &ui->home.scroll)
          set_home_scroll(ui, next);
        else if (offset == &ui->nav.grid_offset)
          set_grid_offset(ui, next);
        else
          set_list_offset(ui, next);
        app.ui.dirty = true;
      }
      editor_rect rect = editor->options.bounds;
      rect.y = target * scale;
      rect.h = height * scale;
      if (!editor_layout(editor, rect))
        fail("Cannot position task editor");
    }
    if (!state_apply(ui))
      fail(ui->error);
  }
  if (app.ready &&
      !screen_update(&app.ui, bounds.w / scale, bounds.h / scale, scale, bounds.y / scale))
    fail("Cannot publish viewport");
  if (app.ready &&
      (app.ui.dirty || memcmp(&bounds, &app.ui.bounds, sizeof(bounds)) || scale != app.ui.scale)) {
    if (!icare_ui_build(&app.ui, bounds, scale, app.editor.active || app.editor.retained))
      fail(app.ui.error[0] ? app.ui.error : "Cannot build iCare Native interface");
  }
  if (app.ready && app.foreground && !app.editor.active && !app.editor.retained)
    calendar_prepare_ahead(&app.ui, frame_start);
  uint32_t color = app.ready ? task_defaults.background : 0xffffffff;
  sg_swapchain swapchain = sglue_swapchain();
  if (app.ready && app.editor.retained)
    present_track(&app.replacement, swapchain.metal.current_drawable);
  sg_begin_pass(&(sg_pass){
      .action.colors[0] = {.load_action = SG_LOADACTION_CLEAR,
                           .clear_value = {(color >> 24) / 255.f, ((color >> 16) & 255) / 255.f,
                                           ((color >> 8) & 255) / 255.f, (color & 255) / 255.f}},
      .swapchain = swapchain});
  if (app.ready && !ui_render_to_screen(&app.ui.scene, sapp_widthf(), sapp_heightf(), scale))
    fail("Cannot render iCare Native interface");
  sg_end_pass();
  sg_commit();
}
static void event(const sapp_event *e) {
  if (e->type == SAPP_EVENTTYPE_SUSPENDED) {
    app.foreground = false;
    if (app.ready) {
      icare_ui_cancel(&app.ui);
      finish_editor();
      if (!nav_save(&app.ui))
        fail(app.ui.error);
    }
    present_reset(&app.replacement);
    app.ui.dirty = true;
    if (app.store && df_store_flush(app.store) != DF_OK)
      fail(df_store_error(app.store));
    loop_watch((df_network_watch){-1, 0, UINT64_MAX});
    return;
  }
  if (e->type == SAPP_EVENTTYPE_RESUMED) {
    app.foreground = true;
    process();
    return;
  }
  if (!app.ready)
    return;
  if (e->type == SAPP_EVENTTYPE_RESIZED) {
    app.ui.dirty = true;
    process();
  }
  if (e->type == SAPP_EVENTTYPE_TOUCHES_CANCELLED) {
    if (app.ui.finger.active)
      icare_ui_cancel(&app.ui);
    app.ui.dirty = true;
    return;
  }
  if (app.editor.active || app.editor.retained) {
    if (e->type == SAPP_EVENTTYPE_TOUCHES_BEGAN || e->type == SAPP_EVENTTYPE_MOUSE_DOWN) {
      finish_editor();
      loop_wake();
    }
    return;
  }
  bool down = e->type == SAPP_EVENTTYPE_TOUCHES_BEGAN || e->type == SAPP_EVENTTYPE_MOUSE_DOWN;
  bool move = e->type == SAPP_EVENTTYPE_TOUCHES_MOVED || e->type == SAPP_EVENTTYPE_MOUSE_MOVE;
  bool up = e->type == SAPP_EVENTTYPE_TOUCHES_ENDED || e->type == SAPP_EVENTTYPE_MOUSE_UP;
  if (!down && !move && !up)
    return;
  icare_ui *ui = &app.ui;
  float scale = platform_scale();
  double time = now();
  for (int i = 0; i < (e->num_touches ? e->num_touches : 1); ++i) {
    const sapp_touchpoint *t = e->num_touches ? &e->touches[i] : NULL;
    if (t && !t->changed)
      continue;
    uintptr_t id = t ? t->identifier : 0;
    ui_point p = {(t ? t->pos_x : e->mouse_x) / scale, (t ? t->pos_y : e->mouse_y) / scale};
    if (down) {
      icare_ui_pointer_down(ui, id, p, time);
    } else if (ui->finger.active && id == ui->finger.id) {
      if (move || p.x != ui->finger.last.x || p.y != ui->finger.last.y)
        icare_ui_pointer_move(ui, id, p, time);
      if (move) {
        enum gesture gesture = current_gesture(ui);
        if (gesture == DRAW || gesture == REORDER || gesture == INK_HANDLE)
          loop_wake();
      }
      if (up) {
        const task_hit *hit = icare_ui_pointer_up(ui, id, time);
        if (hit)
          edit(hit, p.x * scale, p.y * scale, true);
        else
          edit_extra();
        if (!state_apply(ui)) {
          fail(ui->error);
          return;
        }
        process();
        break;
      }
    }
  }
}
static void cleanup(void) {
  editor_native_notify(NULL);
  access_notify(NULL);
  loop_close();
  editor_free(&app.editor);
  present_reset(&app.replacement);
  if (app.ready)
    nav_save(&app.ui);
  icare_ui_close(&app.ui);
  df_network_close(app.network);
  df_buffer error = {0};
  if (app.store)
    df_store_close(app.store, &error);
  df_free(error.data);
  df_identity_close(app.identity);
  if (app.graphics)
    ui_gpu_close();
  platform_shutdown();
  sg_shutdown();
}
sapp_desc sokol_main(int argc, char **argv) {
  (void)argc;
  (void)argv;
  return (sapp_desc){.init_cb = init,
                     .frame_cb = frame,
                     .event_cb = event,
                     .cleanup_cb = cleanup,
                     .window_title = "iCare Native",
                     .high_dpi = true,
                     .width = 400,
                     .height = 800,
                     .logger.func = slog_func};
}
