# push_notification_service

A separate C99 iCare service. Clients choose recipients and supply preference
entity hints. The service authenticates the sender, checks current facts in
Littlebear, then sends through FCM HTTP v1. Littlebear and DataFriend remain
schema-independent. No friendship/permission database, full namespace replica,
or background scan is maintained here.

## Build and run

Requires a C compiler, pkg-config, libsodium, libcurl, json-c, OpenSSL 3 and SQLite
3.38+. On Ubuntu 24.04 install `build-essential pkg-config libsodium-dev
libcurl4-openssl-dev libjson-c-dev libssl-dev libsqlite3-dev`. On macOS the
Homebrew versions of those libraries work. The source dependency is the sibling
`turtle_software` checkout containing Littlebear's codec and xxhash headers.

```sh
make -C push_notification_service
# Override TURTLE_SOFTWARE_DIR if the native checkout is elsewhere.
cd push_notification_service
./build/push_notification_service --generate-key /secure/path/push-address.key
export PNS_ADDRESS_KEY=/secure/path/push-address.key
export PNS_STATE=/private/state/push.sqlite
export GOOGLE_APPLICATION_CREDENTIALS=/secure/path/service-account.json
export PNS_AUDIENCE=icare-push-v1
export PNS_LITTLEBEAR_PORT=7777
export PNS_PORT=7780
./build/push_notification_service
```

The service account must have permission to send FCM messages in its
`project_id`. It exchanges an RS256 JWT for a short-lived OAuth access token,
caches that token, and calls Google's HTTPS `messages:send` endpoint. TLS
certificate validation stays enabled and redirects are disabled. The service
account key and address key never enter shared DataFriend state. Keep the
address key across restarts; replacing it invalidates previously published
addresses until devices register again. Key files must be private (mode 0600).

The HTTP listener and Littlebear connection are **loopback only**. Put the
service beside Littlebear and expose HTTP through an HTTPS reverse proxy.
Littlebear currently authenticates writes but does not authenticate TCP replies;
do not point this authorization reader at an untrusted plain TCP connection.
An authenticated tunnel terminating on loopback is another option.
`deploy/` contains systemd and nginx examples; nothing is deployed by building.

This first implementation processes one HTTP request at a time. It has bounded
bodies, recipient batches, upstream response sizes, retries and I/O timeouts.
Use one instance initially; do not copy its delivery database to independent
instances. A shared worker/queue design is a future scaling change, not needed
for individual fact retrieval.

## Authentication and endpoints

`GET /health` reports process liveness (not upstream readiness).

Both POST routes require `Content-Type: application/json`, Content-Length and
`X-Push-Signature`, a lowercase hex Ed25519 signature. Chunked requests,
redirect-based authentication, and oversized bodies are not supported.

Every body includes:

```json
{
  "sender": "64-lowercase-hex DataFriend public identity",
  "audience": "icare-push-v1",
  "timestamp": 1796410000,
  "nonce": "32-lowercase-hex random request ID"
}
```

Sign the **exact UTF-8 body bytes**, using the native API
`df_identity_sign_message` with context `icare.push.v1.POST/v1/notify` or
`icare.push.v1.POST/v1/register`. The signed envelope is:

```
DFM1 || BE32(context_length) || context || BE32(body_length) || body
```

The prefix separates these proofs from Littlebear write signatures; context
binds the method and route, and the signed audience binds the deployment.
Timestamps have a 5-minute past / 30-second future window. Nonces are persisted
and cannot be reused, including after restarts. A retry uses a fresh nonce and
timestamp while retaining the notification ID.

### POST /v1/register

Add `"fid": "registered Firebase Installation ID"` to the authenticated body.
The caller is responsible for obtaining its registered installation ID from the FCM SDK. The
response is `{"address":"opaque ciphertext"}`. Publish it as `pushAddress`
on entity **0** of that identity's DataFriend namespace. Only the ciphertext is
shared. Publish a new address whenever FCM emits `onRegistered` with a new ID.

The address uses libsodium authenticated encryption and includes the owner's
public identity. Copying another user's address into your namespace cannot
redirect your authorized notifications to their phone. Registration is not a
device-attestation protocol: an ID is a delivery address, not an authentication credential. One address per identity matches the current one-phone-per-
identity model; multi-device identity support is not introduced here.

