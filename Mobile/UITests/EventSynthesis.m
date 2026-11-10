#import "EventSynthesis.h"
#import <objc/runtime.h>

void LLSkipWaitingForIdle(void) {
    Class process = NSClassFromString(@"XCUIApplicationProcess");
    Method one = class_getInstanceMethod(process, NSSelectorFromString(@"waitForQuiescenceIncludingAnimationsIdle:"));
    if (one) method_setImplementation(one, imp_implementationWithBlock(^(id _self, BOOL animations) {}));
    Method two = class_getInstanceMethod(process, NSSelectorFromString(@"waitForQuiescenceIncludingAnimationsIdle:isPreEvent:"));
    if (two) method_setImplementation(two, imp_implementationWithBlock(^(id _self, BOOL animations, BOOL preEvent) {}));
}
