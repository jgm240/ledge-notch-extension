// The system Now Playing feed (the system media controls), for Ledge.
//
// Since macOS 15.4 only Apple's own processes may read it, so this library is loaded into /usr/bin/perl
// (see nowplaying.pl). It relies on the private MediaRemote framework and a future macOS may close it.
//
// Out: one JSON object per line, once a second.  In: toggle | next | previous | seek <seconds>.
// It exits when stdin closes, i.e. when Ledge quits.
#import <Foundation/Foundation.h>
#import <dlfcn.h>

typedef void (*GetInfo)(dispatch_queue_t, void (^)(NSDictionary *));
typedef void (*GetPlaying)(dispatch_queue_t, void (^)(Boolean));
typedef Boolean (*SendCommand)(int, NSDictionary *);
typedef void (*SetElapsed)(double);

static GetInfo getInfo;
static GetPlaying getPlaying;
static SendCommand sendCommand;
static SetElapsed setElapsed;
static NSString *artworkSent;

static NSString *text(id object, NSString *key) {
    if (![object respondsToSelector:NSSelectorFromString(key)]) return nil;
    id value = [object valueForKey:key];
    return [value isKindOfClass:NSString.class] ? value : nil;
}

static void emit(NSDictionary *message) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:message options:0 error:nil];
    if (!data) return;
    fwrite(data.bytes, 1, data.length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
}

static void poll(void) {
    getInfo(dispatch_get_main_queue(), ^(NSDictionary *info) {
        getPlaying(dispatch_get_main_queue(), ^(Boolean playing) {
            NSString *title = info[@"kMRMediaRemoteNowPlayingInfoTitle"];
            if (!title.length) { artworkSent = nil; emit(@{}); return; }

            id request = NSClassFromString(@"MRNowPlayingRequest");
            id client = [[request valueForKey:@"localNowPlayingPlayerPath"] valueForKey:@"client"];
            NSString *bundle = text(client, @"parentApplicationBundleIdentifier") ?: text(client, @"bundleIdentifier");

            double elapsed = [info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"] doubleValue];
            NSDate *stamp = info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
            double rate = [info[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"] doubleValue];
            if (playing && stamp) elapsed += -stamp.timeIntervalSinceNow * (rate > 0 ? rate : 1);

            NSMutableDictionary *message = [@{
                @"title": title,
                @"artist": info[@"kMRMediaRemoteNowPlayingInfoArtist"] ?: @"",
                @"app": bundle ?: @"",
                @"playing": playing ? @YES : @NO,
                @"elapsed": @(elapsed),
                @"duration": @([info[@"kMRMediaRemoteNowPlayingInfoDuration"] doubleValue]),
            } mutableCopy];

            // Covers are large, so each is sent once, when it first appears or changes.
            NSData *artwork = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
            if (artwork.length) {
                NSString *key = [NSString stringWithFormat:@"%@|%lu|%lu", title, artwork.length, artwork.hash];
                if (![key isEqualToString:artworkSent]) {
                    artworkSent = key;
                    message[@"artwork"] = [artwork base64EncodedStringWithOptions:0];
                }
            }
            emit(message);
        });
    });
}

static void command(NSString *line) {
    if ([line isEqualToString:@"toggle"]) sendCommand(2, nil);
    else if ([line isEqualToString:@"next"]) sendCommand(4, nil);
    else if ([line isEqualToString:@"previous"]) sendCommand(5, nil);
    else if ([line hasPrefix:@"seek "]) setElapsed([line substringFromIndex:5].doubleValue);
}

void ledge_run(void) {
    void *remote = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    getInfo = (GetInfo)dlsym(remote, "MRMediaRemoteGetNowPlayingInfo");
    getPlaying = (GetPlaying)dlsym(remote, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    sendCommand = (SendCommand)dlsym(remote, "MRMediaRemoteSendCommand");
    setElapsed = (SetElapsed)dlsym(remote, "MRMediaRemoteSetElapsedTime");
    if (!getInfo || !getPlaying || !sendCommand || !setElapsed) exit(2);

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        char buffer[128];
        while (fgets(buffer, sizeof buffer, stdin)) {
            NSString *line = [@(buffer) stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet];
            dispatch_async(dispatch_get_main_queue(), ^{
                command(line);
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), dispatch_get_main_queue(), ^{ poll(); });
            });
        }
        exit(0);
    });

    static dispatch_source_t timer;
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, NSEC_PER_SEC, NSEC_PER_SEC / 4);
    dispatch_source_set_event_handler(timer, ^{ @autoreleasepool { poll(); } });
    dispatch_resume(timer);
    CFRunLoopRun();
}
