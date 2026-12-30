// The window, the event queue and the disk. No decisions are taken here.
#import "sweep_shared.h"
#import <CommonCrypto/CommonDigest.h>
#import <QuartzCore/QuartzCore.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/xattr.h>
#include <unistd.h>

static NSString *SWString(const uint8_t *text, size_t length) {
    return [[NSString alloc] initWithBytes:text length:length encoding:NSUTF8StringEncoding] ?: @"";
}

static size_t SWCopy(NSData *data, uint8_t *out, size_t out_len) {
    if (data.length <= out_len && data.length > 0) memcpy(out, data.bytes, data.length);
    return data.length;
}

static NSString *SWRecord(NSString *path) {
    struct stat info;
    const char *file = path.fileSystemRepresentation;
    if (lstat(file, &info) != 0) return nil;
    int flags = 0;
    if (S_ISREG(info.st_mode)) flags |= 1;
    if (S_ISLNK(info.st_mode)) flags |= 2;
    if (info.st_flags & UF_HIDDEN) flags |= 4;
#ifdef SF_DATALESS
    if (info.st_flags & SF_DATALESS) flags |= 8;
#endif
    if (getxattr(file, "com.apple.metadata:kMDItemIsScreenCapture", NULL, 0, 0, XATTR_NOFOLLOW) > 0) flags |= 16;
    const unsigned long long modified =
        (unsigned long long)info.st_mtimespec.tv_sec * 1000000000ULL + (unsigned long long)info.st_mtimespec.tv_nsec;
    return [NSString stringWithFormat:@"%@/%lld/%llu/%llu/%llu/%d/", path.lastPathComponent, (long long)info.st_size,
                                      modified, (unsigned long long)info.st_dev, (unsigned long long)info.st_ino, flags];
}

size_t sw_list(const uint8_t *folder, size_t folder_len, uint8_t *out, size_t out_len) {
    @autoreleasepool {
        NSString *root = SWString(folder, folder_len);
        NSArray<NSString *> *names = [NSFileManager.defaultManager contentsOfDirectoryAtPath:root error:nil];
        NSMutableString *records = [NSMutableString string];
        for (NSString *name in names) {
            NSString *record = SWRecord([root stringByAppendingPathComponent:name]);
            if (record) [records appendString:record];
        }
        return SWCopy([records dataUsingEncoding:NSUTF8StringEncoding], out, out_len);
    }
}

size_t sw_look(const uint8_t *path, size_t path_len, uint8_t *out, size_t out_len) {
    @autoreleasepool {
        return SWCopy([SWRecord(SWString(path, path_len)) dataUsingEncoding:NSUTF8StringEncoding], out, out_len);
    }
}

static void SWPump(NSDate *until) {
    NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:until inMode:NSDefaultRunLoopMode dequeue:YES];
    if (event) [NSApp sendEvent:event];
}

static NSString *SWDigest(NSString *path) {
    const int file = open(path.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW);
    if (file < 0) return @"";
    CC_SHA256_CTX context;
    CC_SHA256_Init(&context);
    NSMutableData *block = [NSMutableData dataWithLength:1 << 20];
    ssize_t got;
    while ((got = read(file, block.mutableBytes, block.length)) > 0) CC_SHA256_Update(&context, block.bytes, (CC_LONG)got);
    close(file);
    if (got < 0) return @"";
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &context);
    NSMutableString *hex = [NSMutableString string];
    for (size_t i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

size_t sw_digest(const uint8_t *path, size_t path_len, uint8_t *out, size_t out_len) {
    @autoreleasepool {
        NSString *file = SWString(path, path_len);
        __block NSString *digest = nil;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
          NSString *result = SWDigest(file);
          dispatch_async(dispatch_get_main_queue(), ^{ digest = result; });
        });
        // Large files take seconds, and the window has to stay alive meanwhile.
        while (!digest) SWPump([NSDate dateWithTimeIntervalSinceNow:0.02]);
        return SWCopy([digest dataUsingEncoding:NSUTF8StringEncoding], out, out_len);
    }
}

