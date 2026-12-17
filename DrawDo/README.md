# iCare Native

This is the native iOS and Android app built with DrawDo. iCare is the Flutter
reference. The two apps have separate sandboxes and identities. iCare Native
keeps the prototype bundle ID `dev.drawdo.app` and key alias `drawdo-app-v1`
so existing native test data survives upgrades.

## Try it

- Tap the empty square to add a task. Tap a title to edit it. Return saves.
  Submit an empty title to remove the task. Drag the square to reorder.
- Hold a task for Erase, Tomorrow, Today & tomorrow, and Repeat. Drag over
  the day letters and reverse direction to adjust the selected range.
- Swipe left to the calendar. Tap a miniature to open the day. Swipe between
  days, pull down to dismiss, or tap whitespace. The arrow returns to today.
- Double tap unclaimed space to move the cursor. Tap the cursor for the tool
  picker. Swipe horizontally for tools and vertically for variants. Hold the
  pad to draw, highlight, erase or type. Hold a drawing for its handles.
- Swipe right from the main list to Friends. Pull down for invitations.
  Drag or toss icons to move them. Hold an icon to change it or edit the name.
  Tap an icon to open the shared list and use the hearts there.

## Differences from iCare

The native invitation UI currently manages one outgoing link at a time.
The development URL scheme is `icare-native://invite/<token>`. Production
HTTPS association, cold launch handling on iOS, full invitation history,
relationship removal and notification delivery still need integration.
The editor for rotated text uses a rectangular platform overlay. Friend lists
fade the background without the Flutter backdrop blur. Accessibility outside
the main task list still needs refinement.

## Build

Keep `../turtle_software`, the fonts under `icare/assets/fonts/`, and the
sprite sheet at `friends-app/assets/art.bin` available. From the workspace root,
run the following commands as needed. The simulator script targets a booted
arm64 iPhone simulator, or accepts its UDID as the first argument.

```sh
DrawDo/tools/simulator.sh
python3 DrawDo/tools/build_ios.py run --team TEAM --device DEVICE
python3 DrawDo/tools/build_android.py build
python3 DrawDo/tools/build_android.py run --serial SERIAL
```

The default iOS build uses a separate account. For an in-place upgrade from
Flutter iCare, back up Documents first and use `build_ios.py run --upgrade-icare`
with the original signing team. This replaces the Flutter app. It requires the
existing Keychain identity and initialized schema 9 database in
`Documents/native-datafriend-v1/owner`. Datafriend checks that the owner
matches before sync. The upgrade build is in `DrawDo/build/ios-icare`.

Android produces a debug-signed arm64 APK at `DrawDo/build/android/DrawDo.apk`.
The simulator build uses its own Keychain entitlement. On a device, the native
text overlay stays in place through presentation of the replacement frame.
The simulator waits two frames because it lacks Metal presentation callbacks.

## Design

- [main.c](src/main.c) owns the database, native editor and event loop.
  Socket readiness and deadlines wake the owner thread independently of rendering.
- iCare writes app-wide facts to entity zero by convention. Readers query
  by attribute. [state.c](src/state.c) binds one subject variable across
  each group of attributes and reads the matching entity from the result.
  Each group expects a single matching entity. [state_fields.def](src/state_fields.def)
  groups pointer capture, gestures, navigation, the task menu, drawing tools,
  friends, invitations and editing into separate subscriptions.
  Startup seeds the transient facts once. Handlers use `set_ui` to stage
  named facts and `state_apply` to publish the batch. Query callbacks update
  the typed C fields. Calculations that depend on a pending value use a
  handler-local variable. `current_gesture` reads the transient `UI_GESTURE`
  query directly. The capture identifies the target, while the gesture can
  change from a tap to a drag without changing targets. Reordering
  owns the main and day drag subscriptions and the temporary glide clock.
  Calendar pulls, picker travel, heart fills and local and remote reorder gaps
  use the same transient attributes as the rest of the gestures.
  Each input sample updates the current pointer. Multiple samples can arrive
  between renders. The initial projection and rollback refreshes never
  replay a gesture.
- Each frame publishes monotonic time as a transient `FRAME_TIME` fact.
  On release, a task temporarily subscribes to that attribute. The callback
  eases its position toward the row’s current layout bounds over 240 ms.
  The main list shares the same `taskDrag` coordinates during drag and release.
  Calendar day positions and the glide parameters stay transient. Finishing or
  interrupting the glide clears the position and removes the subscription.
- Only scoped stores can host the UI. Closing the store discards touches,
  selections, animation progress and per-day scroll positions. A device-local
  checkpoint restores the current page, day, scroll positions and cursor.
  The first launch after an upgrade imports the old navigation file.
  [motion.c](src/motion.c) runs the shared C icon physics solver on a snapshot
  of moving friends. Each icon publishes transient position and velocity until
  it settles. A single edit saves its resting position and clears those facts.
  Native editor sessions, network connections, geometry buffers and GPU
  resources remain in memory.