Remove `pushAddress` to disable delivery once that change reaches Littlebear.
The service does not write user namespaces or silently delete invalid tokens.

### POST /v1/notify

Add these fields to the authenticated body:

```json
{
  "task": 11,
  "completion": "32-character completion ID from that task",
  "title": "Walk the dog",
  "recipients": [
    {
      "owner": "recipient public identity",
      "preference": 742,
      "notification": "32-character persistent client delivery ID",
      "subtitle": "Sam"
    }
  ]
}
```

`task` is the sender's numeric entity ID; `preference` is the entity ID in the
recipient's namespace. Up to 16 distinct recipients per request. Entity IDs are
untrusted lookup hints, never permissions by themselves. The client supplies
one task title and each recipient's subtitle paired with its notification ID.
The sender uses the recipient's synced friend record to choose that subtitle.

The service batch-fetches the sender's `kind`, `group`, stable string `id`,
`done`, `completionId`, and `heartKey`. It requires a real completed task, excludes
the add row, and matches the requested completion. It then batch-fetches each
recipient's preference `kind`, `owner`, `id`, `liked`, and entity-0
`pushAddress`. It requires `kind=preference`, `owner=authenticated sender`,
`id=sender task's heartKey`, and **boolean** `liked=true`. It does not accept
legacy `done` as permission. The destination must decrypt to the recipient.

All facts for a namespace are read at the same Littlebear epoch/revision;
concurrent writes cause bounded retries. Record keys and fingerprints are
validated. The implementation uses existing LBS6 subscribe + fetch operations;
no full reconciliation, scan, or new Littlebear operation is needed. Authorization
is against the server snapshot, not unsynced local edits. Cache absence means
unavailable, never permission. Revocation takes effect when synced, subject to
the ordinary race with a notification already being processed.

Display text is client-owned. The service does not fetch task titles, nicknames,
or subtitle records. It authenticates the request, verifies completion and
heart permission, deduplicates the notification ID, and forwards the supplied
strings. It does not prove that the chosen wording matches a stored field.
iOS receives the task as APNs title and the supplied subtitle beneath it, with
no duplicate body. Android uses title and body for those two lines. Strings are
bounded to 600/120 UTF-8 bytes for title/subtitle without splitting characters;
control characters become spaces. The client substitutes "A friend" for an
unset friend name.

Payload data identifies sender, task's stable ID, completion and notification ID.
The caller cannot choose a destination installation ID or bypass the heart and
completion checks by supplying display strings.

A successful batch response contains per-recipient results:

```json
{"results":[{"owner":"...","status":200}]}
```

- `200`: FCM accepted the message (not a delivery receipt).
- `208`: this notification ID was already attempted for this heart; no new send.
- `403`: missing/invalid permission or destination.
- `410`: FCM destination unavailable; device should re-register.
- `429`: rate limited; retry later with backoff.
- `502`: provider rejected the message; inspect configuration, not raw-token logs.
- `503`: cache/provider unavailable or busy; retry with backoff.
- `504`: delivery outcome uncertain; not automatically resent.

Top-level 400/401/409/429/503 indicate malformed requests, authentication,
reused nonce or task not yet matching the requested completion, admission limits,
or upstream availability. A stale local hint can fail even though the client
believes the task is liked. Refresh local sync before retrying. Likewise, native
network `settled()` is not a server-acknowledgement barrier: a new task completion
can reach this endpoint before its facts arrive. Retry 403/409/503 as appropriate
with a bounded backoff; never grant based on caller-supplied facts.

## Small amount of operational state

SQLite holds only nonce replay protection, rate-limit buckets and delivery
attempt IDs. No FCM installation IDs, message bodies, friend graph or permissions are
stored there. Limits are 60 authenticated requests/sender/minute, 1000 globally/
minute, and 30 verified attempts per sender/recipient/hour. Proxy limits also
protect against unauthenticated traffic. Nonces and old limit buckets expire.
Delivery IDs are retained; monitor disk use and treat deliberate pruning as
weakening duplicate suppression for older completions.

