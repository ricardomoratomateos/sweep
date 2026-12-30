// The glass window. Text and panels are drawn once per screen; the cards are layers that Core
// Animation moves, so deciding never waits for a card to finish leaving.
#import "sweep_shared.h"
#import <QuartzCore/QuartzCore.h>
#import <QuickLookThumbnailing/QuickLookThumbnailing.h>

static const CGFloat SWWide = 1040, SWTall = 720;
static const NSRect SWCardPlace = {{220, 84}, {600, 478}};
static const NSRect SWPicturePlace = {{12, 12}, {576, 384}};
static const CFTimeInterval SWLeave = 0.16, SWArrive = 0.12;

static NSColor *SWRGB(uint32_t rgb, CGFloat alpha) {
    return [NSColor colorWithSRGBRed:((rgb >> 16) & 255) / 255.0
                               green:((rgb >> 8) & 255) / 255.0
                                blue:(rgb & 255) / 255.0
                               alpha:alpha];
}
static NSColor *SWInk(void) { return SWRGB(0x1C1436, 1); }
static NSColor *SWSoft(void) { return SWRGB(0x3E3460, 1); }
static NSColor *SWRed(void) { return SWRGB(0xC01736, 1); }
static NSColor *SWBlue(void) { return SWRGB(0x0F55BD, 1); }

static NSFont *SWFont(CGFloat size, NSFontWeight weight) { return [NSFont systemFontOfSize:size weight:weight]; }

// One line that loses its middle when it does not fit.
static void SWLine(NSString *text, NSRect box, NSFont *font, NSColor *color, NSTextAlignment alignment) {
    NSMutableParagraphStyle *paragraph = [NSMutableParagraphStyle new];
    paragraph.lineBreakMode = NSLineBreakByTruncatingMiddle;
    paragraph.alignment = alignment;
    [text drawInRect:box withAttributes:@{NSFontAttributeName : font, NSForegroundColorAttributeName : color, NSParagraphStyleAttributeName : paragraph}];
}

static void SWPanel(NSRect rect, CGFloat radius) {
    [NSGraphicsContext saveGraphicsState];
    NSShadow *shadow = [NSShadow new];
    shadow.shadowColor = SWRGB(0x28195A, 0.22);
    shadow.shadowBlurRadius = 30;
    shadow.shadowOffset = NSMakeSize(0, -12);
    [shadow set];
    NSBezierPath *shape = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:radius yRadius:radius];
    [SWRGB(0xFFFFFF, 0.46) setFill];
    [shape fill];
    [NSGraphicsContext restoreGraphicsState];
    NSBezierPath *edge = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(rect, 0.5, 0.5) xRadius:radius yRadius:radius];
    [SWRGB(0xFFFFFF, 0.75) setStroke];
    [edge stroke];
}

// --- A control: system glass where there is some, a translucent shape elsewhere.

@interface SWControl : NSButton
@property int32_t event;
@property uint32_t argument;
@end
@implementation SWControl
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
@end

// --- A card

@interface SWCard : NSObject
@property CALayer *layer, *picture, *trash, *keep;
@property NSString *path;
@end
@implementation SWCard
@end

// Core Animation's own truncation draws the dots in the wrong colour.
static NSString *SWFit(NSString *text, NSFont *font, CGFloat width) {
    NSDictionary *style = @{NSFontAttributeName : font};
    NSString *fit = text;
    for (NSUInteger keep = text.length; keep > 2 && [fit sizeWithAttributes:style].width > width; keep--) {
        const NSUInteger head = [text rangeOfComposedCharacterSequenceAtIndex:keep / 2].location;
        const NSUInteger tail = [text rangeOfComposedCharacterSequenceAtIndex:text.length - (keep - keep / 2)].location;
        fit = [NSString stringWithFormat:@"%@…%@", [text substringToIndex:head], [text substringFromIndex:tail]];
    }
    return fit;
}

static CATextLayer *SWTextLayer(NSString *text, NSRect frame, NSFont *font, NSColor *color, CGFloat scale) {
    CATextLayer *layer = [CATextLayer layer];
    layer.string = [[NSAttributedString alloc] initWithString:SWFit(text, font, frame.size.width) attributes:@{NSFontAttributeName : font, NSForegroundColorAttributeName : color}];
    layer.frame = frame;
    layer.contentsScale = scale;
    return layer;
}

