// Draws the icon: a glass card leaving a pile, on the colours of the window.
#import <AppKit/AppKit.h>

static NSColor *rgb(uint32_t value, CGFloat alpha) {
    return [NSColor colorWithSRGBRed:((value >> 16) & 255) / 255.0 green:((value >> 8) & 255) / 255.0 blue:(value & 255) / 255.0 alpha:alpha];
}

static void card(CGFloat x, CGFloat y, CGFloat degrees, CGFloat alpha) {
    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform *turn = [NSAffineTransform transform];
    [turn translateXBy:x yBy:y];
    [turn rotateByDegrees:degrees];
    [turn concat];
    NSShadow *shadow = [NSShadow new];
    shadow.shadowColor = rgb(0x28195A, 0.35);
    shadow.shadowBlurRadius = 50;
    shadow.shadowOffset = NSMakeSize(0, -24);
    [NSGraphicsContext saveGraphicsState];
    [shadow set];
    [rgb(0xFFFFFF, alpha) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(-250, -200, 500, 400) xRadius:72 yRadius:72] fill];
    [NSGraphicsContext restoreGraphicsState];
    [NSGraphicsContext restoreGraphicsState];
}

int main(int argc, const char **argv) {
    if (argc != 2) return 2;
    @autoreleasepool {
        NSBitmapImageRep *picture = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:1024 pixelsHigh:1024
            bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:picture]];
        NSBezierPath *shape = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(100, 100, 824, 824) xRadius:184 yRadius:184];
        [shape addClip];
        [rgb(0xC3A6E6, 1) setFill];
        NSRectFill(NSMakeRect(100, 100, 824, 824));
        const struct { CGFloat x, y; uint32_t color; } glows[] = {{160, 880, 0xFFD9A8}, {900, 900, 0xF08AA0}, {150, 130, 0x5C8BE6}, {900, 140, 0x7ACBD6}};
        for (int i = 0; i < 4; i++) {
            NSGradient *glow = [[NSGradient alloc] initWithStartingColor:rgb(glows[i].color, 1) endingColor:rgb(glows[i].color, 0)];
            [glow drawFromCenter:NSMakePoint(glows[i].x, glows[i].y) radius:0 toCenter:NSMakePoint(glows[i].x, glows[i].y) radius:560 options:0];
        }
        card(560, 540, 0, 0.45);
        card(470, 480, 12, 0.96);
        NSImageSymbolConfiguration *look = [[NSImageSymbolConfiguration configurationWithPointSize:190 weight:NSFontWeightSemibold]
            configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithHierarchicalColor:rgb(0xC01736, 1)]];
        NSImage *bin = [[NSImage imageWithSystemSymbolName:@"trash" accessibilityDescription:nil] imageWithSymbolConfiguration:look];
        NSAffineTransform *turn = [NSAffineTransform transform];
        [turn translateXBy:470 yBy:480];
        [turn rotateByDegrees:12];
        [turn concat];
        [bin drawInRect:NSMakeRect(-bin.size.width / 2, -bin.size.height / 2, bin.size.width, bin.size.height)];
        [[picture representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(argv[1]) atomically:YES];
    }
    return 0;
}
