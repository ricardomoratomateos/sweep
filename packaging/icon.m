// Draws the icon: a print on the cutting mat, stamped TRASH.
#import <AppKit/AppKit.h>

static NSColor *rgb(uint32_t value) {
    return [NSColor colorWithSRGBRed:((value >> 16) & 255) / 255.0 green:((value >> 8) & 255) / 255.0 blue:(value & 255) / 255.0 alpha:1];
}

int main(int argc, const char **argv) {
    if (argc != 2) return 2;
    @autoreleasepool {
        NSBitmapImageRep *picture = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:1024 pixelsHigh:1024
            bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:picture]];
        NSBezierPath *mat = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(100, 100, 824, 824) xRadius:184 yRadius:184];
        [rgb(0x11766A) setFill];
        [mat fill];
        [mat addClip];
        [[NSColor colorWithWhite:1 alpha:0.16] setFill];
        for (int at = 180; at < 924; at += 112) {
            NSRectFillUsingOperation(NSMakeRect(at, 100, 6, 824), NSCompositingOperationSourceOver);
            NSRectFillUsingOperation(NSMakeRect(100, at, 824, 6), NSCompositingOperationSourceOver);
        }
        NSAffineTransform *turn = [NSAffineTransform transform];
        [turn translateXBy:512 yBy:512];
        [turn rotateByDegrees:10];
        [turn concat];
        NSShadow *shadow = [NSShadow new];
        shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.35];
        shadow.shadowBlurRadius = 50;
        shadow.shadowOffset = NSMakeSize(0, -24);
        [NSGraphicsContext saveGraphicsState];
        [shadow set];
        [rgb(0xFDFDFB) setFill];
        NSRectFill(NSMakeRect(-230, -290, 460, 580));
        [NSGraphicsContext restoreGraphicsState];
        [rgb(0xFFD23F) setFill];
        NSRectFill(NSMakeRect(-180, -60, 360, 300));
        [rgb(0xF2D98D) setFill];
        NSRectFill(NSMakeRect(-110, 260, 220, 66));
        NSBezierPath *stamp = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(-270, -220, 540, 200) xRadius:30 yRadius:30];
        [rgb(0xFDFDFB) setFill];
        [stamp fill];
        [rgb(0xEE4B3A) setStroke];
        stamp.lineWidth = 26;
        [stamp stroke];
        NSDictionary *style = @{NSFontAttributeName : [NSFont fontWithName:@"AvenirNextCondensed-Heavy" size:160], NSForegroundColorAttributeName : rgb(0xEE4B3A)};
        const NSSize size = [@"TRASH" sizeWithAttributes:style];
        [@"TRASH" drawAtPoint:NSMakePoint(-size.width / 2, -120 - size.height / 2) withAttributes:style];
        [[picture representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(argv[1]) atomically:YES];
    }
    return 0;
}