size_t sw_trash(const uint8_t *path, size_t path_len, uint8_t *out, size_t out_len) {
    @autoreleasepool {
        NSURL *result = nil;
        NSError *error = nil;
        if (![NSFileManager.defaultManager trashItemAtURL:[NSURL fileURLWithPath:SWString(path, path_len)]
                                         resultingItemURL:&result
                                                    error:&error]) {
            fprintf(stderr, "sweep: not moved: %s\n", error.localizedDescription.UTF8String);
            return 0;
        }
        return SWCopy([result.path dataUsingEncoding:NSUTF8StringEncoding], out, out_len);
    }
}

int32_t sw_restore(const uint8_t *from, size_t from_len, const uint8_t *to, size_t to_len) {
    @autoreleasepool {
        NSError *error = nil;
        // Fails rather than overwrite when something took the old name.
        if (![NSFileManager.defaultManager moveItemAtPath:SWString(from, from_len) toPath:SWString(to, to_len) error:&error]) {
            fprintf(stderr, "sweep: not restored: %s\n", error.localizedDescription.UTF8String);
            return 0;
        }
        return 1;
    }
}

size_t sw_screenshot_folder(uint8_t *out, size_t out_len) {
    @autoreleasepool {
        NSString *folder = [[NSUserDefaults.standardUserDefaults persistentDomainForName:@"com.apple.screencapture"]
            objectForKey:@"location"];
        if (![folder isKindOfClass:NSString.class]) return 0;
        return SWCopy([folder.stringByExpandingTildeInPath.stringByStandardizingPath dataUsingEncoding:NSUTF8StringEncoding],
                      out, out_len);
    }
}

static NSString *SWPicked;

size_t sw_choose_folder(uint8_t *out, size_t out_len) {
    @autoreleasepool {
        NSString *path = SWPicked; // Only the test script sets it.
        SWPicked = nil;
        if (!path) {
            NSOpenPanel *panel = [NSOpenPanel openPanel];
            panel.canChooseFiles = NO;
            panel.canChooseDirectories = YES;
            panel.prompt = @"Add";
            panel.message = @"Choose a folder to sort. Sweep looks at its files, not at the folders inside.";
            if ([panel runModal] != NSModalResponseOK) return 0;
            path = panel.URL.path;
        }
        return SWCopy([path dataUsingEncoding:NSUTF8StringEncoding], out, out_len);
    }
}

int64_t sw_now_seconds(void) { return (int64_t)time(NULL); }

// --- Window and events

static NSWindow *SWWindow;
static SWView *SWRoot;
static NSMutableArray<NSArray<NSNumber *> *> *SWQueue;
static uint32_t SWArgument;

void SWEmit(int32_t event, uint32_t argument) {
    [SWQueue addObject:@[ @(event), @(argument) ]];
    // Wakes the loop that is waiting for the next event.
    [NSApp postEvent:[NSEvent otherEventWithType:NSEventTypeApplicationDefined
                                        location:NSZeroPoint
                                   modifierFlags:0
                                       timestamp:0
                                    windowNumber:0
                                         context:nil
                                         subtype:0
                                           data1:0
                                           data2:0]
             atStart:NO];
}

@interface SWDelegate : NSObject <NSWindowDelegate, NSApplicationDelegate>
@end
@implementation SWDelegate
- (void)windowWillClose:(NSNotification *)note { SWEmit(SW_EVENT_QUIT, 0); }
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)app {
    SWEmit(SW_EVENT_QUIT, 0);
    return NSTerminateCancel;
}
- (void)undoMove:(id)sender { SWEmit(SW_EVENT_UNDO, 0); }
@end

static SWDelegate *SWTarget;

// --- The test driver: feeds events to our own window, never to the system.

static NSMutableArray<NSString *> *SWScript;
static double SWBurst;
static int SWExpected;