A delivery ID is `(sender, recipient, heartKey, notification ID)`. The server
does not interpret dates or recurrence; the client chooses the notification ID. Reservations
are committed **before** calling FCM. Definite retryable provider failures release
the reservation. Crashes or ambiguous network failures retain it, favoring a
missed alert over duplicate alerts. FCM does not offer an exactly-once transaction
with our database. This service has no autonomous durable retry queue: clients
retry explicit failures. Back up the ledger if duplicate suppression must survive
host replacement.

## App integration and schema

`../packages/native_datafriend/lib/push_notifications.dart` contains the Dart
client. It obtains hints from the already-synced recipient stores, signs through
the opaque native identity, registers addresses, and sends batches. Construct
it with an HTTPS origin. It does not export identity secrets.

Schema v7 migrates preference `done` to `liked`, leaving task `done` unchanged;
Schema v8 adds `heartKey`: ordinary tasks use their stable ID, while all
occurrences and schedule segments inherit the repeat root's key. Hearts use
`(owner, heartKey)`; per-occurrence ordering still uses `(owner, task ID)`.
Legacy hearts merge as replica keys arrive, preserving explicit unheart decisions. Completing a task generates
a fresh `completionId`; ordinary text edits leave it unchanged. Existing completed
tasks receive IDs during migration but are not automatically notified.
`attributes.h` and Dart's enum are generated from the same app-owned schema:

```sh
python3 tool/generate_attributes.py --check # from icare/
```

The Flutter app initializes Firebase and handles permission, APNs readiness,
installation registration, registration changes, and retries in
`lib/fcm_registration.dart`. iOS and Android use the `do-do-online` Firebase
project. Startup and resume only check existing notification permission; liking
a friend's task requests permission if the user has not decided yet. Already
authorized installations register without a prompt. The SDK's `onRegistered`
event supplies an installation ID (FID);
`/v1/register` accepts it as `fid`, and the provider request targets `message.fid`.

The default endpoint is the live service at
`https://alexanderosherrasskinklosky.com`. Override it with
`--dart-define=ICARE_PUSH_ENDPOINT=https://your-push-service`. An optional
`ICARE_PUSH_AUDIENCE` must match the service (default `icare-push-v1`). Without an
endpoint (an explicit empty override), Firebase registration still runs but no
address is published. A private
`push-registration.json` in the session directory records registration status;
it contains the installation ID and must not be shared as a public log.

`TaskNotifications` observes new local completion events. Its private atomic JSON
ledger retains one notification ID per heart/assigned date, with per-recipient
pending/sent/cancelled states. Attempts are saved before sending. Sync lag and
network failures retry with the same ID; app restart resumes pending work.
Unchecking a pending task cancels it. Rechecking or rehearting never resets a
successful daily delivery. Old completed tasks, text edits and newly added hearts
do not create completion events. Likes are selected from locally synced friends;
the service revalidates them against Littlebear. Pending work resumes when the
app can run; no background execution guarantee is made. Notification taps open
the app; direct routing to the completed friend task remains to be implemented.

See [production deployment](deploy/production.md) for the host, service,
credential locations, verification, and rollback procedure.

## Tests

```sh
make -C push_notification_service test
make -C push_notification_service sanitize
```

The integration suite runs the actual C HTTP server with local LBS6/FCM fixtures,
checks forged/expired/cross-route signatures, hints, revocation, destination
binding, cache revision changes, corrupt records, replay/restarts, duplicate
suppression, provider failures, RSA OAuth assertions, token caching and limits.
Test endpoint overrides exist only in the separately compiled `PNS_TESTING`
binary, never the production binary.

A second test uses a real Linux Littlebear binary (in Docker), the Dart client,
and native DataFriend identity/store/sync, with only FCM replaced locally:

```sh
PNS_LINUX_LITTLEBEAR=/path/to/linux/littlebear/server \
DATAFRIEND_LIBRARY=/path/to/libdatafriend.dylib \
DART=/path/to/dart \
PNS_LINUX_IMAGE=your-linux-image-with-libsodium-and-liburing \
python3 push_notification_service/tests/real_littlebear.py
```

References: [FCM HTTP v1](https://firebase.google.com/docs/cloud-messaging/send/v1-api),
[service-account OAuth](https://developers.google.com/identity/protocols/oauth2/service-account).
