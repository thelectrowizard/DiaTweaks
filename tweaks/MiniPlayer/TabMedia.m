#import "MiniPlayer.h"
#import "Patches/CommandBar/Tabs.h"
#import <objc/message.h>

// Chromium's MediaSessionInfo::SessionState, MediaSessionAction and MediaAudioVideoState.
enum { DPSessionActive = 0, DPSessionDucking = 1, DPSessionPaused = 2, DPSessionInactive = 3 };
enum { DPActionPreviousTrack = 2, DPActionNextTrack = 3, DPActionSeekTo = 8 };
enum { DPAudioAndVideo = 2, DPVideoOnly = 3 };

@interface DPTabMedia : DPMedia
@property (nonatomic, weak) id page;
@property (nonatomic, copy) NSString *artworkSource;
@property (nonatomic) BOOL silenced, hasBeenInWindow;
@end

static NSMapTable<id, DPTabMedia *> *DPPageMedia;

// Null when the page has no video of its own to ask, such as one inside a frame.
#define DP_PICTURE "(document.pictureInPictureElement || (window.documentPictureInPicture && documentPictureInPicture.window) ? true : document.querySelector('video') ? false : null)"
static NSString *const DPPictureScript = @DP_PICTURE;

static BOOL DPSessionDo(id page, NSString *selector) {
    id session = DPValueForKey(page, @"mediaSession");
    SEL sel = NSSelectorFromString(selector);
    NSError *error = nil;
    return [session respondsToSelector:sel] && ((BOOL (*)(id, SEL, NSError **))objc_msgSend)(session, sel, &error);
}

static NSView *DPPageView(id page) {
    NSView *view = DPValueForKey(page, @"nativeView");
    return [view isKindOfClass:NSView.class] ? view : nil;
}

static BOOL DPSameText(id a, id b) { return a == b || [a isEqual:b]; }

@implementation DPTabMedia

- (NSString *)sourceName { return [DPValueForKey(self.page, @"url") host] ?: DPValueForKey(self.page, @"title"); }

- (void)playPause { DPSessionDo(self.page, self.playing ? @"pause:" : @"play:"); }
- (void)pause { DPSessionDo(self.page, @"pause:"); }

- (void)skipBack {
    if (!self.canSkipBack) return [self seekTo:0];
    DPSessionDo(self.page, @"playPreviousTrack:");
}

- (void)skipForward { DPSessionDo(self.page, @"playNextTrack:"); }

- (void)seekTo:(double)seconds {
    id session = DPValueForKey(self.page, @"mediaSession");
    SEL sel = NSSelectorFromString(@"seekTo:error:");
    NSError *error = nil;
    if ([session respondsToSelector:sel]) ((BOOL (*)(id, SEL, long long, NSError **))objc_msgSend)(session, sel, llround(seconds), &error);
}

- (BOOL)canMute { return YES; }
- (BOOL)muted { return self.silenced; }

// Mutes the page's own player: muting the tab would end its media session, and with it these controls.
- (void)toggleMute {
    id session = DPValueForKey(self.page, @"mediaSession");
    SEL sel = NSSelectorFromString(@"setMute:error:");
    NSError *error = nil;
    if (![session respondsToSelector:sel] || !((BOOL (*)(id, SEL, BOOL, NSError **))objc_msgSend)(session, sel, !self.silenced, &error)) return;
    self.silenced = !self.silenced;
    DPMediaChanged();
}

- (BOOL)canPictureInPicture {
    id session = DPValueForKey(self.page, @"mediaSession");
    SEL sel = NSSelectorFromString(@"getMediaContentTypes:");
    NSError *error = nil;
    if (![session respondsToSelector:sel]) return NO;
    NSIndexSet *types = ((id (*)(id, SEL, NSError **))objc_msgSend)(session, sel, &error);
    return [types isKindOfClass:NSIndexSet.class] && ([types containsIndex:DPAudioAndVideo] || [types containsIndex:DPVideoOnly]);
}

