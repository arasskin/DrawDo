#define SOKOL_IMPL
#include "sokol/sokol_app.h"
#include "sokol/sokol_gfx.h"
#include "sokol/sokol_glue.h"
#include "sokol/sokol_log.h"
#if defined(SOKOL_METAL)
#include "invitations.h"
@implementation _sapp_scene_delegate (ICareLinks)
- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)contexts {
  NSURL *url = contexts.anyObject.URL;
  if ([url.scheme isEqual:@"icare-native"] && [url.host isEqual:@"invite"])
    invitation_received(url.lastPathComponent.UTF8String);
}
@end
#endif
