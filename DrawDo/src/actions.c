#include "icare_ui.h"
static void set_task_menu(icare_ui *ui, task_menu v) {
  set_ui(ui, MENU_TASK, v.id);
  set_ui(ui, MENU_DEPARTING, v.departing);
  set_ui(ui, MENU_MASK, v.mask);
  set_ui(ui, MENU_DRAG_START, v.drag_start);
  set_ui(ui, MENU_INITIAL_MASK, v.initial_mask);
  set_ui(ui, MENU_ACTION, v.action);
  set_ui(ui, MENU_WEEKDAYS, v.weekdays);
  set_ui(ui, MENU_CLOSING, v.closing);
  set_ui(ui, MENU_ERASE, v.erase);
  set_ui(ui, MENU_COPY, v.copy);
  set_ui(ui, MENU_Y, v.y);
  set_ui(ui, MENU_OPEN, v.open);
  set_ui(ui, MENU_WEEK, v.week);
  set_ui(ui, MENU_DEPARTURE, v.departure);
  set_ui(ui, MENU_MORPH, v.morph);
}

static const float pi = 3.14159265f;
static ui_point quad(ui_point a, ui_point b, ui_point c, float t) {
  float u = 1 - t;
  return (ui_point){a.x * u * u + 2 * b.x * t * u + c.x * t * t,
                    a.y * u * u + 2 * b.y * t * u + c.y * t * t};
}
static void trace(ui_canvas c, ui_point *p, int n, float stroke, uint32_t color, float progress,
                  float head) {
  float total = 0;
  for (int i = 1; i < n; i++)
    total += hypotf(p[i].x - p[i - 1].x, p[i].y - p[i - 1].y);
  total *= progress;
  for (int i = 1; i < n; i++) {
    ui_point a = p[i - 1], b = p[i];
    float dx = b.x - a.x, dy = b.y - a.y, len = hypotf(dx, dy);
    if (!len)
      continue;
    if (total <= len + .001f || i == n - 1) {
      dx /= len;
      dy /= len;
      b = (ui_point){a.x + dx * total, a.y + dy * total};
      ui_draw_line(c, a, b, stroke, color);
      if (head) {
        ui_point pts[] = {{b.x - head * (dx + dy), b.y - head * (dy - dx)},
                          b,
                          {b.x - head * (dx - dy), b.y - head * (dy + dx)}};
        ui_draw_path(c, pts, 3, stroke, color);
      }
      return;
    }
    ui_draw_line(c, a, b, stroke, color);
    total -= len;
  }
}
void paint_box(ui_canvas c, const task_style *f, bool add, bool done, uint32_t color, float repeat,
               float check) {
  repeat = ease_both(repeat);
  check = ease_out(check);
  float h = f->checkbox_size * .402f;
  uint32_t outline = add ? f->add_color : f->checkbox_color;
  if (repeat < .7) {
    ui_point p[21];
    float radius = .66f + 5.34f * repeat;
    for (int i = 0; i < 4; i++)
      for (int j = 0; j < 5; j++) {
        float a = (i + j / 4.f) * pi / 2;
        p[i * 5 + j] = (ui_point){(i == 0 || i == 3 ? 1 : -1) * (h - radius) + radius * cosf(a),
                                  (i < 2 ? 1 : -1) * (h - radius) + radius * sinf(a)};
      }
    p[20] = p[0];
    ui_canvas frame = c;
    frame.opacity *= 1 - ease_out(repeat / .7f);
    for (int i = 1; i < 21; i++) {
      float t = (p[i].x + p[i].y + p[i - 1].x + p[i - 1].y) / (8 * h) + .5f;
      uint32_t tint = outline;
      for (int shift = 8; shift <= 24; shift += 8)
        tint += (unsigned)((255 - ((outline >> shift) & 255)) * .36f * t) << shift;
      ui_draw_line(frame, p[i - 1], p[i], f->checkbox_stroke, tint);
    }
  }
  if (repeat > 0) {
    ui_point path[15];
    for (int i = 0; i < 5; i++)
      path[i] =
          quad((ui_point){-7.548, -7.348}, (ui_point){-6.3, -8.7}, (ui_point){-3.7, -8.7}, i / 4.f);
    for (int i = 0; i < 9; i++)
      path[i + 5] =
          quad((ui_point){3.7, -8.7}, (ui_point){8.7, -8.7}, (ui_point){8.7, -3.7}, i / 8.f);
    path[14] = (ui_point){8.7, 5.2};
    float k = h / 8.7f * (1 + .07f * repeat);
    ui_canvas arrows = c;
    arrows.opacity *= fminf(1, repeat * 4);
    for (int i = 0; i < 2; i++)
      trace(ui_transform(arrows, 0, 0, k, i * pi), path, 15, 1.2f / k, 0xa2a69fff, repeat,
            2.9f * ease_out(fminf(1, repeat * 2)));
  }
  if (done && check > 0) {
    ui_point p[17];
    for (int i = 0; i < 9; i++) {
      p[i] = quad((ui_point){-4.9, -.1}, (ui_point){-2.9, 1.5}, (ui_point){-1.3, 3.6}, i / 8.f);
      p[8 + i] = quad((ui_point){-1.3, 3.6}, (ui_point){2, -1.2}, (ui_point){5.5, -4.3}, i / 8.f);
    }
    trace(ui_transform(c, 0, 0, h / 8.7f, 0), p, 17, f->check_stroke / 1.2f, color, check, 0);
  }
}
void menu_show(icare_ui *ui, uint32_t id) {
  int mask = task_mask(ui->store, id);
  set_task_menu(ui, (task_menu){.id = id, .mask = mask, .morph = mask != 0, .action = -1});
  set_ui(ui, PALETTE, false);
  ui->dirty = true;
}
void menu_hide(icare_ui *ui) {
  if (ui->menu.id && !ui->menu.departing)
    set_ui(ui, MENU_CLOSING, true);
  set_ui(ui, MENU_WEEKDAYS, false);
}
float menu_height(icare_ui *ui) {
  return ease_out(ui->menu.open) * (61 + 44 * ease_out(ui->menu.week));
}
/* Sunday is first on screen. Stored repeat bits start on Monday. */
static int weekday_bit(int column) { return 1 << ((column + 6) % 7); }
static float left(icare_ui *ui) {
  return fmaxf(0, fminf(task_defaults.margin_left, ui->page.clip.w - 256));
}
static ui_rect action_bounds(icare_ui *ui) { return (ui_rect){0, 0, 248, menu_height(ui)}; }
void hit_actions(target_pass *pass, ui_canvas c) {
  icare_ui *ui = pass->ui;
  ui_rect box = action_bounds(ui);
  if (ui->menu.closing || (!ui->nav.day_open && ui->nav.index != TASKS))
    return;
  offer_control(pass, MENU_PRESS, RECTANGLE, ACTION_HEIGHT,
                (ui_rect){c.x, c.y, box.w * c.a, box.h * c.a});
}
static void draw_actions(icare_ui *ui, ui_canvas page, ui_rect box) {
  task_menu *a = &ui->menu;
  float open = ease_out(a->open);
  ui_canvas c = ui_transform(ui_clip(page, box), box.w / 2, -7 * (1 - open), 1, 0);
  c.opacity *= open;
  const char *names[] = {"Erase", "Tomorrow", "Today &", "Repeat"};
  for (int i = 0; i < 4; i++) {
    float x = (i - 1.5f) * 62;
    ui_canvas b = ui_transform(c, x, 18.5f, 1, 0);
    uint32_t col = i == 3 && (a->weekdays || a->mask) ? 0xd63832ff : 0x77776fff;
    if (i == 0) {
      ui_point bin[] = {{-4.6f, -3.5f}, {-4.6f, 5.5f}, {-3.5f, 6.6f},
                        {3.5f, 6.6f},   {4.6f, 5.5f},  {4.6f, -3.5f}};
      ui_draw_path(b, bin, COUNT(bin), 1.75f, col);
      ui_draw_line(b, (ui_point){-6, -4}, (ui_point){6, -4}, 1.75f, col);
      ui_draw_line(b, (ui_point){-2, -6}, (ui_point){2, -6}, 1.75f, col);
    } else if (i == 1) {
      ui_point head[] = {{0, -6.3f}, {6.3f, 0}, {0, 6.3f}};
      ui_draw_line(b, (ui_point){-6.3f, 0}, (ui_point){6, 0}, 1.8f, col);
      ui_draw_path(b, head, 3, 1.8f, col);
    } else if (i == 3) {
      for (int j = 0; j < 2; j++) {
        ui_point arc[16];
        for (int k = 0; k < 16; k++) {
          float ang = pi * j + .3f + k * .161f;
          arc[k] = (ui_point){8 * cosf(ang), 8 * sinf(ang)};
        }
        trace(b, arc, 16, 1.45, col, 1, 3.3);
      }
    } else
      for (int j = 0; j < i; j++) {
        float u = (j - (i - 1) * .5f) * 7;
        ui_point p[] = {{u - 3, -7}, {u + 4, 0}, {u - 3, 7}};
        ui_draw_path(b, p, 3, 1.6, col);
      }
    caption(ui, c, names[i], x, 39, 62, 10, col, false);
    if (i == 2)
      caption(ui, c, "tomorrow", x, 51, 62, 10, col, false);
  }
  if (a->week > 0)
    for (int i = 0; i < 7; i++) {
      char day[2] = {"SMTWTFS"[i], 0};
      bool on = a->mask & weekday_bit(i);
      float x = (i - 3) * 248.f / 7;
      ui_canvas d = ui_transform(c, x, 78 + 5 * ease_out(a->week), 1, 0);
      d.opacity *= ease_out(a->week);
      caption(ui, d, day, 0, 0, 32, 17, on ? 0xd63832ff : 0x77776fff, false);
      if (on)
        ui_draw_line(d, (ui_point){-7, 12}, (ui_point){7, 12}, 1.35, 0xd63832ff);
    }
}
/* The menu follows the stored task bounds even when the task itself
 * is outside the viewport. Drawing the row has no side effects here. */
