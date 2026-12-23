#pragma once
#import <stdlib.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <notify.h>
#import <math.h>
#import <unistd.h>

@class _G573996df;

// Optional, scene-only focus adapter. Return YES only if the request was accepted.
// It MUST NOT activate an application, call gsFocusBundle, end editing, or unmark text.
// A successful request is not proof of focus: the implementation independently verifies it.
typedef BOOL (^GSExternalSceneFocusRequest)(id scene);
void GSExternalSetSceneFocusRequest(GSExternalSceneFocusRequest request);
BOOL GSExternalLayoutKeyboardHost(_G573996df *item);
BOOL GSExternalKeyboardContainsFixedPoint(CGPoint point);
NSString *GSExternalKeyboardStatus(void);

// Metadata only. No text, key events, input contexts, or keyboard images cross this protocol.
// The exact UTF-8 scene identifier is hex encoded (not hashed); PID alone is never an owner.
// Darwin notify is a correlation transport, NOT an authentication/security boundary.
// A fresh request nonce + process instance + double-read commit prevent stale/PID-reuse data.
enum {
    GSExternalKBVisible = 1,
    GSExternalKBResponder = 2,
    GSExternalKBGeometry = 4,
    GSExternalKBProtocol = 1
};

typedef struct {
    int request, lease, instance, ack, commit, rect, extent;
} GSExternalKBChannels;

typedef struct {
    uint64_t instance, commit;
    CGRect rect;
    CGSize extent;
    UIInterfaceOrientation orientation;
    unsigned flags;
} GSExternalKBSample;

static inline uint64_t GSExternalKBNow(void) {
    return (uint64_t)llround(CACurrentMediaTime() * 1000.0);
}

static inline uint64_t GSExternalKBNonce(void) {
    uint64_t value = ((uint64_t)arc4random() << 32) | arc4random();
    return value ? value : 1;
}

static inline BOOL GSExternalKBSystemFloatLeaseActive(void) {
    // Renderer processes (InputUI and third-party extensions) must not inherit a split
    // owner's global compact/orientation state while a free scene owns keyboard focus.
    static dispatch_once_t once;
    static int token = -1;
    dispatch_once(&once, ^{ notify_register_check("com.duck.splitview.keyboard.floatlease", &token); });
    uint64_t lease = 0, now = GSExternalKBNow();
    return token >= 0 && notify_get_state(token, &lease) == NOTIFY_STATUS_OK &&
           lease > 0 && lease <= now && now - lease <= 900;
}

static inline GSExternalKBChannels GSExternalKBEmptyChannels(void) {
    return (GSExternalKBChannels){-1, -1, -1, -1, -1, -1, -1};
}

static inline NSString *GSExternalKBBase(pid_t pid, NSString *identifier) {
    if (pid <= 0 || ![identifier isKindOfClass:NSString.class] || !identifier.length) return nil;
    NSData *bytes = [identifier dataUsingEncoding:NSUTF8StringEncoding];
    if (!bytes.length || bytes.length > 256) return nil;
    const unsigned char *data = bytes.bytes;
    NSMutableString *result = [NSMutableString stringWithFormat:@"com.duck.splitview.keyboard.v1.%d.", pid];
    for (NSUInteger i = 0; i < bytes.length; i++) [result appendFormat:@"%02x", data[i]];
    return result;
}

static inline void GSExternalKBClose(GSExternalKBChannels *channels) {
    int tokens[] = {channels->request, channels->lease, channels->instance, channels->ack,
                    channels->commit, channels->rect, channels->extent};
    for (NSUInteger i = 0; i < sizeof(tokens) / sizeof(tokens[0]); i++) {
        if (tokens[i] >= 0) notify_cancel(tokens[i]);
    }
    *channels = GSExternalKBEmptyChannels();
}

