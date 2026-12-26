#pragma once
#import <Foundation/Foundation.h>

// Main-thread status for Arc rendering; unknown/inaccessible states are inactive.
FOUNDATION_EXPORT BOOL GSDuckArcToolActive(NSString *key);
// Call only on selection. YES means handled, not that the OS granted the request.
FOUNDATION_EXPORT BOOL GSDuckArcPerform(NSString *key);