- [tasks.c](src/tasks.c) watches the published list or one scheduled day.
  Datafriend holds the matching facts. Layout borrows titles directly from
  the store with `df_store_text_z`. Only membership and order changes
  require enumerating the sorted IDs again. A reorder rotates existing order
  values across the affected span in one edit. Regenerate [attributes.h](src/attributes.h) with
  `python3 DrawDo/tools/attributes.py`.
- [planner.c](src/planner.c) owns date, insertion row, and repeat operations.
  [navigation.c](src/navigation.c) prepares days and recurring occurrences
  before painting. Calendar pages reuse the same task and stroke IDs.
- iCare Native opens its own store and friend replicas with `df_store_open_scoped`.
  [layout.h](src/layout.h) declares the storage class of each layout attribute.
  Device dimensions and row bounds persist locally. Keyboard, insets and live
  scroll offsets are transient. These attributes stay on the device.
- [layout.c](src/layout.c) watches screen metrics and viewport changes separately.
  Each frame publishes changed inputs before deciding whether
  to rebuild. Main lists, calendar days and previews have independent row bounds.
  A measurement is reusable when its title, available width, scale, screen
  height, font size and layout version still match.
- [pages.c](src/pages.c) registers the pages and overlays as transient
  Datafriend entities. Each page has a contiguous `PAGE_KIND` and a logical
  `PAGE_X`. The number of registrations sets the scroll limit. The camera
  publishes `SCREEN_X = PAGE_X - camera_x` and `SCREEN_Y = 0` for pages
  intersecting the viewport, removing both when they leave. A fully expanded
  day covers the page strip. Swiping and settling use the same projection.
- `UI_CAMERA` links each renderer to a coordinate source. Task rows, ink,
  actions and the dragged task can all share one camera. The visibility
  query joins this reference to the camera's `SCREEN_Y`. A separate watch
  supplies `SCREEN_X`, so changing X during a swipe leaves paint order intact.
  Optional renderers such as the invitation join when they acquire a camera.
- `UI_DRAW` selects a compiled renderer, `UI_PAINT_Z` orders the registrations
  and `UI_HIT` opts each one into input. [icare_ui.c](src/icare_ui.c) reads
  that flat result once per frame before layout can change any ranges.
  Renderers can request the same layout. The first request prepares it.
  Each scrolling component owns its [range watch](../ui/visibility.h) and
  iterates over its own visible IDs. Fixed controls draw directly from their
  coordinates. Calendar cells publish Y and height
  once when their month enters the grid. `ui_render_to_screen` submits the
  resulting scene to Sokol.
- The geometry query has two Datafriend indexes. Each row watches its
  predecessor in task order with `df_watch_relative`. Its Y is the previous
  row’s Y plus its height and the gap. The first row starts at the top margin.
  A `df_watch_range` on Y finds the visible window, including rows that start
  above the screen and overlap it. DrawDo’s `ui_window` moves its inclusive
  bounds with `df_range_set`. The watch and view survive scrolling, even
  across disjoint jumps. The main list, friend list, open day, day previews
  and reorder search share the row iterator in [layout.c](src/layout.c).
  A lifted task remains pinned while other rows move underneath it.
  Offscreen lists release their visible ranges. The Y index also gives the list
  its scroll extent by inspecting the rows near the farthest published Y.
- Layout measures visible rows, an edited title and any dragged row. Other
  unmeasured rows start at one line. Menu animations affect transient hit bounds.
  Each `day_preview` owns independent row and ink ranges and a transparent
  texture at the miniature’s pixel size.
  Its tasks, adder, ink and heading are rendered together. The grid paints the
  date number separately and handles taps. Moving the grid reuses the texture,
  including when only part of the day was visible on its first frame. Changes
  to the contents, layout, day scroll offset or display metrics repaint it.
  Retiring a preview releases both its subscriptions and its texture.
- The calendar watches page selection and position, calendar scroll, dates
  and screen metrics. The callback computes the range to prepare. The visible
  walk determines when old textures can safely be released. After the visible
  scene is ready, `calendar_prepare_ahead` uses up to
  1.5 ms of the remaining frame allowance on the calling thread. This is
  a soft limit because a label or render pass can finish past the deadline.
  It skips busy frames and text editing. On the task list it prepares the
  saved calendar viewport, starting at the left edge. On the calendar it
  also prepares a screen above and below, favoring the direction of travel.
  These previews stay subscribed behind an open day. Changes to hidden
  tasks schedule more preparation. Moving outside the retained range or
  switching to Friends releases the previews.
