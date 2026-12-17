#include "icare_ui.h"
#include "platform.h"

static void set_tool_center(icare_ui *ui, ui_point v) {
  set_ui(ui, INK_CENTER_X, v.x);
  set_ui(ui, INK_CENTER_Y, v.y);
}

static void set_input_tap(icare_ui *ui, ui_point v) {
  set_ui(ui, INPUT_TAP_X, v.x);
  set_ui(ui, INPUT_TAP_Y, v.y);
}

static void set_input_axis(icare_ui *ui, ui_point v) {
  set_ui(ui, INPUT_AXIS_X, v.x);
  set_ui(ui, INPUT_AXIS_Y, v.y);
}

static float distance(ui_point a, ui_point b) { return hypotf(a.x - b.x, a.y - b.y); }
static int surface(icare_ui *ui) {
  return ui->nav.index == FRIENDS                         ? HOME_INK
         : ui->nav.index == CALENDAR && !ui->nav.day_open ? GRID_INK
                                                          : current_day(ui);
}
ui_canvas ink_canvas(icare_ui *ui) {
  ui_rect r = ui->page.clip;
  float y = ui->nav.index == FRIENDS                         ? ui->home.scroll
            : ui->nav.index == CALENDAR && !ui->nav.day_open ? ui->nav.grid_offset
                                                             : ui->task_scroll.offset;
  return ui_transform(ui->page, r.x, r.y - y, 1, 0);
}
static float shift(icare_ui *ui, ink_stroke *l) {
  return l->day > GRID_INK && ui->menu.id && l->top >= ui->menu.y ? menu_height(ui) : 0;
}
static ui_canvas text_canvas(ui_canvas c, ink_stroke *l) {
  ui_point a = l->points[0], b = l->points[1];
  return ui_transform(c, a.x, a.y, fmaxf(.01f, distance(a, b) / 20), atan2f(b.y - a.y, b.x - a.x));
}
void hit_tools(target_pass *pass, ui_canvas c) {
  icare_ui *ui = pass->ui;
  ui_rect box = c.clip;
  if (ui->palette || ui->tools.id) {
    offer_control(pass, TOOL_PRESS, RECTANGLE, 7, box);
    return;
  }
  ui_point p = ui->cursor;
  offer_control(pass, TOOL_PRESS, CIRCLE, 7, (ui_rect){p.x - 19, p.y - 19, 38, 38});
  offer_target(pass, (interaction){.id = UINT32_MAX - HANDLER_COUNT,
                                   .bounds = {p.x - 112, p.y - 112, 224, 224},
                                   .height = 2,
                                   .predicate = CIRCLE,
                                   .handler = TOOL_PRESS});
}
static void pencil(ui_canvas c, ui_point *p, size_t n, float width, float zoom, uint32_t color) {
  float radius = 1.5f * zoom;
  ui_point start = p[0];
  ui_draw_dot(c, start, radius, color);
  for (size_t i = 1; i < n; i++) {
    ui_point a = p[i], b = i + 1 < n ? p[i + 1] : a;
    float len = hypotf((a.x - p[i - 1].x) * 390 / fmaxf(1, width), a.y - p[i - 1].y);
    float target = (1.5f - .4f * fminf(1, len / (12 * zoom))) * zoom;
    radius += .22f * (target - radius);
    ui_point end = {(a.x + b.x) / 2, (a.y + b.y) / 2}, last = start;
    int steps = clamp(ceilf((distance(start, a) + distance(a, end)) / 2), 1, 32);
    for (int j = 1; j <= steps; j++) {
      float t = (float)j / steps, u = 1 - t;
      ui_point q = {u * u * start.x + 2 * u * t * a.x + t * t * end.x,
                    u * u * start.y + 2 * u * t * a.y + t * t * end.y};
      ui_draw_line(c, last, q, 2 * radius, color);
      last = q;
    }
    start = end;
  }
}
static void mark(ui_canvas c, ui_point *p, size_t n, float width, uint32_t color) {
  if (n == 1)
    ui_draw_rect(c, (ui_rect){p->x - width / 2, p->y - width / 2, width, width}, color);
  for (size_t i = 1; i < n; i++) {
    ui_point a = p[i - 1], b = p[i];
    float len = distance(a, b);
    ui_draw_rect(ui_transform(c, a.x, a.y, 1, atan2f(b.y - a.y, b.x - a.x)),
                 (ui_rect){0, -width / 2, len, width}, color);
  }
}
static ink_page *page_metrics(ink_cache *ink, int day) {
  ct_pair *pair = ct_map_get(&ink->pages, (uint32_t)day);
  return pair ? (ink_page *)pair->value : NULL;
}
uint64_t ink_revision(ink_cache *ink, int day) {
  ink_page *page = page_metrics(ink, day);
  return page ? page->revision : 0;
}
float ink_bottom(ink_cache *ink, int day) {
  ink_page *page = page_metrics(ink, day);
  return page ? page->bottom : 0;
}
static ui_rect text_box(ui_canvas t, const ink_stroke *l) {
  ui_point center = ui_global(t, (ui_point){l->text_width / 2, l->text_height / 2});
  float w = fabsf(t.a) * (l->text_width + 10) + fabsf(t.b) * (l->text_height + 10);
  float h = fabsf(t.b) * (l->text_width + 10) + fabsf(t.a) * (l->text_height + 10);
  return (ui_rect){center.x - w / 2, center.y - h / 2, w, h};
}
static bool text_label(icare_ui *ui, ink_cache *ink, ink_stroke *l, ui_label *label,
                       float raster_scale) {
  const char *text = df_view_text_z(ink->headers->result, l->id, DF_ATTR_TITLE);
  if (l->count < 3 || !text || !*text ||
      !ui_text_scaled(label, text, 20, ui->scale, l->width, ui->page.clip.h, l->tool == TYPE,
                      raster_scale))
    return false;
  if (raster_scale >= ui->scale) {
    l->text_width = label->content_width;
    l->text_height = label->h;
  }
  return true;
}
static ui_rect stroke_box(icare_ui *ui, ink_cache *ink, ink_stroke *l) {
  if (!l->count)
    return (ui_rect){0};
  if (l->tool >= TYPE) {
    // Use the maximum rotated layout for culling. Only rasterize when
    // the candidate reaches the viewport, then use exact bounds for taps.
    const char *text = df_view_text_z(ink->headers->result, l->id, DF_ATTR_TITLE);
    if (l->count < 3 || !text || !*text)
      return (ui_rect){0};
    ink_stroke limit = {.text_width = l->width, .text_height = ui->page.clip.h};
    return text_box(text_canvas((ui_canvas){.a = 1}, l), &limit);
  }
  float left = l->points[0].x, right = left;
  for (size_t i = 1; i < l->count; ++i) {
    left = fminf(left, l->points[i].x);
    right = fmaxf(right, l->points[i].x);
  }
  float pad = fmaxf(15, (l->tool >= MARKER ? 8 : 1.5f) * l->zoom);
  return (ui_rect){left - pad, l->top - pad, right - left + 2 * pad, l->bottom - l->top + 2 * pad};
}
static void extend_page(ink_page *page, ink_stroke *line) {
  page->extent = fmaxf(page->extent, line->bounds.h);
  page->bottom = fmaxf(page->bottom, line->bottom);
}
/* A full decode can change the slots. A streamed move changes one box.
 * The transient projection never leaves this device, even for a replica. */
