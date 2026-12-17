#include "icare_ui.h"
#include <time.h>
#include "platform.h"
#include "datafriend/network.h"

static void set_home_throw_velocity(icare_ui *ui, ui_point v) {
  set_ui(ui, ICON_VX, v.x);
  set_ui(ui, ICON_VY, v.y);
}

static const char *assets[] = {"penguin.webp",  "fish.webp",   "heart.gif",         "star.gif",
                               "movies.gif",    "dancing.gif", "settings-slow.gif", "square:red",
                               "square:yellow", "square:blue", "square:orange",     "square:green",
                               "square:violet"};
static const uint32_t squares[] = {0xe53835e6, 0xf3cd22e6, 0x2861d5e6,
                                   0xec7929e6, 0x37a65be6, 0x8053cbe6};
typedef struct {
  char name[32];
  uint32_t w, h, n, columns, times[128], total;
  ui_image image;
} atlas;
static atlas images[7];
static uint32_t number(const uint8_t *p) {
  uint32_t x;
  memcpy(&x, p, 4);
  return x;
}
static void load_art(void) {
  ct_bytes bytes = {0};
  if (!platform_art(&bytes))
    return;
  const uint8_t *p = bytes.data, *end = p + bytes.size;
  if (bytes.size < 8 || memcmp(p, "FART", 4) || number(p + 4) != COUNT(images))
    goto done;
  p += 8;
  for (int i = 0; i < 7; i++) {
    if (end - p < 48)
      break;
    atlas *a = images + i;
    memcpy(a->name, p, 31);
    a->w = number(p + 32);
    a->h = number(p + 36);
    a->n = number(p + 40);
    a->columns = number(p + 44);
    p += 48;
    if (!a->n || a->n > 128 || !a->columns || a->columns > 16 || a->w < 3 || a->h < 3 ||
        a->w > 258 || a->h > 258)
      break;
    int w = a->w * a->columns, h = a->h * ((a->n + a->columns - 1) / a->columns);
    if (end - p < 4 * a->n + 4 * w * h)
      break;
    for (unsigned j = 0; j < a->n; j++, p += 4) {
      a->total += number(p);
      a->times[j] = a->total;
    }
    a->image = ui_upload(p, w, h);
    p += 4 * w * h;
  }
done:
  ct_bytes_free(&bytes);
}
static int asset_index(const char *t) {
  for (int i = 0; i < (int)COUNT(assets); i++)
    if (!strcmp(t, assets[i]))
      return i;
  return 0;
}
static void icon(icare_ui *ui, ui_canvas c, int index) {
  if (index >= 7) {
    ui_draw_rect(c, (ui_rect){-27, -27, 54, 54}, squares[index - 7]);
    return;
  }
  if (!images[0].image.view)
    load_art();
  for (int i = 0; i < 7; i++) {
    atlas *a = images + i;
    if (strcmp(a->name, assets[index]) || !a->total)
      continue;
    unsigned ms = (unsigned)fmod(ui->nav.now * 1000, a->total), j = 0;
    while (j + 1 < a->n && ms >= a->times[j])
      j++;
    float w = a->w * a->columns, h = a->h * ((a->n + a->columns - 1) / a->columns),
          k = 80.f / fmaxf(a->w - 2, a->h - 2);
    float width = (a->w - 2) * k, height = (a->h - 2) * k;
    ui_draw_sprite(c, a->image.view, (ui_rect){-width / 2, -height / 2, width, height},
                   (ui_rect){((j % a->columns) * a->w + 1) / w, ((j / a->columns) * a->h + 1) / h,
                             (a->w - 2) / w, (a->h - 2) / h},
                   0xffffffff);
    break;
  }
}
static void close_friend(icare_ui *ui) {
  home_state *h = &ui->home;
  df_watch_remove(ui->store, &h->preferences);
  df_entities_free(&h->likes);
  h->likes = (df_entities){0};
  set_ui(ui, HEART_TASK, 0);
  set_ui(ui, REMOTE_DRAG_TASK, 0);
  h->drag_expiry = 0;
  set_ui(ui, FRIEND_FLING, 0);
  if (!h->ink.store)
    return;
  df_watch_remove(h->ink.store, &h->drag);
  df_watch_remove(h->ink.store, &h->metrics);
  unwatch_tasks(&h->tasks, h->ink.store);
  ink_close(&h->ink);
  layout_close(&h->layout);
}
static void invalidate_home(void *ctx, df_view *v) {
  (void)v;
  *(bool *)ctx = true;
}
static void close_contact(home_state *h, contact *f) {
  df_buffer error = {0};
  if (f->channel)
    df_network_detach(h->network, f->channel, &error);
  if (f->store)
    df_store_close(f->store, &error);
  df_free(error.data);
}
void home_close(icare_ui *ui) {
  close_friend(ui);
  home_state *h = &ui->home;
  df_watch_remove(ui->store, &h->icons);
  df_entities_free(&h->icon_order);
  df_watch_remove(ui->store, &h->icon_positions);
  df_watch_remove(ui->store, &h->contacts);
  df_watch_remove(ui->store, &h->profiles);
  motion_close(ui);
  for (size_t i = 0; i < h->count; i++)
    close_contact(h, &h->items[i]);
  free(h->items);
  h->items = NULL;
  h->count = h->capacity = 0;
  for (int i = 0; i < 7; i++)
    if (images[i].image.view) {
      ui_destroy_image(&images[i].image);
      images[i] = (atlas){0};
    }
}
static bool valid(const char *p) { return strlen(p) == 64 && strspn(p, "0123456789abcdef") == 64; }
static int after_removal(int index, int removed) {
  return index == removed ? -1 : index - (index > removed);
}
/* Keep the live replica handles. All display data stays in the owner's store. */
static void contacts_changed(void *context, df_view *view) {
  icare_ui *ui = context;
  home_state *h = &ui->home;
  df_entities ids = {0};
  h->icons_dirty = ui->dirty = true;
  if (df_view_entities(view, 0, 0, &ids) != DF_OK)
    goto failed;
  int focus = h->focus, active = h->active, editing = h->editing;
  for (size_t i = h->count; i-- > 0;) {
    contact *f = &h->items[i];
    const char *owner = df_view_text_z(view, f->id, DF_ATTR_OWNER);
    if (owner && !strcmp(owner, f->owner))
      continue;
    if (f->store && f->store == h->ink.store)
      close_friend(ui);
    if ((h->focus == (int)i && current_gesture(ui) == CONTACT) ||
        (h->editing == (int)i && current_gesture(ui) == CONTACT_EDIT))
      set_gesture(ui, BLOCK);
    focus = after_removal(focus, (int)i);
    if (h->active == (int)i) {
      set_ui(ui, FRIEND_CLOSING, false);
      set_ui(ui, FRIEND_TRANSITION, 0);
    }
    active = after_removal(active, (int)i);
    editing = after_removal(editing, (int)i);
    close_contact(h, f);
    --h->count;
    memmove(f, f + 1, (h->count - i) * sizeof(*f));
  }
  if (focus != h->focus)
    set_ui(ui, FOCUSED_FRIEND, focus);
  if (active != h->active)
    set_ui(ui, ACTIVE_FRIEND, active);
  if (editing != h->editing)
    set_ui(ui, EDITING_FRIEND, editing);
  for (size_t i = 0; i < ids.count; i++) {
    uint32_t id = ids.data[i];
    const char *key = df_view_text_z(view, id, DF_ATTR_OWNER);
    if (!key || !valid(key))
      continue;
    size_t j = 0;
    while (j < h->count && h->items[j].id != id)
      j++;
    if (j < h->count)
      continue;
    if (!ct_array_reserve(&h->items, &h->capacity, h->count + 1, sizeof(contact)))
      goto failed;
    contact *f = h->items + h->count++;
    *f = (contact){.id = id};
    strcpy(f->owner, key);
  }
  if (ui->initialized)
    set_ui(ui, ICON_WAKE, true);
  df_entities_free(&ids);
  return;
failed:
  df_entities_free(&ids);
  snprintf(ui->error, sizeof(ui->error), "Cannot load friends");
}
static void profile_changed(void *ctx, df_view *view) {
  (void)view;
  icare_ui *ui = ctx;
  ui->home.icons_dirty = ui->dirty = true;
}
bool home_open(icare_ui *ui) {
  df_match q[] = {{df_var(0), DF_ATTR_KIND, df_const(df_string_z("friend")), false},
                  {df_var(0), DF_ATTR_OWNER, df_var(1), true},
                  {df_var(0), DF_ATTR_NAME, df_var(2), true},
                  {df_var(0), DF_ATTR_ASSET, df_var(3), true},
                  {df_var(0), DF_ATTR_X, df_var(4), true},
                  {df_var(0), DF_ATTR_Y, df_var(5), true}};
  home_state *h = &ui->home;
  h->active = h->editing = h->focus = -1;
  h->contacts =
      df_watch_query(ui->store, (df_query_spec){q, 2, false}, (df_closure){contacts_changed, ui});
  h->profiles = df_watch_query(ui->store, (df_query_spec){q, COUNT(q), false},
                               (df_closure){profile_changed, ui});
  df_match geometry[] = {q[0],
                         {df_var(0), ICON_TOP, df_var(1), true},
                         {df_var(0), ICON_SLOT, df_var(2), true},
                         {df_var(0), ICON_Z, df_var(3), true}};
  h->icon_positions = df_watch_query(ui->store, (df_query_spec){geometry, COUNT(geometry), false},
                                     (df_closure){invalidate_home, &ui->dirty});
  if (!h->contacts || !h->profiles || !h->icon_positions || !motion_open(ui))
    return false;
  h->icons_by_y = df_order(h->icon_positions->result, ICON_TOP);
  return h->icons_by_y != NULL;
}
static const int first_icon[] = {7, 2, 0}, icon_count[] = {6, 5, 2};
static const char *sets[] = {"Squares", "Objects", "Animals"};
static int icon_set(int a) { return a >= 7 ? 0 : a >= 2 ? 1 : 2; }
static int variant(int a, int offset) {
  int set = icon_set(a), n = icon_count[set], first = first_icon[set];
  return first + ((a - first + offset) % n + n) % n;
}
static int contact_icon(icare_ui *ui, int index) {
  home_state *h = &ui->home;
  if (index == h->editing && current_gesture(ui) == CONTACT_EDIT && ui->finger.dragged) {
    int set = icon_set(h->choice);
    if (h->edit_axis == 1) {
      int dx = lroundf((ui->finger.start.x - ui->finger.last.x) / 96);
      return h->variants[(int)clamp(set + dx, 0, 2)];
    }
    int dy = lroundf((ui->finger.start.y - ui->finger.last.y) / 96);
    return variant(h->choice, dy);
  }
  const char *asset = df_store_text_z(ui->store, ui->home.items[index].id, DF_ATTR_ASSET);
  return asset ? asset_index(asset) : 0;
}
void home_add(icare_ui *ui, const char *peer, const char *name) {
  home_state *h = &ui->home;
  if (!valid(peer) || !name || strlen(name) > 120)
    return;
  for (size_t i = 0; i < h->count; i++)
    if (!strcmp(h->items[i].owner, peer))
      return;
  uint32_t id = df_edit_create(&ui->edit, ui->store);
  char key[33];
  random_key(key);
  if (!id)
    return;
  df_edit_set(&ui->edit, id, DF_ATTR_KIND, df_string_z("friend"));
  df_edit_set(&ui->edit, id, DF_ATTR_ID, df_string_z(key));
  df_edit_set(&ui->edit, id, DF_ATTR_OWNER, df_string_z(peer));
  df_edit_set(&ui->edit, id, DF_ATTR_NAME, df_string_z(name));
  df_edit_set(&ui->edit, id, DF_ATTR_ASSET, df_string_z(assets[h->count % 7]));
  df_edit_set(&ui->edit, id, DF_ATTR_X, df_real(150 + 40 * (h->count % 4)));
  df_edit_set(&ui->edit, id, DF_ATTR_Y, df_real(320 + 40 * (h->count % 3)));
  ui_save(ui);
}
void home_process(icare_ui *ui, void *identity, void *network, const char *dir) {
  home_state *h = &ui->home;
  h->network = network;
  platform_invitations(ui, identity);
  for (size_t i = 0; i < h->count; i++) {
    contact *f = &h->items[i];
    if (f->channel || ui->nav.now < f->retry_at)
      continue;
    df_buffer error = {0};
    if (!f->store) {
      char path[4096];
      snprintf(path, sizeof(path), "%s" ICARE_FRIEND_PATH "%s", dir, f->owner);
      f->store = df_store_open_scoped(&(df_options){path, f->owner, DF_ASYNC, 64u << 20}, &error);
      if (f->store)
        df_store_set_budget(f->store, &ui->budget);
    }
    if (f->store)
      f->channel = df_network_follow(network, f->store, &error);
    if (!f->channel) {
      fprintf(stderr, "Cannot %s friend database: %.*s\n", f->store ? "follow" : "open",
              (int)error.size, error.data ? (const char *)error.data : "");
      f->retry_at = ui->nav.now + 5;
    }
    if (h->active == (int)i)
      ui->dirty = true;
    df_free(error.data);
  }
}
static void preferences_changed(void *context, df_view *view) {
  icare_ui *ui = context;
  if (df_view_entities(view, 0, 0, &ui->home.likes) != DF_OK)
    snprintf(ui->error, sizeof(ui->error), "Cannot load hearts");
  ui->dirty = true;
}
static bool watch_preferences(icare_ui *ui, contact *f) {
  df_match q[] = {{df_var(0), DF_ATTR_KIND, df_const(df_string_z("preference")), false},
                  {df_var(0), DF_ATTR_OWNER, df_const(df_string_z(f->owner)), false},
                  {df_var(0), DF_ATTR_ID, df_var(1), true},
                  {df_var(0), DF_ATTR_LIKED, df_var(2), true}};
  ui->home.preferences = df_watch_query(ui->store, (df_query_spec){q, COUNT(q), false},
                                        (df_closure){preferences_changed, ui});
  return ui->home.preferences != NULL;
}
static bool preference(icare_ui *ui, contact *f, uint32_t task, bool toggle) {
  home_state *h = &ui->home;
  const char *key = df_store_text_z(f->store, task, DF_ATTR_ID);
  if (!key || !*key || !h->preferences)
    return false;
  uint32_t id = 0;
  for (size_t j = 0; j < h->likes.count; j++) {
    const char *candidate = df_view_text_z(h->preferences->result, h->likes.data[j], DF_ATTR_ID);
    if (candidate && !strcmp(key, candidate)) {
      id = h->likes.data[j];
      break;
    }
  }
  bool liked = id && fact_bool(ui->store, id, DF_ATTR_LIKED);
  if (toggle) {
    if (!id)
      id = df_edit_create(&ui->edit, ui->store);
    if (!id)
      return 0;
    df_edit_set(&ui->edit, id, DF_ATTR_KIND, df_string_z("preference"));
    df_edit_set(&ui->edit, id, DF_ATTR_ID, df_string_z(key));
    df_edit_set(&ui->edit, id, DF_ATTR_HEART_KEY, df_string_z(key));
    df_edit_set(&ui->edit, id, DF_ATTR_OWNER, df_string_z(f->owner));
    df_edit_set(&ui->edit, id, DF_ATTR_LIKED, df_bool(!liked));
    df_edit_set(&ui->edit, id, DF_ATTR_ORDER, df_int(-1));
    if (ui_save(ui)) {
      set_ui(ui, HEART_PROGRESS, h->heart_task == task ? 1 - h->heart_progress : 0);
      set_ui(ui, HEART_TASK, task);
    }
  }
  return liked;
}
static void remote_row(icare_ui *ui, contact *f, ui_canvas c, uint32_t id, ui_label l, float y) {
  paint_box(ui_transform(c, 64, y + 26, 1, 0), &task_defaults, task_is_adder(&ui->home.tasks, id),
            fact_bool(f->store, id, DF_ATTR_DONE), task_check_color(f->store, id),
            task_mask(f->store, id) != 0, 1);
  ui_draw_label(c, l, 100, y + 12, task_defaults.text_color);
}
/* Clip each half of the heart to x-y <= sweep, starting at bottom left. */
static void heart(ui_canvas c, float progress) {
  const ui_point half[] = {{0, -6},  {2, -8},    {4, -9},   {7, -9},   {9, -8}, {10.5f, -6},
                           {11, -3}, {10.5f, 0}, {9, 2.5f}, {6, 5.5f}, {0, 10}};
  float sweep = 48 * progress - 24;
  uint32_t stroke = progress < .5f ? 0xf44336ff : 0xe91e63ff;
  for (int side = -1; side <= 1; side += 2) {
    ui_point shape[COUNT(half)], fill[COUNT(half) + 2];
    size_t n = 0;
    ui_point prev = half[COUNT(half) - 1];
    for (size_t i = 0; i < COUNT(half); i++) {
      ui_point p = shape[i] = (ui_point){side * half[i].x, half[i].y};
      float a = prev.x - prev.y - sweep, b = p.x - p.y - sweep;
      if ((a < 0) != (b < 0)) {
        float t = a / (a - b);
        fill[n++] = (ui_point){prev.x + (p.x - prev.x) * t, prev.y + (p.y - prev.y) * t};
      }
      if (b < 0)
        fill[n++] = p;
      prev = p;
    }
    ui_draw_convex(c, fill, n, 0xe91e63ff);
    ui_draw_path(c, shape, COUNT(shape), 1.95f, stroke);
  }
}
static float friend_scale(float width, float source) {
  return fminf(width / source, fmaxf(.1f, (width - 44) / 300));
}
bool prepare_friend(icare_ui *ui) {
  home_state *h = &ui->home;
  if (h->active < 0)
    return true;
  contact *f = h->items + h->active;
  if (!f->store || h->ink.store != f->store)
    return true;
  float width = ui->page.clip.w;
  float w = h->ink.width;
  return layout_tasks(ui, &h->layout, &h->tasks, f->store, w, ui->screen.scale, ROW_X, 0, 0,
                      ui->screen.friend_scroll / friend_scale(width, w));
}
static bool friend_row(task_layout *layout, size_t i, ui_rect box, target_pass *targets) {
  icare_ui *ui = layout->ui;
  home_state *h = &ui->home;
  if (h->active < 0 || (size_t)h->active >= h->count || h->items[h->active].store != layout->store)
    return true;
  contact *f = h->items + h->active;
  uint32_t id = layout->rows[i].id;
  if (id == h->moving)
    return true;
  if (layout->pinned < layout->count) {
    ui_rect moving = layout_box(layout, layout->pinned);
    float center = moving.y + h->drag_gap + moving.h / 2;
    box.y += reorder_shift(box.y + box.h / 2, center, moving.h + task_defaults.row_gap,
                           i > layout->pinned);
  }
  ui_canvas page = layout->page;
  ui_point edge = ui_global(page, (ui_point){box.x + box.w, box.y + box.h / 2});
  float half = box.h * page.a / 2;
  if (edge.y + half <= page.clip.y || edge.y - half >= page.clip.y + page.clip.h)
    return true;
  if (targets) {
    if (!task_is_adder(&h->tasks, id))
      offer_target(targets, (interaction){.id = id,
                                          .bounds = {edge.x, edge.y - 22, 44, 44},
                                          .height = 9,
                                          .handler = HEART_PRESS,
                                          .index = i});
    return true;
  }
  remote_row(ui, f, page, id, layout->rows[i].label, box.y);
  if (!task_is_adder(&h->tasks, id)) {
    bool liked = preference(ui, f, id, false);
    float progress = h->heart_task == id ? ease_both(h->heart_progress) : 1;
    ui_canvas icon =
        ui_transform(page, box.x + box.w + 22 / page.a, box.y + box.h / 2, 1 / page.a, 0);
    heart(icon, liked ? progress : 1 - progress);
  }
  return true;
}
static void moving_friend_row(icare_ui *ui, ui_canvas page) {
  home_state *h = &ui->home;
  task_layout *layout = &h->layout;
  if (layout->pinned < layout->count)
    remote_row(ui, h->items + h->active,
               ui_transform(page, h->drag_x - task_defaults.margin_left, 0, 1, 0), h->moving,
               layout->rows[layout->pinned].label, h->drag_y);
}
void friend_viewport(icare_ui *ui, ui_canvas c) {
  home_state *h = &ui->home;
  contact *f = h->items + h->active;

  ui_rect r = ui->page.clip;
  c.opacity *= ease_both(clamp((h->transition - .3f) / .7f, 0, 1));
  if (!f->store || h->ink.store != f->store)
    return;
  float k = friend_scale(r.w, h->ink.width);
  task_position p = read_position(h->drag->result, DF_ATTR_TASK_DRAG, h->ink.inset, true);
  uint32_t moving = p.id;
  bool changed = moving != h->moving;
  float top = p.y;
  if (moving) {
    h->drag_expiry = ui->nav.now + 5;
    float alpha = changed ? 1 : 1 - expf(-30 * ui->dt);
    float x = h->drag_x + (p.x - h->drag_x) * alpha;
    top = h->drag_y + (p.y - h->drag_y) * alpha;
    set_ui(ui, REMOTE_DRAG_X, x);
    set_ui(ui, REMOTE_DRAG_Y, top);
    if (fabsf(x - p.x) + fabsf(top - p.y) > .2f)
      ui->animate = true;
  }
  if (changed)
    set_ui(ui, REMOTE_DRAG_TASK, moving);
  ui_canvas page = ui_transform(c, 0, -ui->screen.friend_scroll, k, 0);
  task_layout *layout = &h->layout;
  if (!layout_bounds(ui, layout)) {
    ui->scene.failed = true;
    return;
  }
  // A heart can remain visible after its row has crossed the left edge.
  ui_canvas camera = page;
  camera.clip.x -= 44;
  camera.clip.w += 44;
  if (!layout_viewport(ui, layout, camera, moving)) {
    ui->scene.failed = true;
    return;
  }
  if (layout->pinned < layout->count) {
    ui_rect box = layout_box(layout, layout->pinned);
    float gap = top - box.y;
    float start = changed ? 0 : h->drag_gap;
    float next = start + (gap - start) * (1 - expf(-24 * ui->dt));
    set_ui(ui, REMOTE_DRAG_GAP, next);
    if (fabsf(gap - next) > .2f)
      ui->animate = true;
  }
  layout->page = page;
  float end = fmaxf(layout->bottom, ink_bottom(&h->ink, MAIN_TASKS) + 32);
  float limit = fmaxf(0, (end + 400) * k - r.h - ui->bottom_inset);
  if (limit != h->limit)
    set_ui(ui, FRIEND_LIMIT, limit);
  if (h->offset > limit) {
    set_friend_offset(ui, limit);
    ui->animate = true;
  }
  if (!apply_layout(ui))
    ui->scene.failed = true;
}
static float panel_height(icare_ui *ui) {
  return ui->page.clip.y + 174 + (*ui->home.url || *ui->home.token ? 50 : 0);
}
static ui_rect introduction(ui_rect r) {
  float x = fminf(172, r.w * .53f);
  return (ui_rect){x, 41, r.w - x - 24, 30};
}
static void left_label(icare_ui *ui, ui_canvas c, const char *s, float x, float y, float w,
                       float size, uint32_t color) {
  ui_label label;
  if (*s && ui_text_face(&label, s, size, ui->scale, w, 28, false))
    ui_draw_label(c, label, x, y - label.h / 2, color);
}
static void invite(icare_ui *ui, ui_canvas c) {
  home_state *h = &ui->home;
  ui_rect r = ui->page.clip, field = introduction(r);
  float w = r.w, height = panel_height(ui);
  ui_draw_rect(c, (ui_rect){0, -r.y, w, viewport_height(ui)}, (unsigned)(46 * h->reveal));
  c = ui_transform(c, 0, -height * (1 - h->reveal), 1, 0);
  ui_draw_rect(c, (ui_rect){0, -r.y, w, .8f * height}, 0xffffffff);
  ui_draw_gradient(c, (ui_rect){0, .8f * height - r.y, w, .2f * height}, 0xffffffff, 0xffffff00);
  left_label(ui, c, "Invite a friend as", 24, 56, field.x - 28, 18, 0x454541ff);
  bool entering = ui->editing && ui->input == INVITE_INPUT;
  if (!entering)
    left_label(ui, c, *h->name ? h->name : "your name", field.x, 56, field.w, 18,
               *h->name ? 0x343430ff : 0x999995ff);
  ui_draw_rect(c, (ui_rect){field.x, 77, field.w, 1}, entering ? 0x777770ff : 0xdeded9ff);
  left_label(ui, c, h->token[0] ? "Invitation" : "Open links", 24, 114, w - 48, 13, 0x777770ff);
  if (h->busy)
    caption(ui, c, "Connecting…", w / 2, 146, w, 14, 0x777770ff, false);
  else if (*h->token)
    caption(ui, c, "Accept invitation", w / 2, 149, w, 16, 0x343430ff, false);
  else if (*h->url) {
    caption(ui, c, "Share", w / 2 - 54, 149, 90, 15, 0x343430ff, false);
    caption(ui, c, "Copy link", w / 2 + 48, 149, 90, 15, 0x343430ff, false);
    caption(ui, c, "×", w - 37, 149, 32, 23, 0x777770ff, false);
  }
  if (*h->notice && ui->nav.now < h->notice_until)
    caption(ui, c, h->notice, w / 2, *h->url || *h->token ? 179 : 139, w - 48, 13, 0x777772ff,
            false);
}
static void icon_picker(icare_ui *ui, ui_canvas c, int a) {
  home_state *h = &ui->home;
  float open = ease_out(h->edit_progress);
  int set = icon_set(a);
  float top = clamp(c.y - ui->page.clip.y - 70, 0, 192);
  float dx = h->edit_axis == 1 ? h->edit_travel : 0;
  float dy = h->edit_axis == 2 ? h->edit_travel : 0;
  ui_canvas label = c;
  label.opacity *= open;
  caption(ui, label, sets[set], 0, -top - 58, 120, 11, 0x888880ff, false);
  c = ui_clip(c, (ui_rect){-144, -top - 48, 288, top + 96});
  for (int i = 0; i < 3; i++) {
    float offset = i - set + dx, distance = fabsf(offset);
    if (distance >= 1.5f)
      continue;
    int start = i == set ? a : h->variants[i];
    for (int j = (i == set ? -3 : 0); j <= (i == set ? 1 : 0); j++) {
      float d = j + (i == set ? dy : 0);
      if (fabsf(d) >= icon_count[i] - .5f)
        continue;
      float fade = clamp((top + 45 + 96 * d) / 54, 0, 1) * clamp((47 - 96 * d) / 16, 0, 1);
      float opacity = fade * (fabsf(d) < .5f ? 1 - .35f * distance : .65f * (1 - distance));
      if (j || i != set)
        opacity *= open;
      if (opacity <= 0)
        continue;
      float scale = 1 - (.18f * fminf(1, fabsf(d)) + .12f * distance) * open;
      ui_canvas slot = ui_transform(c, 96 * offset * open, 96 * d * open, scale, 0);
      slot.opacity *= opacity;
      icon(ui, slot, variant(start, j));
    }
  }
}
/* The solver still sees every body. Publish its resolved positions only
 * when something moves. Scrolling just moves the visible range. */