- Each frame refills a shared 3 ms allowance for follow-up callbacks and
  local geometry. Datafriend resumes at the first undelivered watch ID.
  Direct input remains synchronous, including when the previous frame ran
  out of time. Each layout scans dirty rows in task order.
  Within one edit, up to 32 adjacent rows use the preceding row’s new bottom
  edge. Datafriend notifies the next dependent row when the edit commits.
  A monotonic clock check before each row stops work at the deadline. An
  atomic commit can finish slightly past it. Each list resumes at its saved
  cursor, with first turn rotating between busy lists.
- The frame publishes geometry before drawing. A new row appears when it
  has a position. As positions propagate, gaps and overlaps can appear.
  Rows draw in Y order with entity ID as the tie-breaker. Taps check that
  order in reverse. The scheduler’s remaining work never changes those rules.
  Sorting, scene construction and task edits have separate costs.
- [ink.c](src/ink.c) caches decoded drawing geometry. Drawings on each
  page and friend icons use Y ranges to find visible candidates. Within
  those ranges, `INK_Z` and `ICON_Z` control paint order. Both default to
  entity ID and stay stable during movement. These facts are transient.
  `HIT_Z` sets interaction priority independently. Each miniature has
  its own range even when the same day is also visible at full size.
- Each component registers the Datafriend callbacks it needs. Callbacks update
  their own cache or flag it for refresh and invalidate the scene. Each frame
  checks the shared flag and viewport. An unchanged scene reuses the previous
  drawing commands without walking a widget tree.
- [home.c](src/home.c) follows separate friend stores through the shared
  network connection. [invitations.c](src/invitations.c) signs requests with
  the native identity. The outgoing link and last invite name are device-local.
  Incoming tokens stay in transient memory. Friend names, icons and positions
  come from the owner's store. Drag previews use transient pointer facts
  until release commits the new icon or position.
- [capture.c](src/capture.c) reads the last frame's interactive renderer
  IDs and cameras in reverse paint order on pointer down. Each component
  supplies its own predicates. Task rows, strokes, dates and friend icons
  read their open ranges. Fixed controls test their geometry directly.
  Accessibility uses the same candidates through `visit_targets`.
- The open day, its swipe neighbor, the fade, Today arrow and tools
  participate directly in the ordered query. Task actions read their row's
  geometry even when the row renderer is absent. The icon picker reads
  contact coordinates. The tools behind a friend's list register separately
  with input disabled.
- Interaction height determines the winner. Equal heights within a handler
  keep the last painted match. Debug builds flag ties across handlers.
  Local entities can override their defaults with `HIT_Z`, `HIT_PREDICATE`
  and `HIT_HANDLER`. The handler distinguishes a remote heart's task ID
  from a local row ID. Calendar cells use their existing date subjects.
- The pointer edit publishes `CAPTURED_BY`, `CAPTURE_HANDLER` and
  `CAPTURE_HEIGHT` alongside the pressed row geometry. A Datafriend watch
  uses the handler token to start the gesture. [interaction.c](src/interaction.c)
  keeps the owner until release or cancellation, even if it scrolls out of
  view. Reordering reads the visible rows in forward order to find the gap.
- The existing `drawdo-app-v1` identity pushes this app's namespace to
  `147.182.181.182:7777`. The app writes the public key to `public-key.txt`
  in its private directory. Offline edits are local until reconnect.

## Tests

```sh
cmake -S DrawDo -B DrawDo/build/host-ui -G Ninja -DCMAKE_BUILD_TYPE=Debug
cmake --build DrawDo/build/host-ui
ctest --test-dir DrawDo/build/host-ui --output-on-failure
python3 DrawDo/tests/android/run.py --serial SERIAL
```

Host tests cover transforms, clipping, batching, pointer capture, inertia, task
watches, long lists, reorder, drawing and persistence. The screen test uses
fixed font metrics and fake OS accessibility callbacks. Android instrumentation
exercises native input, Unicode, wrapping and accessibility. It leaves a test
task for `--mode verify` and removes it with `--mode cleanup`.

The optimized host benchmark measures first layout, scrolling, typing, line
wrapping and moving a task between opposite ends of a list. It uses fixed text
metrics and excludes font rasterization and GPU work. A separate timing writes
5,000 simulated pointer samples to transient attributes and checks delivery
to one or eight synchronous readers. The scroll input timing measures the
actual pointer, gesture and scroll update path over another 5,000 samples.
The row pick timing measures 1,000 hit tests against an already displayed
task list. All three input timings exclude scene construction. The horizontal
swipe timings include camera publication, layout and CPU drawing. The
100-row fixture replays 480 positions on each side of the task list after
a warm-up pass.

```sh
cmake -S DrawDo -B DrawDo/build/layout-bench -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build DrawDo/build/layout-bench --target screen_test
DrawDo/build/layout-bench/screen_test --benchmark
```
