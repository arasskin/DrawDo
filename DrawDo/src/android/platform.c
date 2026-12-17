#include "platform.h"
#include "loop.h"
#include "sokol/sokol_app.h"
#include <android/native_activity.h>
#include <android/configuration.h>
#include <android/window.h>
#include <android/log.h>
#include <pthread.h>
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static int top, bottom, keyboard;
static float density = 1;
JNIEXPORT void JNICALL Java_dev_drawdo_app_MainActivity_setInsets(JNIEnv *e, jclass cls, jint t,
                                                                  jint b, jint ime) {
  (void)e;
  (void)cls;
  pthread_mutex_lock(&lock);
  top = t;
  bottom = b;
  keyboard = ime > b ? ime - b : 0;
  pthread_mutex_unlock(&lock);
  loop_wake();
}
const char *platform_init(void) {
  ANativeActivity *activity = (ANativeActivity *)sapp_android_get_native_activity();
  if (!activity)
    return NULL;

  AConfiguration *configuration = AConfiguration_new();
  AConfiguration_fromAssetManager(configuration, activity->assetManager);
  int dpi = AConfiguration_getDensity(configuration);
  AConfiguration_delete(configuration);
  if (dpi > 0 && dpi < 10000)
    density = dpi / 160.0f;
  return activity->internalDataPath;
}
float platform_keyboard(void) {
  pthread_mutex_lock(&lock);
  int h = keyboard;
  pthread_mutex_unlock(&lock);
  return h;
}
float platform_scale(void) { return density; }
editor_rect platform_bounds(void) {
  pthread_mutex_lock(&lock);
  editor_rect r = {0, top, sapp_widthf(), sapp_heightf() - top - bottom};
  pthread_mutex_unlock(&lock);
  if (r.h < 1)
    r.h = 1;
  return r;
}
void platform_error(const char *message) {
  __android_log_print(ANDROID_LOG_ERROR, "DrawDo", "%s", message);
  ANativeActivity *activity = (ANativeActivity *)sapp_android_get_native_activity();
  JNIEnv *env = NULL;
  bool attached =
      (*activity->vm)->GetEnv(activity->vm, (void **)&env, JNI_VERSION_1_6) == JNI_EDETACHED;
  if (attached && (*activity->vm)->AttachCurrentThread(activity->vm, &env, NULL) != JNI_OK)
    return;
  jclass cls = (*env)->GetObjectClass(env, activity->clazz);
  jmethodID method = (*env)->GetMethodID(env, cls, "showError", "(Ljava/lang/String;)V");
  jstring text = (*env)->NewStringUTF(env, message);
  if (method && text)
    (*env)->CallVoidMethod(env, activity->clazz, method, text);
  (*env)->DeleteLocalRef(env, text);
  (*env)->DeleteLocalRef(env, cls);
  if (attached)
    (*activity->vm)->DetachCurrentThread(activity->vm);
}
void platform_shutdown(void) {}

#include <android/asset_manager.h>
bool platform_art(ct_bytes *out) {
  ANativeActivity *a = (ANativeActivity *)sapp_android_get_native_activity();
  AAsset *f = AAssetManager_open(a->assetManager, "art.bin", AASSET_MODE_BUFFER);
  if (!f)
    return false;
  bool ok = ct_bytes_set(out, AAsset_getBuffer(f), (size_t)AAsset_getLength(f));
  AAsset_close(f);
  return ok;
}
#include "invitations.h"
#include "jni.h"
void platform_feedback(bool selection) {
  android_env j;
  if (!android_acquire(&j))
    return;
  JNIEnv *e = j.e;
  ANativeActivity *a = (ANativeActivity *)sapp_android_get_native_activity();
  jclass cls = (*e)->GetObjectClass(e, a->clazz);
  jmethodID fn = (*e)->GetMethodID(e, cls, "feedback", "(Z)V");
  if (fn)
    (*e)->CallVoidMethod(e, a->clazz, fn, (jboolean)selection);
  android_checked(e);
  android_release(&j);
}
static bool invite_call(const char *url, const char *body, const char *signature, bool copy) {
  android_env j;
  if (!android_acquire(&j))
    return false;
  JNIEnv *e = j.e;
  ANativeActivity *a = (ANativeActivity *)sapp_android_get_native_activity();
  jclass cls = (*e)->GetObjectClass(e, a->clazz);
  jmethodID fn = (*e)->GetMethodID(e, cls, "invite", "(Ljava/lang/String;[BLjava/lang/String;Z)V");
  if (fn) {
    jbyteArray data = NULL;
    if (body) {
      data = (*e)->NewByteArray(e, strlen(body));
      if (data)
        (*e)->SetByteArrayRegion(e, data, 0, strlen(body), (const jbyte *)body);
    }
    if (!body || data)
      (*e)->CallVoidMethod(e, a->clazz, fn, (*e)->NewStringUTF(e, url), data,
                           signature ? (*e)->NewStringUTF(e, signature) : NULL, (jboolean)copy);
  }
  bool ok = android_checked(e) && fn;
  android_release(&j);
  return ok;
}
bool invitation_send(const char *url, const char *body, const char *sig) {
  return invite_call(url, body, sig, false);
}
void invitation_share(const char *url, bool copy) { invite_call(url, NULL, NULL, copy); }
JNIEXPORT void JNICALL Java_dev_drawdo_app_MainActivity_inviteEvent(JNIEnv *e, jclass cls,
                                                                    jint kind, jstring id,
                                                                    jbyteArray value) {
  (void)cls;
  const char *key = id ? (*e)->GetStringUTFChars(e, id, NULL) : NULL;
  char buf[512] = {0};
  jsize len = value ? (*e)->GetArrayLength(e, value) : 0;
  if (len > 0 && (size_t)len < sizeof(buf))
    (*e)->GetByteArrayRegion(e, value, 0, len, (jbyte *)buf);
  if (kind == 2)
    invitation_peer(key, buf);
  else if (kind == 3)
    invitation_received(key);
  else
    invitation_end(kind == 1, key, buf);
  if (key)
    (*e)->ReleaseStringUTFChars(e, id, key);
}