// Dia opens this on its own when you leave a playing video, so the page is asked first and the button closes it too.
- (void)togglePictureInPicture {
    SEL sel = NSSelectorFromString(@"executeJavascript:reason:completion:");
    if (![self.page respondsToSelector:sel]) return;
    BOOL assumed = self.inPictureInPicture;
    __weak DPTabMedia *weak = self;
    ((void (*)(id, SEL, NSString *, NSString *, void (^)(NSString *, BOOL)))objc_msgSend)(self.page, sel, DPPictureScript, @"Mini Player", ^(NSString *result, BOOL ok) {
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL inside = ok && [result isEqual:@"true"] ? YES : ok && [result isEqual:@"false"] ? NO : assumed;
            id session = DPValueForKey(weak.page, @"mediaSession");
            NSError *error = nil;
            SEL leave = NSSelectorFromString(@"exitPictureInPicture:error:");  // NO keeps it playing.
            BOOL done;
            if (!inside) done = DPSessionDo(weak.page, @"requestPictureInPicture:");
            else done = [session respondsToSelector:leave] && ((BOOL (*)(id, SEL, BOOL, NSError **))objc_msgSend)(session, leave, NO, &error);
            weak.inPictureInPicture = done ? !inside : inside;
            DPMediaChanged();
        });
    });
}

- (BOOL)shownIn:(NSWindow *)window {
    NSView *view = DPPageView(self.page);
    return view.window == window && !view.isHiddenOrHasHiddenAncestor;
}

- (NSString *)revealTitle { return @"Go to Tab"; }

// Pages don't say which tab they belong to, so it's the tab at the same address, preferring one with the same title.
- (void)reveal {
    NSString *address = [DPValueForKey(self.page, @"url") absoluteString], *title = DPValueForKey(self.page, @"title");
    if (!address) return;
    id found = nil, holder = nil;
    NSWindow *home = nil;
    BOOL titled = NO;
    // Front to back, then the ones that aren't on screen, such as minimized windows.
    for (NSWindow *window in [NSOrderedSet orderedSetWithArray:[NSApp.orderedWindows arrayByAddingObjectsFromArray:NSApp.windows]]) {
        id scriptWindow = !titled && DPIsKind(window, DPDiaWindow) ? DPScriptWindow(window) : nil;
        if (!scriptWindow) continue;
        NSArray *profiles = DPValueForKey(scriptWindow, @"appleScriptProfiles");
        for (id owner in [@[ scriptWindow ] arrayByAddingObjectsFromArray:[profiles isKindOfClass:NSArray.class] ? profiles : @[]])
            for (id tab in DPScriptTabs(owner)) {
                if (titled || ![[DPValueForKey(tab, @"URL") description] isEqual:address]) continue;
                titled = [[DPValueForKey(tab, @"title") description] isEqual:title];
                if (found && !titled) continue;
                found = tab, home = window, holder = owner == scriptWindow ? nil : owner;
            }
    }
    if (!found) return;
    if (home.miniaturized) [home deminiaturize:nil];
    [home makeKeyAndOrderFront:nil];
    DPFocusTab(holder);  // A profile takes the same message.
    DPFocusTab(found);
}

@end

static void DPLoadArtwork(DPTabMedia *media, NSString *source) {
    if (DPSameText(source, media.artworkSource)) return;
    media.artworkSource = source;
    media.artwork = nil;
    NSURL *url = source ? [NSURL URLWithString:source] : nil;
    if (![@[ @"http", @"https", @"data" ] containsObject:url.scheme.lowercaseString ?: @""]) return;
    static NSURLSession *session;  // No cookies and nothing on disk: only the picture the page already shows.
    if (!session) session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
    __weak DPTabMedia *weak = media;
    [[session dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSImage *image = data.length ? [[NSImage alloc] initWithData:data] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!image.isValid || ![weak.artworkSource isEqual:source]) return;
            weak.artwork = image;
            DPMediaChanged();
        });
    }] resume];
}

