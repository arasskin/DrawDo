#include "base.h"
#include "ui/raster.h"
#include "android/jni.h"
#include <android/bitmap.h>
static jclass activity_class;
static jmethodID raster;
bool text_raster_init(void) {
  android_env j;
  if (!android_acquire(&j))
    return false;
  JNIEnv *e = j.e;
  ANativeActivity *a = (ANativeActivity *)sapp_android_get_native_activity();
  jclass cls = (*e)->GetObjectClass(e, a->clazz);
  if (cls)
    activity_class = (jclass)(*e)->NewGlobalRef(e, cls);
  if (activity_class)
    raster = (*e)->GetStaticMethodID(e, activity_class, "rasterText",
                                     "([BFIIZF[I)Landroid/graphics/Bitmap;");
  bool ok = android_checked(e) && raster;
  android_release(&j);
  return ok;
}
bool text_raster_render(const char *text, float pixels, int width, int height, bool alternate,
                        float ratio, text_bitmap *out) {
  memset(out, 0, sizeof(*out));
  android_env j;
  if (!android_acquire(&j))
    return false;
  JNIEnv *e = j.e;
  bool ok = false;
  size_t n = strlen(text);
  if (n > INT32_MAX)
    goto done;
  jbyteArray bytes = (*e)->NewByteArray(e, (jsize)n);
  if (!bytes || !android_checked(e))
    goto done;
  (*e)->SetByteArrayRegion(e, bytes, 0, (jsize)n, (const jbyte *)text);
  if (!android_checked(e))
    goto done;
  jintArray metrics = ratio < 1 ? (*e)->NewIntArray(e, 2) : NULL;
  if (ratio < 1 && (!android_checked(e) || !metrics))
    goto done;
  jobject bitmap =
      (*e)->CallStaticObjectMethod(e, activity_class, raster, bytes, pixels, (jint)width,
                                   (jint)height, (jboolean)alternate, ratio, metrics);
  if (!android_checked(e) || !bitmap)
    goto done;
  AndroidBitmapInfo info;
  if (AndroidBitmap_getInfo(e, bitmap, &info) || !info.width || !info.height)
    goto done;
  jint layout[2] = {(int)info.width, (int)info.height};
  if (metrics) {
    (*e)->GetIntArrayRegion(e, metrics, 0, 2, layout);
    if (!android_checked(e))
      goto done;
  }
  bool color = info.format == ANDROID_BITMAP_FORMAT_RGBA_8888;
  size_t channels = color ? 4 : 1;
  if ((!color && info.format != ANDROID_BITMAP_FORMAT_A_8) ||
      (size_t)info.width > SIZE_MAX / channels / info.height)
    goto done;
  size_t stride = (size_t)info.width * channels;
  size_t size = stride * info.height;
  uint8_t *copy = malloc(size);
  if (!copy)
    goto done;
  void *data = NULL;
  if (AndroidBitmap_lockPixels(e, bitmap, &data)) {
    free(copy);
    goto done;
  }
  for (uint32_t row = 0; row < info.height; row++)
    memcpy(copy + (size_t)row * stride, (uint8_t *)data + (size_t)row * info.stride, stride);
  AndroidBitmap_unlockPixels(e, bitmap);
  int used = 0;
  for (uint32_t row = 0; row < info.height; row++) {
    const uint8_t *line = copy + (size_t)row * stride;
    for (int x = (int)info.width; x > used; x--)
      if (line[channels * x - 1]) {
        used = x;
        break;
      }
  }
  if (metrics)
    used = (int)ceil((double)used * layout[0] / info.width);
  *out = (text_bitmap){
      (int)info.width, (int)info.height, layout[0], layout[1], copy, size, used, color};
  ok = true;
done:
  android_release(&j);
  return ok;
}
void text_raster_shutdown(void) {
  if (activity_class) {
    android_env j;
    if (android_acquire(&j)) {
      (*j.e)->DeleteGlobalRef(j.e, activity_class);
      android_release(&j);
    }
    activity_class = NULL;
    raster = NULL;
  }
}
