# iCare

The current app keeps its ClojureDart/Flutter interface and uses native C99
Datafriend for persistence, live query results, identity and synchronization.
Widgets subscribe to queries and rebuild automatically; there is no global
normalized AST store or manual render step.

The middle page shows the published main list, currently switched to today’s tasks
at midnight. Friends see that same membership, order, and drawings. Their list is read-only
except for hearts. The insertion row mirrors the owner’s blank checkbox and live
draft without adding a label or editing controls. A background tap or horizontal
swipe closes the friend's task list. Long-press a friend's icon or name to edit
in place: swipe horizontally between Squares, Objects, and Animals, then vertically
through the selected set. The choices expand from the selected icon and contract
back into it on dismissal; tapping the selected icon closes the picker.
The square set uses small, plain, solid-color squares.
Existing image selections are preserved. Tap the friend
name to type. The canvas and drawings scroll with the keyboard as needed to keep
them visible, and retain that position when editing ends.
Your own calendar sits to the right of your main list; selecting a date expands
its cell into a full-screen task list with the same draggable
add-task row as the main list. The calendar scrolls vertically through
ruled planner grids. Every screen shares a fixed linear white fade within the status-bar area, including
expanded day lists, with the coloring dot and palette above the fade.
Select the text tool and hold on the canvas (or hold its grip at the cursor)
to type there. Its vertical choices are Dekko and SF Pro on iOS (Roboto on Android). Tap existing text
to edit at the tapped position; press Return or tap away to finish. Text and transformations
stream live. Long-press a drawing or text for Delete, Move, Rotate, and Scale;
drag Scale away from or towards the center to resize it.
The dot keeps one viewport position through page changes and scrolling;
its drawings and eraser operate on the current page or expanded list. Tap the
floating mark to open the tool ribbons: a stroke-sized pencil dot, highlighter
swatch, erase mark, and text tool. Scroll horizontally between tools and vertically between
colors, with a haptic tick on selection. The plain finger pad has a larger touch
target for moving the control; it appears while held or while the picker is open.
Tasks use local `YYYY-MM-DD` calendar dates. Long-press a task to reveal Erase,
Tomorrow, Today & tomorrow, and Repeat underneath it. The arrows use tomorrow on the
main list and the following day in a calendar list. Today & tomorrow creates an
independent unchecked copy. The controls unfold with a fade. Repeat opens weekday labels that can be tapped
or swept across to select or clear several days. Clearing them stops future repeats.
Repeating tasks use a circular-arrow checkbox in lists and calendar previews.
Sending a task to tomorrow slides it right and gently closes its space.
Today & tomorrow sends a fully opaque copy right while the original stays put. Holding
the eraser over a completed checkmark clears that occurrence’s completion in either
editable list; its task, repeat schedule, and saved ink color remain.
Completing a task records the selected pencil color with its checkmark; changing
tools later leaves that ink intact. The same saved color appears in friends’ lists
and calendar previews. Erasers and highlighters retain the last pencil color. Each occurrence has its own completion state. Erasing or moving
one occurrence does not recreate it at its old date. Repeat schedules are native
facts, materialized for today and visited calendar months without a fixed end
date. Repeat changes start on the selected task’s date. Earlier rules and checkboxes
retain their history, even for dates first visited later; completed and moved
occurrences remain as individual tasks. Deleting a task erases scattered chunks in place
before closing its space. Move and copy slides take a slower, gentle start.
The app reopens the last tab or open friend/day list and its scroll position.
This navigation is saved locally in `Documents/view-state.json`, separately from
shared task and drawing data.

Existing undated tasks are assigned to the day the calendar upgrade first runs.

The native library is expected at `../../turtle_software/datafriend` from this
project. Set `TURTLE_SOFTWARE_DIR` for another checkout (iOS/Android native build).
The native checkout must support binding ABI 2, opaque uint32 attributes, and the
LBS6 protocol; the older schema-coupled engine is incompatible.
Tested native revision: [`2233675`](https://github.com/arasskin/turtle_software/commit/223367511d834fb2f2518ac669fb196d25c03014).

```sh
flutter pub get
clojure -M:cljd compile
cd ios && pod install && cd ..
flutter devices
clojure -M:cljd flutter -d <device-id>
```

Read [the wrapper guide](packages/native_datafriend/README.md) for query-to-widget
examples, native platform integration, data migration and identity changes.
App code starts in `src/app/src/icare/core.cljd`. The widget wrapper is
[`lib/datafriend_widgets.dart`](lib/datafriend_widgets.dart), imported as `df`. The app uses typed native facts and the endpoint configured in
`packages/native_datafriend/lib/datafriend_session.dart`. Legacy database, AST, sync,
server and Firebase data-storage paths have been removed. The separate C
[push notification service](push_notification_service/README.md) now verifies
recipient-owned likes through individual Littlebear record reads and delivers
through FCM. Mobile Firebase registration, permission handling, and address
publication are implemented in `lib/fcm_registration.dart`. The service is live
at `https://alexanderosherrasskinklosky.com` and is the default mobile endpoint.
Override it with `--dart-define=ICARE_PUSH_ENDPOINT=https://your-push-service`, or
set it to an empty string for Firebase-only registration. Completion alerts use
a persistent client outbox, limited to one per recipient, heart, and assigned
date. Each repeating occurrence has its own heart; moving that occurrence with
Tomorrow preserves it. Notification taps open the sender's friend list, including from a closed app,
without highlighting a task or changing the list's scroll position. Removed
friends are not re-added by old notifications. Deployment details
are in [the service runbook](push_notification_service/deploy/production.md).

To test the native bindings and widgets on this Mac:

```sh
cmake -S ../../turtle_software/datafriend -B /tmp/icare-native-datafriend -DDATAFRIEND_TESTS=OFF
cmake --build /tmp/icare-native-datafriend -j 4
clojure -M:cljd compile
python3 tool/generate_attributes.py --check
flutter test
dart analyze lib/datafriend_widgets.dart packages/native_datafriend/lib
```

`tool/native_sync_smoke.dart LIBRARY HOST PORT` separately checks signed native
create/update/delete propagation, unfinished insertion-row text and two-axis drag
positions with an ephemeral test identity.

Task reordering publishes the dragged task ID and X/Y in list coordinates once
per app frame through the `taskDrag` fact. Friends animate the floating task
between updates and feed those coordinates into Flutter's read-only
`SliverReorderableList` to animate its gaps. Their scrolling stays independent;
only the sender commits the ordinary task order on drop. Drag presence clears on drop, cancellation, backgrounding
or view disposal, and expires after a lost connection. Draft titles already use
the ordinary per-character title stream, including the blank insertion row.
