#include "platform.h"
#include "icare_ui.h"
#include "loop.h"
#include "invitations.h"
#include <pthread.h>
#include <time.h>
#define HOST "https://alexanderosherrasskinklosky.com"
typedef struct {
  char key[65], name[128];
} relationship;
static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
static struct {
  char token[65], id[65], url[512];
  relationship *rows;
  size_t count, capacity;
  bool done, ok;
} reply;
static bool hex(const char *value) {
  return value && strlen(value) == 64 && strspn(value, "0123456789abcdef") == 64;
}
void invitation_received(const char *token) {
  if (!hex(token))
    return;
  pthread_mutex_lock(&mutex);
  strcpy(reply.token, token);
  pthread_mutex_unlock(&mutex);
  loop_wake();
}
void invitation_peer(const char *key, const char *name) {
  if (!hex(key) || !name || strlen(name) > 120)
    return;
  pthread_mutex_lock(&mutex);
  if (ct_array_reserve(&reply.rows, &reply.capacity, reply.count + 1, sizeof(relationship))) {
    relationship *r = reply.rows + reply.count++;
    strcpy(r->key, key);
    strcpy(r->name, name);
  }
  pthread_mutex_unlock(&mutex);
}
void invitation_end(bool ok, const char *id, const char *url) {
  pthread_mutex_lock(&mutex);
  reply.done = true;
  reply.ok = ok;
  reply.id[0] = reply.url[0] = 0;
  if (hex(id) && url && !strncmp(url, HOST "/invite/", strlen(HOST "/invite/")) &&
      hex(url + strlen(HOST "/invite/"))) {
    strcpy(reply.id, id);
    strcpy(reply.url, url);
  }
  pthread_mutex_unlock(&mutex);
  loop_wake();
}
static void notice(icare_ui *ui, const char *message) {
  state_write(ui, UI_NOTICE, df_string_z(message));
  set_ui(ui, NOTICE_UNTIL, ui->nav.now + 3);
}
static bool request(void *identity, icare_ui *ui, int command) {
  const home_state *h = &ui->home;
  const char *route = command == 1   ? "invitations/create"
                      : command == 4 ? "invitations/cancel"
                      : command == 5 ? "invitations/accept"
                                     : "handshakes/sync";
  char url[192], domain[128], key[65], nonce[33], name[256], fields[512] = {0}, body[1024],
                                                             sig[129];
  const uint8_t *pub = df_identity_public(identity);
  for (int i = 0; i < 32; i++)
    snprintf(key + 2 * i, 3, "%02x", pub[i]);
  random_key(nonce);
  int len = 0;
  for (size_t i = 0; h->name[i] && i < 120; i++) {
    unsigned char c = h->name[i];
    if (c < 32 || c == 127)
      return false;
    if (c == '"' || c == '\\')
      name[len++] = '\\';
    name[len++] = c;
  }
  name[len] = 0;
  if (command == 1) {
    char generated[33];
    const char *id = h->request;
    if (!*id) {
      random_key(generated);
      id = generated;
      state_write(ui, UI_INVITE_REQUEST, df_string_z(id));
    }
    snprintf(fields, sizeof(fields), ",\"request_id\":\"%s\",\"name\":\"%s\"", id, name);
  } else if (command == 4)
    snprintf(fields, sizeof(fields), ",\"id\":\"%s\"", h->link);
  else if (command == 5)
    snprintf(fields, sizeof(fields), ",\"token\":\"%s\",\"name\":\"%s\"", h->token, name);
  snprintf(url, sizeof(url), HOST "/v1/%s", route);
  snprintf(domain, sizeof(domain), "icare.handshake.v1.POST/v1/%s", route);
  snprintf(body, sizeof(body),
           "{\"sender\":\"%s\",\"audience\":\"icare-handshake-v1\",\"timestamp\":%lld,\"nonce\":\"%"
           "s\"%s}",
           key, (long long)time(NULL), nonce, fields);
  df_buffer signature = {0};
  bool ok = !df_identity_sign_message(identity, (uint8_t *)domain, strlen(domain), (uint8_t *)body,
                                      strlen(body), &signature) &&
            signature.size == 64;
  if (ok)
    for (int i = 0; i < 64; i++)
      snprintf(sig + 2 * i, 3, "%02x", signature.data[i]);
  df_free(signature.data);
  return ok && invitation_send(url, body, sig);
}
void platform_invitations(icare_ui *ui, void *identity) {
  home_state *h = &ui->home;
  pthread_mutex_lock(&mutex);
  if (*reply.token) {
    state_write(ui, UI_INVITE_TOKEN, df_string_z(reply.token));
    reply.token[0] = 0;
    nav_page(ui, FRIENDS);
    set_ui(ui, DAY, 0);
    set_ui(ui, DAY_OPEN, false);
    select_day(ui, MAIN_TASKS);
    set_ui(ui, INVITE, true);
    set_ui(ui, ACTIVE_FRIEND, -1);
  }
  if (reply.done) {
    if (reply.ok) {
      for (size_t i = 0; i < reply.count; i++)
        home_add(ui, reply.rows[i].key, reply.rows[i].name);
      if (h->pending == 1 && *reply.url) {
        state_write(ui, INVITE_URL, df_string_z(reply.url));
        state_write(ui, INVITE_LINK, df_string_z(reply.id));
        state_write(ui, UI_INVITE_REQUEST, df_string_z(""));
      }
      if (h->pending == 4) {
        state_write(ui, INVITE_LINK, df_string_z(""));
        state_write(ui, INVITE_URL, df_string_z(""));
      }
      if (h->pending == 5) {
        state_write(ui, UI_INVITE_TOKEN, df_string_z(""));
        set_ui(ui, INVITE, false);
      }
    } else if (h->pending)
      notice(ui, "Couldn’t complete the invitation");
    reply.done = false;
    set_ui(ui, INVITE_BUSY, false);
    reply.count = 0;
    ui->dirty = true;
  }
  pthread_mutex_unlock(&mutex);
  if (!state_apply(ui))
    return;
  if (h->busy)
    return;
  int command = h->command;
  if (command)
    set_ui(ui, INVITE_COMMAND, 0);
  if (command == 2 || command == 3) {
    invitation_share(h->url, command == 3);
    if (command == 3)
      notice(ui, "Link copied");
    return;
  }
  if (!command && h->sync > ui->nav.now)
    return;
  h->sync = ui->nav.now + 15;
  set_ui(ui, INVITE_PENDING, command);
  bool busy = request(identity, ui, command);
  set_ui(ui, INVITE_BUSY, busy);
  if (!busy && command)
    notice(ui, "Couldn’t connect");
  ui->dirty = true;
}