@implementation SWView {
    SWScreen _screen;
    NSArray<NSString *> *_fields;
    NSMutableArray<NSView *> *_controls;
    NSString *_layout;
    NSMutableDictionary<NSString *, NSImage *> *_pictures;
    NSMutableSet<NSString *> *_ready;
    NSView *_stage;
    CALayer *_table; // Holds the cards, measured from the top left like the view.
    SWCard *_top, *_next;
    CALayer *_back, *_preview;
    CGFloat _x, _y;
    NSPoint _grabbed, _last;
    NSTimeInterval _lastTime;
    CGFloat _speed;
    BOOL _dragging;
    int _leaving; // -1 to the Trash, 1 kept
    NSView *_notice;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    _controls = [NSMutableArray array];
    _pictures = [NSMutableDictionary dictionary];
    _ready = [NSMutableSet set];
    _fields = @[];
    self.wantsLayer = YES;
    _stage = [[NSView alloc] initWithFrame:self.bounds];
    _stage.layer = [CALayer layer];
    _stage.wantsLayer = YES;
    // AppKit sets the flip of a view's own layer, so the cards hang from one of ours.
    _table = [CALayer layer];
    _table.frame = self.bounds;
    _table.geometryFlipped = YES;
    [_stage.layer addSublayer:_table];
    [self addSubview:_stage];
    return self;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)reduced { return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion; }
- (CGFloat)scale { return self.window.backingScaleFactor ?: 2; }

// The stage only shows things; clicks go to the controls under it.
- (NSView *)hitTest:(NSPoint)point {
    const NSPoint at = [self convertPoint:point fromView:self.superview];
    if (!_preview) {
        for (NSView *control in _controls.reverseObjectEnumerator) {
            if ([control isKindOfClass:SWControl.class] && NSPointInRect([self convertPoint:at toView:control], control.bounds)) return control;
        }
    }
    return NSPointInRect(at, self.bounds) ? self : nil;
}

// --- Controls

- (void)press:(SWControl *)control {
    if (control.event == SW_EVENT_KEEP) [self fly:1];
    else if (control.event == SW_EVENT_TRASH) [self fly:-1];
    else SWEmit(control.event, control.argument);
}

- (SWControl *)control:(NSString *)title symbol:(NSString *)symbol rect:(NSRect)rect ink:(NSColor *)ink fill:(NSColor *)fill event:(int32_t)event argument:(uint32_t)argument {
    SWControl *control = [[SWControl alloc] initWithFrame:NSMakeRect(0, 0, rect.size.width, rect.size.height)];
    control.bordered = NO;
    control.event = event;
    control.argument = argument;
    control.target = self;
    control.action = @selector(press:);
    control.refusesFirstResponder = YES;
    const BOOL round = rect.size.width == rect.size.height;
    const CGFloat size = round ? rect.size.width * 0.4 : 16;
    if (symbol) {
        NSImageSymbolConfiguration *look = [NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightMedium];
        control.image = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:title] imageWithSymbolConfiguration:look];
        control.imagePosition = round ? NSImageOnly : NSImageLeading;
        control.imageHugsTitle = YES;
    }
    control.accessibilityLabel = title;
    control.title = @"";
    if (!round) control.attributedTitle = [[NSAttributedString alloc] initWithString:title attributes:@{NSFontAttributeName : SWFont(16, NSFontWeightSemibold), NSForegroundColorAttributeName : ink}];
    control.contentTintColor = ink;
    control.toolTip = round ? title : nil;
    const CGFloat radius = MIN(rect.size.height / 2, 28);

    NSView *body;
    if (@available(macOS 26.0, *)) {
        if (!fill) {
            NSGlassEffectView *glass = [[NSGlassEffectView alloc] initWithFrame:rect];
            glass.cornerRadius = round ? rect.size.height / 2 : radius;
            glass.contentView = control;
            body = glass;
        }
    }
    if (!body) {
        body = [[NSView alloc] initWithFrame:rect];
        body.wantsLayer = YES;
        body.layer.cornerRadius = round ? rect.size.height / 2 : radius;
        body.layer.backgroundColor = (fill ?: SWRGB(0xFFFFFF, 0.5)).CGColor;
        if (!fill) {
            body.layer.borderWidth = 1;
            body.layer.borderColor = SWRGB(0xFFFFFF, 0.75).CGColor;
        }
        [body addSubview:control];
    }
    control.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [self addSubview:body positioned:NSWindowBelow relativeTo:_stage];
    [_controls addObject:body];
    [_controls addObject:control];
    return control;
}

// A clickable area over something that is drawn.
- (void)area:(NSRect)rect label:(NSString *)label event:(int32_t)event argument:(uint32_t)argument {
    SWControl *control = [[SWControl alloc] initWithFrame:rect];
    control.bordered = NO;
    control.title = @"";
    control.accessibilityLabel = label;
    control.event = event;
    control.argument = argument;
    control.target = self;
    control.action = @selector(press:);
    control.refusesFirstResponder = YES;
    [self addSubview:control positioned:NSWindowBelow relativeTo:_stage];
    [_controls addObject:control];
}

// The controls stay as they are while only the words of a screen change.
- (void)arrange:(NSString *)layout with:(void (^)(void))build {
    if ([_layout isEqual:layout]) return;
    _layout = layout;
    for (NSView *control in _controls) [control removeFromSuperview];
    [_controls removeAllObjects];
    build();
}

// --- Screens

- (NSUInteger)cards { return _screen == SWDeck && _fields.count >= 10 ? (_fields.count - 6) / 4 : 0; }