static bool position_icons(icare_ui *ui) {
  home_state *h = &ui->home;
  bool held = current_gesture(ui) == CONTACT && ui->finger.dragged;
  if (!h->icons_dirty && !held && h->picker_index == h->editing && h->icon_inset == ui->ink.inset)
    return true;
  df_edit *e = &ui->geometry_edit;
  h->icon_bottom = 0;
  for (size_t i = 0; i < h->count; ++i) {
    uint32_t id = h->items[i].id;
    float y = contact_position(ui, (int)i).y - ui->ink.inset;
    float top = y - ((int)i == h->editing ? 300 : 69);
    h->icon_bottom = fmaxf(h->icon_bottom, y + 65);
    if (fact_real(ui->store, id, ICON_TOP, NAN) != top)
      df_edit_set(e, id, ICON_TOP, df_real(top));
    df_slice z;
    if (df_store_get(ui->store, id, ICON_Z, &z) == DF_ABSENT)
      df_edit_set(e, id, ICON_Z, df_int(id));
    if (fact_int(ui->store, id, ICON_SLOT, -1) != (int64_t)i)
      df_edit_set(e, id, ICON_SLOT, df_int(i));
  }
  h->icon_inset = ui->ink.inset;
  h->picker_index = h->editing;
  h->icons_dirty = held;
  return (!e->count && !e->failed) || df_edit_apply(ui->store, e) == DF_OK;
}
static int icon_slot(home_state *h, df_view *v, uint32_t id) {
  df_slice value;
  int64_t slot;
  if (df_view_get(v, id, ICON_SLOT, &value) != DF_OK || df_value_int(value, &slot) != DF_OK ||
      slot < 0 || (size_t)slot >= h->count || h->items[slot].id != id)
    return -1;
  return (int)slot;
}
static void paint_contact(icare_ui *ui, int i, ui_canvas sheet, ui_rect box) {
  home_state *h = &ui->home;
  contact *f = &h->items[i];
  float x = box.x + box.w / 2, y = box.y + 69;
  int a = contact_icon(ui, i);
  ui_canvas layer = sheet;
  if (h->active == i)
    layer.opacity = ui->page.opacity * (1 - .6f * (1 - cosf(1.5707963f * h->transition)));
  if (h->editing >= 0 && i != h->editing)
    layer.opacity *= 1 - .91f * ease_out(h->edit_progress);
  if (h->editing == i)
    return;
  icon(ui, ui_transform(layer, x, y - 25, 1, 0), a);
  const char *name = df_store_text_z(ui->store, f->id, DF_ATTR_NAME);
  caption(ui, layer, name ? name : "", x, y + 29, 170, 19, 0x343430ff, false);
}
static bool visit_icons(icare_ui *ui, ui_canvas sheet, target_pass *pass) {
  home_state *h = &ui->home;
  if (!h->icons)
    return true;
  df_view *visible = h->icons->result;
  ui_range_cursor cursor;
  if (!ui_range_sorted(&cursor, visible, pass ? UI_REVERSE : UI_FORWARD, ICON_Z, &h->icon_order))
    return false;
  uint32_t id;
  while (ui_range_next(&cursor, &id)) {
    int i = icon_slot(h, visible, id);
    if (i < 0)
      continue;
    ui_point p = contact_position(ui, i);
    ui_rect box = {p.x - 85, p.y - ui->ink.inset - 69, 170, 114};
    if (!ui_intersects(sheet, box))
      continue;
    if (!pass)
      paint_contact(ui, i, sheet, box);
    else {
      ui_point top = ui_global(sheet, (ui_point){p.x, box.y});
      offer_target(pass, (interaction){.id = id,
                                       .bounds = {top.x - 48, top.y, 96, box.h},
                                       .height = 5,
                                       .handler = CONTACT_PRESS});
    }
  }
  return true;
}
static void draw_picker(icare_ui *ui, ui_canvas c) {
  home_state *h = &ui->home;
  int i = h->editing;
  if (i < 0 || (size_t)i >= h->count)
    return;
  icon_picker(ui, c, contact_icon(ui, i));
  if (!ui->editing || ui->input != FRIEND_INPUT) {
    const char *name = df_store_text_z(ui->store, h->items[i].id, DF_ATTR_NAME);
    caption(ui, c, name ? name : "", 0, 54, 170, 19, 0x343430ff, false);
  }
}
bool hit_home(target_pass *pass, ui_canvas c) {
  icare_ui *ui = pass->ui;
  home_state *h = &ui->home;
  if (ui->nav.index != FRIENDS)
    return true;
  switch (pass->renderer) {
  case FRIEND_SHEET:
    return h->active >= 0 || h->editing >= 0 || h->invite || visit_icons(ui, c, pass);
  case FRIEND_ROWS:
    return !h->layout.active || h->closing || hit_rows(&h->layout, friend_row, pass);
  case FRIEND_PANEL:
    if (pass->background == PANEL_PRESS)
      offer_control(pass, PANEL_PRESS, RECTANGLE, 8, c.clip);
    break;
  default:
    break;
  }
  return true;
}
/* All of these renderers read the same page position. The picker reads
 * its anchor from contact geometry, independently of icon visibility. */
