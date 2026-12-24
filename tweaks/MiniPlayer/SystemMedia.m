#import "MiniPlayer.h"

// macOS only tells its own processes what other apps are playing, so osascript, which is one, reads it and prints each
// change as a line of JSON. It quits when Dia does.
static NSString *const DPReader =
    @"ObjC.import('Foundation'); ObjC.import('unistd');\n"
    @"$.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework/').load;\n"
    @"const cls = name => $.NSClassFromString(name), has = o => o && !(o.isNil && o.isNil());\n"
    @"const text = o => has(o) ? String(ObjC.unwrap(o)) : null, number = o => has(o) ? Number(ObjC.unwrap(o)) : 0;\n"
    @"const config = cls('MRNowPlayingControllerConfiguration').alloc.initWithDestination(cls('MRDestination').localDestination);\n"
    @"const queue = cls('MRPlaybackQueueRequest').defaultPlaybackQueueRequest;\n"
    @"queue.setArtworkWidth(200); queue.setArtworkHeight(200);\n"
    @"config.setPlaybackQueueRequest(queue); config.setRequestPlaybackQueue(true); config.setRequestPlaybackState(true); config.setRequestClientProperties(true);\n"
    @"const controller = cls('MRNowPlayingController').alloc.initWithConfiguration(config);\n"
    @"controller.beginLoadingUpdates;\n"
    @"const out = $.NSFileHandle.fileHandleWithStandardOutput;\n"
    @"const print = line => out.writeData($(line + '\\n').dataUsingEncoding($.NSUTF8StringEncoding));\n"
    @"const read = () => {\n"
    @"  const response = controller.response, items = has(response) && has(response.playbackQueue) ? response.playbackQueue.contentItems : null;\n"
    @"  if (!has(items) || !items.count) return null;\n"
    @"  const item = items.objectAtIndex(0), info = item.nowPlayingInfo, get = key => info.objectForKey('kMRMediaRemoteNowPlayingInfo' + key);\n"
    @"  const path = cls('MRNowPlayingRequest').localNowPlayingPlayerPath, client = has(path) ? path.client : null;\n"
    @"  const stamp = get('Timestamp');\n"
    @"  return { title: text(get('Title')), artist: text(get('Artist')), elapsed: number(get('ElapsedTime')), duration: number(get('Duration')), rate: number(get('PlaybackRate')),\n"
    @"    stamp: has(stamp) ? Number(stamp.timeIntervalSince1970) : 0, playing: !!cls('MRNowPlayingRequest').localIsPlaying,\n"
    @"    app: has(client) ? text(client.bundleIdentifier) : null, parent: has(client) ? text(client.parentApplicationBundleIdentifier) : null,\n"
    @"    image: has(item.artwork) && has(item.artwork.imageData) ? item.artwork.imageData : null };\n"
    @"};\n"
    @"const parent = $.getppid(); let last = '', lastArt = '';\n"
    @"while ($.getppid() === parent) {\n"
    @"  $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.4));\n"
    @"  let state = null; try { state = read(); } catch (e) { continue; }\n"
    @"  const image = state && state.image; if (state) delete state.image;\n"
    @"  const art = image ? image.length + ':' + image.hash : '', now = JSON.stringify(state) + art;\n"
    @"  if (now === last) continue;\n"
    @"  last = now;\n"
    @"  if (state) { state.art = art; if (art !== lastArt) state.data = image ? text(image.base64EncodedStringWithOptions(0)) : null; lastArt = art; }\n"
    @"  print(JSON.stringify(state));\n"
    @"}\n";

enum { DPRemotePlay = 0, DPRemotePause = 1, DPRemoteNext = 4, DPRemotePrevious = 5, DPRemoteSeek = 24 };

// A command sent from Dia can reach Dia's own tabs instead, so osascript sends it to the one app.
static NSString *const DPSender =
    @"ObjC.import('Foundation');\n"
    @"function run([command, app, position]) {\n"
    @"  $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework/').load;\n"
    @"  const cls = name => $.NSClassFromString(name), Request = cls('MRNowPlayingRequest'), current = Request.localNowPlayingPlayerPath;\n"
    @"  const same = !current.isNil() && !current.client.isNil() && ObjC.unwrap(current.client.bundleIdentifier) === app;\n"
    @"  const path = same ? current : cls('MRPlayerPath').alloc.initWithOriginClientPlayer(cls('MROrigin').localOrigin, cls('MRClient').alloc.initWithBundleIdentifier(app), $());\n"
    @"  const options = position === undefined ? $() : $({ kMRMediaRemoteOptionPlaybackPosition: Number(position) });\n"
    @"  Request.alloc.initWithPlayerPath(path).sendCommandOptionsQueueCompletion(Number(command), options, $(), $());\n"
    @"  $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.3));\n"
    @"}\n";

static NSTask *DPScript(NSString *source, NSArray<NSString *> *arguments) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/osascript"];
    task.arguments = [@[ @"-l", @"JavaScript", @"-e", source ] arrayByAddingObjectsFromArray:arguments];
    task.standardInput = task.standardOutput = task.standardError = NSFileHandle.fileHandleWithNullDevice;
    return task;
}

@interface DPAppMedia : DPMedia
@property (nonatomic, copy) NSString *app, *client;  // The app to show, and the process playing for it, which can differ.
@end

@implementation DPAppMedia

- (NSURL *)appURL {
    if (!self.app) return nil;
    NSURL *running = [NSRunningApplication runningApplicationsWithBundleIdentifier:self.app].firstObject.bundleURL;
    return running ?: [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:self.app];
}
- (NSString *)sourceName { return self.appURL.lastPathComponent.stringByDeletingPathExtension; }