ui_canvas task_actions(icare_ui *ui) {
  task_layout *l = &ui->layout;
  if (!l->menu || !l->after_menu || l->after_menu > l->count || l->after_menu - 1 == l->pinned ||
      ui->menu.open <= 0)
    return (ui_canvas){0};
  ui_rect row = layout_box(l, l->after_menu - 1);
  float y = row.y + row.h;
  if (!isfinite(y))
    return (ui_canvas){0};
  if (ui->menu.y != y)
    set_ui(ui, MENU_Y, y);
  ui_canvas c = ui_transform(ui->task_canvas, left(ui), y, 1, 0);
  ui_rect box = action_bounds(ui);
  if (!ui_intersects(c, box))
    return (ui_canvas){0};
  draw_actions(ui, c, box);
  return c;
}
void menu_tick(icare_ui *ui, float dt) {
  task_menu *a = &ui->menu;
  if (ui->check_t < 1 && ui->check_id) {
    set_ui(ui, CHECK_PROGRESS, fminf(1, ui->check_t + dt / .18f));
    ui->dirty = true;
  }
  if (a->closing) {
    float open = fmaxf(0, a->open - dt / .18f);
    if (open)
      set_ui(ui, MENU_OPEN, open);
    else
      set_task_menu(ui, (task_menu){0});
    ui->dirty = true;
    return;
  }
  if (!a->id)
    return;
  float t = a->weekdays ? 1 : 0, repeat = a->mask ? 1 : 0;
  if (a->open < 1 || a->week != t || a->morph != repeat) {
    set_ui(ui, MENU_OPEN, fminf(1, a->open + dt / .28f));
    set_ui(ui, MENU_WEEK, a->week + clamp(t - a->week, -dt / .18f, dt / .28f));
    set_ui(ui, MENU_MORPH, a->morph + clamp(repeat - a->morph, -dt / .36f, dt / .36f));
    ui->dirty = true;
  }
  if (a->departing) {
    float progress = a->departure + dt / (a->erase ? .2f : .7f);
    ui->dirty = true;
    if (progress < 1)
      set_ui(ui, MENU_DEPARTURE, progress);
    else {
      if (a->erase)
        planner_title(ui->store, a->id, "", true);
      else
        planner_tomorrow(ui->store, a->id, a->copy);
      set_ui(ui, MENU_DEPARTING, 0);
      set_ui(ui, MENU_DEPARTURE, 0);
      if (!a->copy)
        set_task_menu(ui, (task_menu){0});
      set_ui(ui, MENU_COPY, false);
      set_ui(ui, MENU_ERASE, false);
    }
  }
}
static int letter(float x) { return (int)clamp(floorf(x * 7 / 248), 0, 6); }
void menu_down(void *ctx, uint32_t id, ui_point p) {
  (void)id;
  icare_ui *ui = ctx;
  task_menu *a = &ui->menu;
  if (!displayed(ui, TASK_ACTIONS)) {
    set_gesture(ui, BLOCK);
    return;
  }
  ui_point local = ui_local(ui->views.displayed[TASK_ACTIONS], p);
  if (local.y >= 61 && a->weekdays) {
    set_gesture(ui, WEEK);
    int start = letter(local.x);
    set_ui(ui, MENU_DRAG_START, start);
    set_ui(ui, MENU_INITIAL_MASK, a->mask);
    set_ui(ui, MENU_MASK, a->mask ^ weekday_bit(start));
  } else {
    set_gesture(ui, ACTION);
    set_ui(ui, MENU_ACTION, (int)local.x / 62);
  }
  ui->dirty = true;
}
void menu_move(icare_ui *ui, ui_point p) {
  /* A captured drag can outlive the row's visible camera. */
  if (!displayed(ui, TASK_ACTIONS))
    return;
  task_menu *a = &ui->menu;
  int end = letter(ui_local(ui->views.displayed[TASK_ACTIONS], p).x),
      lo = minimum(a->drag_start, end), hi = maximum(a->drag_start, end);
  int bits = 0;
  for (int i = lo; i <= hi; i++)
    bits |= weekday_bit(i);
  set_ui(ui, MENU_MASK,
         a->initial_mask & weekday_bit(a->drag_start) ? a->initial_mask & ~bits
                                                      : a->initial_mask | bits);
}
void menu_up(icare_ui *ui) {
  task_menu *a = &ui->menu;
  if (current_gesture(ui) == WEEK)
    planner_repeat(ui->store, a->id, a->mask);
  else if (!ui->finger.dragged) {
    if (a->action == 3)
      set_ui(ui, MENU_WEEKDAYS, !a->weekdays);
    else {
      set_ui(ui, MENU_DEPARTING, a->id);
      set_ui(ui, MENU_COPY, a->action == 2);
      set_ui(ui, MENU_ERASE, a->action == 0);
      set_ui(ui, MENU_DEPARTURE, 0);
    }
  }
}
