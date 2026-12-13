#include "service.h"
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/stat.h>
#include <arpa/inet.h>
#include <poll.h>
#include <unistd.h>
#include <signal.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <strings.h>
#include <string.h>
#include <fcntl.h>

static volatile sig_atomic_t stopping;
static void stop(int sig) { (void)sig; stopping = 1; }
static const char *env(const char *name, const char *fallback) { const char *v = getenv(name); return v && *v ? v : fallback; }
static int port(const char *text) { char *end; long p = strtol(text, &end, 10); return *text && !*end && p > 0 && p <= 65535 ? (int)p : 0; }
static bool secret(const char *file, unsigned char key[32]) {
  FILE *f = fopen(file, "rb"); if (!f) return false;
  struct stat st; bool ok = fstat(fileno(f), &st) == 0 && S_ISREG(st.st_mode) && !(st.st_mode & 0077);
  unsigned char bytes[33]; size_t n = fread(bytes, 1, sizeof(bytes), f);
  ok = ok && !ferror(f) && n == 32; fclose(f);
  if (ok) memcpy(key, bytes, 32);
  sodium_memzero(bytes, sizeof(bytes)); return ok;
}
static bool write_all(int fd, const char *bytes, size_t n) {
  while (n) { ssize_t sent = send(fd, bytes, n, 0); if (sent < 0 && errno == EINTR) continue;
    if (sent <= 0) return false;
    bytes += sent; n -= (size_t)sent;
  } return true;
}
static void reply(int fd, int status, json_object *body) {
  const char *json = json_object_to_json_string_ext(body, JSON_C_TO_STRING_PLAIN);
  char header[256];
  int n = snprintf(header, sizeof(header), "HTTP/1.1 %d Response\r\nContent-Type: application/json\r\nContent-Length: %zu\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n", status, strlen(json));
  if (write_all(fd, header, (size_t)n)) write_all(fd, json, strlen(json));
}
static ssize_t receive(int fd, void *buffer, size_t size, time_t deadline) {
  while (!stopping) {
    time_t remaining = deadline - time(NULL);
    if (remaining <= 0) return -1;
    struct pollfd p = {fd, POLLIN, 0};
    int rc = poll(&p, 1, (int)remaining * 1000);
    if (rc < 0 && errno == EINTR) continue;
    if (rc <= 0) return -1;
    return recv(fd, buffer, size, 0);
  }
  return -1;
}
static void handle(int fd, pns_service *s) {
  char headers[8193]; size_t size = 0; time_t deadline = time(NULL) + 5;
  int status = 400; json_object *result = NULL;
  // Read only headers here, so body bytes are never tokenized as HTTP headers.
  while (size < sizeof(headers) - 1) {
    if (receive(fd, headers + size, 1, deadline) != 1) goto done;
    ++size; headers[size] = 0;
    if (size >= 4 && !memcmp(headers + size - 4, "\r\n\r\n", 4)) break;
  }
  if (size >= sizeof(headers) - 1 || memchr(headers, 0, size)) goto done;
  char *save = NULL, *line = strtok_r(headers, "\r\n", &save);
  if (!line) goto done;
  if (!strcmp(line, "GET /health HTTP/1.1")) {
    result = json_object_new_object(); json_object_object_add(result, "ok", json_object_new_boolean(true)); status = 200; goto done;
  }
  const char *path = !strcmp(line, "POST /v1/notify HTTP/1.1") ? "/v1/notify" :
    !strcmp(line, "POST /v1/register HTTP/1.1") ? "/v1/register" : NULL;
  if (!path) { status = 404; goto done; }
  bool has_length = false, has_signature = false, json_type = false;
  size_t length = 0; char signature[129] = {0};
  while ((line = strtok_r(NULL, "\r\n", &save))) {
    if (*line == ' ' || *line == '\t') goto done;
    char *colon = strchr(line, ':'); if (!colon) goto done;
    *colon++ = 0; while (*colon == ' ' || *colon == '\t') ++colon;
    if (!strcasecmp(line, "Transfer-Encoding") || !strcasecmp(line, "Expect")) goto done;
    if (!strcasecmp(line, "Content-Length")) {
      if (has_length || !*colon) goto done;
      has_length = true;
      for (char *p = colon; *p; ++p) { if (*p < '0' || *p > '9') goto done; length = length * 10 + (unsigned)(*p - '0'); if (length > PNS_MAX_BODY) { status = 413; goto done; } }
    } else if (!strcasecmp(line, "X-Push-Signature")) {
      if (has_signature || strlen(colon) != 128) goto done;
      has_signature = true; memcpy(signature, colon, 129);
    } else if (!strcasecmp(line, "Content-Type")) {
      if (json_type || strcmp(colon, "application/json")) goto done;
      json_type = true;
    }
  }
  if (!has_length || !length || !has_signature || !json_type) goto done;
  char *body = malloc(length + 1); if (!body) { status = 503; goto done; }
  size_t offset = 0;
  while (offset < length) {
    ssize_t n = receive(fd, body + offset, length - offset, deadline);
    if (n <= 0) { free(body); goto done; }
    offset += (size_t)n;
  }
  body[length] = 0;
  status = pns_handle(s, path, body, length, signature, &result);
  sodium_memzero(body, length); free(body);
 done:
  if (!result) { result = json_object_new_object(); json_object_object_add(result, "error", json_object_new_string("invalid HTTP request")); }
  reply(fd, status, result); json_object_put(result);
}
int main(int argc, char **argv) {
  umask(0077);
  if (sodium_init() < 0) return 1;
  if (argc == 3 && !strcmp(argv[1], "--generate-key")) {
    unsigned char key[32]; randombytes_buf(key, sizeof(key));
    int fd = open(argv[2], O_WRONLY | O_CREAT | O_EXCL, 0600);
    bool ok = fd >= 0 && write(fd, key, sizeof(key)) == sizeof(key);
    if (fd >= 0) { if (fsync(fd)) ok = false; close(fd); }
    sodium_memzero(key, sizeof(key)); return ok ? 0 : 1;
  }
  if (argc != 1) { fprintf(stderr, "Usage: push_notification_service [--generate-key FILE]\n"); return 1; }
  pns_service s = {0};
  s.audience = env("PNS_AUDIENCE", "icare-push-v1");
  s.lb_host = env("PNS_LITTLEBEAR_HOST", "127.0.0.1"); s.lb_port = port(env("PNS_LITTLEBEAR_PORT", "7777"));
  int listen_port = port(env("PNS_PORT", "7780"));
  if (strlen(s.audience) > 256 || strcmp(s.lb_host, "127.0.0.1") || !s.lb_port || !listen_port ||
      !secret(env("PNS_ADDRESS_KEY", "push-address.key"), s.address_key) ||
      !pns_state_open(&s, env("PNS_STATE", "push-state.sqlite")) ||
      !pns_credentials(&s, getenv("GOOGLE_APPLICATION_CREDENTIALS")) || curl_global_init(CURL_GLOBAL_DEFAULT)) {
    fprintf(stderr, "Startup failed: check key permissions, state, credentials and loopback configuration.\n"); return 1;
  }
  signal(SIGPIPE, SIG_IGN);
  struct sigaction action = {0}; action.sa_handler = stop;
  sigaction(SIGINT, &action, NULL); sigaction(SIGTERM, &action, NULL);
  int listener = socket(AF_INET, SOCK_STREAM, 0); int reuse = 1;
  setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));
  struct sockaddr_in address = {0}; address.sin_family = AF_INET; address.sin_port = htons((uint16_t)listen_port);
  inet_pton(AF_INET, "127.0.0.1", &address.sin_addr);
  if (listener < 0 || bind(listener, (struct sockaddr *)&address, sizeof(address)) || listen(listener, 64)) {
    fprintf(stderr, "Cannot listen on loopback port.\n"); return 1;
  }
  printf("push_notification_service listening on 127.0.0.1:%d\n", listen_port); fflush(stdout);
  while (!stopping) {
    struct pollfd p = {listener, POLLIN, 0};
    if (poll(&p, 1, 500) <= 0) continue;
    int fd = accept(listener, NULL, NULL);
    if (fd < 0) continue;
    struct timeval timeout = {5, 0}; setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
    handle(fd, &s); close(fd);
  }
  close(listener); sqlite3_close(s.db); json_object_put(s.credentials);
  if (s.access_token) { sodium_memzero(s.access_token, strlen(s.access_token)); free(s.access_token); }
  sodium_memzero(s.address_key, sizeof(s.address_key)); curl_global_cleanup(); return 0;
}