- (void)send:(int)command to:(NSString *)position {
    NSMutableArray *arguments = [NSMutableArray arrayWithObjects:@(command).stringValue, self.client, nil];
    if (position) [arguments addObject:position];
    [DPScript(DPSender, arguments) launchAndReturnError:NULL];
}

- (void)playPause { [self send:self.playing ? DPRemotePause : DPRemotePlay to:nil]; }
- (void)pause { [self send:DPRemotePause to:nil]; }
- (void)skipBack { [self send:DPRemotePrevious to:nil]; }
- (void)skipForward { [self send:DPRemoteNext to:nil]; }
- (void)seekTo:(double)seconds { [self send:DPRemoteSeek to:[NSString stringWithFormat:@"%.2f", seconds]]; }

- (NSString *)revealTitle { return self.sourceName ? [@"Open " stringByAppendingString:self.sourceName] : @"Open App"; }

- (void)reveal {
    NSURL *url = self.appURL;
    if (url) [NSWorkspace.sharedWorkspace openApplicationAtURL:url configuration:NSWorkspaceOpenConfiguration.configuration completionHandler:nil];
}

@end

static DPAppMedia *DPApp;
static NSTask *DPTask;
static NSMutableData *DPPending;
static NSUInteger DPFailures;
static BOOL DPSystemWanted;

static NSString *DPString(id value) { return [value isKindOfClass:NSString.class] && [value length] ? value : nil; }

static void DPTakeSystemMedia(NSDictionary *state) {
    NSString *app = DPString(state[@"parent"]) ?: DPString(state[@"app"]);
    // Dia's own pages are followed directly.
    if (!DPString(state[@"title"]) || !app || [app hasPrefix:NSBundle.mainBundle.bundleIdentifier]) app = nil;
    if (!app) {
        if (DPApp) DPApp = nil, DPMediaChanged();
        return;
    }
    if (![DPApp.app isEqual:app]) {
        DPApp = [DPAppMedia new];
        DPApp.app = app;
        NSURL *url = DPApp.appURL;
        DPApp.icon = url ? [NSWorkspace.sharedWorkspace iconForFile:url.path] : nil;
        DPApp.canSkipBack = DPApp.canSkipForward = YES;
    }
    DPApp.client = DPString(state[@"app"]) ?: app;
    [DPApp startedPlaying:[state[@"playing"] boolValue]];
    DPApp.title = DPString(state[@"title"]);
    DPApp.artist = DPString(state[@"artist"]);
    DPApp.duration = MAX([state[@"duration"] doubleValue], 0);
    DPApp.canSeek = DPApp.duration > 0;
    DPApp.rate = [state[@"rate"] doubleValue] ?: 1;
    double stamp = [state[@"stamp"] doubleValue], age = stamp > 0 && DPApp.playing ? MAX(NSDate.date.timeIntervalSince1970 - stamp, 0) : 0;
    DPApp.elapsed = [state[@"elapsed"] doubleValue] + age * DPApp.rate;
    DPApp.sampledAt = CACurrentMediaTime();
    if (state[@"data"]) {
        NSString *encoded = DPString(state[@"data"]);
        NSData *data = encoded ? [[NSData alloc] initWithBase64EncodedString:encoded options:0] : nil;
        DPApp.artwork = data ? [[NSImage alloc] initWithData:data] : nil;
    }
    DPMediaChanged();
}

static void DPReadLines(NSData *data) {
    [DPPending appendData:data];
    for (;;) {
        NSRange line = [DPPending rangeOfData:[NSData dataWithBytes:"\n" length:1] options:0 range:NSMakeRange(0, DPPending.length)];
        if (line.location == NSNotFound) return;
        id state = [NSJSONSerialization JSONObjectWithData:[DPPending subdataWithRange:NSMakeRange(0, line.location)] options:NSJSONReadingFragmentsAllowed error:NULL];
        [DPPending replaceBytesInRange:NSMakeRange(0, NSMaxRange(line)) withBytes:NULL length:0];
        DPFailures = 0;
        DPTakeSystemMedia([state isKindOfClass:NSDictionary.class] ? state : nil);
    }
}

static void DPStartReader(void) {
    NSTask *task = DPScript(DPReader, @[]);
    NSPipe *output = [NSPipe pipe];
    task.standardOutput = output;
    output.fileHandleForReading.readabilityHandler = ^(NSFileHandle *handle) {
        NSData *data = handle.availableData;
        if (!data.length) return (void)(handle.readabilityHandler = nil);
        dispatch_async(dispatch_get_main_queue(), ^{ if (DPTask == task) DPReadLines(data); });
    };
    task.terminationHandler = ^(NSTask *ended) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (DPTask != ended) return;
            DPTask = nil;
            if (DPApp) DPApp = nil, DPMediaChanged();
            if (++DPFailures > 3) return (void)NSLog(@"DiaPatches: Mini Player can't read what other apps are playing");
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ if (!DPTask && DPSystemWanted) DPStartReader(); });
        });
    };
    DPPending = [NSMutableData new];
    if ([task launchAndReturnError:NULL]) DPTask = task;
}

void DPSyncSystemMedia(BOOL on) {
    DPSystemWanted = on;
    if (on == (DPTask != nil)) return;
    if (on) {
        DPFailures = 0;
        return DPStartReader();
    }
    NSTask *task = DPTask;
    DPTask = nil;
    DPApp = nil;
    [task terminate];
}

DPMedia *DPSystemMedia(void) { return DPApp; }

NSString *DPSystemMediaProblem(void) { return DPSystemWanted && !DPTask ? @"macOS isn’t sharing what other apps are playing" : nil; }
