#include "platform.h"
#include "loop.h"
#include "text_buffers/native.h"
#include "accessible_ui/native.h"
#include "sokol/sokol_app.h"
#import <UIKit/UIKit.h>
#ifdef ICARE_IOS_UPGRADE
#import <Security/Security.h>
#endif
// The run loop opens friend stores long after the startup autorelease pool drains.
static char storage_path[PATH_MAX];

const char *platform_init(void) {
  UIWindow *window = (__bridge UIWindow *)sapp_ios_get_window();

  window.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
  window.backgroundColor = UIColor.whiteColor;
  editor_apple_init((__bridge void *)window);
  access_apple_init((__bridge void *)window);
  NSString *directory;
#ifdef ICARE_IOS_UPGRADE
  NSString *documents =
      NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
  directory = [documents stringByAppendingPathComponent:@"native-datafriend-v1"];
  NSString *database = [directory stringByAppendingString:@ICARE_OWNER_PATH "/data.mdb"];
  if (![NSFileManager.defaultManager attributesOfItemAtPath:database error:nil].fileSize) {
    platform_error("Existing iCare database unavailable. No new account was created.");
    return NULL;
  }
  // df_identity_open can create a missing key. Only reopen an existing one here.
  NSDictionary *query = @{
    (__bridge id)kSecClass : (__bridge id)kSecClassGenericPassword,
    (__bridge id)kSecAttrService : @"dev.drawdo.datafriend.ed25519.v1",
    (__bridge id)kSecAttrAccount : @ICARE_IDENTITY,
    (__bridge id)kSecAttrSynchronizable : @NO
  };
  if (SecItemCopyMatching((__bridge CFDictionaryRef)query, NULL) != errSecSuccess) {
    platform_error("Cannot access the original iCare identity. Sync has not started.");
    return NULL;
  }
#else
  directory =
      NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES)
          .firstObject;
  if (![[NSFileManager defaultManager] createDirectoryAtPath:directory
                                 withIntermediateDirectories:YES
                                                  attributes:nil
                                                       error:nil]) {
    platform_error("Cannot open application storage");
    return NULL;
  }
#endif
  if (![directory getFileSystemRepresentation:storage_path maxLength:sizeof(storage_path)]) {
    platform_error("Cannot resolve application storage path");
    return NULL;
  }
  return storage_path;
}
float platform_keyboard(void) {
  UIWindow *window = (__bridge UIWindow *)sapp_ios_get_window();
  UIView *view = window.rootViewController.view;
  CGFloat y = CGRectGetMinY(view.keyboardLayoutGuide.layoutFrame);
  CGFloat bottom = CGRectGetMaxY(view.bounds) - window.safeAreaInsets.bottom;
  return y > 0 ? MAX(0, bottom - y) * window.screen.scale : 0;
}
float platform_scale(void) {
  UIWindow *window = (__bridge UIWindow *)sapp_ios_get_window();
  return window.screen.scale;
}
editor_rect platform_bounds(void) {
  UIWindow *window = (__bridge UIWindow *)sapp_ios_get_window();
  CGRect r = UIEdgeInsetsInsetRect(window.bounds, window.safeAreaInsets);
  CGFloat s = window.screen.scale;
  return (editor_rect){r.origin.x * s, r.origin.y * s, r.size.width * s, MAX(1, r.size.height) * s};
}
void platform_error(const char *message) {
  NSLog(@"DrawDo: %s", message);
  UIAlertController *alert =
      [UIAlertController alertControllerWithTitle:@"iCare Native"
                                          message:[NSString stringWithUTF8String:message]
                                   preferredStyle:UIAlertControllerStyleAlert];
  [alert addAction:[UIAlertAction actionWithTitle:@"OK"
                                            style:UIAlertActionStyleDefault
                                          handler:nil]];
  UIWindow *window = (__bridge UIWindow *)sapp_ios_get_window();
  [window.rootViewController presentViewController:alert animated:YES completion:nil];
}
void platform_feedback(bool selection) {
  if (selection) {
    static UISelectionFeedbackGenerator *picker;
    if (!picker)
      picker = [[UISelectionFeedbackGenerator alloc] init];
    [picker selectionChanged];
    [picker prepare];
  } else {
    UIImpactFeedbackGenerator *press =
        [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [press impactOccurred];
  }
}
void platform_shutdown(void) {}

bool platform_art(ct_bytes *out) {
  NSData *data = [NSData dataWithContentsOfFile:[[NSBundle mainBundle] pathForResource:@"art"
                                                                                ofType:@"bin"]];
  return data && ct_bytes_set(out, data.bytes, data.length);
}

#include "invitations.h"
bool invitation_send(const char *url, const char *body, const char *signature) {
  NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@(url)]];
  r.HTTPMethod = @"POST";
  r.timeoutInterval = 10;
  r.HTTPBody = [NSData dataWithBytes:body length:strlen(body)];
  [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
  [r setValue:@(signature) forHTTPHeaderField:@"X-Handshake-Signature"];
  [[[NSURLSession sharedSession]
      dataTaskWithRequest:r
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
          NSInteger status = [(NSHTTPURLResponse *)response statusCode];
          id result =
              (!error && status >= 200 && status < 300 && data.length && data.length <= 2097152)
                  ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]
                  : nil;
          if (![result isKindOfClass:NSDictionary.class]) {
            invitation_end(false, NULL, NULL);
            return;
          }
          NSArray *rows = result[@"relationships"];
          if (![rows isKindOfClass:NSArray.class])
            rows = @[ result ];
          for (NSDictionary *row in rows)
            if ([row isKindOfClass:NSDictionary.class] && [row[@"status"] isEqual:@"active"] &&
                [row[@"peer"] isKindOfClass:NSString.class] &&
                [row[@"peer_introduction"] isKindOfClass:NSString.class])
              invitation_peer([row[@"peer"] UTF8String], [row[@"peer_introduction"] UTF8String]);
          invitation_end(
              true,
              [result[@"id"] isKindOfClass:NSString.class] ? [result[@"id"] UTF8String] : NULL,
              [result[@"url"] isKindOfClass:NSString.class] ? [result[@"url"] UTF8String] : NULL);
        }] resume];
  return true;
}
void invitation_share(const char *url, bool copy) {
  if (copy) {
    UIPasteboard.generalPasteboard.string = @(url);
    return;
  }
  UIWindow *w = (__bridge UIWindow *)sapp_ios_get_window();
  UIActivityViewController *vc = [[UIActivityViewController alloc] initWithActivityItems:@[ @(url) ]
                                                                   applicationActivities:nil];
  vc.popoverPresentationController.sourceView = w.rootViewController.view;
  vc.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(w.bounds), 180, 1, 1);
  [w.rootViewController presentViewController:vc animated:YES completion:nil];
}