bool index_ink(icare_ui *ui, ink_cache *ink) {
  if (ink->height != ui->page.clip.h || ink->scale != ui->scale)
    ink->reindex = true;
  if (!ink->reindex && !ink->moved)
    return true;
  ++ink->revision;
  size_t first = 0, end = ink->line_count;
  if (!ink->reindex) {
    int64_t slot = fact_int(ink->store, ink->moved, INK_SLOT, -1);
    if (slot >= 0 && (size_t)slot < end && ink->lines[slot].id == ink->moved) {
      first = (size_t)slot;
      end = first + 1;
    } else
      ink->reindex = true;
  }
  if (ink->reindex)
    for (size_t i = 0; i < ink->pages.size; ++i)
      *(ink_page *)ink->pages.items[i].value = (ink_page){0};
  df_edit *e = &ui->geometry_edit;
  for (size_t i = first; i < end; ++i) {
    ink_stroke *l = &ink->lines[i];
    ink_page *page = page_metrics(ink, l->day);
    if (!page) {
      page = calloc(1, sizeof(*page));
      if (!page || !ct_map_put(&ink->pages, (uint32_t)l->day, (uintptr_t)page)) {
        free(page);
        return false;
      }
    }
    ui_rect old = l->bounds;
    l->bounds = stroke_box(ui, ink, l);
    if (!ink->reindex && ((old.h >= page->extent && l->bounds.h < old.h) ||
                          (l->previous_bottom >= page->bottom && l->bottom < page->bottom))) {
      *page = (ink_page){0};
      for (size_t j = 0; j < ink->line_count; ++j)
        if (ink->lines[j].day == l->day)
          extend_page(page, &ink->lines[j]);
    } else
      extend_page(page, l);
    page->revision = ink->revision;
    l->previous_bottom = l->bottom;
    if (ink->reindex) {
      df_edit_set(e, l->id, INK_DAY, df_int(l->day));
      df_edit_set(e, l->id, INK_SLOT, df_int(i));
      df_slice z;
      if (df_store_get(ink->store, l->id, INK_Z, &z) == DF_ABSENT)
        df_edit_set(e, l->id, INK_Z, df_int(l->id));
    }
    if (l->bounds.h > 0)
      df_edit_set(e, l->id, INK_TOP, df_real(l->bounds.y));
    else
      df_edit_unset(e, l->id, INK_TOP);
  }
  if ((e->count || e->failed) && df_edit_apply(ink->store, e) != DF_OK)
    return false;
  ink->height = ui->page.clip.h;
  ink->scale = ui->scale;
  ink->reindex = false;
  ink->moved = 0;
  return true;
}

