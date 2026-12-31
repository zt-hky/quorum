// A Retina display that exists only while this runs, for machines without one: the pictures CI takes are then as sharp as on a MacBook.
// CGVirtualDisplay is not public; it is only used here, never in the app.
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(NSUInteger)width height:(NSUInteger)height refreshRate:(double)rate;
@end
@interface CGVirtualDisplaySettings : NSObject
@property(nonatomic) unsigned int hiDPI;
@property(retain, nonatomic) NSArray<CGVirtualDisplayMode *> *modes;
@end
@interface CGVirtualDisplayDescriptor : NSObject
@property(retain, nonatomic) dispatch_queue_t queue;
@property(retain, nonatomic) NSString *name;
@property(nonatomic) unsigned int maxPixelsWide, maxPixelsHigh, productID, vendorID, serialNum;
@property(nonatomic) CGSize sizeInMillimeters;
@end
@interface CGVirtualDisplay : NSObject
@property(readonly, nonatomic) unsigned int displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

int main(void) {
    @autoreleasepool {
        CGVirtualDisplayDescriptor *descriptor = [CGVirtualDisplayDescriptor new];
        descriptor.queue = dispatch_get_main_queue();
        descriptor.name = @"Retina";
        descriptor.maxPixelsWide = 3840;
        descriptor.maxPixelsHigh = 2400;
        descriptor.sizeInMillimeters = CGSizeMake(345, 216);
        descriptor.productID = 0x1234;
        descriptor.vendorID = 0x3456;
        descriptor.serialNum = 1;
        CGVirtualDisplay *display = [[CGVirtualDisplay alloc] initWithDescriptor:descriptor];
        CGVirtualDisplaySettings *settings = [CGVirtualDisplaySettings new];
        settings.hiDPI = 1;
        settings.modes = @[[[CGVirtualDisplayMode alloc] initWithWidth:1920 height:1200 refreshRate:60]];
        if (!display || ![display applySettings:settings]) return fprintf(stderr, "no virtual display\n"), 1;
        [NSThread sleepForTimeInterval:2];

        // Windows open on the display at the origin.
        CGDirectDisplayID all[8];
        uint32_t count = 0;
        CGGetActiveDisplayList(8, all, &count);
        CGDisplayConfigRef change;
        CGBeginDisplayConfiguration(&change);
        CGConfigureDisplayOrigin(change, display.displayID, 0, 0);
        for (uint32_t i = 0; i < count; i++) if (all[i] != display.displayID) CGConfigureDisplayOrigin(change, all[i], 1920, 0);
        CGError error = CGCompleteDisplayConfiguration(change, kCGConfigureForSession);
        [NSThread sleepForTimeInterval:2];
        CGDisplayModeRef mode = CGDisplayCopyDisplayMode(display.displayID);
        printf("display %u, main %u, %zu points, %zu pixels, error %d\n", display.displayID, CGMainDisplayID(), CGDisplayModeGetWidth(mode), CGDisplayModeGetPixelWidth(mode), error);
        fflush(stdout);
        dispatch_main();
    }
}
