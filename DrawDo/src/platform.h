#ifndef ICARE_PLATFORM_H
#define ICARE_PLATFORM_H
#include "text_buffers/editor.h"
#include "containers/bytes.h"
#ifdef ICARE_IOS_UPGRADE
#define ICARE_IDENTITY "icare.datafriend.owner.v1"
#define ICARE_OWNER_PATH "/owner"
#define ICARE_FRIEND_PATH "/friends/"
#else
#define ICARE_IDENTITY "drawdo-app-v1"
#define ICARE_OWNER_PATH "/own"
#define ICARE_FRIEND_PATH "/friend-"
#endif
struct icare_ui;
void platform_invitations(struct icare_ui *, void *);
bool platform_art(ct_bytes *);
const char *platform_init(void);
editor_rect platform_bounds(void);
float platform_keyboard(void);
float platform_scale(void);
void platform_error(const char *);
void platform_feedback(bool selection);
void platform_shutdown(void);
#endif