static void SWMouse(NSEventType type, double x, double y) {
    // Script coordinates start at the top left, like the view's.
    NSEvent *event = [NSEvent mouseEventWithType:type
                                        location:NSMakePoint(x, SWRoot.bounds.size.height - y)
                                   modifierFlags:0
                                       timestamp:CACurrentMediaTime()
                                    windowNumber:SWWindow.windowNumber
                                         context:nil
                                     eventNumber:0
                                      clickCount:1
                                        pressure:1];
    if (type == NSEventTypeLeftMouseDown) {
        NSView *hit = [SWRoot hitTest:[SWRoot.superview convertPoint:event.locationInWindow fromView:nil]];
        if ([hit isKindOfClass:NSButton.class]) [(NSButton *)hit performClick:nil];
        else [SWRoot mouseDown:event];
    }
    else if (type == NSEventTypeLeftMouseDragged) [SWRoot mouseDragged:event];
    else [SWRoot mouseUp:event];
}

static void SWStep(void) {
    if (SWScript.count == 0) return;
    NSArray<NSString *> *words = [SWScript.firstObject componentsSeparatedByString:@" "];
    [SWScript removeObjectAtIndex:0];
    NSString *verb = words[0];
    double delay = 0.05;
    if ([verb isEqual:@"wait"]) delay = words[1].doubleValue / 1000;
    else if ([verb isEqual:@"down"]) SWMouse(NSEventTypeLeftMouseDown, words[1].doubleValue, words[2].doubleValue);
    else if ([verb isEqual:@"move"]) SWMouse(NSEventTypeLeftMouseDragged, words[1].doubleValue, words[2].doubleValue);
    else if ([verb isEqual:@"up"]) SWMouse(NSEventTypeLeftMouseUp, words[1].doubleValue, words[2].doubleValue);
    else if ([verb isEqual:@"click"]) {
        SWMouse(NSEventTypeLeftMouseDown, words[1].doubleValue, words[2].doubleValue);
        SWMouse(NSEventTypeLeftMouseUp, words[1].doubleValue, words[2].doubleValue);
    } else if ([verb isEqual:@"key"]) {
        NSDictionary *codes = @{@"left" : @123, @"right" : @124, @"space" : @49, @"esc" : @53, @"undo" : @6};
        const BOOL undo = [words[1] isEqual:@"undo"];
        NSEvent *event = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                          location:NSZeroPoint
                                     modifierFlags:undo ? NSEventModifierFlagCommand : 0
                                         timestamp:CACurrentMediaTime()
                                      windowNumber:SWWindow.windowNumber
                                           context:nil
                                        characters:undo ? @"z" : @""
                       charactersIgnoringModifiers:undo ? @"z" : @""
                                         isARepeat:NO
                                           keyCode:[codes[words[1]] unsignedShortValue]];
        if (![NSApp.mainMenu performKeyEquivalent:event]) [SWRoot keyDown:event];
    } else if ([verb isEqual:@"shot"]) {
        // Glass only exists once the window server has drawn it, so the picture comes from there.
        CGImageRef (*capture)(CGRect, uint32_t, uint32_t, uint32_t) = dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
        CGImageRef image = capture ? capture(CGRectNull, 1 << 3, (uint32_t)SWWindow.windowNumber, 1) : NULL;
        NSBitmapImageRep *picture = image ? [[NSBitmapImageRep alloc] initWithCGImage:image] : nil;
        if (image) CGImageRelease(image);
        [[picture representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:words[1] atomically:YES];
    } else if ([verb isEqual:@"pick"]) {
        SWPicked = words[1];
        SWEmit(SW_EVENT_ADD_FOLDER, 0);
    } else if ([verb isEqual:@"burst"]) {
        // Presses as fast as they can be delivered, to show that none waits for a card to leave.
        const int presses = words[1].intValue;
        for (int i = 0; i < presses; i++) {
            [NSApp postEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:SWWindow.windowNumber
                                               context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:i % 2 ? 124 : 123] atStart:NO];
        }
        SWBurst = CACurrentMediaTime();
        SWExpected = presses;
    } else if ([verb isEqual:@"quit"]) {
        SWEmit(SW_EVENT_QUIT, 0);
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ SWStep(); });
}

