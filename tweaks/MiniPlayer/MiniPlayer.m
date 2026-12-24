#import "MiniPlayer.h"

static const CGFloat DPPlayerInset = 6, DPPlayerGap = 6;
static const CGFloat DPStripPlayerWidth = 196, DPStripTop = 5, DPStripMinimum = 600;  // A narrower window keeps its tabs instead.
static NSHashTable<NSViewController *> *DPHosts;
static NSTimer *DPMetadataTimer;
static BOOL DPChangePending;
static char DPCardKey, DPShrunkKey, DPKeptKey, DPHostedKey;

static BOOL DPFollowsSystem(void) { return [DPChoice(&DPMiniPlayer) isEqual:@"system"]; }

static NSArray<DPMedia *> *DPAllMedia(void) {
    if (!DPMiniPlayer.on) return @[];
    NSMutableArray<DPMedia *> *all = [DPTabMediaList() mutableCopy];
    DPMedia *system = DPFollowsSystem() ? DPSystemMedia() : nil;
    if (system) [all addObject:system];
    return [all sortedArrayUsingComparator:^NSComparisonResult(DPMedia *a, DPMedia *b) {
        if (a.playing != b.playing) return a.playing ? NSOrderedAscending : NSOrderedDescending;
        return a.startedAt > b.startedAt ? NSOrderedAscending : a.startedAt < b.startedAt ? NSOrderedDescending : NSOrderedSame;
    }];
}

// Paused media stays only where the player was already showing it, so a video paused in its own tab doesn't linger.
static DPMedia *DPMediaFor(NSWindow *window, DPMedia *showing) {
    for (DPMedia *media in DPAllMedia()) {
        if (media.playing) DPSet(media, &DPKeptKey, nil);
        else if (media == showing) DPSet(media, &DPKeptKey, @YES);
        if (media.dismissed || !(media.playing || DPGet(media, &DPKeptKey)) || [media shownIn:window]) continue;
        return media;
    }
    return nil;
}

static BOOL DPNear(CGFloat a, CGFloat b) { return fabs(a - b) < 0.5; }

static CGFloat DPSidebarBottom(NSView *sidebar) {
    NSView *footer = DPSubview(sidebar, DPDiaSidebarFooter);
    if (!footer) return NSMaxY(sidebar.bounds);
    return footer.hidden ? NSMaxY(footer.frame) : NSMinY(footer.frame);
}

// The tab list gives up the collapsed player's height, so the last tabs stay reachable. Expanding covers the list instead.
static void DPMakeRoom(NSView *sidebar, CGFloat bottom, CGFloat room) {
    NSMapTable<NSView *, NSNumber *> *shrunk = DPGet(sidebar, &DPShrunkKey);
    if (!room && !shrunk.count) return;
    if (!shrunk) DPSet(sidebar, &DPShrunkKey, shrunk = [NSMapTable weakToStrongObjectsMapTable]);
    for (NSView *sub in sidebar.subviews) {
        if (sub == DPGet(sidebar, &DPCardKey) || DPIsKind(sub, DPDiaSidebarFooter) || DPIsKind(sub, DPDiaSidebarHeader)) continue;
        NSNumber *taken = [shrunk objectForKey:sub];
        BOOL full = DPNear(NSMaxY(sub.frame), bottom), ours = taken && DPNear(NSMaxY(sub.frame), bottom - taken.doubleValue);
        if (!full && !ours) continue;
        if (room) [shrunk setObject:@(room) forKey:sub];
        else [shrunk removeObjectForKey:sub];
        CGFloat height = bottom - room - NSMinY(sub.frame);
        if (height > 0 && !DPNear(height, NSHeight(sub.frame)) && DPMayAdjust(sub)) [sub setFrameSize:NSMakeSize(NSWidth(sub.frame), height)];
    }
}

static void DPPlaceInSidebar(NSView *sidebar, DPMiniPlayerView *card) {
    if (!sidebar.isFlipped) return;
    BOOL shown = card.media != nil;
    CGFloat bottom = DPSidebarBottom(sidebar), gap = bottom < NSMaxY(sidebar.bounds) - 0.5 ? 2 : DPPlayerInset;
    DPMakeRoom(sidebar, bottom, shown ? card.rowHeight + gap + DPPlayerGap : 0);
    if (!shown) return;
    NSRect frame = NSMakeRect(DPPlayerInset, bottom - gap - card.fullHeight, NSWidth(sidebar.bounds) - 2 * DPPlayerInset, card.fullHeight);
    if (!NSEqualRects(card.frame, frame)) card.frame = frame;
}

