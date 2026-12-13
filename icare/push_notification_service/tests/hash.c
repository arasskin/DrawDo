#define XXH_INLINE_ALL
#include "third_party/xxhash/xxhash.h"
unsigned long long pns_test_hash(const void *data, size_t size, unsigned long long seed) {
  return XXH64(data, size, seed);
}