static ink_stroke *line_at(ink_layer *p, df_view *v, uint32_t id) {
  df_slice value;
  int64_t i;
  if (df_view_get(v, id, INK_SLOT, &value) != DF_OK || df_value_int(value, &i) != DF_OK || i < 0 ||
      (size_t)i >= p->ink->line_count)
    return NULL;
  ink_stroke *l = p->ink->lines + i;
  return l->day == p->day && l->id == id ? l : NULL;
}
static void draw_stroke(ink_layer *p, ink_stroke *l, ui_canvas c, ui_rect box) {
  icare_ui *ui = p->ui;
  ui_canvas b = ui_transform(c, 0, box.y - l->bounds.y, 1, 0);
  if (l->tool >= TYPE) {
    ui_label label;
    ui_canvas text = text_canvas(b, l);
    float raster_scale = p->raster_scale;
    if (c.scene == &ui->views.scratch)
      raster_scale *= hypotf(text.a, text.b);
    if (!text_label(ui, p->ink, l, &label, raster_scale))
      return;
    ui_draw_label(text, label, 0, 0, 0x000000ff);
  } else if (l->tool >= MARKER)
    mark(b, l->points, l->count, 16 * l->zoom, l->color);
  else
    pencil(b, l->points, l->count, p->ink->width, l->zoom, l->color);
}
static void stroke_target(target_pass *pass, ink_layer *layer, ink_stroke *l, ui_canvas c,
                          ui_rect box) {
  if (l->tool >= TYPE) {
    ui_canvas b = ui_transform(c, 0, box.y - l->bounds.y, 1, 0);
    box = text_box(text_canvas(b, l), l);
  } else {
    ui_point pos = ui_global(c, (ui_point){box.x, box.y});
    box.x = pos.x;
    box.y = pos.y;
  }
  offer_target(pass, (interaction){.id = l->id,
                                   .index = (size_t)(l - layer->ink->lines),
                                   .handler = INK_PRESS,
                                   .height = l->tool >= TYPE || layer->day == GRID_INK ? 4 : 1,
                                   .predicate = INK_PATH,
                                   .bounds = box});
}
static void ink_geometry_changed(void *ctx, df_view *view) {
  (void)view;
  ink_layer *layer = ctx;
  layer->changed = true;
  layer->ui->dirty = true;
}
void close_ink_layer(ink_layer *layer) {
  if (!layer->geometry)
    return;
  df_entities_free(&layer->ordered);
  df_watch_remove(layer->store, &layer->window);
  df_watch_remove(layer->store, &layer->geometry);
  *layer = (ink_layer){0};
}
static bool visit_ink(ink_layer *layer, ui_canvas c, target_pass *pass) {
  icare_ui *ui = layer->ui;
  if (!layer->window)
    return true;
  df_view *visible = layer->window->result;
  ui_range_cursor cursor;
  if (!ui_range_sorted(&cursor, visible, pass ? UI_REVERSE : UI_FORWARD, INK_Z, &layer->ordered))
    return false;
  uint32_t id;
  while (ui_range_next(&cursor, &id)) {
    ink_stroke *line = line_at(layer, visible, id);
    if (!line ||
        (layer->interactive && ui->editing && ui->input == INK_INPUT && id == ui->tools.id))
      continue;
    ui_rect box = line->bounds;
    if (c.scene != &ui->views.scratch)
      box.y += shift(ui, line);
    if (!ui_intersects(c, box))
      continue;
    if (pass)
      stroke_target(pass, layer, line, c, box);
    else
      draw_stroke(layer, line, c, box);
  }
  return true;
}
bool hit_ink(ink_layer *layer, ui_canvas c, target_pass *pass) {
  return !layer->interactive || visit_ink(layer, c, pass);
}
ui_canvas draw_ink(icare_ui *ui, ink_layer *layer, ink_cache *ink, ui_canvas c, int day,
                   float scale) {
  ink_page *page = page_metrics(ink, day);
  if (!page || layer->day != day || layer->store != ink->store)
    close_ink_layer(layer);
  if (!page)
    return (ui_canvas){0};
  if (!layer->geometry) {
    df_match fields[] = {{df_var(0), INK_DAY, df_const(df_int(day)), false},
                         {df_var(0), INK_TOP, df_var(1), true},
                         {df_var(0), INK_SLOT, df_var(2), true},
                         {df_var(0), INK_Z, df_var(3), true}};
    layer->ui = ui;
    layer->geometry = df_watch_query(ink->store, (df_query_spec){fields, COUNT(fields), false},
                                     (df_closure){ink_geometry_changed, layer});
    if (!layer->geometry) {
      c.scene->failed = true;
      return (ui_canvas){0};
    }
    layer->day = day;
    layer->ink = ink;
    layer->store = ink->store;
    layer->by_y = df_order(layer->geometry->result, INK_TOP);
  }
  layer->interactive = c.scene != &ui->views.scratch && ink == &ui->ink && day == surface(ui) &&
                       c.a == 1 && ui->home.active < 0 && !ui->home.invite && ui->home.editing < 0;
  layer->raster_scale = scale;
  float extent = page->extent + (day > GRID_INK && ui->menu.id ? menu_height(ui) : 0);
  if (!layer->by_y || !ui_project_range(&layer->window, layer->by_y, c, UI_BY_Y, extent) ||
      !visit_ink(layer, c, NULL))
    c.scene->failed = true;
  return c;
}
bool stroke_contains(icare_ui *ui, const interaction *hit, ui_point p) {
  if (!displayed(ui, hit->renderer) || hit->index >= ui->ink.line_count)
    return false;
  ink_stroke *l = ui->ink.lines + hit->index;
  if (l->id != hit->id || !l->count || l->day != surface(ui))
    return false;
  ui_canvas b = ui_transform(ui->views.displayed[hit->renderer], 0, shift(ui, l), 1, 0);
  if (l->tool >= TYPE && l->count >= 3) {
    ui_point q = ui_local(text_canvas(b, l), p);
    return l->text_height > 0 && q.x >= -4 && q.x <= l->text_width + 5 && q.y >= -5 &&
           q.y < l->text_height + 4;
  }
  ui_point q = ui_local(b, p);
  for (size_t i = 0; i < l->count; i++) {
    ui_point a = l->points[i ? i - 1 : 0], z = l->points[i];
    float x = z.x - a.x, y = z.y - a.y;
    float t = clamp(((q.x - a.x) * x + (q.y - a.y) * y) / fmaxf(.001f, x * x + y * y), 0, 1);
    if (distance((ui_point){a.x + t * x, a.y + t * y}, q) < (l->tool >= MARKER ? 14 : 10))
      return true;
  }
  return false;
}
static ink_stroke *selected(icare_ui *ui) {
  for (size_t i = 0; i < ui->ink.line_count; i++)
    if (ui->ink.lines[i].id == ui->tools.id && ui->ink.lines[i].count)
      return &ui->ink.lines[i];
  return NULL;
}
static ui_point handle(icare_ui *ui, ink_stroke *l, int i) {
  float x0 = l->points[0].x, x1 = x0;
  for (size_t j = 1; j < l->count; j++) {
    x0 = fminf(x0, l->points[j].x);
    x1 = fmaxf(x1, l->points[j].x);
  }
  ui_point p = ui_global(ink_canvas(ui), (ui_point){(x0 + x1) / 2, (l->top + l->bottom) / 2});
  float w = x1 - x0, h = l->bottom - l->top;
  if (l->tool >= TYPE && l->count >= 3) {
    ui_canvas frame = text_canvas(ink_canvas(ui), l);
    p = ui_global(frame, (ui_point){l->text_width / 2, l->text_height / 2});
    w = fabsf(frame.a) * l->text_width + fabsf(frame.b) * l->text_height;
    h = fabsf(frame.b) * l->text_width + fabsf(frame.a) * l->text_height;
  }
  p.y += shift(ui, l);
  float a = i * 1.5707963f + ui->tools.rotation;
  ui_rect r = ui->page.clip;
  return (ui_point){clamp(p.x + sinf(a) * fmaxf(40, w / 2 + 25), r.x + 15, r.x + r.w - 15),
                    clamp(p.y - cosf(a) * fmaxf(40, h / 2 + 25), r.y + 15, r.y + r.h - 15)};
}
float ink_editor_y(const icare_ui *ui, float y, float top, float bottom) {
  // Project both local axes. The wrap column can extend far past the actual text.
  float dx = ui->input_axis.y * ui->input_content_width;
  float dy = ui->input_axis.x * ui->edit_height;
  float low = top - fminf(dx, 0) - fminf(dy, 0);
  float high = bottom - fmaxf(dx, 0) - fmaxf(dy, 0);
  if (low <= high)
    return clamp(y, low, high);
  // A zoomed drawing may exceed the viewport. Keep the tapped line accessible.
  float hit = ui->input_axis.y * ui->input_tap.x + ui->input_axis.x * ui->input_tap.y;
  return clamp(y + hit, top, bottom) - hit;
}
void type_at(icare_ui *ui, int index) {
  ui_point p = ui->cursor;
  float w;
  set_input_axis(ui, (ui_point){1, 0});
  set_input_tap(ui, (ui_point){0});
  set_ui(ui, INPUT_PLACE, index >= 0);
  if (index < 0) {
    p.x = clamp(p.x - 11, ui->page.clip.x, ui->page.clip.x + ui->page.clip.w - 40);
    p.y = clamp(p.y - 12, 0, viewport_height(ui) - 30);
    ui_point o = ui_local(ink_canvas(ui), p), pts[] = {o, {o.x + 20, o.y}, {o.x, o.y + 20}};
    uint32_t id = 0;
    if (!ink_update(&ui->ink, &id, surface(ui), ui->color, pts, 3))
      return;
    set_ui(ui, SELECTED_INK, id);
    w = clamp(ui->page.clip.x + ui->page.clip.w - p.x - 10, 40, 320);
    df_edit_set(&ui->edit, id, DF_ATTR_DRAWING_TEXT_WIDTH, df_real(w));
    ui_save(ui);
  } else {
    ink_stroke *l = ui->ink.lines + index;
    if (l->count < 3)
      return;
    set_ui(ui, SELECTED_INK, l->id);
    ui_canvas frame = text_canvas(ui_transform(ink_canvas(ui), 0, shift(ui, l), 1, 0), l);
    set_input_axis(ui, (ui_point){frame.a, frame.b});
    set_input_tap(ui, ui_local(frame, ui->finger.last));
    p = (ui_point){frame.x, frame.y};
    w = l->width;
  }
  set_ui(ui, INPUT, INK_INPUT);
  set_ui(ui, REQUEST_EDIT, true);
  set_input_rect(ui, (ui_rect){p.x, p.y, w, 30});
  set_ui(ui, PALETTE, false);
  set_gesture(ui, BLOCK);
  ui->dirty = true;
}
static void draw(icare_ui *ui, ui_point cursor) {
  ui_point p = ui_local(ink_canvas(ui), cursor);
  if (ui->color == ERASER) {
    uint32_t stroke = hit_id(ui, cursor, INK_PRESS);
    if (stroke)
      ink_remove(&ui->ink, stroke);
    interaction hit = hit_at(ui, cursor, ROW_PRESS);
    if (hit.id && distance(cursor, (ui_point){hit.bounds.x + 24, hit.bounds.y + 26}) < 15 &&
        fact_bool(ui->store, hit.id, DF_ATTR_DONE))
      task_toggle(ui->store, hit.id, tool_names[ui->tools.variant[0]]);
  } else if (ui->color >= TYPE)
    type_at(ui, -1);
  else if (!ui->npoints || distance(ui->points[ui->npoints - 1], p) > .5) {
    if (!ct_array_reserve(&ui->points, &ui->point_capacity, ui->npoints + 1, sizeof(ui_point)))
      return;
    ui->points[ui->npoints++] = p;
    uint32_t id = ui->tools.id;
    if (ink_update(&ui->ink, &id, surface(ui), ui->color, ui->points, ui->npoints))
      set_ui(ui, SELECTED_INK, id);
  }
  ui->dirty = true;
}
static int family(int i) { return i < ERASER ? 0 : i == ERASER ? 1 : i < TYPE ? 2 : 3; }
static const int first[] = {0, ERASER, MARKER, TYPE, TOOL_COUNT};
enum { ACROSS = 1, DOWN = 2 };
typedef struct {
  int before, after;
  float step;
} ribbon;
static ribbon slots(icare_ui *ui, int axis) {
  ui_rect r = full_page(ui).clip;
  int f = family(ui->color);
  bool x = axis == ACROSS;
  float at = x ? ui->cursor.x - r.x : ui->cursor.y - r.y;
  float space = x ? r.w : r.h, step = x ? 60 : 44;
  int count = x ? 3 : first[f + 1] - first[f];
  int low = fmaxf(0, floorf((at - 26) / step)), high = fmaxf(0, floorf((space - at - 26) / step));
  int before = minimum(low, maximum(count / 2, count - 1 - high));
  return (ribbon){before, minimum(high, count - 1 - before), step};
}
static int wrap(int index, int n) { return (index % n + n) % n; }
static int item_at(instruments *t, int start, int axis, int step) {
  int f = family(start);
  if (axis == ACROSS)
    return t->variant[wrap(f + step, 4)];
  return first[f] + wrap(start - first[f] + step, first[f + 1] - first[f]);
}
static void choose(icare_ui *ui, int i) {
  if (i == ui->color)
    return;
  platform_feedback(true);
  set_ui(ui, COLOR, i);
  switch (family(i)) {
  case 0:
    set_ui(ui, PENCIL, i);
    break;
  case 1:
    set_ui(ui, ERASER, i);
    break;
  case 2:
    set_ui(ui, MARKER, i);
    break;
  case 3:
    set_ui(ui, TYPEFACE, i);
    break;
  }

  df_edit_set(&ui->edit, 0, DF_ATTR_COLOR, df_string_z(tool_names[i]));
  df_edit_set(&ui->edit, 0, DF_ATTR_PENCIL_COLOR,
              df_string_z(tool_names[family(i) == 0 ? i : ui->tools.variant[0]]));
  ui_save(ui);
  ui->dirty = true;
}
static ui_point grip(icare_ui *ui) {
  return (ui_point){ui->cursor.x + ui->tools.grip.x, ui->cursor.y + ui->tools.grip.y};
}
static void thumb_pad(ui_canvas c, ui_point p, float alpha) {
  c = ui_transform(c, p.x, p.y, 70.f / 60, 0);
  c.opacity *= alpha;
  ui_point pad[39];
  int n = 0;
  for (int i = 0; i <= 18; i++) {
    float a = i * 3.141593f / 18;
    pad[n++] = (ui_point){-20 * cosf(a), -5 - 21 * sinf(a)};
  }
  for (int i = 0; i <= 18; i++) {
    float a = i * 3.141593f / 18;
    pad[n++] = (ui_point){18 * cosf(a), 13 + 13 * sinf(a)};
  }
  pad[n] = pad[0];
  ui_draw_convex(c, pad, n, 0xf0f0ece6);
  ui_draw_path(c, pad, n + 1, .8f, 0xc3c4bcff);
}
static void glyph(icare_ui *ui, ui_canvas c, int i) {
  if (i < ERASER)
    ui_draw_dot(c, (ui_point){0}, 1.5, tool_colors[i]);
  else if (i == ERASER) {
    ui_draw_line(c, (ui_point){-6, -6}, (ui_point){6, 6}, 1.8, tool_colors[i]);
    ui_draw_line(c, (ui_point){-6, 6}, (ui_point){6, -6}, 1.8, tool_colors[i]);
  } else if (i < TYPE)
    ui_draw_rect(c, (ui_rect){-8, -8, 16, 16}, tool_colors[i]);
  else
    caption(ui, c, "Aa", 0, 0, 40, 20, 0x000000ff, i == TYPE);
}
static void paint_ribbon(icare_ui *ui, ui_canvas page, int axis, float reveal) {
  instruments *t = &ui->tools;
  ribbon r = slots(ui, axis);
  float travel = axis == t->axis ? t->travel : 0;
  if (axis == DOWN && !r.before && !r.after)
    travel = 0;
  bool across = axis == ACROSS;
  bool horizontal_motion = t->axis == ACROSS && t->travel != 0;
  for (int i = -r.before - 1; i <= r.after + 1; i++) {
    if (!i && across != horizontal_motion)
      continue;
    if (i && !travel && (i < -r.before || i > r.after))
      continue;
    float delta = i + travel;
    float edge = (delta < 0 ? r.before : r.after) * r.step;
    float offset = delta * r.step;
    float opacity = clamp(((edge ? edge : 32) + 24 - fabsf(offset)) / 32, 0, 1);
    if (!i)
      opacity = 1;
    if (!across && horizontal_motion)
      opacity *= fmaxf(0, 1 - 2 * fabsf(t->travel));
    if (opacity <= 0 || (!i && !reveal))
      continue;
    if (i)
      opacity *= reveal;
    ui_canvas c = ui_transform(page, ui->cursor.x + (across ? offset * reveal : 0),
                               ui->cursor.y + (across ? 0 : offset * reveal),
                               1 - .1f * fminf(1, fabsf(delta)), 0);
    c.opacity *= opacity;
    glyph(ui, c, item_at(t, ui->color, axis, i));
  }
}
void draw_tools(icare_ui *ui, ui_canvas page) {
  instruments *t = &ui->tools;
  ink_stroke *l = selected(ui);
  if (l && current_gesture(ui) != DRAW) {
    ui_canvas label = ui->page;
    label.opacity = page.opacity;
    const char *labels[] = {"×", "↻", "↗", "✥"};
    for (int i = 0; i < 4; i++) {
      ui_point p = handle(ui, l, i);
      caption(ui, label, labels[i], p.x, p.y, 36, 23, 0x66665fff, false);
    }
  }
  if (t->pad > 0)
    thumb_pad(page, grip(ui), ease_out(t->pad));
  float reveal = ease_out(t->reveal);
  if (!reveal) {
    glyph(ui, ui_transform(page, ui->cursor.x, ui->cursor.y, 1, 0), ui->color);
    return;
  }
  paint_ribbon(ui, page, ACROSS, reveal);
  paint_ribbon(ui, page, DOWN, reveal);
  ui_canvas c = page;
  c.opacity *= reveal;
  ui_point ring[49];
  for (int k = 0; k < 49; k++)
    ring[k] = (ui_point){ui->cursor.x + 17 * cosf(k * .1308997f),
                         ui->cursor.y + 17 * sinf(k * .1308997f)};
  ui_draw_path(c, ring, COUNT(ring), 1.05f, 0x96968dff);
  const char *names[] = {"Black pencil",
                         "Red pencil",
                         "Orange pencil",
                         "Green pencil",
                         "Blue pencil",
                         "Purple pencil",
                         "Eraser",
                         "Yellow highlighter",
                         "Pink highlighter",
                         "Orange highlighter",
                         "Green highlighter",
                         "Blue highlighter",
                         "Dekko",
#if defined(__APPLE__)
                         "SF Pro"
#elif defined(__ANDROID__)
                         "Roboto"
#else
                         "System"
#endif
  };
  ui_rect r = ui->page.clip;
  float x =
      clamp(ui->cursor.x + (ui->cursor.x > r.x + r.w / 2 ? -84 : 84), r.x + 60, r.x + r.w - 56);
  caption(ui, c, names[ui->color], x, clamp(ui->cursor.y - 40, r.y + 10, r.y + r.h - 10), 112, 12,
          0x66665eff, false);
}
static bool tool_down(icare_ui *ui, ui_point p) {
  instruments *t = &ui->tools;
  set_tool_velocity(ui, (ui_point){0});
  ink_stroke *l = selected(ui);
  if (l) {
    for (int i = 0; i < 4; i++)
      if (distance(handle(ui, l, i), p) < 21) {
        if (!ct_array_reserve(&t->before, &t->capacity, l->count, sizeof(ui_point)))
          return false;
        memcpy(t->before, l->points, sizeof(ui_point) * l->count);
        ui_point center = {0};
        for (size_t j = 0; j < l->count; j++) {
          center.x += l->points[j].x / l->count;
          center.y += l->points[j].y / l->count;
        }
        if (l->tool >= TYPE && l->count >= 3)
          center = ui_global(text_canvas((ui_canvas){.a = 1}, l),
                             (ui_point){l->text_width / 2, l->text_height / 2});
        set_tool_center(ui, center);
        set_ui(ui, INK_ZOOM, l->zoom);
        set_ui(ui, INK_HANDLE, i);
        set_gesture(ui, INK_HANDLE);
        return true;
      }
    set_ui(ui, SELECTED_INK, 0);
    ui->dirty = true;
    set_gesture(ui, BLOCK);
    return true;
  }
  if (ui->palette) {
    float dx = p.x - ui->cursor.x, dy = p.y - ui->cursor.y;
    int axis = fabsf(dx) > fabsf(dy) ? ACROSS : DOWN;
    ribbon r = slots(ui, axis);
    float offset = axis == ACROSS ? dx : dy;
    int slot = lroundf(offset / r.step);
    if (fminf(fabsf(dx), fabsf(dy)) < 26 && slot >= -r.before && slot <= r.after &&
        fabsf(offset - slot * r.step) <= 26) {
      set_gesture(ui, PALETTE);
      set_ui(ui, TOOL_PRESSED, item_at(t, ui->color, axis, slot));
      set_ui(ui, TOOL_START, ui->color);
      set_ui(ui, RIBBON_SLOT, slot);
      set_ui(ui, RIBBON_AXIS, slot ? axis : 0);
      set_ui(ui, RIBBON_TRAVEL, 0);
      return true;
    }
    if (distance(p, grip(ui)) > 42) {
      set_ui(ui, PALETTE, false);
      ui->dirty = true;
      set_gesture(ui, BLOCK);
      return true;
    }
  } else {
    float d = distance(p, ui->cursor);
    if (d > 112)
      return false;
    if (d > 1)
      set_tool_grip(
          ui, (ui_point){(p.x - ui->cursor.x) * 73.756f / d, (p.y - ui->cursor.y) * 73.756f / d});
  }
  set_origin(ui, ui->cursor);
  set_gesture(ui, TOOL);
  set_ui(ui, SELECTED_INK, 0);
  return true;
}
void cursor_down(void *context, uint32_t id, ui_point p) {
  (void)id;
  icare_ui *ui = context;
  if (!tool_down(ui, p))
    set_gesture(ui, BLOCK);
}
void tool_move(icare_ui *ui, ui_point p, double now) {
  (void)now;
  instruments *t = &ui->tools;
  enum gesture gesture = current_gesture(ui);
  float dx = p.x - ui->finger.start.x, dy = p.y - ui->finger.start.y;
  if (gesture == INK_HANDLE && t->handle) {
    ink_stroke *l = selected(ui);
    if (!l || l->count > t->capacity)
      return;
    ui_point o = t->center, q = ui_global(ink_canvas(ui), o);
    q.y += shift(ui, l);
    float angle = t->handle == 1 ? atan2f(p.y - q.y, p.x - q.x) -
                                       atan2f(ui->finger.start.y - q.y, ui->finger.start.x - q.x)
                                 : 0;
    float k = t->handle == 2
                  ? clamp(distance(q, p) / fmaxf(1, distance(q, ui->finger.start)), .12, 8)
                  : 1;
    set_ui(ui, INK_ROTATION, angle);
    for (size_t i = 0; i < l->count; i++) {
      float x = t->before[i].x - o.x, y = t->before[i].y - o.y;
      l->points[i] =
          (ui_point){o.x + k * (x * cosf(angle) - y * sinf(angle)) + (t->handle == 3 ? dx : 0),
                     o.y + k * (x * sinf(angle) + y * cosf(angle)) + (t->handle == 3 ? dy : 0)};
    }
    df_edit_set(&ui->ink.edit, l->id, DF_ATTR_DRAWING_SCALE, df_real(k * t->zoom));
    ink_update(&ui->ink, &l->id, l->day, l->tool, l->points, l->count);
  } else if (gesture == PALETTE && ui->finger.dragged) {
    int axis = t->axis;
    if (!axis) {
      axis = fabsf(dx) > fabsf(dy) ? ACROSS : DOWN;
      set_ui(ui, RIBBON_AXIS, axis);
    }
    ribbon r = slots(ui, axis);
    if (axis == DOWN && !r.before && !r.after)
      return;
    float slide = (axis == ACROSS ? dx : dy) / r.step;
    int step = -lroundf(slide);
    set_ui(ui, RIBBON_TRAVEL, slide + step);
    choose(ui, item_at(t, t->tool, axis, step));
  } else if (gesture == DRAW || (gesture == TOOL && ui->finger.dragged)) {
    ui_rect r = ui->page.clip;
    ui_point cursor = {clamp(ui->origin.x + dx, r.x, r.x + r.w),
                       clamp(ui->origin.y + dy, 0, viewport_height(ui))};
    set_cursor(ui, cursor);
    if (gesture == DRAW)
      draw(ui, cursor);
  }
}
void tool_up(icare_ui *ui) {
  instruments *t = &ui->tools;
  enum gesture gesture = current_gesture(ui);
  if (gesture == INK_HANDLE) {
    if (!t->handle && !ui->finger.dragged) {
      ink_remove(&ui->ink, t->id);
      set_ui(ui, SELECTED_INK, 0);
    }
  } else if (gesture == TOOL && !ui->finger.dragged) {
    bool opening = !ui->palette;
    set_ui(ui, PALETTE, opening);
    if (opening) {
      ui_rect r = ui->page.clip;
      set_tool_grip(ui, (ui_point){ui->cursor.x > r.x + r.w - 86 ? -48 : 48,
                                   ui->cursor.y > r.y + r.h - 95 ? -56 : 56});
      set_ui(ui, RIBBON_TRAVEL, 0);
    }
  } else if (gesture == PALETTE && !ui->finger.dragged) {
    if (ui->color == t->pressed)
      set_ui(ui, PALETTE, false);
    else {
      set_ui(ui, RIBBON_TRAVEL, t->slot);
      choose(ui, t->pressed);
    }
  } else if (gesture == DRAW) {
    set_ui(ui, SELECTED_INK, 0);
    ui->npoints = 0;
  }
}
void tool_tick(icare_ui *ui, double now, float dt) {
  instruments *t = &ui->tools;
  enum gesture gesture = current_gesture(ui);
  if (gesture == TOOL && !ui->finger.dragged && now - ui->finger.began >= .32) {
    gesture = DRAW;
    set_gesture(ui, gesture);
    platform_feedback(false);
    draw(ui, ui->cursor);
    // A text editor can take focus before the physical release reaches
    // the canvas. End the hold now, while BLOCK still owns the pointer.
    if (ui->color >= TYPE && state_apply(ui) && current_gesture(ui) == BLOCK) {
      icare_ui_pointer_up(ui, ui->finger.id, now);
      gesture = current_gesture(ui);
    }
  }
  bool pad = ui->palette || gesture == DRAW || (gesture == TOOL && ui->finger.dragged);
  if (t->reveal != ui->palette || t->pad != pad) {
    set_ui(ui, PICKER_REVEAL, t->reveal + clamp(ui->palette - t->reveal, -dt / .24f, dt / .24f));
    set_ui(ui, PAD_OPACITY, t->pad + clamp(pad - t->pad, -dt / .22f, dt / .10f));
    ui->dirty = true;
  }
  if (t->travel && gesture != PALETTE) {
    float travel = t->travel * expf(-22 * dt);
    set_ui(ui, RIBBON_TRAVEL, fabsf(travel) < .003f ? 0 : travel);
    ui->dirty = true;
  }
  if (gesture == IDLE && hypotf(t->velocity.x, t->velocity.y) > 8) {
    ui_rect r = ui->page.clip;
    float k = expf(-8 * dt);
    set_ui(ui, CURSOR_X, clamp(ui->cursor.x + t->velocity.x * dt, r.x, r.x + r.w));
    set_ui(ui, CURSOR_Y, clamp(ui->cursor.y + t->velocity.y * dt, 0, viewport_height(ui)));
    set_ui(ui, TOOL_VX, t->velocity.x * k);
    set_ui(ui, TOOL_VY, t->velocity.y * k);
    ui->dirty = true;
  }
}