static NSString *DPText(id value) { return [value isKindOfClass:NSString.class] && [value length] ? value : nil; }

static void DPTakeMetadata(DPTabMedia *media, NSDictionary *metadata) {
    NSString *title = DPText(metadata[@"title"]) ?: DPText(DPValueForKey(media.page, @"title")), *artist = DPText(metadata[@"artist"]);
    BOOL silenced = [metadata[@"muted"] isKindOfClass:NSNumber.class] ? [metadata[@"muted"] boolValue] : media.silenced;
    BOOL inside = [metadata[@"pip"] isKindOfClass:NSNumber.class] ? [metadata[@"pip"] boolValue] : media.inPictureInPicture;
    BOOL changed = silenced != media.silenced || inside != media.inPictureInPicture || !DPSameText(title, media.title) || !DPSameText(artist, media.artist);
    media.title = title;
    media.artist = artist;
    media.silenced = silenced;
    media.inPictureInPicture = inside;
    DPLoadArtwork(media, DPText(metadata[@"artwork"]));
    if (changed) DPMediaChanged();
}

void DPRefreshTabMedia(DPMedia *any) {
    if (![any isKindOfClass:DPTabMedia.class]) return;
    DPTabMedia *media = (DPTabMedia *)any;
    id page = media.page;
    SEL sel = NSSelectorFromString(@"executeJavascript:reason:completion:");
    if (!media.title) media.title = DPText(DPValueForKey(page, @"title"));
    NSImage *icon = DPValueForKey(page, @"favicon");
    if ([icon isKindOfClass:NSImage.class]) media.icon = icon;
    if (![page respondsToSelector:sel]) return;
    NSString *const script =
        @"(() => { const m = navigator.mediaSession && navigator.mediaSession.metadata;"
        @" const on = [...document.querySelectorAll('audio, video')].filter(e => !e.paused);"
        @" const muted = on.length ? on.every(e => e.muted) : null, pip = " DP_PICTURE "; if (!m) return { muted, pip };"
        @" const size = a => parseInt((a.sizes || '').split('x')[0]) || 0;"
        @" const art = [...(m.artwork || [])].sort((a, b) => size(a) - size(b));"
        @" const pick = art.find(a => size(a) >= 96) || art[art.length - 1];"
        @" return { muted, pip, title: String(m.title || '').slice(0, 300), artist: String(m.artist || '').slice(0, 300), artwork: pick ? String(pick.src).slice(0, 200000) : null }; })()";
    __weak DPTabMedia *weak = media;
    ((void (*)(id, SEL, NSString *, NSString *, void (^)(NSString *, BOOL)))objc_msgSend)(page, sel, script, @"Mini Player", ^(NSString *result, BOOL ok) {
        id value = ok && [result isKindOfClass:NSString.class] ? [NSJSONSerialization JSONObjectWithData:[result dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (weak.page) DPTakeMetadata(weak, [value isKindOfClass:NSDictionary.class] ? value : @{});
        });
    });
}

static void DPReadPosition(DPTabMedia *media, id position) {
    double duration = [DPValueForKey(position, @"duration") doubleValue], elapsed = [DPValueForKey(position, @"currentTime") doubleValue];
    media.duration = isfinite(duration) && duration > 0 && duration < 1e7 ? duration : 0;
    media.elapsed = isfinite(elapsed) ? elapsed : 0;
    media.rate = [DPValueForKey(position, @"playbackRate") doubleValue] ?: 1;
    media.sampledAt = CACurrentMediaTime();
}

