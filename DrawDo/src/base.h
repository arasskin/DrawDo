#ifndef ICARE_BASE_H
#define ICARE_BASE_H
#include "containers/bytes.h"
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <math.h>
#define COUNT(a) (sizeof(a) / sizeof((a)[0]))
static inline double minimum(double a, double b) { return a < b ? a : b; }
static inline double maximum(double a, double b) { return a > b ? a : b; }
static inline double clamp(double x, double lo, double hi) { return minimum(maximum(x, lo), hi); }
static inline float ease_out(float t) {
  float u = 1 - t;
  return 1 - u * u * u;
}
static inline float ease_both(float t) {
  return t < .5f ? 4 * t * t * t : 1 - 4 * (1 - t) * (1 - t) * (1 - t);
}
#endif
