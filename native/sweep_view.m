// The desk: everything is drawn in drawRect, so what the tests photograph is what is on screen.
#import "sweep_shared.h"
#import <QuartzCore/QuartzCore.h>
#import <QuickLookThumbnailing/QuickLookThumbnailing.h>

static NSColor *SWRGB(uint32_t rgb, CGFloat alpha) {
    return [NSColor colorWithSRGBRed:((rgb >> 16) & 255) / 255.0
                               green:((rgb >> 8) & 255) / 255.0
                                blue:(rgb & 255) / 255.0
                               alpha:alpha];
}

enum {
    SWMat = 0x11766A,
    SWInk = 0x10231F,
    SWPaper = 0xFDFDFB,
    SWYellow = 0xFFD23F,
    SWRed = 0xEE4B3A,
    SWBlue = 0x2563EB,
    SWTape = 0xF2D98D,
};

static NSFont *SWHeavy(CGFloat size) {
    return [NSFont fontWithName:@"AvenirNextCondensed-Heavy" size:size] ?: [NSFont boldSystemFontOfSize:size];
}
static NSFont *SWMono(CGFloat size) { return [NSFont monospacedSystemFontOfSize:size weight:NSFontWeightMedium]; }

// align: 0 left, 0.5 centre, 1 right, relative to x.
static void SWText(NSString *text, CGFloat x, CGFloat y, CGFloat align, NSFont *font, NSColor *color) {
    NSDictionary *style = @{NSFontAttributeName : font, NSForegroundColorAttributeName : color};
    const NSSize size = [text sizeWithAttributes:style];
    [text drawAtPoint:NSMakePoint(x - size.width * align, y) withAttributes:style];
}

// One line that loses its middle when it does not fit.
static void SWLine(NSString *text, NSRect box, NSFont *font, NSColor *color, NSTextAlignment alignment) {
    NSMutableParagraphStyle *paragraph = [NSMutableParagraphStyle new];
    paragraph.lineBreakMode = NSLineBreakByTruncatingMiddle;
    paragraph.alignment = alignment;
    [text drawInRect:box
        withAttributes:@{
            NSFontAttributeName : font,
            NSForegroundColorAttributeName : color,
            NSParagraphStyleAttributeName : paragraph
        }];
}

static void SWTurn(CGFloat x, CGFloat y, CGFloat degrees) {
    NSAffineTransform *turn = [NSAffineTransform transform];
    [turn translateXBy:x yBy:y];
    [turn rotateByDegrees:degrees];
    [turn translateXBy:-x yBy:-y];
    [turn concat];
}

static void SWSheet(NSRect rect, NSColor *color, CGFloat lift) {
    [NSGraphicsContext saveGraphicsState];
    NSShadow *shadow = [NSShadow new];
    shadow.shadowColor = SWRGB(0x000000, 0.28);
    shadow.shadowBlurRadius = lift;
    // Shadows are not flipped with the view.
    shadow.shadowOffset = NSMakeSize(0, -lift * 0.45);
    [shadow set];
    [color setFill];
    [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:4 yRadius:4] fill];
    [NSGraphicsContext restoreGraphicsState];
}

static void SWTapeStrip(CGFloat x, CGFloat y, CGFloat width, CGFloat degrees) {
    [NSGraphicsContext saveGraphicsState];
    SWTurn(x, y, degrees);
    [SWRGB(SWTape, 0.85) setFill];
    NSRectFillUsingOperation(NSMakeRect(x - width / 2, y - 13, width, 26), NSCompositingOperationSourceOver);
    [NSGraphicsContext restoreGraphicsState];
}

@interface SWButton : NSObject
@property NSRect rect;
@property int32_t event;
@property uint32_t argument;
@end
@implementation SWButton
@end

@implementation SWView {
    SWScreen _screen;
    NSArray<NSString *> *_fields;
    NSMutableArray<SWButton *> *_buttons;
    NSMutableDictionary<NSString *, NSImage *> *_pictures;
    NSTimer *_timer;
    // The top card: where it is relative to its place, and how fast it moves.
    CGFloat _x, _y, _vx, _vy, _grabbedAt, _rise;
    NSPoint _last;
    NSTimeInterval _lastTime;
    BOOL _dragging, _preview;
    int _flying; // -1 to the Trash, 1 kept
    NSString *_notice;
    NSTimeInterval _noticeUntil, _shownAt;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    _buttons = [NSMutableArray array];
    _pictures = [NSMutableDictionary dictionary];
    _fields = @[];
    return self;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)reduced { return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion; }