static void DPPage_mediaState(id self, SEL _cmd, id page, NSUInteger state) {
    DPCallOriginal(DPPage_mediaState, self, page, state);
    if (!page) return;
    DPTabMedia *media = [DPPageMedia objectForKey:page];
    if (state == DPSessionInactive) {
        if (!media) return;
        [DPPageMedia removeObjectForKey:page];
        return DPMediaChanged();
    }
    if (!media) {
        media = [DPTabMedia new];
        media.page = page;
        media.rate = 1;
        [DPPageMedia setObject:media forKey:page];
    }
    [media startedPlaying:state != DPSessionPaused];
    if (DPMiniPlayer.on) DPRefreshTabMedia(media);
    DPMediaChanged();
}

static void DPPage_mediaPosition(id self, SEL _cmd, id page, id position) {
    DPCallOriginal(DPPage_mediaPosition, self, page, position);
    DPTabMedia *media = page ? [DPPageMedia objectForKey:page] : nil;
    if (!media) return;
    double before = media.elapsed;
    DPReadPosition(media, position);
    // A track that starts over has usually changed.
    if (DPMiniPlayer.on && media.elapsed < before && media.elapsed < 2) DPRefreshTabMedia(media);
    DPMediaChanged();
}

static char DPActionsKey;

static void DPTakeActions(id page, DPTabMedia *media) {
    NSIndexSet *actions = DPGet(page, &DPActionsKey);
    media.canSkipBack = [actions containsIndex:DPActionPreviousTrack];
    media.canSkipForward = [actions containsIndex:DPActionNextTrack];
    media.canSeek = [actions containsIndex:DPActionSeekTo];
}

static void DPPage_mediaActions(id self, SEL _cmd, id page, id actions) {
    DPCallOriginal(DPPage_mediaActions, self, page, actions);
    if (!page) return;
    DPSet(page, &DPActionsKey, [actions isKindOfClass:NSIndexSet.class] ? [actions copy] : nil);
    if ([DPPageMedia objectForKey:page]) DPMediaChanged();
}

// Dia keeps a closed page for a while, to reopen it.
static void DPPage_didClose(id self, SEL _cmd, id page, id session) {
    DPCallOriginal(DPPage_didClose, self, page, session);
    if (!page || ![DPPageMedia objectForKey:page]) return;
    [DPPageMedia removeObjectForKey:page];
    DPMediaChanged();
}

// Dia hands every page's media session one delegate, a Swift class only known once the first is set.
static void DPSession_setDelegate(id self, SEL _cmd, id delegate) {
    static Class hooked;
    if (delegate && !hooked) {
        hooked = [delegate class];
        DPHookClass(hooked, NSSelectorFromString(@"webContents:didChangeMediaSessionState:"), (IMP)DPPage_mediaState);
        DPHookClass(hooked, NSSelectorFromString(@"webContents:didChangeMediaPosition:"), (IMP)DPPage_mediaPosition);
        DPHookClass(hooked, NSSelectorFromString(@"webContents:didChangeAvailableMediaActions:"), (IMP)DPPage_mediaActions);
        DPHookClass(hooked, NSSelectorFromString(@"webContents:didCloseWithSessionID:"), (IMP)DPPage_didClose);
    }
    DPCallOriginal(DPSession_setDelegate, self, delegate);
}

NSArray<DPMedia *> *DPTabMediaList(void) {
    NSMutableArray *list = [NSMutableArray new];
    for (id page in DPPageMedia.keyEnumerator.allObjects) {
        DPTabMedia *media = [DPPageMedia objectForKey:page];
        // Dia loads pages you had open earlier out of sight, and one that starts playing has no tab to control.
        if (!media.hasBeenInWindow) media.hasBeenInWindow = DPPageView(page).window != nil;
        if (!media.hasBeenInWindow) continue;
        DPTakeActions(page, media);
        [list addObject:media];
    }
    return list;
}

void DPInstallTabMedia(void) {
    DPPageMedia = [NSMapTable weakToStrongObjectsMapTable];
    DPHook(DPDiaMediaSession, NSSelectorFromString(@"setDelegate:"), (IMP)DPSession_setDelegate);
}
