#include "service.h"
#include <sys/socket.h>
#include <sys/time.h>
#include <arpa/inet.h>
#include <unistd.h>
#include <errno.h>
#define XXH_INLINE_ALL
#include "third_party/xxhash/xxhash.h"

static bool transfer(int fd, void *data, size_t size, bool sending) {
  unsigned char *p = data;
  while (size) {
    ssize_t n = sending ? send(fd, p, size, 0) : recv(fd, p, size, 0);
    if (n < 0 && errno == EINTR) continue;
    if (n <= 0) return false;
    p += n; size -= (size_t)n;
  }
  return true;
}
static bool request(int fd, const unsigned char owner[32], unsigned op,
                    uint32_t id, uint64_t epoch, uint64_t revision, lb_bytes payload) {
  lb_buffer b = {0}, frame = {0};
  lb_append(&b, "LBS\6", 4); lb_u32(&b, id); lb_u32(&b, 1); lb_u8(&b, (uint8_t)op);
  lb_blob(&b, lb_bytes_make(owner, 32)); lb_u64(&b, epoch); lb_u64(&b, revision);
  lb_blob(&b, payload); lb_blob(&frame, lb_buffer_bytes(&b));
  bool ok = !b.failed && !frame.failed && transfer(fd, frame.data, frame.size, true);
  lb_buffer_free(&b); lb_buffer_free(&frame); return ok;
}
static bool response(int fd, uint32_t id, lb_buffer *b, uint8_t *status,
                     uint64_t *epoch, uint64_t *revision, lb_bytes *payload) {
  // Updates may arrive between the subscription response and the requested fetch.
  for (unsigned skip = 0; skip < 32; ++skip) {
    unsigned char length[4];
    if (!transfer(fd, length, 4, false)) return false;
    lb_reader lr = {lb_bytes_make(length, 4), false};
    uint32_t size = lb_read_u32(&lr);
    if (size < 25 || size > 8 * 1024 * 1024 || !lb_buffer_reserve(b, size)) return false;
    b->size = size;
    if (!transfer(fd, b->data, size, false)) return false;
    lb_reader r = {lb_buffer_bytes(b), false};
    uint32_t rid = lb_read_u32(&r), channel = lb_read_u32(&r);
    *status = lb_read_u8(&r); *epoch = lb_read_u64(&r); *revision = lb_read_u64(&r);
    if (channel != 1 || (*status & 128)) return false;
    if (rid == 0) continue;
    if (rid != id) return false;
    *payload = r.data; return !r.failed;
  }
  return false;
}
void pns_facts_free(pns_fact *facts, size_t n) {
  for (size_t i = 0; i < n; ++i) lb_buffer_free(&facts[i].bytes);
}
int pns_fetch(pns_service *s, const char *owner, pns_fact *facts, size_t n) {
  unsigned char public_key[32];
  if (!n || n > 32 || !pns_hex(owner, public_key, 32)) return 403;
  // Littlebear does not authenticate its responses. Only loopback is accepted;
  // put the service beside Littlebear or use an authenticated tunnel.
  if (strcmp(s->lb_host, "127.0.0.1")) return 503;
  for (unsigned attempt = 0; attempt < 3; ++attempt) {
    int fd = socket(AF_INET, SOCK_STREAM, 0), result = 503;
    if (fd < 0) return 503;
    struct timeval timeout = {2, 0};
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
    struct sockaddr_in address = {0}; address.sin_family = AF_INET;
    address.sin_port = htons((uint16_t)s->lb_port);
    inet_pton(AF_INET, s->lb_host, &address.sin_addr);
    lb_buffer reply = {0}, query = {0};
    uint8_t status = 0, mode = 0;
    uint64_t epoch = 0, revision = 0; lb_bytes payload = {0};
    if (connect(fd, (struct sockaddr *)&address, sizeof(address)) != 0 ||
        !request(fd, public_key, 8, 1, 0, 0, lb_bytes_make(&mode, 1)) ||
        !response(fd, 1, &reply, &status, &epoch, &revision, &payload)) goto done;
    if (status != 0) goto done;
    lb_u32(&query, (uint32_t)n);
    for (size_t i = 0; i < n; ++i) lb_u64(&query, facts[i].key);
    uint64_t read_epoch = epoch, read_revision = revision;
    if (!request(fd, public_key, 2, 2, epoch, revision, lb_buffer_bytes(&query)) ||
        !response(fd, 2, &reply, &status, &epoch, &revision, &payload)) goto done;
    if (status == 2) { result = 403; goto done; }
    if (status != 0 || epoch != read_epoch || revision != read_revision) goto done;
    lb_reader r = {payload, false};
    if (lb_read_u32(&r) != n) goto done;
    bool seen[32] = {0};
    for (size_t i = 0; i < n; ++i) {
      uint64_t key = lb_read_u64(&r);
      lb_bytes record = lb_read_blob(&r);
      size_t at = 0; while (at < n && facts[at].key != key) ++at;
      if (r.failed || at == n || seen[at] || record.size < 9) goto done;
      seen[at] = true;
      lb_buffer check = {0}; lb_u64(&check, key);
      lb_append(&check, record.data + 8, record.size - 8);
      uint64_t fingerprint = XXH64(check.data, check.size, 0);
      lb_buffer_free(&check);
      if (fingerprint != lb_integer(lb_bytes_make(record.data, 8))) goto done;
      lb_buffer_free(&facts[at].bytes);
      lb_append(&facts[at].bytes, record.data + 8, record.size - 8);
      // String helpers need a terminator; keep it outside the encoded size.
      if (facts[at].bytes.failed || !lb_buffer_reserve(&facts[at].bytes, facts[at].bytes.size + 1)) goto done;
      facts[at].bytes.data[facts[at].bytes.size] = 0;
    }
    if (lb_reader_end(&r)) result = 0;
  done:
    close(fd); lb_buffer_free(&reply); lb_buffer_free(&query);
    if (result != 503) return result;
    pns_facts_free(facts, n);
  }
  return 503;
}
const char *pns_fact_string(pns_fact *f) {
  lb_reader r = {lb_buffer_bytes(&f->bytes), false};
  if (lb_read_u8(&r) != 2) return NULL;
  lb_bytes text = lb_read_blob(&r);
  if (!lb_reader_end(&r) || memchr(text.data, 0, text.size)) return NULL;
  return (const char *)text.data;
}
bool pns_fact_true(pns_fact *f) {
  return f->bytes.size == 2 && f->bytes.data[0] == 1 && f->bytes.data[1] == 1;
}