- (void)show:(SWScreen)screen fields:(NSArray<NSString *> *)fields {
    const int leaving = screen == SWDeck ? _leaving : 0;
    _leaving = 0;
    _dragging = NO;
    _screen = screen;
    _fields = [fields copy];
    [self closePreview];
    [_notice removeFromSuperview];
    _notice = nil;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (screen != SWDeck) {
        _table.sublayers = nil;
        _top = _next = nil;
        _back = nil;
    } else {
        [self deal:leaving enter:_fields[5].intValue];
    }
    [CATransaction commit];
    switch (screen) {
        case SWWelcome: [self arrangeWelcome]; break;
        case SWScanning: [self arrange:@"scanning" with:^{}]; break;
        case SWPiles: [self arrangePiles]; break;
        case SWDeck: [self arrangeDeck]; break;
        case SWSummary: [self arrangeSummary]; break;
        case SWResult: [self arrangeResult]; break;
    }
    self.needsDisplay = YES;
}

- (void)arrangeWelcome {
    NSArray<NSString *> *folders = _fields;
    [self arrange:[@"welcome " stringByAppendingString:[folders componentsJoinedByString:@"\n"]] with:^{
      for (NSUInteger i = 0; i < folders.count; i++) {
          [self control:[@"Remove " stringByAppendingString:folders[i]] symbol:@"xmark" rect:NSMakeRect(734, 263 + i * 48, 30, 30) ink:SWSoft() fill:nil event:SW_EVENT_REMOVE_FOLDER argument:(uint32_t)i];
      }
      const CGFloat foot = 252 + MAX(folders.count, 1u) * 48 + 28;
      [self control:@"Add folder…" symbol:@"plus" rect:NSMakeRect(260, foot, 160, 48) ink:SWInk() fill:nil event:SW_EVENT_ADD_FOLDER argument:0];
      if (folders.count > 0) [self control:@"Start sorting" symbol:nil rect:NSMakeRect(600, foot, 180, 48) ink:NSColor.whiteColor fill:SWBlue() event:SW_EVENT_LOOK argument:0];
    }];
}

- (void)arrangePiles {
    NSArray<NSString *> *fields = _fields;
    [self arrange:[@"piles " stringByAppendingString:[fields componentsJoinedByString:@"\n"]] with:^{
      NSArray<NSString *> *names = @[ @"Screenshots", @"Files", @"Duplicates" ];
      for (int pile = 0; pile < 3; pile++) {
          if (fields[pile * 3 + 2].intValue > 0) [self area:[self pile:pile] label:names[pile] event:SW_EVENT_PILE argument:(uint32_t)pile];
      }
      [self control:@"Folders" symbol:@"folder" rect:NSMakeRect(904, 16, 118, 40) ink:SWInk() fill:nil event:SW_EVENT_FOLDERS argument:0];
      if (fields[10].intValue > 0) {
          [self control:[NSString stringWithFormat:@"Review %@ to trash", fields[9]] symbol:nil rect:NSMakeRect(390, 580, 260, 52) ink:NSColor.whiteColor fill:SWRed() event:SW_EVENT_REVIEW argument:0];
      }
    }];
}

- (void)arrangeDeck {
    const BOOL cards = [self cards] > 0, undo = _fields[4].intValue != 0;
    const int marked = _fields[3].intValue;
    NSString *freed = marked > 0 ? _fields[2] : @"";
    [self arrange:[NSString stringWithFormat:@"deck %d %d %d", cards, undo, marked > 0] with:^{
      [self control:@"Piles" symbol:@"chevron.left" rect:NSMakeRect(92, 16, 92, 40) ink:SWInk() fill:nil event:SW_EVENT_HOME argument:0];
      if (marked > 0) [self control:freed symbol:@"trash" rect:NSMakeRect(872, 16, 150, 40) ink:SWInk() fill:nil event:SW_EVENT_REVIEW argument:0].tag = 1;
      if (undo) [self control:@"Undo" symbol:@"arrow.uturn.backward" rect:NSMakeRect(494, 606, 52, 52) ink:SWInk() fill:nil event:SW_EVENT_UNDO argument:0];
      if (cards) {
          [self control:@"Trash" symbol:@"trash" rect:NSMakeRect(388, 592, 80, 80) ink:SWRed() fill:nil event:SW_EVENT_TRASH argument:0];
          [self control:@"Keep" symbol:@"checkmark" rect:NSMakeRect(572, 592, 80, 80) ink:SWBlue() fill:nil event:SW_EVENT_KEEP argument:0];
      } else if (marked > 0) {
          [self control:@"Review and finish" symbol:nil rect:NSMakeRect(410, 392, 220, 52) ink:NSColor.whiteColor fill:SWRed() event:SW_EVENT_REVIEW argument:0];
      } else {
          [self control:@"Back to piles" symbol:nil rect:NSMakeRect(425, 392, 190, 52) ink:NSColor.whiteColor fill:SWBlue() event:SW_EVENT_HOME argument:0];
      }
    }];
    for (NSView *control in _controls) {
        if (control.tag != 1 || ![control isKindOfClass:SWControl.class]) continue;
        ((SWControl *)control).attributedTitle = [[NSAttributedString alloc] initWithString:freed attributes:@{NSFontAttributeName : SWFont(16, NSFontWeightSemibold), NSForegroundColorAttributeName : SWInk()}];
    }
}

