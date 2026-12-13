# Native Datafriend for iCare

The C99 engine in `../../../../turtle_software/datafriend` owns commits, indexes,
live query results, disk storage, identities and TCP synchronization. This
package binds its C ABI. The app’s Dart wrapper connects native query
notifications to Flutter rebuilds.

## Query → widget

`DatafriendBuilder` owns a native query for its widget lifetime. Values decode
lazily from its live `DatafriendRows`; native change summaries invalidate the
affected rows. Equivalent queries reuse their subscription, and unmount releases
it. Local edits and remote imports follow the same notification path.

```dart
DatafriendBuilder(
  database: store.database,
  query: const DatafriendQuery([
    (QueryClause(QueryVariable(0), Attribute.kind, 'task'), false),
    (QueryClause(QueryVariable(0), Attribute.done, false), false),
    (QueryClause(QueryVariable(0), Attribute.title, QueryVariable(1)), true),
  ]),
  builder: (context, tasks) => Column(children: [
    for (final task in tasks) Text(task[Attribute.title] as String),
  ]),
)
```

The complete widget wrapper lives in one Dart file:
[`lib/datafriend_widgets.dart`](../../lib/datafriend_widgets.dart). It contains
query construction, callbacks, subscription lifecycle, and live row access. The
native engine bindings remain in this package. The app wrapper imports the
standard generated ClojureDart runtime to recognize quoted symbols; no separate
ClojureDart wrapper is needed.

Import it with `["package:cljd_icare/datafriend_widgets.dart" :as df]`.
It also exports the app-local `Attribute` enum and native query types:

```clojure
;; All unfinished tasks. No known task ID is required.
(df/widget store
  [['?task df/Attribute.kind "task" false]
   ['?task df/Attribute.done false false]
   ['?task df/Attribute.title '?title]]
  (fn [tasks]
    (m/Column
     .children (mapv (fn [task]
                       (m/Text (df/field task df/Attribute.title)))
                     tasks))))
```

Each clause is `[entity attribute value]`, with an optional fourth boolean.
All clauses constrain the match; `false` makes a clause filter-only, while the
default `true` includes its matched facts in the result. Attributes are members
of the application-local `Attribute` enum, which maps to stable numeric IDs.
The engine accepts any nonzero uint32 ID, including IDs absent from that enum. Read fields and sort using the same enum:
`(df/field row df/Attribute.title)` and `.orderBy df/Attribute.order`.
`.thenBy` supplies a secondary sort field.

Quoted symbols starting with `?` are query variables. Reusing a symbol joins
clauses; quoted `_` introduces a fresh wildcard each time. Strings remain
literal values, even if they begin with `?`. Integers in entity position select
a known entity; `task-id` in the older example was such an ID, not a required
query parameter. For entity-reference literals in value position, use
`df/Entity`; plain integers are numeric values.

For example, a widget can query unfinished tasks belonging to the Design team
through their owners (for data with `owner` and `team` entity-reference facts):

```clojure
(df/widget store
  [['?task df/Attribute.kind "task" false]
   ['?task df/Attribute.done false false]
   ['?task df/Attribute.owner '?owner false]
   ['?owner df/Attribute.team '?team false]
   ['?team df/Attribute.name "Design" false]
   ['?task df/Attribute.title '?title]]
  (fn [tasks]
    (m/Column
     .children (mapv (fn [task]
                       (m/Text (df/field task df/Attribute.title)))
                     tasks))))
```

The engine evaluates the joins and membership changes. The wrapper only maps
named symbols to native `QueryVariable`s and packs clauses; it does not run a
second query engine or filter snapshots in Dart. Results are live views of
projected entities and fields, not binding tuples. In the join above only task
titles are projected, so the callback receives tasks, not owners or teams.
Native `DatafriendQuery` objects, including `DatafriendQuery.all()`, can also be
passed unchanged. Use `df/query` if you want to construct a reusable query object.