// The tabs give up the player's width. It opens over the page, so it sits beside the strip rather than in it.
static void DPPlaceInStrip(NSView *strip, DPMiniPlayerView *card) {
    BOOL shown = card.media != nil;
    CGFloat room = shown ? DPStripPlayerWidth + DPPlayerInset : 0;
    DPFindView(strip, ^BOOL(NSView *view) {
        if (!DPIsKind(view, DPDiaTabStripTabs)) return NO;
        CGFloat width = NSWidth(view.superview.bounds) - room;
        BOOL ours = [DPGet(view, &DPShrunkKey) boolValue];
        if ((room || ours) && width > 0 && !DPNear(width, NSWidth(view.frame)) && DPMayAdjust(view)) [view setFrameSize:NSMakeSize(width, NSHeight(view.frame))];
        DPSet(view, &DPShrunkKey, room ? @YES : nil);
        return NO;
    });
    NSView *home = card.superview;
    if (!shown || !home.isFlipped) return;
    NSRect bar = [home convertRect:strip.bounds fromView:strip];
    NSRect frame = NSMakeRect(NSMaxX(bar) - DPPlayerInset - DPStripPlayerWidth, NSMinY(bar) + DPStripTop, DPStripPlayerWidth, card.fullHeight);
    if (!NSEqualRects(card.frame, frame)) card.frame = frame;
}

static BOOL DPIsStrip(NSViewController *controller) { return DPIsKind(controller, DPDiaTabStripController); }

static NSView *DPCardHome(NSViewController *controller) { return DPIsStrip(controller) ? controller.view.superview : controller.view; }

static BOOL DPCanHost(NSViewController *controller) {
    NSView *view = controller.view;
    if (!view.window || !DPIsStrip(controller)) return view.window != nil;
    return !view.hiddenOrHasHiddenAncestor && NSWidth(view.bounds) >= DPStripMinimum;
}

static void DPPlaceCard(NSViewController *controller) {
    DPMiniPlayerView *card = DPGet(controller.view, &DPCardKey);
    if (!card) return;
    if (DPIsStrip(controller)) DPPlaceInStrip(controller.view, card);
    else DPPlaceInSidebar(controller.view, card);
}

static void DPUpdateHost(NSViewController *controller) {
    DPMiniPlayerView *card = DPGet(controller.view, &DPCardKey);
    BOOL hosts = DPCanHost(controller);
    NSView *home = DPCardHome(controller);
    DPMedia *media = hosts && home ? DPMediaFor(controller.view.window, card.media) : nil;
    if (!media && !card.media) return;
    if (!card) {
        card = [[DPMiniPlayerView alloc] initInTabBar:DPIsStrip(controller)];
        DPSet(controller.view, &DPCardKey, card);
    }
    BOOL appearing = !card.media && media;
    if (media && media != card.media) DPRefreshTabMedia(media);
    card.media = media;
    if (home && (card.superview != home || home.subviews.lastObject != card)) [home addSubview:card positioned:NSWindowAbove relativeTo:nil];
    if (appearing) card.alphaValue = 0;
    DPPlaceCard(controller);
    [card update];
    if (appearing) card.hidden = NO;
    if (!hosts) {  // Its bar is gone, so there's nothing left to fade out in.
        card.hidden = YES;
        return;
    }
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = 0.18;
        card.animator.alphaValue = media ? 1 : 0;
    } completionHandler:^{ if (!card.media) card.hidden = YES; }];
}

static void DPUpdateHosts(void) {
    BOOL following = NO;
    for (NSViewController *controller in DPHosts.allObjects) {
        DPUpdateHost(controller);
        following |= [DPGet(controller.view, &DPCardKey) media].playing;
    }
    // Pages don't announce a new title, so what's showing is asked again now and then.
    if (following == (DPMetadataTimer != nil)) return;
    [DPMetadataTimer invalidate];
    DPMetadataTimer = following ? [NSTimer scheduledTimerWithTimeInterval:2 repeats:YES block:^(NSTimer *timer) {
        NSMutableSet *asked = [NSMutableSet new];
        for (NSViewController *controller in DPHosts.allObjects) {
            DPMedia *media = [DPGet(controller.view, &DPCardKey) media];
            if (!media || [asked containsObject:media]) continue;
            [asked addObject:media];
            DPRefreshTabMedia(media);
        }
    }] : nil;
    DPMetadataTimer.tolerance = 0.5;
}

void DPMediaChanged(void) {
    if (DPChangePending) return;
    DPChangePending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        DPChangePending = NO;
        DPUpdateHosts();
    });
}