- (void)arrangeSummary {
    const NSUInteger rows = (_fields.count - 2) / 2;
    [self arrange:[NSString stringWithFormat:@"summary %lu", rows] with:^{
      const CGFloat foot = NSMaxY([self summaryPanel]) + 26;
      [self control:@"Keep sorting" symbol:nil rect:NSMakeRect(rows > 0 ? 340 : 440, foot, 160, 52) ink:SWInk() fill:nil event:SW_EVENT_HOME argument:0];
      if (rows > 0) [self control:@"Move to Trash" symbol:nil rect:NSMakeRect(516, foot, 184, 52) ink:NSColor.whiteColor fill:SWRed() event:SW_EVENT_MOVE argument:0];
    }];
}

- (void)arrangeResult {
    const BOOL back = _fields[4].intValue != 0;
    [self arrange:back ? @"result back" : @"result" with:^{
      if (back) [self control:@"Put back" symbol:@"arrow.uturn.backward" rect:NSMakeRect(366, 440, 146, 52) ink:SWInk() fill:nil event:SW_EVENT_PUT_BACK argument:0];
      [self control:@"Done" symbol:nil rect:NSMakeRect(back ? 528 : 447, 440, 146, 52) ink:NSColor.whiteColor fill:SWBlue() event:SW_EVENT_HOME argument:0];
    }];
}

// --- Cards