The callback returns a widget. It runs for the initial render and rebuilds after
native query changes; Flutter may also invoke it for normal parent rebuilds.
The wrapper subscribes, schedules rebuilds, and unsubscribes on unmount. Keep
edits in event handlers and do not retain rows after unmount or a query change.
There are no manual watches, notification counters, or separate result lookups.

## Stored data

`IcareStore` implements atomic domain edits over typed native facts:

- Tasks: `kind=task`, stable `id`, `title`, `done`, `order`, `group`, `scheduledDate` (`YYYY-MM-DD`), `inMainList`, and `heartKey` (the occurrence ID, preserved by an explicit move to tomorrow).
- Friends: `kind=friend`, stable `id`, `name`, `asset`, `owner`, `x`, `y`.
- Settings: entity zero contains `color`, expanded `parent`, `schemaVersion`, `mainListDay`, and the published layout metrics
  `mainListWidth`, `mainListTopInset`, `mainListTextScale`.
- Likes: `kind=preference`, `id=heartKey`, friend `owner`, and boolean `liked`.
  Friend-list ordering remains per-occurrence `id` and `order`. A preference
  `heartKey` marker records migration/explicit heart decisions.
- Drawings: `kind=stroke` with `page`, `color`, and `inMainList`; child `stroke-part` entities
  contain bounded Float64 byte chunks committed atomically with the stroke.
- Asset picker: `kind=asset`, `asset`, `order`.

There is no global EAV projection, decoded-record cache, props tree, widget
registry, normalized AST, manual render step, or Dart synchronization protocol.
Animation, focus, gesture and physics state remain local Flutter state.
`DataFriend` owns connections and store lifetimes, not rendering state.
The app names its instance `datafriend-session`: `.mine` selects your own
`IcareStore`, `.friend(id)` selects a friend's replica (or `.mine` for your own ID), and `.myId` returns
your public ID. Each `IcareStore` wraps one `NativeStore` database.

Main and friend views query the same published `inMainList` membership for tasks
and strokes. Friends never infer membership from their own date or timezone.
`ensureMainListDay` implements the current daily-switch policy separately: it
selects the new day's tasks and drawings once per local day. Same-day rebuilds
preserve explicit membership changes. `mainListDay` records the last switch; it
is not the friends' filter. No settings UI is introduced yet. Friends' views
hide the insertion control while retaining its space to preserve ink alignment.
The friend's rows and drawings share a uniformly scaled content viewport using
those metrics. Different heights reveal more or less content rather than
stretching drawings. Viewer notch padding is applied outside that coordinate
space, and heart targets stay 44 logical pixels across phone widths. Source text
scale is retained so a viewer's accessibility size does not change line wrapping.


Calendar-grid ink uses the persisted `calendarGridOrigin` month as its permanent
coordinate origin. The calendar can open at the current month without moving ink:
painting, recording, and erasing all include the intervening month heights in
their content offset. Existing grid ink from the original November 2026 build
retains that November origin; its point data is not rewritten. An empty calendar
uses its first displayed month as the origin, which then remains fixed.

## Upgrade and platform integration

- Data remains in Documents/native-datafriend-v1. Versions 1/2 are upgraded once
  to the current typed facts. `v2_import.dart` plus `icare/migrate_v2.cljd` are
  upgrade-only code: they copy the previous database to `owner-v2-backup`, decode
  the previous records, and commit replacement facts and the version atomically.
  Normal queries, edits and synchronization do not use EDN.
- Version 6 adds explicit main-list membership to existing tasks and strokes.
  Upgrading from version 5 preserves drawing coordinates; older calendar upgrades
  still run their geometry migration once. Other devices need this app version
  to publish main-list membership; no server schema update is required.
- The earlier LMDB-to-native import has already run on the development device.
  Its runtime and importer are removed. Old Documents/lmdb-icare files and old
  credentials are retained as backups; this build does not import installations
  that have never completed that earlier migration.
