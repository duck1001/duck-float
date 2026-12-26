#ifndef GS_ARC_ADJUSTMENT_H
#define GS_ARC_ADJUSTMENT_H
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import "GSArcGeometry.h"

static BOOL GSArcAdjustable(NSString *key) {
    return [@[@"brightness", @"volume", @"torch"] containsObject:key];
}

/* Only bind known scalar accessors with matching ABI. A missing controller,
 * unsupported signature or failed readback means unavailable, not success. */
static BOOL GSArcAccessTool(NSString *key, BOOL write, double *fraction) {
    @try {
        double input = GSArcClamp(*fraction, 0, 1), value;
        if ([key isEqualToString:@"brightness"]) {
            if (write) UIScreen.mainScreen.brightness = input;
            value = UIScreen.mainScreen.brightness;
        } else {
            BOOL torch = [key isEqualToString:@"torch"];
            if (!torch && ![key isEqualToString:@"volume"]) return NO;
            Class cls = NSClassFromString(torch ? @"SBUIFlashlightController" : @"SBVolumeControl");
            SEL shared = NSSelectorFromString(@"sharedInstance");
            if (![cls respondsToSelector:shared]) return NO;
            id controller = ((id (*)(id, SEL))objc_msgSend)(cls, shared);
            SEL get = NSSelectorFromString(torch ? @"level" : @"volume");
            SEL set = NSSelectorFromString(torch ? @"setLevel:" : @"setVolume:");
            if (![controller respondsToSelector:get] || ![controller respondsToSelector:set]) return NO;
            NSMethodSignature *reader = [controller methodSignatureForSelector:get];
            NSMethodSignature *writer = [controller methodSignatureForSelector:set];
            if (reader.numberOfArguments != 2 || writer.numberOfArguments != 3 ||
                writer.methodReturnType[0] != 'v') return NO;
            char type = reader.methodReturnType[0];
            if (type != [writer getArgumentTypeAtIndex:2][0]) return NO;
            if (torch) {
                SEL available = NSSelectorFromString(@"isAvailable");
                if ([controller respondsToSelector:available] &&
                    !((BOOL (*)(id, SEL))objc_msgSend)(controller, available)) return NO;
                if (type != 'q' && type != 'Q') return NO;
                if (write) ((void (*)(id, SEL, NSInteger))objc_msgSend)(controller, set, (NSInteger)round(input * 4));
                value = ((NSInteger (*)(id, SEL))objc_msgSend)(controller, get) / 4.0;
            } else if (type == 'f') {
                if (write) ((void (*)(id, SEL, float))objc_msgSend)(controller, set, (float)input);
                value = ((float (*)(id, SEL))objc_msgSend)(controller, get);
            } else if (type == 'd') {
                if (write) ((void (*)(id, SEL, double))objc_msgSend)(controller, set, input);
                value = ((double (*)(id, SEL))objc_msgSend)(controller, get);
            } else return NO;
        }
        if (!isfinite(value) || value < 0 || value > 1) return NO;
        *fraction = value;
        return YES;
    } @catch (__unused NSException *exception) { return NO; }
}
#endif
