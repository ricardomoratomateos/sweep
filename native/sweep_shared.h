#import <AppKit/AppKit.h>
#include "sweep_mac.h"

// Queues an event for sw_next_event.
void SWEmit(int32_t event, uint32_t argument);

typedef NS_ENUM(NSInteger, SWScreen) { SWWelcome, SWScanning, SWPiles, SWDeck, SWSummary, SWResult };

@interface SWView : NSView
- (void)show:(SWScreen)screen fields:(NSArray<NSString *> *)fields;
- (void)refuse:(NSString *)message;
@end

// The window's content: blurred desktop, colour and, on top, `root`.
NSView *SWGlassWindow(SWView *root);