void sw_app_init(int32_t testing) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        SWQueue = [NSMutableArray array];
        SWTarget = [SWDelegate new];
        NSApp.delegate = SWTarget;

        NSMenu *bar = [NSMenu new];
        NSMenu *app = [NSMenu new];
        [app addItemWithTitle:@"Quit Sweep" action:@selector(terminate:) keyEquivalent:@"q"];
        NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Edit"];
        [edit addItemWithTitle:@"Undo" action:@selector(undoMove:) keyEquivalent:@"z"].target = SWTarget;
        for (NSMenu *menu in @[ app, edit ]) {
            NSMenuItem *item = [NSMenuItem new];
            item.submenu = menu;
            [bar addItem:item];
        }
        NSApp.mainMenu = bar;
        [NSApp finishLaunching];

        const NSRect frame = NSMakeRect(0, 0, 1040, 720);
        SWWindow = [[NSWindow alloc] initWithContentRect:frame
                                               styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                         NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskFullSizeContentView
                                                 backing:NSBackingStoreBuffered
                                                   defer:NO];
        SWWindow.title = @"Sweep";
        SWWindow.titleVisibility = NSWindowTitleHidden;
        SWWindow.titlebarAppearsTransparent = YES;
        SWWindow.releasedWhenClosed = NO;
        SWWindow.delegate = SWTarget;
        SWRoot = [[SWView alloc] initWithFrame:frame];
        SWWindow.contentView = SWGlassWindow(SWRoot);
        SWWindow.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
        SWWindow.opaque = NO;
        SWWindow.backgroundColor = NSColor.clearColor;
        [SWWindow makeFirstResponder:SWRoot];
        [SWWindow center];

        const char *script = getenv("SWEEP_DRIVE");
        if (testing && script) {
            // Stays behind the user's windows and leaves their keyboard alone.
            [SWWindow orderBack:nil];
            static id awake;
            awake = [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep
                                                                 reason:@"test script"];
            NSString *text = [NSString stringWithContentsOfFile:@(script) encoding:NSUTF8StringEncoding error:nil];
            SWScript = [[[text componentsSeparatedByString:@"\n"]
                filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]] mutableCopy];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{ SWStep(); });
        } else {
            [SWWindow makeKeyAndOrderFront:nil];
            [NSApp activate];
        }
    }
}

int32_t sw_next_event(void) {
    for (;;) {
        @autoreleasepool {
            if (SWQueue.count > 0) {
                NSArray<NSNumber *> *next = SWQueue.firstObject;
                [SWQueue removeObjectAtIndex:0];
                SWArgument = next[1].unsignedIntValue;
                return next[0].intValue;
            }
            SWPump(NSDate.distantFuture);
        }
    }
}

uint32_t sw_event_argument(void) { return SWArgument; }

static NSArray<NSString *> *SWFields(const uint8_t *text, size_t length) {
    NSMutableArray<NSString *> *fields = [[SWString(text, length) componentsSeparatedByString:@"\0"] mutableCopy];
    [fields removeLastObject];
    return fields;
}

void sw_show_welcome(const uint8_t *folders, size_t folders_len) {
    [SWRoot show:SWWelcome fields:SWFields(folders, folders_len)];
}

void sw_show_scanning(void) {
    [SWRoot show:SWScanning fields:@[]];
    // Scanning blocks, so the screen has to be on before it starts.
    [SWRoot display];
    [CATransaction flush];
}

void sw_show_piles(const uint8_t *text, size_t text_len) { [SWRoot show:SWPiles fields:SWFields(text, text_len)]; }
void sw_show_deck(const uint8_t *text, size_t text_len) {
    [SWRoot show:SWDeck fields:SWFields(text, text_len)];
    if (SWExpected > 0 && --SWExpected == 0) fprintf(stderr, "burst done in %.1f ms\n", (CACurrentMediaTime() - SWBurst) * 1000);
}
void sw_show_summary(const uint8_t *text, size_t text_len) { [SWRoot show:SWSummary fields:SWFields(text, text_len)]; }
void sw_show_result(const uint8_t *text, size_t text_len) { [SWRoot show:SWResult fields:SWFields(text, text_len)]; }
void sw_refuse(const uint8_t *text, size_t text_len) { [SWRoot refuse:SWString(text, text_len)]; }
