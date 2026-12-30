// Draws made-up screenshots and photos to try Sweep on: fixtures OUTPUT.png WIDTH HEIGHT SEED
#import <AppKit/AppKit.h>

int main(int argc, const char **argv) {
    if (argc != 5) return 2;
    @autoreleasepool {
        const int width = atoi(argv[2]), height = atoi(argv[3]), seed = atoi(argv[4]);
        NSBitmapImageRep *picture = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:width pixelsHigh:height
            bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:picture]];
        [[NSColor colorWithHue:(seed * 37 % 100) / 100.0 saturation:0.55 brightness:0.9 alpha:1] setFill];
        NSRectFill(NSMakeRect(0, 0, width, height));
        [[NSColor whiteColor] setFill];
        NSRectFill(NSMakeRect(width * 0.08, height * 0.1, width * 0.84, height * 0.72));
        for (int i = 0; i < 7; i++) {
            [[NSColor colorWithHue:((seed * 37 + i * 9) % 100) / 100.0 saturation:0.5 brightness:0.75 alpha:1] setFill];
            NSRectFill(NSMakeRect(width * 0.14, height * (0.18 + i * 0.085), width * (0.25 + ((seed + i * 5) % 9) * 0.055), height * 0.035));
        }
        [[picture representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(argv[1]) atomically:YES];
    }
    return 0;
}