static inline BOOL GSExternalKBOpen(GSExternalKBChannels *channels, NSString *base) {
    *channels = GSExternalKBEmptyChannels();
    if (!base.length) return NO;
    int *tokens[] = {&channels->request, &channels->lease, &channels->instance, &channels->ack,
                     &channels->commit, &channels->rect, &channels->extent};
    NSArray<NSString *> *fields = @[@"request", @"lease", @"instance", @"ack", @"commit", @"rect", @"extent"];
    for (NSUInteger i = 0; i < fields.count; i++) {
        NSString *name = [base stringByAppendingFormat:@".%@", fields[i]];
        if (notify_register_check(name.UTF8String, tokens[i]) != NOTIFY_STATUS_OK) {
            GSExternalKBClose(channels);
            return NO;
        }
    }
    return YES;
}

static inline BOOL GSExternalKBGet(int token, uint64_t *value) {
    return token >= 0 && notify_get_state(token, value) == NOTIFY_STATUS_OK;
}

static inline BOOL GSExternalKBRectIsValid(CGRect rect) {
    return isfinite(rect.origin.x) && isfinite(rect.origin.y) &&
           isfinite(rect.size.width) && isfinite(rect.size.height) &&
           rect.origin.x >= -8192 && rect.origin.x <= 8191 &&
           rect.origin.y >= -8192 && rect.origin.y <= 8191 &&
           rect.size.width >= 0 && rect.size.width <= 16383.75 &&
           rect.size.height >= 0 && rect.size.height <= 16383.75;
}

static inline uint64_t GSExternalKBPackRect(CGRect rect) {
    return (uint16_t)(int16_t)llround(rect.origin.x * 4) |
           ((uint64_t)(uint16_t)(int16_t)llround(rect.origin.y * 4) << 16) |
           ((uint64_t)(uint16_t)llround(rect.size.width * 4) << 32) |
           ((uint64_t)(uint16_t)llround(rect.size.height * 4) << 48);
}

static inline CGRect GSExternalKBUnpackRect(uint64_t value) {
    return CGRectMake((int16_t)(value & 0xffff) / 4.0,
                      (int16_t)((value >> 16) & 0xffff) / 4.0,
                      ((value >> 32) & 0xffff) / 4.0,
                      ((value >> 48) & 0xffff) / 4.0);
}

static inline uint64_t GSExternalKBPackExtent(CGSize extent, UIInterfaceOrientation orientation, unsigned flags) {
    return (uint16_t)llround(extent.width * 4) |
           ((uint64_t)(uint16_t)llround(extent.height * 4) << 16) |
           ((uint64_t)(orientation & 0xff) << 32) |
           ((uint64_t)(flags & 0xff) << 40) | ((uint64_t)GSExternalKBProtocol << 56);
}

static inline BOOL GSExternalKBRead(GSExternalKBChannels channels, uint64_t nonce, GSExternalKBSample *sample) {
    uint64_t before = 0, after = 0, ack = 0, instance = 0, rect = 0, extent = 0;
    if (!GSExternalKBGet(channels.commit, &before) || !before ||
        !GSExternalKBGet(channels.ack, &ack) || ack != nonce ||
        !GSExternalKBGet(channels.instance, &instance) || !instance ||
        !GSExternalKBGet(channels.rect, &rect) || !GSExternalKBGet(channels.extent, &extent) ||
        !GSExternalKBGet(channels.commit, &after) || before != after || !after ||
        (extent >> 56) != GSExternalKBProtocol) return NO;
    sample->instance = instance;
    sample->commit = after;
    sample->rect = GSExternalKBUnpackRect(rect);
    sample->extent = CGSizeMake((extent & 0xffff) / 4.0, ((extent >> 16) & 0xffff) / 4.0);
    sample->orientation = (UIInterfaceOrientation)((extent >> 32) & 0xff);
    sample->flags = (unsigned)((extent >> 40) & 0xff);
    return sample->extent.width > 1 && sample->extent.height > 1 &&
           sample->orientation >= 1 && sample->orientation <= 4 &&
           GSExternalKBRectIsValid(sample->rect);
}