- (NSImage *)picture:(NSString *)path {
    NSImage *picture = _pictures[path];
    if (picture) return picture;
    _pictures[path] = [NSWorkspace.sharedWorkspace iconForFile:path];
    QLThumbnailGenerationRequest *request =
        [[QLThumbnailGenerationRequest alloc] initWithFileAtURL:[NSURL fileURLWithPath:path]
                                                           size:CGSizeMake(SWPicturePlace.size.width, SWPicturePlace.size.height)
                                                          scale:[self scale]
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
    if (!_pictures[path]) return; // The deck has moved on.
    _pictures[path] = image;
    [_ready addObject:path];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if ([_top.path isEqual:path]) [self fill:_top.picture with:path];
    if ([_next.path isEqual:path]) [self fill:_next.picture with:path];
    [CATransaction commit];
}

// Pictures close to the frame's shape fill it; the rest show whole, so nothing is judged cropped.
- (void)fill:(CALayer *)layer with:(NSString *)path {
    NSImage *image = [self picture:path];
    const BOOL ready = [_ready containsObject:path];
    const NSSize size = image.size;
    const CGFloat shape = size.height > 0 ? size.width / size.height : 1, frame = layer.bounds.size.width / layer.bounds.size.height;
    layer.contents = [image layerContentsForContentsScale:[self scale]];
    layer.contentsScale = [self scale];
    layer.contentsGravity = !ready ? kCAGravityCenter : fabs(shape / frame - 1) < 0.15 ? kCAGravityResizeAspectFill : kCAGravityResizeAspect;
    if (!ready) {
        image = [image copy];
        image.size = NSMakeSize(200, 200);
        layer.contents = [image layerContentsForContentsScale:[self scale]];
    }
}

- (CALayer *)sheet:(NSRect)place radius:(CGFloat)radius alpha:(CGFloat)alpha {
    CALayer *sheet = [CALayer layer];
    sheet.frame = place;
    sheet.cornerRadius = radius;
    sheet.cornerCurve = kCACornerCurveContinuous;
    sheet.backgroundColor = SWRGB(0xFFFFFF, alpha).CGColor;
    sheet.borderWidth = 1;
    sheet.borderColor = SWRGB(0xFFFFFF, 0.85).CGColor;
    return sheet;
}

- (CALayer *)badge:(NSString *)word x:(CGFloat)x color:(NSColor *)color {
    CALayer *badge = [CALayer layer];
    badge.frame = NSMakeRect(x, 30, 84, 40);
    badge.cornerRadius = 20;
    badge.backgroundColor = color.CGColor;
    badge.opacity = 0;
    CATextLayer *text = SWTextLayer(word, NSMakeRect(0, 9, 84, 24), SWFont(17, NSFontWeightBold), NSColor.whiteColor, [self scale]);
    text.alignmentMode = kCAAlignmentCenter;
    [badge addSublayer:text];
    return badge;
}

- (SWCard *)card:(NSUInteger)index {
    const NSUInteger base = 6 + index * 4;
    SWCard *card = [SWCard new];
    card.path = _fields[base + 1];
    card.layer = [self sheet:SWCardPlace radius:32 alpha:0.7];
    card.layer.shadowColor = SWRGB(0x28195A, 1).CGColor;
    card.layer.shadowOpacity = 0.3;
    card.layer.shadowRadius = 30;
    card.layer.shadowOffset = CGSizeMake(0, 22);
    CGPathRef outline = CGPathCreateWithRoundedRect(CGRectMake(0, 0, SWCardPlace.size.width, SWCardPlace.size.height), 32, 32, NULL);
    card.layer.shadowPath = outline;
    CGPathRelease(outline);
    card.picture = [CALayer layer];
    card.picture.frame = SWPicturePlace;
    card.picture.cornerRadius = 22;
    card.picture.cornerCurve = kCACornerCurveContinuous;
    card.picture.masksToBounds = YES;
    card.picture.backgroundColor = SWRGB(0xE9E7F1, 1).CGColor;
    [self fill:card.picture with:card.path];
    [card.layer addSublayer:card.picture];
    NSArray<NSString *> *detail = [_fields[base + 2] componentsSeparatedByString:@" · "];
    NSString *second = detail.count > 1 ? detail[1] : @"";
    if (_fields[base + 3].length > 0) second = [NSString stringWithFormat:@"%@, %@", _fields[base + 3], second];
    CATextLayer *size = SWTextLayer(detail[0], NSMakeRect(440, 410, 136, 28), SWFont(20, NSFontWeightSemibold), SWInk(), [self scale]);
    size.alignmentMode = kCAAlignmentRight;
    [card.layer addSublayer:SWTextLayer(_fields[base], NSMakeRect(24, 410, 410, 28), SWFont(20, NSFontWeightBold), SWInk(), [self scale])];
    [card.layer addSublayer:SWTextLayer(second, NSMakeRect(24, 438, 500, 22), SWFont(15, NSFontWeightRegular), SWSoft(), [self scale])];
    [card.layer addSublayer:size];
    card.keep = [self badge:@"Keep" x:28 color:SWBlue()];
    card.trash = [self badge:@"Trash" x:488 color:SWRed()];
    [card.layer addSublayer:card.keep];
    [card.layer addSublayer:card.trash];
    return card;
}

static CATransform3D SWMoved(CGFloat x, CGFloat y) {
    return CATransform3DRotate(CATransform3DMakeTranslation(x, y, 0), x / 45 * M_PI / 180, 0, 0, 1);
}

- (void)move:(CALayer *)layer from:(CATransform3D)from to:(CATransform3D)to in:(CFTimeInterval)time curve:(CAMediaTimingFunctionName)curve {
    CABasicAnimation *motion = [CABasicAnimation animationWithKeyPath:@"transform"];
    motion.fromValue = [NSValue valueWithCATransform3D:from];
    motion.toValue = [NSValue valueWithCATransform3D:to];
    motion.duration = time;
    motion.timingFunction = [CAMediaTimingFunction functionWithName:curve];
    [layer addAnimation:motion forKey:@"move"];
}

// The decided card leaves on its own while the next one is already on top.
- (void)deal:(int)leaving enter:(int)enter {
    SWCard *gone = _top;
    [_next.layer removeFromSuperlayer];
    [_back removeFromSuperlayer];
    _back = nil;
    if (leaving == 0 || self.reduced) {
        [gone.layer removeFromSuperlayer];
    } else {
        const CATransform3D away = SWMoved(leaving * 1000, _y);
        CALayer *layer = gone.layer;
        layer.backgroundColor = SWRGB(0xFFFFFF, 0.97).CGColor;
        (leaving < 0 ? gone.trash : gone.keep).opacity = 1;
        [CATransaction setCompletionBlock:^{ [layer removeFromSuperlayer]; }];
        [self move:layer from:SWMoved(_x, _y) to:away in:SWLeave curve:kCAMediaTimingFunctionEaseIn];
        layer.transform = away;
    }
    _x = _y = 0;
    const NSUInteger cards = [self cards];
    _top = cards > 0 ? [self card:0] : nil;
    _next = cards > 1 ? [self card:1] : nil;
    NSMutableSet<NSString *> *near = [NSMutableSet set];
    for (NSUInteger i = 0; i < cards; i++) {
        [near addObject:_fields[7 + i * 4]];
        [self picture:_fields[7 + i * 4]];
    }
    for (NSString *path in _pictures.allKeys) {
        if ([near containsObject:path]) continue;
        [_pictures removeObjectForKey:path];
        [_ready removeObject:path];
    }
    if (_next) {
        _next.layer.opacity = 0;
        [_table insertSublayer:_next.layer atIndex:0];
        _back = [self sheet:NSMakeRect(250, 66, 540, 440) radius:30 alpha:0.3];
        [_table insertSublayer:_back atIndex:0];
    }
    if (!_top) return;
    [_table insertSublayer:_top.layer above:_next.layer];
    if (!_next) [_table insertSublayer:_top.layer atIndex:0];
    if (self.reduced) return;
    if (enter != 0) [self move:_top.layer from:SWMoved(enter * 1000, 0) to:CATransform3DIdentity in:SWLeave curve:kCAMediaTimingFunctionEaseOut];
    else if (leaving != 0) [self move:_top.layer from:CATransform3DMakeScale(0.96, 0.96, 1) to:CATransform3DIdentity in:SWArrive curve:kCAMediaTimingFunctionEaseOut];
}

- (void)place {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [_top.layer removeAnimationForKey:@"move"];
    _top.layer.transform = SWMoved(_x, _y);
    _top.trash.opacity = MAX(0, MIN(1, -_x / 120));
    _top.keep.opacity = MAX(0, MIN(1, _x / 120));
    // What comes next shows through only once the top card is out of the way.
    const CGFloat away = MIN(1, hypot(_x, _y) / 60);
    _next.layer.opacity = away;
    _top.layer.backgroundColor = SWRGB(0xFFFFFF, 0.7 + 0.27 * away).CGColor;
    [CATransaction commit];
}

- (void)settle {
    const CATransform3D from = SWMoved(_x, _y);
    _x = _y = 0;
    [self place];
    if (self.reduced) return;
    CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:@"transform"];
    spring.fromValue = [NSValue valueWithCATransform3D:from];
    spring.toValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
    spring.stiffness = 900;
    spring.damping = 48;
    spring.duration = 0.3;
    [_top.layer addAnimation:spring forKey:@"move"];
}

