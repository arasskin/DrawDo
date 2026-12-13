#ifndef PUSH_NOTIFICATION_SERVICE_H
#define PUSH_NOTIFICATION_SERVICE_H
#define _POSIX_C_SOURCE 200809L
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>
#include <time.h>
#include <json-c/json.h>
#include <sqlite3.h>
#include <sodium.h>
#include <curl/curl.h>
#include "littlebear/codec.h"
#include "attributes.h"
#define PNS_MAX_BODY 65536
#define PNS_MAX_RECIPIENTS 16
#define PNS_CONTEXT "icare.push.v1.POST"
typedef struct {
  const char *audience, *lb_host;
  int lb_port;
  unsigned char address_key[32];
  sqlite3 *db;
  json_object *credentials;
  char *access_token;
  time_t token_expires;
} pns_service;
typedef struct { uint64_t key; lb_buffer bytes; } pns_fact;
// 0 = success, 403 = missing records, 503 = absent/busy/unavailable cache.
int pns_fetch(pns_service *, const char *owner, pns_fact *, size_t);
void pns_facts_free(pns_fact *, size_t);
const char *pns_string(json_object *, const char *, size_t max);
bool pns_hex(const char *, unsigned char *, size_t);
json_object *pns_parse(const char *, size_t);
const char *pns_fact_string(pns_fact *);
bool pns_fact_true(pns_fact *);
int pns_handle(pns_service *, const char *path, const char *body, size_t,
               const char *signature, json_object **reply);
bool pns_state_open(pns_service *, const char *path);
// 0 accepted; 429/503 retryable; 410 invalid destination; 502 rejected; 504 ambiguous delivery.
int pns_fcm(pns_service *, const char *token, json_object *message);
bool pns_credentials(pns_service *, const char *file);
#endif
