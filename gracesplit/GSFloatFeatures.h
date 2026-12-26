#import <UIKit/UIKit.h>

@class _G573996df;

// Shared contract for the floating-window extensions. All UI work is main-thread only.
extern BOOL gsPrefFloatOnly;
extern BOOL gsDuckClassic, gsDuckSchedule, gsDuckRight, gsDuckTapClose, gsDuckCorner, gsDuckBottom, gsDuckKeep, gsDuckCenter;
extern NSInteger gsDuckCount, gsDuckNotch;
void GSScheduleReload(void);
void GSDuckUpdateChrome(_G573996df *item);
void GSReloadFeaturePreferences(void);
void GSFeaturePreferencesChanged(void);
BOOL GSDeviceIsLocked(void);
BOOL GSCanPresentFloatingUI(void);
UIView *GSSystemGestureSurface(void);
void GSInvalidateFloatRequests(void);
void GSResolveFloatLaunch(_G573996df *item, NSString *error);
void GSSwitchSplitWithResult(NSString *from, NSString *to, BOOL top,
                             void (^completion)(NSString *error));
void GSPerformAction(NSString *action, NSString *bundleId, CGPoint point,
                     void (^completion)(NSString *error));
void GSApplyFloatShadow(_G573996df *item);
void GSApplyPreviewShadow(UIView *view, CGRect contentRect, CGFloat cornerRadius, BOOL shelf);
void GSRestoreFloatLayout(_G573996df *item);
void GSSaveFloatLayout(_G573996df *item);

// The keyboard implementation owns these lifecycle calls. Internal remains the default.
void GSKeyboardPreferencesChanged(void);
void GSKeyboardDidTouchItem(_G573996df *item);
void GSKeyboardWillRemoveItem(_G573996df *item);
void GSKeyboardWillMinimizeItem(_G573996df *item);
void GSKeyboardWillLayoutItem(_G573996df *item);
void GSKeyboardDidLayoutItem(_G573996df *item);
void GSKeyboardTick(void);

// Built-in Arc-style radial launcher and notification-banner gesture adapter.
void GSArcPreferencesChanged(void);
void GSArcDismiss(void);
void GSNotificationPreferencesChanged(void);

// Pure geometry: reused by runtime and native-independent tests.
#import "GSGeometryCore.h"