- (void)fly:(int)side {
    if (_screen != SWDeck || [self cards] == 0 || _preview) return;
    _leaving = side;
    SWEmit(side < 0 ? SW_EVENT_TRASH : SW_EVENT_KEEP, 0);
}

- (void)refuse:(NSString *)message {
    if (_leaving != 0 && fabs(_x) < 1) _x = _leaving * 40;
    _leaving = 0;
    if (_top) [self settle];
    [_notice removeFromSuperview];
    const CGFloat width = [message sizeWithAttributes:@{NSFontAttributeName : SWFont(16, NSFontWeightSemibold)}].width + 48;
    NSTextField *words = [NSTextField labelWithString:message];
    words.font = SWFont(16, NSFontWeightSemibold);
    words.textColor = NSColor.whiteColor;
    words.alignment = NSTextAlignmentCenter;
    words.frame = NSMakeRect(0, 12, width, 22);
    NSView *notice = [[NSView alloc] initWithFrame:NSMakeRect((SWWide - width) / 2, 16, width, 44)];
    notice.wantsLayer = YES;
    notice.layer.backgroundColor = SWRed().CGColor;
    notice.layer.cornerRadius = 22;
    [notice addSubview:words];
    [self addSubview:notice];
    _notice = notice;
    __weak NSView *shown = notice;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [shown removeFromSuperview]; });
}

- (void)closePreview {
    [_preview removeFromSuperlayer];
    _preview = nil;
}

- (void)togglePreview {
    if (_preview) {
        [self closePreview];
        return;
    }
    if (!_top) return;
    _preview = [CALayer layer];
    _preview.frame = self.bounds;
    _preview.backgroundColor = SWRGB(0x140E28, 0.9).CGColor;
    CALayer *picture = [CALayer layer];
    picture.frame = NSMakeRect(40, 50, SWWide - 80, SWTall - 120);
    [self fill:picture with:_top.path];
    if (picture.contentsGravity != kCAGravityCenter) picture.contentsGravity = kCAGravityResizeAspect;
    CATextLayer *name = SWTextLayer(_fields[6], NSMakeRect(80, SWTall - 52, SWWide - 160, 26), SWFont(17, NSFontWeightSemibold), NSColor.whiteColor, [self scale]);
    name.alignmentMode = kCAAlignmentCenter;
    [_preview addSublayer:picture];
    [_preview addSublayer:name];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [_table addSublayer:_preview];
    [CATransaction commit];
}

// --- Input

- (NSPoint)point:(NSEvent *)event { return [self convertPoint:event.locationInWindow fromView:nil]; }

- (void)mouseDown:(NSEvent *)event {
    if (_preview) {
        [self closePreview];
        return;
    }
    const NSPoint at = [self point:event];
    if (!_top || !NSPointInRect(at, SWCardPlace)) {
        // Any empty part of the glass moves the window.
        if (at.y < 72) [self.window performWindowDragWithEvent:event];
        return;
    }
    _dragging = YES;
    _grabbed = _last = at;
    _lastTime = event.timestamp;
    _speed = 0;
}

- (void)mouseDragged:(NSEvent *)event {
    if (!_dragging) return;
    const NSPoint at = [self point:event];
    _x = at.x - _grabbed.x;
    _y = at.y - _grabbed.y;
    _speed = (at.x - _last.x) / MAX(event.timestamp - _lastTime, 1.0 / 120) * 0.7 + _speed * 0.3;
    _last = at;
    _lastTime = event.timestamp;
    [self place];
}