- (void)show:(SWScreen)screen fields:(NSArray<NSString *> *)fields {
    _screen = screen;
    _fields = [fields copy];
    _shownAt = CACurrentMediaTime();
    _flying = 0;
    _dragging = NO;
    _preview = NO;
    _x = _y = _vx = _vy = 0;
    _rise = 0;
    _notice = nil;
    if (screen == SWDeck) {
        const int enter = _fields[5].intValue;
        if (!self.reduced) {
            if (enter != 0) _x = enter * 760;
            else _rise = 1;
        }
    }
    [self animate];
    self.needsDisplay = YES;
}

- (void)refuse:(NSString *)message {
    _flying = 0;
    _notice = [message copy];
    _noticeUntil = CACurrentMediaTime() + 2.5;
    if (self.reduced) _x = _y = 0;
    else if (fabs(_x) < 1) _vx = -1400;
    [self animate];
}

// --- Motion

- (void)animate {
    if (_timer) return;
    __weak SWView *view = self;
    _timer = [NSTimer timerWithTimeInterval:1.0 / 60 repeats:YES block:^(NSTimer *timer) { [view tick]; }];
    [NSRunLoop.currentRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)tick {
    const CGFloat step = 1.0 / 60;
    BOOL busy = _dragging;
    if (_flying != 0) {
        _vx += _flying * 5200 * step;
        _x += _vx * step;
        _y += _vy * step;
        if (fabs(_x) > 640 || self.reduced) {
            const int side = _flying;
            _flying = 0;
            SWEmit(side < 0 ? SW_EVENT_TRASH : SW_EVENT_KEEP, 0);
        } else {
            busy = YES;
        }
    } else if (!_dragging && (fabs(_x) > 0.3 || fabs(_y) > 0.3 || fabs(_vx) > 5 || fabs(_vy) > 5)) {
        // A damped spring back to the deck.
        _vx += (-240 * _x - 19 * _vx) * step;
        _vy += (-240 * _y - 19 * _vy) * step;
        _x += _vx * step;
        _y += _vy * step;
        busy = YES;
    } else if (!_dragging) {
        _x = _y = _vx = _vy = 0;
    }
    if (_rise > 0) {
        _rise = MAX(0, _rise - step * 5);
        busy = YES;
    }
    const NSTimeInterval now = CACurrentMediaTime();
    if (_notice && now < _noticeUntil) busy = YES;
    else _notice = nil;
    if (_screen == SWResult && now - _shownAt < 3 && !self.reduced) busy = YES;
    self.needsDisplay = YES;
    if (!busy) {
        [_timer invalidate];
        _timer = nil;
    }
}

- (void)fly:(int)side {
    if (_screen != SWDeck || _flying != 0 || _fields.count < 10) return;
    _flying = side;
    _preview = NO;
    if (fabs(_vx) < 900) _vx = side * 900;
    [self animate];
}

// --- Input

- (NSPoint)point:(NSEvent *)event { return [self convertPoint:event.locationInWindow fromView:nil]; }

- (void)mouseDown:(NSEvent *)event {
    const NSPoint at = [self point:event];
    if (_preview) {
        _preview = NO;
        self.needsDisplay = YES;
        return;
    }
    for (SWButton *button in _buttons) {
        if (NSPointInRect(at, button.rect)) {
            if (button.event == SW_EVENT_KEEP) [self fly:1];
            else if (button.event == SW_EVENT_TRASH) [self fly:-1];
            else SWEmit(button.event, button.argument);
            return;
        }
    }
    if (_screen == SWDeck && _flying == 0 && NSPointInRect(at, NSOffsetRect([self cardRect], _x, _y))) {
        _dragging = YES;
        _last = at;
        _lastTime = event.timestamp;
        _grabbedAt = at.y - NSMidY([self cardRect]);
        _vx = _vy = 0;
        [self animate];
    }
}

- (void)mouseDragged:(NSEvent *)event {
    if (!_dragging) return;
    const NSPoint at = [self point:event];
    const CGFloat dx = at.x - _last.x, dy = at.y - _last.y;
    const NSTimeInterval elapsed = MAX(event.timestamp - _lastTime, 1.0 / 120);
    _x += dx;
    _y += dy;
    _vx = dx / elapsed * 0.7 + _vx * 0.3;
    _vy = dy / elapsed * 0.7 + _vy * 0.3;
    _last = at;
    _lastTime = event.timestamp;
    self.needsDisplay = YES;
}

- (void)mouseUp:(NSEvent *)event {
    if (!_dragging) return;
    _dragging = NO;
    // A pointer that stopped before letting go has not flicked anything.
    if (event.timestamp - _lastTime > 0.08) _vx = _vy = 0;
    const BOOL flicked = fabs(_vx) > 900 && _x * _vx > 0 && fabs(_x) > 40;
    if (fabs(_x) > 170 || flicked) [self fly:_x > 0 ? 1 : -1];
    else if (self.reduced) _x = _y = 0;
    [self animate];
}

- (void)keyDown:(NSEvent *)event {
    switch (event.keyCode) {
        case 123: [self fly:-1]; break;
        case 124: [self fly:1]; break;
        case 49:
            if (_screen == SWDeck && _fields.count >= 10) {
                _preview = !_preview;
                self.needsDisplay = YES;
            }
            break;
        case 53:
            _preview = NO;
            self.needsDisplay = YES;
            break;
        case 36:
            if (_screen == SWWelcome) SWEmit(SW_EVENT_LOOK, 0);
            break;
        default: [super keyDown:event];
    }
}

// --- Drawing

- (void)button:(NSString *)title rect:(NSRect)rect color:(uint32_t)color ink:(uint32_t)ink event:(int32_t)event {
    SWSheet(rect, SWRGB(color, 1), 8);
    SWText(title, NSMidX(rect), NSMidY(rect) - 15, 0.5, SWHeavy(22), SWRGB(ink, 1));
    [self hit:rect event:event argument:0];
}

- (void)hit:(NSRect)rect event:(int32_t)event argument:(uint32_t)argument {
    SWButton *button = [SWButton new];
    button.rect = rect;
    button.event = event;
    button.argument = argument;
    [_buttons addObject:button];
}

// A self-healing cutting mat, with its grid and rulers.
- (void)drawMat {
    [SWRGB(SWMat, 1) setFill];
    NSRectFill(self.bounds);
    for (int x = 40; x < 960; x += 40) {
        [SWRGB(0xFFFFFF, x % 200 == 0 ? 0.16 : 0.07) setFill];
        NSRectFillUsingOperation(NSMakeRect(x, 36, 1, 664), NSCompositingOperationSourceOver);
    }
    for (int y = 36; y < 700; y += 40) {
        [SWRGB(0xFFFFFF, (y - 36) % 200 == 0 ? 0.16 : 0.07) setFill];
        NSRectFillUsingOperation(NSMakeRect(40, y, 920, 1), NSCompositingOperationSourceOver);
    }
    [SWRGB(SWYellow, 0.7) setFill];
    for (int x = 80; x < 960; x += 8) NSRectFillUsingOperation(NSMakeRect(x, 688, 1, x % 40 == 0 ? 12 : 6), NSCompositingOperationSourceOver);
    for (int x = 120; x < 940; x += 80) SWText([NSString stringWithFormat:@"%d", x / 40 - 2], x, 670, 0.5, SWMono(9), SWRGB(SWYellow, 0.7));
}

- (NSRect)cardRect { return NSMakeRect(280, 106, 400, 500); }

- (NSImage *)picture:(NSString *)path {
    NSImage *picture = _pictures[path];
    if (picture) return picture;
    _pictures[path] = [NSWorkspace.sharedWorkspace iconForFile:path];
    QLThumbnailGenerationRequest *request =
        [[QLThumbnailGenerationRequest alloc] initWithFileAtURL:[NSURL fileURLWithPath:path]
                                                           size:CGSizeMake(720, 560)
                                                          scale:1
                                            representationTypes:QLThumbnailGenerationRequestRepresentationTypeThumbnail];
    __weak SWView *view = self;
    [QLThumbnailGenerator.sharedGenerator generateBestRepresentationForRequest:request completionHandler:^(QLThumbnailRepresentation *thumbnail, NSError *error) {
        NSImage *image = thumbnail.NSImage;
        if (!image) return;
        dispatch_async(dispatch_get_main_queue(), ^{ [view keep:image for:path]; });
    }];
    return _pictures[path];
}

- (void)keep:(NSImage *)image for:(NSString *)path {
    _pictures[path] = image;
    self.needsDisplay = YES;
}

- (void)drawPicture:(NSString *)path in:(NSRect)box {
    NSImage *image = [self picture:path];
    const NSSize size = image.size;
    if (size.width <= 0 || size.height <= 0) return;
    const CGFloat scale = MIN(box.size.width / size.width, box.size.height / size.height);
    const NSRect fit = NSMakeRect(NSMidX(box) - size.width * scale / 2, NSMidY(box) - size.height * scale / 2,
                                  size.width * scale, size.height * scale);
    [image drawInRect:fit fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
}

- (void)drawCard:(NSUInteger)index {
    const NSUInteger base = 6 + index * 4;
    const NSRect card = [self cardRect];
    SWSheet(card, SWRGB(SWPaper, 1), index == 0 ? (_dragging ? 34 : 18) : 8);
    const NSRect window = NSMakeRect(card.origin.x + 18, card.origin.y + 28, 364, 370);
    [SWRGB(0xE7ECEA, 1) setFill];
    NSRectFill(window);
    [self drawPicture:_fields[base + 1] in:NSInsetRect(window, 8, 8)];
    SWLine(_fields[base], NSMakeRect(card.origin.x + 18, card.origin.y + 408, 364, 36), SWHeavy(26), SWRGB(SWInk, 1), NSTextAlignmentCenter);
    SWText(_fields[base + 2], NSMidX(card), card.origin.y + 446, 0.5, SWMono(13), SWRGB(SWInk, 0.65));
    if (_fields[base + 3].length > 0) {
        const NSRect tag = NSMakeRect(NSMidX(card) - 60, card.origin.y + 470, 120, 22);
        [SWRGB(SWYellow, 1) setFill];
        NSRectFill(tag);
        SWText(_fields[base + 3], NSMidX(card), tag.origin.y + 3, 0.5, SWMono(12), SWRGB(SWInk, 1));
    }
    SWTapeStrip(NSMidX(card), card.origin.y + 6, 130, index % 2 ? 3 : -2.5);
}

- (void)stamp:(NSString *)word color:(uint32_t)color x:(CGFloat)x degrees:(CGFloat)degrees strength:(CGFloat)strength {
    if (strength <= 0.02) return;
    const NSRect card = [self cardRect];
    const CGFloat y = card.origin.y + 90;
    [NSGraphicsContext saveGraphicsState];
    SWTurn(x, y, degrees);
    const CGFloat grow = 1 + (1 - strength) * 0.5;
    const NSRect box = NSMakeRect(x - 92 * grow, y - 40 * grow, 184 * grow, 80 * grow);
    [SWRGB(SWPaper, 0.9 * strength) setFill];
    NSBezierPath *ring = [NSBezierPath bezierPathWithRoundedRect:box xRadius:10 yRadius:10];
    [ring fill];
    [SWRGB(color, strength) setStroke];
    ring.lineWidth = 7;
    [ring stroke];
    SWText(word, x, y - 38 * grow, 0.5, SWHeavy(54 * grow), SWRGB(color, strength));
    [NSGraphicsContext restoreGraphicsState];
}

// The wastebasket fills with balls of paper as files are marked.
- (void)drawBasket:(int)marked {
    const CGFloat lean = MAX(0, MIN(1, -_x / 170));
    [NSGraphicsContext saveGraphicsState];
    SWTurn(130, 450, -6 * lean);
    for (int i = 0; i < MIN(marked, 14); i++) {
        const CGFloat x = 90 + (i * 37) % 76, y = 396 - (i / 4) * 17 + (i * 13) % 9;
        NSBezierPath *ball = [NSBezierPath bezierPath];
        for (int corner = 0; corner < 9; corner++) {
            const CGFloat turn = corner * M_PI * 2 / 9, reach = 17 - (corner * 7 + i * 3) % 6;
            const NSPoint at = NSMakePoint(x + 13 + cos(turn) * reach, y + 14 + sin(turn) * reach);
            corner == 0 ? [ball moveToPoint:at] : [ball lineToPoint:at];
        }
        [ball closePath];
        [SWRGB(i % 3 == 2 ? SWYellow : SWPaper, 1) setFill];
        [ball fill];
        [SWRGB(SWInk, 0.25) setStroke];
        [ball moveToPoint:NSMakePoint(x + 4, y + 10 + i % 7)];
        [ball lineToPoint:NSMakePoint(x + 17, y + 18 - i % 5)];
        [ball stroke];
    }
    NSBezierPath *wire = [NSBezierPath bezierPath];
    for (int i = 0; i <= 8; i++) {
        [wire moveToPoint:NSMakePoint(72 + i * 14.5, 410)];
        [wire lineToPoint:NSMakePoint(90 + i * 10, 540)];
    }
    for (int i = 0; i <= 3; i++) {
        [wire moveToPoint:NSMakePoint(72 + i * 6, 410 + i * 43)];
        [wire lineToPoint:NSMakePoint(188 - i * 6, 410 + i * 43)];
    }
    wire.lineWidth = 2.5 + lean * 2;
    [SWRGB(lean > 0.95 ? SWRed : 0xDCE8E5, 1) setStroke];
    [wire stroke];
    [NSGraphicsContext restoreGraphicsState];
    SWText(@"← TRASH", 130, 556, 0.5, SWHeavy(30), SWRGB(SWPaper, 0.6 + 0.4 * lean));
    [self hit:NSMakeRect(60, 390, 140, 210) event:SW_EVENT_TRASH argument:0];
}

- (void)drawTray {
    const CGFloat lean = MAX(0, MIN(1, _x / 170));
    for (int i = 3; i >= 0; i--) SWSheet(NSMakeRect(774 + i * 2, 470 - i * 9 - lean * i * 3, 112, 40), SWRGB(SWPaper, 1), 4);
    SWSheet(NSMakeRect(760, 490, 140, 50), SWRGB(lean > 0.95 ? SWBlue : 0xC98B52, 1), 10);
    SWText(@"KEEP →", 830, 556, 0.5, SWHeavy(30), SWRGB(SWPaper, 0.6 + 0.4 * lean));
    [self hit:NSMakeRect(760, 420, 140, 180) event:SW_EVENT_KEEP argument:0];
}

- (void)stickyNote:(NSString *)size count:(NSString *)count {
    [NSGraphicsContext saveGraphicsState];
    SWTurn(830, 130, 3);
    SWSheet(NSMakeRect(752, 70, 160, 124), SWRGB(SWYellow, 1), 10);
    SWText(@"MARKED", 832, 82, 0.5, SWHeavy(17), SWRGB(SWInk, 0.65));
    SWText(size, 832, 102, 0.5, SWHeavy(40), SWRGB(SWInk, 1));
    SWText([count isEqual:@"1"] ? @"1 file" : [count stringByAppendingString:@" files"], 832, 160, 0.5, SWMono(12), SWRGB(SWInk, 0.7));
    [NSGraphicsContext restoreGraphicsState];
    if (count.intValue > 0) {
        [self button:@"REVIEW & FINISH" rect:NSMakeRect(752, 216, 160, 44) color:SWPaper ink:SWInk event:SW_EVENT_REVIEW];
    }
}

- (void)drawWelcome {
    // Scraps of a messy desk around the edges.
    const CGFloat scraps[][4] = {{40, 90, 130, -14}, {770, 60, 150, 11}, {48, 430, 120, 9},
                                 {800, 430, 120, -8}, {100, 590, 100, -4}, {760, 600, 100, 15}};
    for (int i = 0; i < 6; i++) {
        [NSGraphicsContext saveGraphicsState];
        SWTurn(scraps[i][0] + 60, scraps[i][1] + 70, scraps[i][3]);
        const NSRect sheet = NSMakeRect(scraps[i][0], scraps[i][1], scraps[i][2], scraps[i][2] * 1.2);
        SWSheet(sheet, SWRGB(i % 3 == 1 ? SWYellow : SWPaper, 1), 12);
        [SWRGB(i % 2 ? SWBlue : SWRed, 0.35) setFill];
        for (int line = 0; line < 4; line++) NSRectFillUsingOperation(NSMakeRect(sheet.origin.x + 14, sheet.origin.y + 26 + line * 18, sheet.size.width - 28 - line * 9, 6), NSCompositingOperationSourceOver);
        [NSGraphicsContext restoreGraphicsState];
    }
    SWText(@"SWEEP", 480, 74, 0.5, SWHeavy(30), SWRGB(SWYellow, 1));
    SWText(@"YOUR MAC", 480, 130, 0.5, SWHeavy(104), SWRGB(SWPaper, 1));
    SWText(@"IS A MESS.", 480, 232, 0.5, SWHeavy(104), SWRGB(SWPaper, 1));
    SWText(@"Swipe left to trash. Swipe right to keep.", 480, 360, 0.5, SWHeavy(24), SWRGB(SWPaper, 0.85));
    [self button:@"LOOK AT MY FOLDERS" rect:NSMakeRect(340, 414, 280, 64) color:SWYellow ink:SWInk event:SW_EVENT_LOOK];
    SWText(@"Sweep will look at:", 480, 500, 0.5, SWMono(12), SWRGB(SWPaper, 0.75));
    for (NSUInteger i = 0; i < _fields.count; i++) {
        SWLine(_fields[i], NSMakeRect(270, 520 + i * 19, 420, 18), SWMono(12), SWRGB(SWPaper, 1), NSTextAlignmentCenter);
    }
    SWText(@"Nothing is deleted. Files only move to the Trash, when you say so.", 480, 630, 0.5, SWMono(11), SWRGB(SWPaper, 0.65));
}

- (void)drawPiles {
    SWText(@"PICK A PILE", 480, 70, 0.5, SWHeavy(72), SWRGB(SWPaper, 1));
    SWText(@"Biggest files come first.", 480, 164, 0.5, SWHeavy(22), SWRGB(SWYellow, 1));
    NSArray<NSString *> *names = @[ @"SCREENSHOTS", @"DOWNLOADS", @"DUPLICATES" ];
    const uint32_t accents[] = {SWBlue, SWRed, 0x8A5A2B};
    for (int pile = 0; pile < 3; pile++) {
        const CGFloat x = 100 + pile * 270;
        const int count = _fields[pile * 3 + 2].intValue;
        const CGFloat fade = count > 0 ? 1 : 0.45;
        for (int i = MIN(count, 6); i >= 1; i--) {
            [NSGraphicsContext saveGraphicsState];
            SWTurn(x + 110, 380, ((i * 47 + pile * 13) % 15) - 7.0);
            SWSheet(NSMakeRect(x, 240, 220, 280), SWRGB(0xE9ECE8, 1), 6);
            [NSGraphicsContext restoreGraphicsState];
        }
        const NSRect top = NSMakeRect(x, 240, 220, 280);
        SWSheet(top, SWRGB(SWPaper, fade), 14);
        [SWRGB(accents[pile], fade) setFill];
        NSRectFill(NSMakeRect(x, 240, 220, 12));
        SWText(names[pile], x + 110, 274, 0.5, SWHeavy(30), SWRGB(SWInk, fade));
        SWText(_fields[pile * 3 + 1], x + 110, 330, 0.5, SWHeavy(52), SWRGB(accents[pile], fade));
        SWText(_fields[pile * 3], x + 110, 402, 0.5, SWMono(14), SWRGB(SWInk, 0.7 * fade));
        SWText(count > 0 ? @"sort it →" : @"all clear", x + 110, 470, 0.5, SWHeavy(20), SWRGB(SWInk, fade));
        SWTapeStrip(x + 110, 242, 90, pile == 1 ? 4 : -3);
        if (count > 0) [self hit:top event:SW_EVENT_PILE argument:(uint32_t)pile];
    }
    const int marked = _fields[10].intValue;
    if (marked > 0) {
        [self button:[NSString stringWithFormat:@"REVIEW %@ MARKED", _fields[9]] rect:NSMakeRect(340, 580, 280, 56) color:SWYellow ink:SWInk event:SW_EVENT_REVIEW];
    }
}

- (void)drawDeck {
    SWText(_fields[0], 48, 62, 0, SWHeavy(40), SWRGB(SWPaper, 1));
    SWText([_fields[1] stringByAppendingString:@" left"], 50, 112, 0, SWMono(14), SWRGB(SWPaper, 0.8));
    [self button:@"← PILES" rect:NSMakeRect(48, 144, 110, 40) color:SWPaper ink:SWInk event:SW_EVENT_HOME];
    if (_fields[4].intValue) [self button:@"UNDO ⌘Z" rect:NSMakeRect(48, 196, 110, 40) color:SWPaper ink:SWInk event:SW_EVENT_UNDO];
    [self stickyNote:_fields[2] count:_fields[3]];
    [self drawBasket:_fields[3].intValue];
    [self drawTray];

    const NSUInteger cards = (_fields.count - 6) / 4;
    if (cards == 0) {
        SWText(@"PILE CLEARED", 480, 290, 0.5, SWHeavy(64), SWRGB(SWPaper, 1));
        [self button:_fields[3].intValue > 0 ? @"REVIEW & FINISH" : @"BACK TO PILES"
                rect:NSMakeRect(360, 390, 240, 60) color:SWYellow ink:SWInk
               event:_fields[3].intValue > 0 ? SW_EVENT_REVIEW : SW_EVENT_HOME];
        return;
    }
    const CGFloat pull = MAX(MIN(1, fabs(_x) / 200), 0);
    for (NSInteger i = (NSInteger)cards - 1; i >= 1; i--) {
        [NSGraphicsContext saveGraphicsState];
        const CGFloat depth = i - pull + _rise;
        NSAffineTransform *shift = [NSAffineTransform transform];
        [shift translateXBy:0 yBy:depth * 15];
        [shift concat];
        SWTurn(480, 356, depth * (i % 2 ? 4 : -4.5));
        [self drawCard:i];
        [NSGraphicsContext restoreGraphicsState];
    }
    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform *move = [NSAffineTransform transform];
    [move translateXBy:_x yBy:_y + _rise * 15];
    [move concat];
    // Held low, a card swings the other way, like a real sheet.
    if (!self.reduced) SWTurn(480, 356, _x / 18 * (_grabbedAt > 80 ? -1 : 1));
    [self drawCard:0];
    [self stamp:@"TRASH" color:SWRed x:570 degrees:14 strength:MIN(1, -_x / 140)];
    [self stamp:@"KEEP" color:SWBlue x:390 degrees:-14 strength:MIN(1, _x / 140)];
    [NSGraphicsContext restoreGraphicsState];
    SWText(@"space: look closer", 480, 636, 0.5, SWMono(11), SWRGB(SWPaper, 0.6));
}

- (void)drawSummary {
    SWText(@"LAST LOOK", 480, 56, 0.5, SWHeavy(58), SWRGB(SWPaper, 1));
    const NSUInteger rows = (_fields.count - 2) / 2;
    const CGFloat shown = MIN(rows, 10) * 30 + (rows > 10 ? 26 : 0);
    const CGFloat top = 140 + (10 * 30 + 26 - shown) / 3, foot = top + 50 + shown;
    SWSheet(NSMakeRect(230, top, 500, foot + 54 - top), SWRGB(SWPaper, 1), 18);
    SWTapeStrip(480, top + 2, 150, -2);
    for (NSUInteger i = 0; i < MIN(rows, 10); i++) {
        const CGFloat y = top + 30 + i * 30;
        SWText(@"✕", 258, y, 0, SWHeavy(17), SWRGB(SWRed, 1));
        SWLine(_fields[2 + i * 2], NSMakeRect(284, y + 2, 320, 22), SWMono(13), SWRGB(SWInk, 1), NSTextAlignmentLeft);
        SWText(_fields[3 + i * 2], 704, y + 3, 1, SWMono(13), SWRGB(SWInk, 0.65));
    }
    if (rows > 10) SWText([NSString stringWithFormat:@"… and %lu more", rows - 10], 480, top + 334, 0.5, SWMono(12), SWRGB(SWInk, 0.65));
    [SWRGB(SWInk, 0.2) setFill];
    NSRectFillUsingOperation(NSMakeRect(254, foot - 8, 452, 1), NSCompositingOperationSourceOver);
    SWText([NSString stringWithFormat:@"%@ %@", _fields[1], [_fields[1] isEqual:@"1"] ? @"file" : @"files"], 258, foot + 8, 0, SWHeavy(22), SWRGB(SWInk, 1));
    SWText(_fields[0], 704, foot + 8, 1, SWHeavy(22), SWRGB(SWInk, 1));
    [self button:@"← KEEP SORTING" rect:NSMakeRect(230, foot + 80, 180, 58) color:SWPaper ink:SWInk event:SW_EVENT_HOME];
    if (rows > 0) [self button:@"MOVE TO TRASH" rect:NSMakeRect(430, foot + 80, 300, 58) color:SWRed ink:SWPaper event:SW_EVENT_MOVE];
}

- (void)drawResult {
    const NSTimeInterval age = self.reduced ? 10 : CACurrentMediaTime() - _shownAt;
    const uint32_t colors[] = {SWPaper, SWYellow, SWRed, SWBlue};
    // Confetti of torn paper.
    for (int i = 0; i < (_fields[5].intValue ? 90 : 0); i++) {
        const CGFloat x = 40 + (i * 131) % 890, rest = 600 + (i * 29) % 80;
        const CGFloat y = MIN(rest, -40 - (i * 53) % 420 + age * (330 + (i * 17) % 140));
        [NSGraphicsContext saveGraphicsState];
        SWTurn(x, y, (i * 67) % 180 + (y < rest ? age * 200 : 0));
        [SWRGB(colors[i % 4], 0.95) setFill];
        NSRectFill(NSMakeRect(x, y, 14, 9));
        [NSGraphicsContext restoreGraphicsState];
    }
    SWText(_fields[0], 480, 96, 0.5, SWHeavy(190), SWRGB(SWYellow, 1));
    SWText(_fields[1], 480, 336, 0.5, SWHeavy(46), SWRGB(SWPaper, 1));
    SWText(_fields[2], 480, 402, 0.5, SWMono(14), SWRGB(SWPaper, 0.85));
    SWText(_fields[3], 480, 428, 0.5, SWMono(13), SWRGB(SWYellow, 1));
    if (_fields[4].intValue) [self button:@"PUT BACK" rect:NSMakeRect(270, 480, 190, 60) color:SWPaper ink:SWInk event:SW_EVENT_PUT_BACK];
    [self button:@"BACK TO THE DESK" rect:NSMakeRect(_fields[4].intValue ? 480 : 360, 480, 240, 60) color:SWYellow ink:SWInk event:SW_EVENT_HOME];
}

- (void)drawRect:(NSRect)dirty {
    [_buttons removeAllObjects];
    [self drawMat];
    switch (_screen) {
        case SWWelcome: [self drawWelcome]; break;
        case SWScanning: SWText(@"RUMMAGING…", 480, 300, 0.5, SWHeavy(64), SWRGB(SWPaper, 1)); break;
        case SWPiles: [self drawPiles]; break;
        case SWDeck: [self drawDeck]; break;
        case SWSummary: [self drawSummary]; break;
        case SWResult: [self drawResult]; break;
    }
    if (_preview && _screen == SWDeck && _fields.count >= 10) {
        [SWRGB(0x04231F, 0.88) setFill];
        NSRectFillUsingOperation(self.bounds, NSCompositingOperationSourceOver);
        [self drawPicture:_fields[7] in:NSMakeRect(60, 50, 840, 570)];
        SWLine(_fields[6], NSMakeRect(80, 634, 800, 30), SWHeavy(22), SWRGB(SWPaper, 1), NSTextAlignmentCenter);
        [_buttons removeAllObjects];
    }
    if (_notice) {
        const NSRect banner = NSMakeRect(250, 40, 460, 48);
        SWSheet(banner, SWRGB(SWRed, 1), 12);
        SWText(_notice, 480, 50, 0.5, SWHeavy(21), SWRGB(SWPaper, 1));
    }
}

@end
