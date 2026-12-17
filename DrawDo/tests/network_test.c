#define _DARWIN_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#include "planner.h"
#include "datafriend/network.h"
#include <poll.h>
#include <time.h>
#include <unistd.h>
#define CHECK(x)                                                                                   \
  do {                                                                                             \
    if (!(x)) {                                                                                    \
      fprintf(stderr, "%d: %s\n", __LINE__, #x);                                                   \
      abort();                                                                                     \
    }                                                                                              \
  } while (0)
static uint64_t now(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (uint64_t)t.tv_sec * 1000000 + t.tv_nsec / 1000;
}
static void sync_until(df_network *writer, df_network *reader, task_query *tasks, size_t count,
                       const char *title, bool done) {
  uint64_t deadline = now() + 15000000;
  df_network *networks[] = {writer, reader};
  bool runnable[] = {true, true};
  while (now() < deadline) {
    for (size_t i = 0; i < 2; ++i)
      if (networks[i] && runnable[i])
        df_network_pump(networks[i], 1500);
    const df_entities *ids = task_ids(tasks);
    CHECK(ids);
    bool checked = false;
    const char *name = NULL;
    for (size_t i = 0; i < ids->count; i++)
      if (!task_is_adder(tasks, ids->data[i]))
        name = task_read(tasks, ids->data[i], &checked);
    if ((!writer || df_network_settled(writer)) && df_network_settled(reader) &&
        ids->count == count + 1 && task_adder(tasks) &&
        (!count || (name && !strcmp(name, title) && done == checked)))
      return;
    struct pollfd fds[2];
    df_network_watch watches[2];
    uint64_t before = now(), delay = deadline > before ? deadline - before : 0;
    for (size_t i = 0; i < 2; ++i) {
      watches[i] =
          networks[i] ? df_network_prepare(networks[i]) : (df_network_watch){-1, 0, UINT64_MAX};
      fds[i] = (struct pollfd){watches[i].fd, 0, 0};
      if (watches[i].events & DF_NETWORK_READ)
        fds[i].events |= POLLIN;
      if (watches[i].events & DF_NETWORK_WRITE)
        fds[i].events |= POLLOUT;
      if (watches[i].timeout_us < delay)
        delay = watches[i].timeout_us;
    }
    CHECK(poll(fds, 2, (int)((delay + 999) / 1000)) >= 0);
    uint64_t elapsed = now() - before;
    for (size_t i = 0; i < 2; ++i)
      runnable[i] = fds[i].revents || watches[i].timeout_us <= elapsed;
  }
  fprintf(stderr, "writer: %s; reader: %s; rows: %zu\n", writer ? df_network_error(writer) : "",
          df_network_error(reader), task_ids(tasks)->count);
  CHECK(false);
}
static void clean(const char *path) {
  const char *names[] = {"data.mdb", "lock.mdb", "datafriend.owner"};
  for (size_t i = 0; i < COUNT(names); ++i) {
    char f[512];
    snprintf(f, sizeof(f), "%s/%s", path, names[i]);
    unlink(f);
  }
  rmdir(path);
}
int main(int argc, char **argv) {
  CHECK(argc == 3 || argc == 5);
  df_buffer error = {0};
  void *identity = NULL;
  char key[65], root[] = "/tmp/drawdo-sync-XXXXXX", own_path[256], peer_path[256];
  CHECK(mkdtemp(root));
  snprintf(own_path, sizeof(own_path), "%s/own", root);
  snprintf(peer_path, sizeof(peer_path), "%s/peer", root);
  bool observe = argc == 5;
  if (observe) {
    CHECK(strlen(argv[3]) == 64);
    memcpy(key, argv[3], 65);
  } else {
    identity = df_identity_open((const uint8_t *)"drawdo-test", 11, 1, &error);
    CHECK(identity);
    for (size_t i = 0; i < 32; ++i)
      snprintf(key + i * 2, 3, "%02x", df_identity_public(identity)[i]);
  }
  df_store *peer = df_store_open_scoped(&(df_options){peer_path, key, DF_ASYNC, 16u << 20}, &error);
  CHECK(peer);
  task_query replica = {0};
  bool dirty = false;
  CHECK(watch_tasks(&replica, peer, MAIN_TASKS, &dirty));
  df_network *reader = df_network_open(argv[1], (uint16_t)atoi(argv[2]), &error);
  CHECK(reader && df_network_follow(reader, peer, &error));
  if (observe) {
    sync_until(NULL, reader, &replica, 1, argv[4], false);
    puts("PASS: Android namespace, task and insertion row received from deployed server");
  } else {
    df_store *own = df_store_open_scoped(&(df_options){own_path, key, DF_ASYNC, 16u << 20}, &error);
    CHECK(own);
    CHECK(planner_start(own, date_today(), 400, 50));
    uint32_t id = task_add(own, date_today(), "Sync task");
    CHECK(id);
    df_network *writer = df_network_open(argv[1], (uint16_t)atoi(argv[2]), &error);
    CHECK(writer && df_network_push(writer, own, identity, &error));
    sync_until(writer, reader, &replica, 1, "Sync task", false);
    CHECK(planner_title(own, id, "Renamed over network", true) && task_toggle(own, id, "blue"));
    sync_until(writer, reader, &replica, 1, "Renamed over network", true);
    CHECK(planner_title(own, id, "", true));
    sync_until(writer, reader, &replica, 0, "", false);
    df_network_close(writer);

    CHECK(df_store_close(own, &error) == DF_OK);
    clean(own_path);
    puts("PASS: owner push, subscriber updates, task edit/toggle/delete");
  }
  df_network_close(reader);
  unwatch_tasks(&replica, peer);
  CHECK(df_store_close(peer, &error) == DF_OK);
  df_identity_close(identity);
  df_free(error.data);
  clean(peer_path);
  rmdir(root);
}