- (void)mouseUp:(NSEvent *)event {
    if (!_dragging) return;
    _dragging = NO;
    // A pointer that stopped before letting go has not flicked anything.
    if (event.timestamp - _lastTime > 0.08) _speed = 0;
    const BOOL flicked = fabs(_speed) > 700 && _x * _speed > 0 && fabs(_x) > 24;
    if (fabs(_x) > 130 || flicked) [self fly:_x > 0 ? 1 : -1];
    else [self settle];
}

- (void)keyDown:(NSEvent *)event {
    switch (event.keyCode) {
        // One press, one file: holding the key down must not sweep a whole folder.
        case 123: if (!event.isARepeat) [self fly:-1]; break;
        case 124: if (!event.isARepeat) [self fly:1]; break;
        case 49: if (!event.isARepeat) [self togglePreview]; break;
        case 53: [self closePreview]; break;
        case 36: if (_screen == SWWelcome && _fields.count > 0) SWEmit(SW_EVENT_LOOK, 0); break;
        default: [super keyDown:event];
    }
}

// --- Drawing

- (void)middle:(NSString *)text y:(CGFloat)y size:(CGFloat)size weight:(NSFontWeight)weight color:(NSColor *)color {
    SWLine(text, NSMakeRect(60, y, SWWide - 120, size * 1.4), SWFont(size, weight), color, NSTextAlignmentCenter);
}

