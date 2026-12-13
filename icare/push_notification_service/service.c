#include "service.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

json_object *pns_parse(const char *data, size_t size) {
  if (size > PNS_MAX_BODY) return NULL;
  json_tokener *t = json_tokener_new_ex(16);
  if (!t) return NULL;
  json_tokener_set_flags(t, JSON_TOKENER_STRICT | JSON_TOKENER_VALIDATE_UTF8);
  json_object *o = json_tokener_parse_ex(t, data, (int)size);
  size_t end = json_tokener_get_parse_end(t);
  bool ok = json_tokener_get_error(t) == json_tokener_success && end == size;
  json_tokener_free(t);
  if (!ok || !json_object_is_type(o, json_type_object)) { json_object_put(o); return NULL; }
  return o;
}
const char *pns_string(json_object *o, const char *key, size_t max) {
  json_object *v;
  if (!o || !json_object_object_get_ex(o, key, &v) || !json_object_is_type(v, json_type_string)) return NULL;
  const char *s = json_object_get_string(v);
  size_t n = (size_t)json_object_get_string_len(v);
  return n && n <= max && strlen(s) == n ? s : NULL;
}
bool pns_hex(const char *s, unsigned char *out, size_t size) {
  if (!s || strlen(s) != size * 2) return false;
  for (size_t i = 0; i < size * 2; ++i)
    if (!((s[i] >= '0' && s[i] <= '9') || (s[i] >= 'a' && s[i] <= 'f'))) return false;
  return sodium_hex2bin(out, size, s, size * 2, NULL, NULL, NULL) == 0;
}
static bool entity(json_object *o, const char *field, uint32_t *out) {
  json_object *v;
  if (!json_object_object_get_ex(o, field, &v) || !json_object_is_type(v, json_type_int)) return false;
  int64_t n = json_object_get_int64(v);
  if (n <= 0 || n > UINT32_MAX) return false;
  *out = (uint32_t)n; return true;
}
static int error_reply(json_object **reply, int code, const char *message) {
  *reply = json_object_new_object();
  json_object_object_add(*reply, "error", json_object_new_string(message));
  return code;
}
static bool sql(sqlite3 *db, const char *query) { return sqlite3_exec(db, query, NULL, NULL, NULL) == SQLITE_OK; }
bool pns_state_open(pns_service *s, const char *path) {
  return sqlite3_open(path, &s->db) == SQLITE_OK &&
    sql(s->db, "PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL; PRAGMA busy_timeout=5000;"
      "CREATE TABLE IF NOT EXISTS nonces(owner TEXT, nonce TEXT, expires INTEGER, PRIMARY KEY(owner,nonce));"
      "CREATE INDEX IF NOT EXISTS nonce_expiry ON nonces(expires);"
      "CREATE TABLE IF NOT EXISTS deliveries(sender TEXT, recipient TEXT, task TEXT, event TEXT, status TEXT, created INTEGER,"
        "PRIMARY KEY(sender,recipient,task,event));"
      "CREATE TABLE IF NOT EXISTS limits(bucket TEXT PRIMARY KEY, window INTEGER, count INTEGER);");
}
static bool rate(pns_service *s, const char *bucket, int seconds, int limit) {
  sqlite3_stmt *q = NULL;
  const char *statement = "INSERT INTO limits VALUES(?,?,1) ON CONFLICT(bucket) DO UPDATE SET "
    "count=CASE WHEN window=excluded.window THEN count+1 ELSE 1 END,window=excluded.window "
    "WHERE window!=excluded.window OR count<?";
  if (sqlite3_prepare_v2(s->db, statement, -1, &q, NULL) != SQLITE_OK) return false;
  sqlite3_bind_text(q, 1, bucket, -1, SQLITE_TRANSIENT);
  sqlite3_bind_int64(q, 2, (sqlite3_int64)((time(NULL) / seconds) * seconds));
  sqlite3_bind_int(q, 3, limit);
  bool ok = sqlite3_step(q) == SQLITE_DONE && sqlite3_changes(s->db) == 1;
  sqlite3_finalize(q); return ok;
}
static int authenticate(pns_service *s, const char *path, const char *body, size_t size,
                        const char *signature, json_object *request) {
  const char *owner = pns_string(request, "sender", 64), *nonce = pns_string(request, "nonce", 32);
  const char *audience = pns_string(request, "audience", 256);
  unsigned char pub[32], sig[64], nonce_bytes[16]; json_object *timestamp;
  if (!pns_hex(owner, pub, 32) || !pns_hex(signature, sig, 64) || !pns_hex(nonce, nonce_bytes, 16) ||
      !audience || strcmp(audience, s->audience) ||
      !json_object_object_get_ex(request, "timestamp", &timestamp) ||
      !json_object_is_type(timestamp, json_type_int)) return 401;
  int64_t now = time(NULL), stamp = json_object_get_int64(timestamp);
  if (stamp < now - 300 || stamp > now + 30) return 401;
  char context[128]; snprintf(context, sizeof(context), "%s%s", PNS_CONTEXT, path);
  lb_buffer signed_data = {0}; lb_append(&signed_data, "DFM1", 4);
  lb_blob(&signed_data, lb_bytes_make(context, strlen(context)));
  lb_blob(&signed_data, lb_bytes_make(body, size));
  bool verified = !signed_data.failed && crypto_sign_verify_detached(sig, signed_data.data, signed_data.size, pub) == 0;
  lb_buffer_free(&signed_data);
  if (!verified) return 401;
  if (!rate(s, "global", 60, 1000) || !rate(s, owner, 60, 60)) return 429;
  sqlite3_stmt *q = NULL;
  // Timestamp checks reject expired requests even after nonce pruning.
  if (!sql(s->db, "DELETE FROM nonces WHERE expires < unixepoch(); DELETE FROM limits WHERE window < unixepoch()-86400;")) return 503;
  if (sqlite3_prepare_v2(s->db, "INSERT OR IGNORE INTO nonces VALUES(?,?,?)", -1, &q, NULL) != SQLITE_OK) return 503;
  sqlite3_bind_text(q, 1, owner, -1, SQLITE_TRANSIENT);
  sqlite3_bind_text(q, 2, nonce, -1, SQLITE_TRANSIENT); sqlite3_bind_int64(q, 3, stamp + 301);
  int status = sqlite3_step(q) == SQLITE_DONE ? (sqlite3_changes(s->db) ? 0 : 409) : 503;
  sqlite3_finalize(q); return status;
}
static char *encode_address(pns_service *s, const char *owner, const char *token) {
  unsigned char plain[32 + 4096], nonce[crypto_secretbox_NONCEBYTES];
  size_t n = strlen(token); pns_hex(owner, plain, 32); memcpy(plain + 32, token, n);
  randombytes_buf(nonce, sizeof(nonce));
  unsigned char sealed[sizeof(nonce) + crypto_secretbox_MACBYTES + sizeof(plain)];
  memcpy(sealed, nonce, sizeof(nonce));
  if (crypto_secretbox_easy(sealed + sizeof(nonce), plain, n + 32, nonce, s->address_key)) return NULL;
  size_t length = sizeof(nonce) + crypto_secretbox_MACBYTES + n + 32;
  char *result = malloc(sodium_base64_ENCODED_LEN(length, sodium_base64_VARIANT_URLSAFE_NO_PADDING));
  if (result) sodium_bin2base64(result, sodium_base64_ENCODED_LEN(length, sodium_base64_VARIANT_URLSAFE_NO_PADDING),
                                sealed, length, sodium_base64_VARIANT_URLSAFE_NO_PADDING);
  sodium_memzero(plain, sizeof(plain)); return result;
}
static char *decode_address(pns_service *s, const char *owner, const char *address) {
  unsigned char sealed[5000], plain[5000], pub[32]; size_t length = 0;
  if (!pns_hex(owner, pub, 32) || !address || strlen(address) > 6500 ||
      sodium_base642bin(sealed, sizeof(sealed), address, strlen(address), NULL, &length, NULL,
                       sodium_base64_VARIANT_URLSAFE_NO_PADDING) || length <= 24 + 16 + 32 ||
      crypto_secretbox_open_easy(plain, sealed + 24, length - 24, sealed, s->address_key) ||
      sodium_memcmp(plain, pub, 32)) return NULL;
  size_t n = length - 24 - 16 - 32;
  char *result = NULL;
  if (n <= 4096 && !memchr(plain + 32, 0, n)) { result = malloc(n + 1); if (result) { memcpy(result, plain + 32, n); result[n] = 0; } }
  sodium_memzero(plain, sizeof(plain)); return result;
}
static uint64_t key(uint32_t entity_id, uint32_t attr) { return ((uint64_t)entity_id << 32) | attr; }
static bool matches(pns_fact *f, const char *expected) {
  const char *v = pns_fact_string(f); return v && !strcmp(v, expected);
}
static void delivery_bind(sqlite3_stmt *q, const char *sender, const char *recipient, const char *task, const char *event) {
  sqlite3_bind_text(q, 1, sender, -1, SQLITE_TRANSIENT); sqlite3_bind_text(q, 2, recipient, -1, SQLITE_TRANSIENT);
  sqlite3_bind_text(q, 3, task, -1, SQLITE_TRANSIENT); sqlite3_bind_text(q, 4, event, -1, SQLITE_TRANSIENT);
}
// Bounded, single-line UTF-8 display text. Keep control-character escaping from
// exhausting the push payload budget; never split a multibyte character.
static void display_text(char *out, size_t capacity, const char *text) {
  size_t n = strlen(text);
  if (n >= capacity) {
    n = capacity - 1;
    while (n && ((unsigned char)text[n] & 0xc0) == 0x80) --n;
  }
  size_t used = 0;
  for (size_t i = 0; i < n; ++i) {
    unsigned char c = (unsigned char)text[i];
    out[used++] = c < 0x20 || c == 0x7f ? ' ' : (char)c;
  }
  while (used && out[used - 1] == ' ') --used;
  out[used] = 0;
  size_t start = 0;
  while (out[start] == ' ') ++start;
  if (start) memmove(out, out + start, used - start + 1);
}
static int deliver(pns_service *s, const char *sender, const char *recipient, const char *task,
                   const char *event, const char *title, const char *token, const char *heart_key, const char *completion, const char *subtitle) {
  sqlite3_stmt *q = NULL;
  if (sqlite3_prepare_v2(s->db, "INSERT OR IGNORE INTO deliveries VALUES(?,?,?,?,'attempting',unixepoch())", -1, &q, NULL) != SQLITE_OK) return 503;
  delivery_bind(q, sender, recipient, heart_key, event);
  int status = sqlite3_step(q) == SQLITE_DONE ? (sqlite3_changes(s->db) ? 0 : 208) : 503;
  sqlite3_finalize(q);
  if (status) return status;
  // Reserve durably before external delivery. A crash/timeout can lose an alert,
  // but cannot cause automatic duplicate delivery of the same completion.
  json_object *message = json_object_new_object(), *notification = json_object_new_object(), *data = json_object_new_object();
  json_object_object_add(notification, "title", json_object_new_string(title));
  json_object_object_add(notification, "body", json_object_new_string(subtitle));
  json_object *apns = json_object_new_object(), *payload = json_object_new_object();
  json_object *aps = json_object_new_object(), *alert = json_object_new_object();
  json_object_object_add(alert, "title", json_object_new_string(title));
  json_object_object_add(alert, "subtitle", json_object_new_string(subtitle));
  json_object_object_add(alert, "body", json_object_new_string(""));
  json_object_object_add(aps, "alert", alert);
  json_object_object_add(payload, "aps", aps);
  json_object_object_add(apns, "payload", payload);
  json_object_object_add(message, "apns", apns);
  json_object_object_add(data, "sender", json_object_new_string(sender));
  json_object_object_add(data, "task", json_object_new_string(task));
  json_object_object_add(data, "completion", json_object_new_string(completion));
  json_object_object_add(data, "notification", json_object_new_string(event));
  json_object_object_add(data, "type", json_object_new_string("task_completed"));
  json_object_object_add(message, "notification", notification); json_object_object_add(message, "data", data);
  status = pns_fcm(s, token, message); json_object_put(message);
  const char *update = (status == 429 || status == 503) ?
    "DELETE FROM deliveries WHERE sender=? AND recipient=? AND task=? AND event=?" :
    "UPDATE deliveries SET status=?5 WHERE sender=? AND recipient=? AND task=? AND event=?";
  if (sqlite3_prepare_v2(s->db, update, -1, &q, NULL) != SQLITE_OK) return 503;
  delivery_bind(q, sender, recipient, heart_key, event);
  if (status != 429 && status != 503) sqlite3_bind_text(q, 5, status == 0 ? "accepted" : status == 504 ? "uncertain" : "rejected", -1, SQLITE_STATIC);
  bool saved = sqlite3_step(q) == SQLITE_DONE; sqlite3_finalize(q);
  return saved ? status : 503;
}
static int notify(pns_service *s, json_object *request, json_object **reply) {
  const char *sender = pns_string(request, "sender", 64); uint32_t task;
  json_object *recipients;
  const char *title = pns_string(request, "title", 2048);
  if (!title) return error_reply(reply, 400, "expected notification title");
  if (!entity(request, "task", &task) || !json_object_object_get_ex(request, "recipients", &recipients) ||
      !json_object_is_type(recipients, json_type_array)) return error_reply(reply, 400, "invalid task or recipients");
  size_t count = json_object_array_length(recipients);
  if (!count || count > PNS_MAX_RECIPIENTS) return error_reply(reply, 400, "expected 1..16 recipients");
  for (size_t i = 0; i < count; ++i) {
    json_object *r = json_object_array_get_idx(recipients, i); uint32_t hint; unsigned char pub[32];
    const char *owner = pns_string(r, "owner", 64);
    if (!pns_hex(owner, pub, 32) || !entity(r, "preference", &hint)) return error_reply(reply, 400, "invalid recipient hint");
    unsigned char notification_id[16];
    if (!pns_string(r, "subtitle", 2048) ||
        !pns_hex(pns_string(r, "notification", 32), notification_id, 16))
      return error_reply(reply, 400, "expected subtitle and notification ID");
    for (size_t j = 0; j < i; ++j)
      if (!strcmp(owner, pns_string(json_object_array_get_idx(recipients, j), "owner", 64)))
        return error_reply(reply, 400, "duplicate recipient");
  }
  pns_fact facts[] = {{key(task, ICARE_kind), {0}}, {key(task, ICARE_group), {0}},
    {key(task, ICARE_id), {0}}, {key(task, ICARE_done), {0}}, {key(task, ICARE_completionId), {0}}, {key(task, ICARE_heartKey), {0}}};
  int status = pns_fetch(s, sender, facts, 6);
  const char *heart_key = pns_fact_string(&facts[5]);
  const char *task_key = pns_fact_string(&facts[2]), *event = pns_fact_string(&facts[4]);
  if (!status && (!matches(&facts[0], "task") || !matches(&facts[1], "item") || !pns_fact_true(&facts[3]) ||
                 !task_key || !*task_key || strlen(task_key) > 256 ||
                 !heart_key || !*heart_key || strlen(heart_key) > 256 || !event || strlen(event) != 32)) status = 409;
  // Bind to the precise completion observed by the caller, not a later re-completion.
  const char *requested_event = pns_string(request, "completion", 32);
  if (!status && (!requested_event || strcmp(event, requested_event))) status = 409;
  if (status) { pns_facts_free(facts, 6); return error_reply(reply, status, "task not available as requested"); }
  // Display strings and per-recipient notification IDs are client decisions.
  // This service only authorizes the event and suppresses duplicate attempts.
  char text[601]; display_text(text, sizeof(text), title);
  if (!*text) strcpy(text, "Completed task");
  *reply = json_object_new_object(); json_object *results = json_object_new_array();
  json_object_object_add(*reply, "results", results);
  for (size_t i = 0; i < count; ++i) {
    json_object *r = json_object_array_get_idx(recipients, i); uint32_t hint = 0; entity(r, "preference", &hint);
    const char *owner = pns_string(r, "owner", 64);
    pns_fact grant[] = {{key(hint, ICARE_kind), {0}}, {key(hint, ICARE_owner), {0}},
      {key(hint, ICARE_id), {0}}, {key(hint, ICARE_liked), {0}}, {key(0, ICARE_pushAddress), {0}}};
    int outcome = pns_fetch(s, owner, grant, 5);
    if (!outcome && (!matches(&grant[0], "preference") || !matches(&grant[1], sender) ||
                    !matches(&grant[2], heart_key) || !pns_fact_true(&grant[3]))) outcome = 403;
    char *token = outcome ? NULL : decode_address(s, owner, pns_fact_string(&grant[4]));
    if (!outcome && !token) outcome = 403;
    char bucket[140]; snprintf(bucket, sizeof(bucket), "pair:%s:%s", sender, owner);
    if (!outcome && !rate(s, bucket, 3600, 30)) outcome = 429;
    if (!outcome) {
      char subtitle[121]; display_text(subtitle, sizeof(subtitle), pns_string(r, "subtitle", 2048));
      if (!*subtitle) strcpy(subtitle, "A friend");
      outcome = deliver(s, sender, owner, task_key, pns_string(r, "notification", 32), text, token, heart_key, event, subtitle);
    }
    if (token) { sodium_memzero(token, strlen(token)); free(token); }
    pns_facts_free(grant, 5);
    json_object *result = json_object_new_object();
    json_object_object_add(result, "owner", json_object_new_string(owner));
    json_object_object_add(result, "status", json_object_new_int(outcome ? outcome : 200));
    json_object_array_add(results, result);
  }
  pns_facts_free(facts, 6); return 200;
}
int pns_handle(pns_service *s, const char *path, const char *body, size_t size,
               const char *signature, json_object **reply) {
  if (strcmp(path, "/v1/notify") && strcmp(path, "/v1/register")) return error_reply(reply, 404, "unknown endpoint");
  json_object *request = pns_parse(body, size);
  if (!request) return error_reply(reply, 400, "invalid JSON");
  int status = authenticate(s, path, body, size, signature, request);
  if (status) { json_object_put(request); return error_reply(reply, status, "request authentication or admission rejected"); }
  if (!strcmp(path, "/v1/register")) {
    const char *token = pns_string(request, "fid", 128);
    if (!token) status = error_reply(reply, 400, "invalid Firebase installation ID");
    else {
      char *address = encode_address(s, pns_string(request, "sender", 64), token);
      if (!address) status = error_reply(reply, 503, "address unavailable");
      else { *reply = json_object_new_object(); json_object_object_add(*reply, "address", json_object_new_string(address)); free(address); status = 200; }
    }
  } else status = notify(s, request, reply);
  json_object_put(request); return status;
}
