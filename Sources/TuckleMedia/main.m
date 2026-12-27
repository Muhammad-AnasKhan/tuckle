// Bridges macOS's private MediaRemote framework to Tuckle over stdin/stdout.
//
// Since macOS 15.4 only processes whose identifier starts with "com.apple." can read now-playing
// data, so install.sh signs this binary that way. It is a separate process so that nothing else in
// Tuckle depends on a private API.
//
// stdout: one JSON object per change; {} means nothing is playing.
// stdin:  one command per line: toggle, next or previous. Exits when stdin closes.
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <dlfcn.h>

typedef void (*RegisterFn)(dispatch_queue_t);
typedef void (*GetInfoFn)(dispatch_queue_t, void (^)(CFDictionaryRef));
typedef void (*GetPlayingFn)(dispatch_queue_t, void (^)(Boolean));
typedef Boolean (*SendCommandFn)(int, CFDictionaryRef);

static GetInfoFn getInfo;
static GetPlayingFn getPlaying;
static BOOL emitPending = NO;

/// Players send artwork of any size, so shrink it to what the notch needs.
static NSString *thumbnail(NSData *data) {
    if (![data isKindOfClass:NSData.class]) return nil;
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!source) return nil;
    NSDictionary *options = @{
        (id)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize : @128,
    };
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!image) return nil;
    NSMutableData *png = [NSMutableData data];
    CGImageDestinationRef destination =
        CGImageDestinationCreateWithData((__bridge CFMutableDataRef)png, CFSTR("public.png"), 1, NULL);
    CGImageDestinationAddImage(destination, image, NULL);
    BOOL ok = CGImageDestinationFinalize(destination);
    CFRelease(destination);
    CGImageRelease(image);
    return ok ? [png base64EncodedStringWithOptions:0] : nil;
}

static void emit(NSDictionary *info, BOOL playing) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    NSString *title = info[@"kMRMediaRemoteNowPlayingInfoTitle"];
    if (title.length) {
        out[@"title"] = title;
        out[@"playing"] = @(playing);
        out[@"artist"] = info[@"kMRMediaRemoteNowPlayingInfoArtist"];
        out[@"artwork"] = thumbnail(info[@"kMRMediaRemoteNowPlayingInfoArtworkData"]);
        NSNumber *duration = info[@"kMRMediaRemoteNowPlayingInfoDuration"];
        NSNumber *elapsed = info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"];
        NSDate *timestamp = info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
        // Live streams report an infinite duration, which JSON can't hold.
        if (duration && isfinite(duration.doubleValue) && duration.doubleValue > 0) out[@"duration"] = duration;
        if (elapsed && isfinite(elapsed.doubleValue) && timestamp) {
            out[@"elapsed"] = elapsed;
            out[@"elapsedAt"] = @(timestamp.timeIntervalSince1970);
        }
    }
    NSMutableData *line = [[NSJSONSerialization dataWithJSONObject:out options:0 error:nil] mutableCopy];
    [line appendBytes:"\n" length:1];
    fwrite(line.bytes, 1, line.length, stdout);
    fflush(stdout);
}

/// A track change fires several notifications, so collapse them into one update.
static void scheduleEmit(void) {
    if (emitPending) return;
    emitPending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        emitPending = NO;
        getInfo(dispatch_get_main_queue(), ^(CFDictionaryRef raw) {
            NSDictionary *info = [(__bridge NSDictionary *)raw copy];
            getPlaying(dispatch_get_main_queue(), ^(Boolean playing) { emit(info, playing); });
        });
    });
}

int main(void) {
    @autoreleasepool {
        void *framework =
            dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
        RegisterFn registerForNotifications =
            framework ? dlsym(framework, "MRMediaRemoteRegisterForNowPlayingNotifications") : NULL;
        SendCommandFn sendCommand = framework ? dlsym(framework, "MRMediaRemoteSendCommand") : NULL;
        getInfo = framework ? dlsym(framework, "MRMediaRemoteGetNowPlayingInfo") : NULL;
        getPlaying = framework ? dlsym(framework, "MRMediaRemoteGetNowPlayingApplicationIsPlaying") : NULL;
        if (!registerForNotifications || !sendCommand || !getInfo || !getPlaying) {
            fprintf(stderr, "tuckle-media: MediaRemote is not available on this macOS version\n");
            return 78; // tells Tuckle not to retry
        }

        for (NSString *name in @[
                 @"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
                 @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
                 @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
             ]) {
            [NSNotificationCenter.defaultCenter addObserverForName:name
                                                            object:nil
                                                             queue:NSOperationQueue.mainQueue
                                                        usingBlock:^(NSNotification *note) { scheduleEmit(); }];
        }
        registerForNotifications(dispatch_get_main_queue());
        scheduleEmit();

        [NSThread detachNewThreadWithBlock:^{
            char line[32];
            while (fgets(line, sizeof line, stdin)) {
                line[strcspn(line, "\n")] = 0;
                int command = !strcmp(line, "toggle") ? 2 : !strcmp(line, "next") ? 4 : !strcmp(line, "previous") ? 5 : -1;
                if (command >= 0) dispatch_async(dispatch_get_main_queue(), ^{ sendCommand(command, NULL); });
            }
            // Give a command sent just before the pipe closed time to go out.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 200 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ exit(0); });
        }];
        [NSRunLoop.mainRunLoop run];
    }
    return 0;
}