ui_canvas draw_home(icare_ui *ui, enum renderer draw, ui_canvas c) {
  home_state *h = &ui->home;
  ui_canvas sheet = ui_transform(c, 0, -h->scroll, 1, 0);
  float fade = h->active >= 0 ? ease_both(h->transition) : 0;
  sheet.opacity *= 1 - .965f * fade;
  task_layout *l = &h->layout;
  switch (draw) {
  case FRIEND_SHEET: {
    if (!position_icons(ui)) {
      ui->scene.failed = true;
      return (ui_canvas){0};
    }
    float limit = h->count > 6 ? 180 * ((h->count - 6) / 2) : 0;
    limit = fmaxf(limit, ink_bottom(&ui->ink, HOME_INK) + 40 - ui->page.clip.h);
    limit = fmaxf(limit, h->icon_bottom - ui->page.clip.h);
    if (h->canvas_limit != limit)
      set_ui(ui, CANVAS_LIMIT, limit);
    if (!ui_project_range(&h->icons, h->icons_by_y, sheet, UI_BY_Y, h->editing >= 0 ? 350 : 114) ||
        !visit_icons(ui, sheet, NULL))
      ui->scene.failed = true;
    return sheet;
  }
  case ICON_PICKER: {
    if (h->editing < 0 || (size_t)h->editing >= h->count)
      return (ui_canvas){0};
    ui_point p = contact_position(ui, h->editing);
    ui_canvas picker = ui_transform(sheet, p.x, p.y - ui->ink.inset - 25, 1, 0);
    draw_picker(ui, picker);
    return picker;
  }
  case HOME_DRAWINGS:
    return draw_ink(ui, &ui->views.home_ink, &ui->ink, sheet, HOME_INK, ui->scale);
  case FRIEND_PANEL:
    return full_page(ui);
  case FRIEND_TOOL: {
    if (h->active < 0 || ui->editing)
      return (ui_canvas){0};
    ui_canvas behind = full_page(ui);
    behind.opacity *= 1 - fade;
    draw_tools(ui, behind);
    return behind;
  }
  case FRIEND_ROWS:
    if (h->active >= 0 && !h->items[h->active].store && h->items[h->active].retry_at) {
      caption(ui, c, "Couldn’t open this list. Retrying…", c.clip.w / 2, 80, c.clip.w - 32, 17,
              0x686864ff, false);
      return c;
    }
    if (!l->active)
      return (ui_canvas){0};
    if (!draw_rows(l, friend_row))
      ui->scene.failed = true;
    return l->camera;
  case FRIEND_MOVING:
    if (!l->active || l->pinned >= l->count)
      return (ui_canvas){0};
    moving_friend_row(ui, l->page);
    return l->page;
  case FRIEND_DRAWINGS:
    if (!l->active)
      return (ui_canvas){0};
    return draw_ink(ui, &l->ink, &h->ink, l->page, MAIN_TASKS, ui->scale);
  case INVITATION:
    if (!(h->reveal > 0))
      return (ui_canvas){0};
    invite(ui, c);
    return c;
  default:
    return (ui_canvas){0};
  }
}
void home_submit(icare_ui *ui, const char *text) {
  home_state *h = &ui->home;
  if (strlen(text) > 120)
    return;
  if (ui->input == INVITE_INPUT) {
    state_write(ui, UI_INVITE_REQUEST, df_string_z(""));
    state_write(ui, INVITE_NAME, df_string_z(text));
    state_apply(ui);
    return;
  }
  if (h->editing < 0)
    return;
  contact *f = h->items + h->editing;
  df_edit_set(&ui->edit, f->id, DF_ATTR_NAME, df_string_z(text));
  ui_save(ui);
}
static void remember_icon(icare_ui *ui, int icon) {
  switch (icon_set(icon)) {
  case 0:
    set_ui(ui, FRIEND_SQUARE, icon);
    break;
  case 1:
    set_ui(ui, FRIEND_OBJECT, icon);
    break;
  case 2:
    set_ui(ui, FRIEND_ANIMAL, icon);
    break;
  }
}
void home_tick(icare_ui *ui, float dt) {
  home_state *h = &ui->home;
  df_store *store = h->active >= 0 ? h->items[h->active].store : NULL;
  if (h->ink.store != store)
    close_friend(ui);
  if (ui->nav.position >= 1)
    return;
  if (h->count && ui->nav.now >= h->next_icon_frame) {
    h->next_icon_frame = ui->nav.now + .04;
    ui->dirty = true;
  }
  if (h->editing < 0 && !motion_tick(ui, dt)) {
    snprintf(ui->error, sizeof(ui->error), "Cannot update icon positions");
    return;
  }
  if (h->active >= 0) {
    if (h->closing || h->transition < 1) {
      float transition = clamp(h->transition + (h->closing ? -dt : dt) / .30f, 0, 1);
      set_ui(ui, FRIEND_TRANSITION, transition);
      ui->dirty = true;
      if (!transition && h->closing) {
        set_ui(ui, ACTIVE_FRIEND, -1);
        set_ui(ui, FRIEND_CLOSING, false);
        close_friend(ui);
        return;
      }
    }
    if (h->heart_task && h->heart_progress < 1) {
      set_ui(ui, HEART_PROGRESS, fminf(1, h->heart_progress + dt / .32f));
      ui->dirty = true;
    }
    if (h->fling) {
      ui_scroll scroll = {h->offset, h->fling, h->limit};
      if (ui_step(&scroll, dt))
        ui->dirty = true;
      set_friend_offset(ui, scroll.offset);
      set_ui(ui, FRIEND_FLING, scroll.velocity);
    }
    if (!store)
      return;
    if (!h->drag) {
      uint32_t fields[] = {DF_ATTR_MAIN_LIST_WIDTH, DF_ATTR_MAIN_LIST_TOP_INSET};
      h->metrics =
          watch_attributes(store, fields, COUNT(fields), (df_closure){invalidate_home, &ui->dirty});
      h->drag = watch_attributes(store, (uint32_t[]){DF_ATTR_TASK_DRAG}, 1,
                                 (df_closure){invalidate_home, &ui->dirty});
      if (!h->drag || !h->metrics) {
        df_watch_remove(store, &h->drag);
        df_watch_remove(store, &h->metrics);
        return;
      }
    }
    uint32_t subject;
    float width = ui->ink.width, inset = ui->ink.inset;
    if (single_subject(h->metrics->result, 2, &subject)) {
      width = clamp(fact_real(store, subject, DF_ATTR_MAIN_LIST_WIDTH, width), 200, 1800);
      inset = fact_real(store, subject, DF_ATTR_MAIN_LIST_TOP_INSET, inset);
    }
    if (!h->ink.store && (!watch_preferences(ui, h->items + h->active) ||
                          !ink_start(&h->ink, store, &ui->dirty, width, inset, true) ||
                          !watch_tasks(&h->tasks, store, MAIN_TASKS, &ui->dirty))) {
      df_watch_remove(store, &h->drag);
      df_watch_remove(store, &h->metrics);
      close_friend(ui);
      return;
    }
    if (h->ink.width != width || h->ink.inset != inset) {
      h->ink.width = width;
      h->ink.inset = inset;
      h->ink.changed = ui->dirty = true;
    }
    if (!ink_refresh(&h->ink))
      return;
    if (h->drag_expiry && ui->nav.now >= h->drag_expiry) {
      ui->dirty = true;
      h->drag_expiry = 0;
    }
  }
  if (current_gesture(ui) == CONTACT && !ui->finger.dragged &&
      ui->nav.now - ui->finger.began > .42) {
    platform_feedback(false);
    set_ui(ui, EDITING_FRIEND, h->focus);
    set_ui(ui, FRIEND_EDIT_PROGRESS, 0);
    set_ui(ui, FRIEND_TRAVEL, 0);
    set_ui(ui, FRIEND_EDIT_CLOSING, false);
    int a = contact_icon(ui, h->focus);
    for (size_t i = 0; i < COUNT(first_icon); i++)
      remember_icon(ui, first_icon[i]);
    remember_icon(ui, a);
    set_gesture(ui, MENU_HELD);
    ui->dirty = true;
  }
  if (h->editing >= 0) {
    if (h->edit_closing || h->edit_progress < 1) {
      float progress = clamp(h->edit_progress + (h->edit_closing ? -dt : dt) / .2f, 0, 1);
      set_ui(ui, FRIEND_EDIT_PROGRESS, progress);
      if (h->edit_closing && !progress)
        set_ui(ui, EDITING_FRIEND, -1);
      ui->dirty = true;
    }
    if (h->edit_travel && current_gesture(ui) != CONTACT_EDIT) {
      float travel = h->edit_travel * expf(-24 * dt);
      set_ui(ui, FRIEND_TRAVEL, fabsf(travel) < .003f ? 0 : travel);
      ui->dirty = true;
    }
  }
  if (current_gesture(ui) != INVITE_PULL && h->reveal != (float)h->invite) {
    float reveal = h->reveal + (h->invite - h->reveal) * (1 - expf(-22 * dt));
    set_ui(ui, INVITE_REVEAL, fabsf(h->invite - reveal) < .008f ? h->invite : reveal);
    ui->dirty = true;
  }
  if (*h->notice && ui->nav.now >= h->notice_until) {
    state_write(ui, UI_NOTICE, df_string_z(""));
    ui->dirty = true;
  }
}
void home_down(icare_ui *ui, uint32_t id) {
  home_state *h = &ui->home;
  if (h->closing) {
    set_gesture(ui, BLOCK);
    return;
  }
  if (h->invite || h->active >= 0) {
    set_ui(ui, FRIEND_FLING, 0);
    set_ui(ui, ORIGIN_Y, h->offset);
    set_gesture(ui, HOME_BUTTON);
    return;
  }
  if (h->editing >= 0) {
    if (h->edit_closing) {
      set_gesture(ui, BLOCK);
      return;
    }
    set_ui(ui, FRIEND_CHOICE, contact_icon(ui, h->editing));
    set_ui(ui, FRIEND_AXIS, 0);
    set_ui(ui, FRIEND_TRAVEL, 0);
    set_gesture(ui, CONTACT_EDIT);
    return;
  }
  for (size_t i = 0; i < h->count; ++i) {
    if (h->items[i].id == id) {
      set_home_throw_velocity(ui, (ui_point){0});
      set_ui(ui, FOCUSED_FRIEND, (int)i);
      set_gesture(ui, CONTACT);
      set_origin(ui, contact_position(ui, i));
      return;
    }
  }
  set_gesture(ui, BLOCK);
}
void home_move(icare_ui *ui, ui_point p, enum gesture gesture) {
  home_state *h = &ui->home;
  float dy = p.y - ui->finger.start.y;
  if (gesture == CONTACT_EDIT && ui->finger.dragged) {
    float dx = p.x - ui->finger.start.x;
    int axis = h->edit_axis;
    if (!axis) {
      axis = fabsf(dx) > fabsf(dy) ? 1 : 2;
      set_ui(ui, FRIEND_AXIS, axis);
    }
    int start = icon_set(h->choice);
    float travel = (axis == 1 ? dx : dy) / 96;
    if (axis == 1)
      travel = clamp(travel, start - 2, start);
    set_ui(ui, FRIEND_TRAVEL, travel - roundf(travel));
  }
  if (gesture == HOME_BUTTON && h->invite && ui->finger.dragged) {
    float dx = p.x - ui->finger.start.x;
    if (fabsf(dx) > fabsf(dy)) {
      set_ui(ui, INVITE, false);
      gesture = PAGES;
      set_ui(ui, PAGE_POSITION, clamp(-dx / ui->page.clip.w, 0, 1));
    } else
      gesture = INVITE_PULL;
    set_gesture(ui, gesture);
  }
  if (gesture == INVITE_PULL)
    set_ui(ui, INVITE_REVEAL, clamp((h->invite ? 1 : 0) + dy / panel_height(ui), 0, 1));
  if (gesture == HOME_BUTTON && h->active >= 0)
    set_friend_offset(ui, clamp(ui->origin.y - dy, 0, h->limit));
}
void home_up(icare_ui *ui) {
  home_state *h = &ui->home;
  ui_point p = ui->finger.last;
  ui_rect r = ui->page.clip;
  if (current_gesture(ui) == INVITE_PULL)
    set_ui(ui, INVITE, h->reveal >= .5f);
  else if (current_gesture(ui) == HOME_BUTTON) {
    if (h->active >= 0) {
      if (!ui->finger.dragged) {
        if (current_capture(ui).group == HEART_PRESS && ui->pressed_task.id) {
          preference(ui, h->items + h->active, ui->pressed_task.id, true);
          return;
        }
        set_ui(ui, FRIEND_CLOSING, true);
      } else if (fabsf(p.x - ui->finger.start.x) > fmaxf(32, fabsf(p.y - ui->finger.start.y)))
        set_ui(ui, FRIEND_CLOSING, true);
      else
        set_ui(ui, FRIEND_FLING, clamp(ui->finger.velocity, -4000, 4000));
    } else {
      ui_rect field = introduction(r);
      float x = p.x - r.x, y = p.y - r.y;
      if (p.y > panel_height(ui) || ui->finger.dragged)
        set_ui(ui, INVITE, false);
      else if ((y >= 28 && y < 86 && (x >= field.x || !*h->name)) ||
               (*h->token && y >= 127 && y < 171 && !*h->name)) {
        set_ui(ui, INPUT, INVITE_INPUT);
        set_input_rect(ui, (ui_rect){r.x + field.x, r.y + field.y, field.w, field.h});
        set_ui(ui, REQUEST_EDIT, true);
      } else if (!h->busy) {
        if (y >= 28 && y < 86 && x < field.x && !*h->token && !*h->url)
          set_ui(ui, INVITE_COMMAND, 1);
        if (y >= 127 && y < 171) {
          if (*h->token)
            set_ui(ui, INVITE_COMMAND, 5);
          else if (*h->url && x >= r.w - 57)
            set_ui(ui, INVITE_COMMAND, 4);
          else if (*h->url && fabsf(x - r.w / 2) < 97)
            set_ui(ui, INVITE_COMMAND, x < r.w / 2 ? 2 : 3);
        }
      }
    }
  } else if (current_gesture(ui) == CONTACT) {
    if (!ui->finger.dragged) {
      set_ui(ui, FRIEND_TRANSITION, 0);
      set_ui(ui, FRIEND_CLOSING, false);
      set_ui(ui, ACTIVE_FRIEND, h->focus);
      set_friend_offset(ui, 0);
    } else {
      ui_point pos = contact_position(ui, h->focus);
      motion_release(ui, pos);
    }
  } else if (current_gesture(ui) == CONTACT_EDIT) {
    contact *f = h->items + h->editing;
    int icon = contact_icon(ui, h->editing);
    if (!ui->finger.dragged) {
      ui_point pos = contact_position(ui, h->editing);
      float y = p.y + h->scroll - pos.y, x = p.x - pos.x;
      int a = h->choice;
      if (fabsf(y - 29) < 16 && fabsf(x) < 84) {
        set_ui(ui, INPUT, FRIEND_INPUT);
        set_input_rect(ui, (ui_rect){pos.x - 70, pos.y - h->scroll + 18, 140, 28});
        set_ui(ui, REQUEST_EDIT, true);
        return;
      }
      int row = lroundf((y + 25) / 96), column = lroundf(x / 96);
      int set = icon_set(a) + column;
      if (!row && abs(column) == 1 && set >= 0 && set < 3) {
        icon = h->variants[set];
        set_ui(ui, FRIEND_AXIS, 1);
        set_ui(ui, FRIEND_TRAVEL, column);
      } else if (!column && row < 0 && row >= -2 && -row < icon_count[set]) {
        icon = variant(a, row);
        set_ui(ui, FRIEND_AXIS, 2);
        set_ui(ui, FRIEND_TRAVEL, row);
      } else {
        set_ui(ui, FRIEND_EDIT_CLOSING, true);
        return;
      }
    }
    if (icon == h->choice)
      return;
    platform_feedback(true);
    remember_icon(ui, icon);
    df_edit_set(&ui->edit, f->id, DF_ATTR_ASSET, df_string_z(assets[icon]));
    ui_save(ui);
  }
}
