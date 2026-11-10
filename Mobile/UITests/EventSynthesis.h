#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Stops XCTest waiting for the app to settle before each gesture (a private hook), so a tap can
/// land while a page is still coasting from a flick. Call it after launching.
void LLSkipWaitingForIdle(void);

NS_ASSUME_NONNULL_END