static void DPHostLaidOut(NSViewController *controller) {
    // Changing between the sidebar and the tab bar lays out only the one that's now showing, so both get a look.
    BOOL hosts = DPCanHost(controller), hosted = [DPGet(controller, &DPHostedKey) boolValue];
    if (![DPHosts containsObject:controller] || hosts != hosted) {
        [DPHosts addObject:controller];
        DPSet(controller, &DPHostedKey, @(hosts));
        DPMediaChanged();
    }
    DPPlaceCard(controller);
}

static void DPSidebar_didLayout(NSViewController *self, SEL _cmd) {
    DPCallOriginal(DPSidebar_didLayout, self);
    DPHostLaidOut(self);
}

static void DPStrip_didLayout(NSViewController *self, SEL _cmd) {
    DPCallOriginal(DPStrip_didLayout, self);
    DPHostLaidOut(self);
}

static void DPStrip_didDisappear(NSViewController *self, SEL _cmd) {
    DPCallOriginal(DPStrip_didDisappear, self);
    DPHostLaidOut(self);
}

// Switching tabs changes which pages are already on screen.
static void DPPane_didMoveToWindow(NSView *self, SEL _cmd) {
    DPCallOriginal(DPPane_didMoveToWindow, self);
    if (DPMiniPlayer.on) DPMediaChanged();
}

static void DPApplyMiniPlayer(DPPatch *patch) {
    DPSyncSystemMedia(patch->on && DPFollowsSystem());
    DPMediaChanged();
}

static void DPInstallMiniPlayer(void) {
    DPHosts = [NSHashTable weakObjectsHashTable];
    DPInstallTabMedia();
    DPHook(DPDiaSidebarController, @selector(viewDidLayout), (IMP)DPSidebar_didLayout);
    DPHook(DPDiaTabStripController, @selector(viewDidLayout), (IMP)DPStrip_didLayout);
    DPHook(DPDiaTabStripController, @selector(viewDidDisappear), (IMP)DPStrip_didDisappear);
    DPHook(DPDiaContentPane, @selector(viewDidMoveToWindow), (IMP)DPPane_didMoveToWindow);
    DPOnLaunch(^{ DPApplyMiniPlayer(&DPMiniPlayer); });
    DPOnQuit(^{ DPSyncSystemMedia(NO); });
}

static NSMenu *DPMiniPlayerSources(void) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Audio"];
    [menu addItemWithTitle:@"Tabs Only" action:nil keyEquivalent:@""].representedObject = @"tabs";
    [menu addItemWithTitle:@"All System Audio" action:nil keyEquivalent:@""].representedObject = @"system";
    return menu;
}

static NSString *DPVerifyMiniPlayer(DPPatch *patch) {
    for (NSViewController *controller in DPHosts.allObjects) {
        DPMiniPlayerView *card = DPGet(controller.view, &DPCardKey);
        if (!patch->on && card.media) return @"the player is still showing";
        if (patch->on && card.media && card.superview != DPCardHome(controller)) return @"the player isn’t in the sidebar or tab bar";
    }
    return patch->on ? DPSystemMediaProblem() : nil;
}

DP_PATCH(DPMiniPlayer) {
    .key = @"miniPlayer",
    .order = 85,
    .title = @"Mini Player",
    .detail = @"Show playback controls at the bottom of the sidebar, or beside the tabs at the top, while another tab is playing. Point at them for the title, artwork and progress, and click the title to go there. All System Audio follows other apps too, like Music and Spotify.",
    .symbol = @"play.square.stack.fill play.rectangle.fill",
    .tint = @"systemPinkColor",
    .section = @"Sidebar & Tab Bar",
    .classes = DPClasses(DPDiaSidebarController, DPDiaTabStripController, DPDiaMediaSession),
    .choice = @"miniPlayerSource",
    .defaultChoice = @"tabs",
    .choices = DPMiniPlayerSources,
    .install = DPInstallMiniPlayer,
    .apply = DPApplyMiniPlayer,
    .verify = DPVerifyMiniPlayer,
};

static void DPApplyMiniPlayerNotes(DPPatch *patch) { DPMediaChanged(); }

DP_PATCH(DPMiniPlayerNotes) {
    .key = @"miniPlayerNotes",
    .order = 86,
    .title = @"Floating Music Notes",
    .detail = @"Let music notes drift up from the mini player while something plays.",
    .symbol = @"music.note",
    .tint = @"systemPinkColor",
    .requires = @"miniPlayer",
    .apply = DPApplyMiniPlayerNotes,
};