- (void)drawWelcome {
    [self middle:@"Which folders are a mess?" y:120 size:42 weight:NSFontWeightBold color:SWInk()];
    [self middle:@"Left to trash, right to keep. Nothing moves until you say so." y:186 size:17 weight:NSFontWeightRegular color:SWSoft()];
    SWPanel(NSMakeRect(260, 252, 520, MAX(_fields.count, 1u) * 48 + 6), 22);
    if (_fields.count == 0) SWLine(@"No folders yet", NSMakeRect(280, 268, 480, 22), SWFont(16, NSFontWeightRegular), SWSoft(), NSTextAlignmentCenter);
    for (NSUInteger i = 0; i < _fields.count; i++) {
        const CGFloat y = 255 + i * 48;
        NSImage *icon = [NSWorkspace.sharedWorkspace iconForFile:_fields[i].stringByExpandingTildeInPath];
        [icon drawInRect:NSMakeRect(276, y + 8, 32, 32) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
        SWLine(_fields[i], NSMakeRect(320, y + 13, 400, 22), SWFont(16, NSFontWeightMedium), SWInk(), NSTextAlignmentLeft);
    }
}

- (NSRect)pile:(int)pile { return NSMakeRect(110 + pile * 280, 236, 260, 290); }

- (void)drawPiles {
    [self middle:@"Pick a pile" y:104 size:42 weight:NSFontWeightBold color:SWInk()];
    [self middle:@"The biggest files come first." y:168 size:17 weight:NSFontWeightRegular color:SWSoft()];
    NSArray<NSString *> *names = @[ @"Screenshots", @"Files", @"Duplicates" ], *symbols = @[ @"camera.viewfinder", @"doc", @"square.on.square" ];
    for (int pile = 0; pile < 3; pile++) {
        const NSRect box = [self pile:pile];
        const BOOL some = _fields[pile * 3 + 2].intValue > 0;
        SWPanel(box, 30);
        NSColor *ink = some ? SWInk() : SWSoft();
        NSImageSymbolConfiguration *look = [[NSImageSymbolConfiguration configurationWithPointSize:40 weight:NSFontWeightRegular]
            configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithHierarchicalColor:some ? SWBlue() : SWSoft()]];
        NSImage *symbol = [[NSImage imageWithSystemSymbolName:symbols[pile] accessibilityDescription:nil] imageWithSymbolConfiguration:look];
        [symbol drawInRect:NSMakeRect(box.origin.x + 26, box.origin.y + 28, symbol.size.width, symbol.size.height) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
        SWLine(names[pile], NSMakeRect(box.origin.x + 26, box.origin.y + 134, 210, 30), SWFont(21, NSFontWeightSemibold), ink, NSTextAlignmentLeft);
        SWLine(some ? _fields[pile * 3 + 1] : @"All clear", NSMakeRect(box.origin.x + 26, box.origin.y + 164, 210, 52), SWFont(some ? 38 : 24, NSFontWeightBold), ink, NSTextAlignmentLeft);
        SWLine(_fields[pile * 3], NSMakeRect(box.origin.x + 26, box.origin.y + 236, 210, 24), SWFont(16, NSFontWeightRegular), SWSoft(), NSTextAlignmentLeft);
    }
}

- (void)drawDeck {
    [self middle:_fields[0] y:14 size:17 weight:NSFontWeightBold color:SWInk()];
    [self middle:[_fields[1] stringByAppendingString:@" left"] y:36 size:14 weight:NSFontWeightRegular color:SWSoft()];
    if ([self cards] > 0) {
        [self middle:@"Use ← and →, or drag. Space looks closer." y:684 size:13 weight:NSFontWeightRegular color:SWSoft()];
    } else {
        [self middle:@"All sorted" y:286 size:48 weight:NSFontWeightBold color:SWInk()];
    }
}

- (NSRect)summaryPanel {
    const NSUInteger rows = (_fields.count - 2) / 2;
    return NSMakeRect(260, 200, 520, MAX(1, MIN(rows, 8u)) * 42 + (rows > 8 ? 34 : 0) + 12);
}

- (void)drawSummary {
    const NSUInteger rows = (_fields.count - 2) / 2;
    [self middle:rows == 0 ? @"Nothing to trash" : [NSString stringWithFormat:@"%@ %@, %@", _fields[1], rows == 1 ? @"file" : @"files", _fields[0]] y:86 size:42 weight:NSFontWeightBold color:SWInk()];
    [self middle:rows == 0 ? @"You have not marked any files." : @"Last look before they go to the Trash." y:148 size:17 weight:NSFontWeightRegular color:SWSoft()];
    if (rows == 0) return;
    const NSRect panel = [self summaryPanel];
    SWPanel(panel, 22);
    for (NSUInteger i = 0; i < MIN(rows, 8u); i++) {
        const CGFloat y = panel.origin.y + 6 + i * 42;
        SWLine(_fields[2 + i * 2], NSMakeRect(284, y + 11, 370, 22), SWFont(15, NSFontWeightMedium), SWInk(), NSTextAlignmentLeft);
        SWLine(_fields[3 + i * 2], NSMakeRect(660, y + 11, 96, 22), SWFont(15, NSFontWeightRegular), SWSoft(), NSTextAlignmentRight);
        if (i > 0) {
            [SWRGB(0x3C286E, 0.12) setFill];
            NSRectFillUsingOperation(NSMakeRect(284, y, 472, 1), NSCompositingOperationSourceOver);
        }
    }
    if (rows > 8) SWLine([NSString stringWithFormat:@"and %lu more", rows - 8], NSMakeRect(284, NSMaxY(panel) - 34, 472, 22), SWFont(15, NSFontWeightRegular), SWSoft(), NSTextAlignmentCenter);
}

- (void)drawResult {
    [self middle:_fields[0] y:178 size:96 weight:NSFontWeightBold color:SWInk()];
    [self middle:_fields[1] y:308 size:24 weight:NSFontWeightSemibold color:SWInk()];
    [self middle:_fields[2] y:348 size:16 weight:NSFontWeightRegular color:SWSoft()];
    [self middle:_fields[3] y:378 size:16 weight:NSFontWeightMedium color:SWRed()];
}

- (void)drawRect:(NSRect)dirty {
    switch (_screen) {
        case SWWelcome: [self drawWelcome]; break;
        case SWScanning: [self middle:@"Looking through your folders…" y:326 size:30 weight:NSFontWeightSemibold color:SWInk()]; break;
        case SWPiles: [self drawPiles]; break;
        case SWDeck: [self drawDeck]; break;
        case SWSummary: [self drawSummary]; break;
        case SWResult: [self drawResult]; break;
    }
}

@end

// --- The glass itself: the desktop behind, blurred, under a wash of colour.

@interface SWWash : NSView
@end
@implementation SWWash
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirty {
    [SWRGB(0xC3A6E6, 0.42) setFill];
    NSRectFillUsingOperation(self.bounds, NSCompositingOperationSourceOver);
    const struct { CGFloat x, y, reach; uint32_t color; } glows[] = {
        {0.10, 0.10, 0.55, 0xFFD9A8}, {0.92, 0.06, 0.55, 0xF08AA0}, {0.08, 0.96, 0.60, 0x5C8BE6}, {0.94, 0.96, 0.58, 0x7ACBD6}};
    const NSSize size = self.bounds.size;
    for (int i = 0; i < 4; i++) {
        NSGradient *glow = [[NSGradient alloc] initWithStartingColor:SWRGB(glows[i].color, 0.8) endingColor:SWRGB(glows[i].color, 0)];
        const NSPoint middle = NSMakePoint(size.width * glows[i].x, size.height * glows[i].y);
        [glow drawFromCenter:middle radius:0 toCenter:middle radius:size.width * glows[i].reach options:0];
    }
}
@end

NSView *SWGlassWindow(SWView *root) {
    NSVisualEffectView *glass = [[NSVisualEffectView alloc] initWithFrame:root.frame];
    glass.material = NSVisualEffectMaterialUnderWindowBackground;
    glass.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    glass.state = NSVisualEffectStateActive;
    SWWash *wash = [[SWWash alloc] initWithFrame:root.frame];
    wash.wantsLayer = YES;
    [glass addSubview:wash];
    [glass addSubview:root];
    return glass;
}