- iOS links the sibling `Datafriend.podspec`; Android links the native CMake
  target and installs its secure identity adapter. `TURTLE_SOFTWARE_DIR` can
  override the sibling checkout location.
- Ed25519 identity stays under Keychain/Android Keystore alias
  `icare.datafriend.owner.v1`; this cleanup does not change current native IDs.
- `DataFriend` configures the native endpoint (currently 147.182.181.182:7777).
  C owns reconnect/reconciliation, pumped from the Dart isolate. Legacy
  Nostr/HTTP/negentropy and Firebase dependencies and backend sources are removed.
  FCM push notifications have not been replaced by this native migration.

The low-level value/query bindings originated in the workspace's archived Dart
client and are maintained/tested here. The network wrapper uses the current
native driver, not the archived Dart TCP transport.

## Local attribute vocabulary and format versions

`schema/attributes.json` at the app root owns the semantic names and stable numeric
IDs. Run `python3 tool/generate_attributes.py` from the app root to regenerate
`packages/native_datafriend/lib/attributes.dart`; `--check` detects stale output.
Adding an enum member does not require rebuilding Datafriend or Littlebear.
Never renumber or reuse IDs. Application data migrations remain the app's job.

The Dart binding resolves names locally and sends uint32 IDs only. Raw nonzero
uint32 IDs also work in query clauses, reads, ordering, and edits. Enumeration
returns local names for recognized IDs and raw integers for unknown IDs, so a
client with an older vocabulary can preserve facts it does not understand.

The binding checks numeric ABI version 2, not an enum fingerprint. Native disk
codec v4 upgrades known v3 stores without rewriting facts. The app's independent data version is 4. The calendar upgrade gives undated tasks
a local calendar date, preserves the add-task row's order, and moves version
metadata from `document/ack` to `schemaVersion` in one transaction. Existing v1/v2
application-data imports still run after the native format upgrade and produce
version-4 tasks directly. Likes are unchanged. Each day's add-task row is persisted
and draggable. New tasks are inserted above it, or below it when it leads a
nonempty list. Reordering is scoped to the selected date; task-only queries exclude
the input row.

Networking now uses LBS6 without an application schema field. The deployed
Littlebear server must be updated together with the native client; old LBS5
servers reject this client. Remote deployment is separate from this source change.

## Streaming cadence and diagnostics

The app uses `DatafriendFramePump` to pump each connection once per foreground
Flutter frame. Command-line callers retain the 50 ms timer unless they call
`network.setAutomaticPump(false)` and drive `network.pump()` themselves.
Each pump has the same 1,500 µs cooperative native budget: it processes queued
deltas in order, round-robin across channels, repeating while time remains.
An atomic apply can exceed that budget. No protocol changes or server update
are required.

Dart captures and merges query change summaries during native publications,
then invokes each affected query callback once after the pump returns. This
preserves changes to earlier entities in a batch and lets Flutter rebuild from
the latest state once per frame.

`store.database.network!.statistics` returns an on-demand snapshot, including
`queued_updates`, `queued_bytes`, `oldest_update_us`, `pump_calls`, `pump_us`,
`pump_last_us`, `pump_max_us`, `pump_over_budget`, and `apply_us`. Queue gauges
cover parsed updates; they do not include bytes waiting in the socket or the
native receive buffer. Timings include native publication callbacks, but not
Flutter build/raster time. Use counter differences over an interval, alongside
Flutter frame timings, to distinguish replication backlog from rendering cost.
`tool/native_sync_smoke.dart` exercises a paused receiver catching up at 30 fps
and verifies merged query invalidations against the live server.

`lib/drawing_cache.dart` keeps immutable decoded chunks and paths per drawing
view. Streamed edits invalidate only affected strokes; scrolling reuses paths,
and a viewport-width change rebuilds paths without decoding the data again.
The cache follows native query entity invalidations and owns no extra native
subscriptions. `test/drawing_cache_test.dart` checks a 40-stroke fixture.
