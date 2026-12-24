#import "MiniPlayer.h"

// Dia's own measures: the page's corners in the sidebar and a tab's in the tab bar, a selected tab's fill and shadow, and its buttons' corners.
static const CGFloat DPSidebarRadius = 12, DPTabBarRadius = 10, DPButtonRadius = 6, DPSmallRadius = 5, DPArtRadius = 4, DPCloseInset = 4;
static const CGFloat DPSidebarRow = 40, DPTabBarRow = 32, DPHeadHeight = 56;

static NSColor *DPShade(CGFloat light, CGFloat lightAlpha, CGFloat dark, CGFloat darkAlpha) {
    return [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *appearance) {
        BOOL isDark = [[appearance bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]] isEqual:NSAppearanceNameDarkAqua];
        return isDark ? [NSColor colorWithWhite:dark alpha:darkAlpha] : [NSColor colorWithWhite:light alpha:lightAlpha];
    }];
}

// A layer filled with a color that follows light and dark mode.
@interface DPPlayerFill : NSView
@property (nonatomic, strong) NSColor *color;
@end

@implementation DPPlayerFill
- (BOOL)isFlipped { return YES; }
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer { self.layer.backgroundColor = self.color.CGColor; }
- (void)viewDidChangeEffectiveAppearance { self.needsDisplay = YES; }
- (void)setColor:(NSColor *)color {
    _color = color;
    self.needsDisplay = YES;
}
@end

@interface DPPlayerButton : NSButton
@property (nonatomic) BOOL hovered;
@property (nonatomic) CGFloat outerRadius;  // The top right corner's, for the button that sits in the card's own corner.
@end

@implementation DPPlayerButton {
    CAShapeLayer *_shape;
}

+ (instancetype)symbol:(NSString *)symbol size:(CGFloat)size label:(NSString *)label target:(id)target action:(SEL)action {
    DPPlayerButton *button = [DPPlayerButton new];
    button.bordered = NO;
    button.imagePosition = NSImageOnly;
    button.target = target;
    button.action = action;
    button.wantsLayer = YES;
    [button setSymbol:symbol size:size label:label];
    [button addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect owner:button userInfo:nil]];
    return button;
}

- (void)setSymbol:(NSString *)symbol size:(CGFloat)size label:(NSString *)label {
    if ([self.identifier isEqual:symbol] && [self.accessibilityLabel isEqual:label]) return;
    self.identifier = symbol;
    self.image = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:label]
        imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightMedium]];
    self.accessibilityLabel = self.toolTip = label;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)wantsUpdateLayer { return YES; }

// AppKit resets the layer's corners, so the rounded square is a shape of its own.
- (void)updateLayer {
    if (!_shape) {
        _shape = [CAShapeLayer layer];
        _shape.zPosition = -1;
        [self.layer addSublayer:_shape];
    }
    CGFloat width = NSWidth(self.bounds), height = NSHeight(self.bounds), radius = height < 28 ? DPSmallRadius : DPButtonRadius, outer = self.outerRadius ?: radius;
    CGFloat top = self.layer.contentsAreFlipped ? 0 : height, bottom = height - top;
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathMoveToPoint(path, NULL, width / 2, top);
    CGPathAddArcToPoint(path, NULL, width, top, width, bottom, outer);
    CGPathAddArcToPoint(path, NULL, width, bottom, 0, bottom, radius);
    CGPathAddArcToPoint(path, NULL, 0, bottom, 0, top, radius);
    CGPathAddArcToPoint(path, NULL, 0, top, width, top, radius);
    CGPathCloseSubpath(path);
    _shape.path = path;
    CGPathRelease(path);
    _shape.fillColor = self.hovered && self.enabled ? DPShade(0, 0.07, 1, 0.12).CGColor : NSColor.clearColor.CGColor;
    // A new color, even the same shade, redraws the button, so these two are kept.
    static NSColor *plain, *pointed;
    if (!plain) plain = DPShade(0, 0.45, 1, 0.55), pointed = DPShade(0, 0.8, 1, 0.9);
    NSColor *tint = self.hovered ? pointed : plain;
    if (self.contentTintColor != tint) self.contentTintColor = tint;
}

- (void)setHovered:(BOOL)hovered {
    _hovered = hovered;
    self.needsDisplay = YES;
}

- (void)mouseEntered:(NSEvent *)event { self.hovered = YES; }
- (void)mouseExited:(NSEvent *)event { self.hovered = NO; }

@end

@interface DPPlayerProgress : NSView
@property (nonatomic) double fraction;
@property (nonatomic) BOOL seekable, dragging;
@property (nonatomic, copy) void (^moved)(double fraction, BOOL ended);
@end

@implementation DPPlayerProgress

- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }

- (void)setFraction:(double)fraction {
    _fraction = MIN(MAX(fraction, 0), 1);
    self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirty {
    NSRect track = NSInsetRect(self.bounds, 0, (NSHeight(self.bounds) - (self.dragging ? 6 : 4)) / 2);
    CGFloat radius = NSHeight(track) / 2;
    NSBezierPath *whole = [NSBezierPath bezierPathWithRoundedRect:track xRadius:radius yRadius:radius];
    [DPShade(0, 0.12, 1, 0.18) setFill];
    [whole fill];
    [NSGraphicsContext saveGraphicsState];
    [whole addClip];
    [DPShade(0, 0.55, 1, 0.75) setFill];
    NSRectFillUsingOperation(NSMakeRect(NSMinX(track), NSMinY(track), NSWidth(track) * self.fraction, NSHeight(track)), NSCompositingOperationSourceOver);
    [NSGraphicsContext restoreGraphicsState];
}

- (void)track:(NSEvent *)event ended:(BOOL)ended {
    if (!self.seekable) return;
    self.dragging = !ended;
    self.fraction = [self convertPoint:event.locationInWindow fromView:nil].x / MAX(NSWidth(self.bounds), 1);
    if (self.moved) self.moved(self.fraction, ended);
}

- (void)mouseDown:(NSEvent *)event { [self track:event ended:NO]; }
- (void)mouseDragged:(NSEvent *)event { [self track:event ended:NO]; }
- (void)mouseUp:(NSEvent *)event { [self track:event ended:YES]; }

- (BOOL)isAccessibilityElement { return YES; }
- (NSAccessibilityRole)accessibilityRole { return NSAccessibilityProgressIndicatorRole; }
- (NSString *)accessibilityLabel { return @"Playback position"; }
- (id)accessibilityValue { return @(self.fraction); }

@end

// One line of text that scrolls back and forth when it doesn't fit. A label only draws what's in view, so it would scroll to blank.
@interface DPPlayerMarquee : NSView
@property (nonatomic, copy) NSString *text;
@property (nonatomic, strong) NSFont *font;
@property (nonatomic, strong) NSColor *color;
@property (nonatomic) BOOL scrolls;
@end

@implementation DPPlayerMarquee {
    CATextLayer *_line;
    CGFloat _overflow;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.wantsLayer = YES;
    self.layer.masksToBounds = YES;
    _line = [CATextLayer layer];
    [self.layer addSublayer:_line];
    return self;
}

- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isAccessibilityElement { return self.text.length > 0; }
- (NSAccessibilityRole)accessibilityRole { return NSAccessibilityStaticTextRole; }
- (id)accessibilityValue { return self.text; }
- (void)viewDidChangeEffectiveAppearance { [self refresh]; }
- (void)viewDidChangeBackingProperties { [self refresh]; }
- (void)viewDidMoveToWindow { [self refresh]; }
- (void)setFrameSize:(NSSize)size {
    [super setFrameSize:size];
    [self refresh];
}

- (void)refresh {
    if (!self.font) return;
    CGFloat width = NSWidth(self.bounds), inset = 2, full = ceil([self.text ?: @"" sizeWithAttributes:@{NSFontAttributeName: self.font}].width) + 2 * inset;
    BOOL scroll = self.scrolls && full > width && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    CGFloat overflow = scroll ? full - width * 0.86 : 0;
    if (scroll && !self.layer.mask) {
        CAGradientLayer *edge = [CAGradientLayer layer];
        edge.startPoint = CGPointMake(0, 0.5);
        edge.endPoint = CGPointMake(1, 0.5);
        edge.colors = @[ (id)NSColor.blackColor.CGColor, (id)NSColor.blackColor.CGColor, (id)NSColor.clearColor.CGColor ];
        edge.locations = @[ @0, @0.86, @1 ];
        self.layer.mask = edge;
    } else if (!scroll) self.layer.mask = nil;
    DPWithoutAnimation(^{
        self.layer.mask.frame = self.layer.bounds;
        self->_line.contentsScale = self.window.backingScaleFactor ?: 2;
        self->_line.truncationMode = scroll ? kCATruncationNone : kCATruncationEnd;
        self->_line.frame = CGRectMake(inset, 0, MAX((scroll ? full : width) - 2 * inset, 1), NSHeight(self.bounds));
        [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
            NSDictionary *style = @{NSFontAttributeName: self.font, NSForegroundColorAttributeName: (id)(self.color ?: NSColor.labelColor).CGColor};
            NSAttributedString *text = [[NSAttributedString alloc] initWithString:self.text ?: @"" attributes:style];
            if (![self->_line.string isEqual:text]) self->_line.string = text;
        }];
    });
    if (overflow == _overflow && (!scroll || [_line animationForKey:@"marquee"])) return;
    _overflow = overflow;
    [_line removeAnimationForKey:@"marquee"];
    if (!scroll) return;
    double travel = overflow / 28, pause = 1.6, total = 2 * (travel + pause);
    CAKeyframeAnimation *move = [CAKeyframeAnimation animationWithKeyPath:@"transform.translation.x"];
    move.values = @[ @0, @0, @(-overflow), @(-overflow), @0 ];
    move.keyTimes = @[ @0, @(pause / total), @((pause + travel) / total), @((2 * pause + travel) / total), @1 ];
    move.duration = total;
    move.repeatCount = HUGE_VALF;
    [_line addAnimation:move forKey:@"marquee"];
}

@end

// Holds the notes in front of the card, and lets clicks through.
@interface DPPlayerAir : NSView
@end

@implementation DPPlayerAir
- (BOOL)isFlipped { return YES; }
- (NSView *)hitTest:(NSPoint)point { return nil; }
@end

@interface DPPlayerHead : NSView
@end

@implementation DPPlayerHead
- (BOOL)isFlipped { return YES; }
@end

@interface DPMiniPlayerView ()
@property (nonatomic) BOOL expanded;
@end

@implementation DPMiniPlayerView {
    NSVisualEffectView *_blur;
    DPPlayerFill *_fill;
    NSView *_head;  // The title, position and close button, above the row that always shows.
    DPPlayerAir *_air;
    NSTrackingArea *_tracking;
    int _moving;  // Animations under way, which own the card's place until they end.
    NSImageView *_art;
    DPPlayerMarquee *_title, *_artist;
    NSTextField *_elapsed, *_remaining;
    DPPlayerButton *_back, *_play, *_forward, *_mute, *_close, *_pip, *_open;
    DPPlayerProgress *_progress;
    NSMutableArray<CATextLayer *> *_notes;
    NSTimer *_tick;
    BOOL _hovering, _tabBar;
}

static NSTextField *DPPlayerLabel(NSFont *font, NSColor *color) {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.font = font;
    label.textColor = color;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    return label;
}

- (instancetype)initInTabBar:(BOOL)tabBar {
    if (!(self = [super initWithFrame:NSZeroRect])) return nil;
    _tabBar = tabBar;
    CGFloat radius = tabBar ? DPTabBarRadius : DPSidebarRadius;
    self.wantsLayer = YES;
    self.layer.masksToBounds = NO;
    self.shadow = [NSShadow new];
    self.shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.14];
    self.shadow.shadowBlurRadius = 4;
    self.shadow.shadowOffset = NSMakeSize(0, -1);

    _blur = [NSVisualEffectView new];
    _blur.material = NSVisualEffectMaterialPopover;
    _blur.blendingMode = NSVisualEffectBlendingModeWithinWindow;
    _blur.state = NSVisualEffectStateActive;
    _blur.wantsLayer = YES;
    _blur.layer.cornerRadius = radius;
    _blur.layer.masksToBounds = YES;
    [self addSubview:_blur];
    _fill = [DPPlayerFill new];
    _fill.color = DPShade(1, 0.7, 1, 0.12);
    [_blur addSubview:_fill];
    _head = [DPPlayerHead new];
    _head.wantsLayer = YES;
    _head.hidden = YES;
    _head.alphaValue = 0;
    [self addSubview:_head];

    _art = [NSImageView new];
    _art.imageScaling = NSImageScaleProportionallyUpOrDown;
    _art.wantsLayer = YES;
    _art.layer.masksToBounds = YES;
    _art.layer.cornerRadius = DPArtRadius;
    [self addSubview:_art];
    _title = [DPPlayerMarquee new];
    _title.font = [NSFont systemFontOfSize:13];
    _artist = [DPPlayerMarquee new];
    _artist.font = [NSFont systemFontOfSize:11.5];
    _artist.color = DPShade(0, 0.5, 1, 0.55);
    NSFont *digits = [NSFont monospacedDigitSystemFontOfSize:9.5 weight:NSFontWeightMedium];
    _elapsed = DPPlayerLabel(digits, DPShade(0, 0.4, 1, 0.45));
    _remaining = DPPlayerLabel(digits, DPShade(0, 0.4, 1, 0.45));
    _remaining.alignment = NSTextAlignmentRight;
    for (NSView *view in @[ _title, _artist, _elapsed, _remaining ]) [_head addSubview:view];

    _progress = [DPPlayerProgress new];
    __weak DPMiniPlayerView *weak = self;
    _progress.moved = ^(double fraction, BOOL ended) {
        DPMedia *media = weak.media;
        if (ended) {
            media.elapsed = fraction * media.duration;
            media.sampledAt = CACurrentMediaTime();
            [media seekTo:media.elapsed];
        }
        [weak updateTimes:fraction * media.duration];
        if (ended) [weak settleHover];
    };
    [_head addSubview:_progress];

    _back = [DPPlayerButton symbol:@"backward.fill" size:13 label:@"Previous" target:self action:@selector(back:)];
    _play = [DPPlayerButton symbol:@"pause.fill" size:16 label:@"Pause" target:self action:@selector(play:)];
    _forward = [DPPlayerButton symbol:@"forward.fill" size:13 label:@"Next" target:self action:@selector(forward:)];
    _mute = [DPPlayerButton symbol:@"speaker.wave.2.fill" size:12 label:@"Mute" target:self action:@selector(mute:)];
    _pip = [DPPlayerButton symbol:@"pip.enter" size:12 label:@"Picture in Picture" target:self action:@selector(pip:)];
    _close = [DPPlayerButton symbol:@"xmark" size:11 label:@"Pause and Close" target:self action:@selector(close:)];
    if (!tabBar) _close.outerRadius = radius - DPCloseInset;
    _open = [DPPlayerButton symbol:@"arrow.up.left.and.arrow.down.right" size:12 label:@"Go to Tab" target:self action:@selector(open:)];
    for (NSView *view in @[ _open, _pip, _close ]) [_head addSubview:view];
    for (NSView *view in @[ _back, _play, _forward, _mute ]) [self addSubview:view];
    _air = [DPPlayerAir new];
    _air.wantsLayer = YES;
    [self addSubview:_air];

    self.accessibilityElement = YES;
    self.accessibilityRole = NSAccessibilityGroupRole;
    self.accessibilityLabel = @"Mini Player";
    return self;
}

- (void)dealloc { [_tick invalidate]; }

- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }

- (CGFloat)rowHeight { return _tabBar ? DPTabBarRow : DPSidebarRow; }
- (CGFloat)fullHeight { return self.rowHeight + DPHeadHeight; }
- (CGFloat)rowTop { return _tabBar ? 0 : DPHeadHeight; }

// The view is always as tall as the expanded card, so opening it moves nothing but the card's edge away from the row.
- (NSRect)card {
    return self.expanded ? NSMakeRect(0, 0, NSWidth(self.bounds), self.fullHeight) : NSMakeRect(0, self.rowTop, NSWidth(self.bounds), self.rowHeight);
}

// While it's collapsed, what's under the rest of the view takes its own clicks.
- (NSView *)hitTest:(NSPoint)point {
    return NSPointInRect([self convertPoint:point fromView:self.superview], self.card) ? [super hitTest:point] : nil;
}

#pragma mark Hover

- (BOOL)mouseInside {
    if (!self.window || self.hiddenOrHasHiddenAncestor) return NO;
    return NSPointInRect([self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil], NSInsetRect(self.card, 0, -1));
}

- (void)settleHover {
    if (_progress.dragging) return;
    [self setExpanded:_hovering && self.media animated:YES];
}

- (void)hoverChanged:(BOOL)hovering {
    _hovering = hovering;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(settleHover) object:nil];
    [self performSelector:@selector(settleHover) withObject:nil afterDelay:hovering ? 0.06 : 0.3 inModes:@[ NSRunLoopCommonModes ]];
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_tracking) [self removeTrackingArea:_tracking];
    NSTrackingAreaOptions options = NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp;
    if ([self mouseInside]) options |= NSTrackingAssumeInside;
    _tracking = [[NSTrackingArea alloc] initWithRect:self.card options:options owner:self userInfo:nil];
    [self addTrackingArea:_tracking];
}

- (void)mouseEntered:(NSEvent *)event { [self hoverChanged:YES]; }

// Growing under the pointer can report an exit that didn't happen.
- (void)mouseExited:(NSEvent *)event { if (![self mouseInside]) [self hoverChanged:NO]; }

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (!self.window) {
        _hovering = NO;
        [NSObject cancelPreviousPerformRequestsWithTarget:self];
    }
    [self syncTick];
}

- (void)setExpanded:(BOOL)expanded animated:(BOOL)animated {
    if (expanded == self.expanded) return;
    self.expanded = expanded;
    if (expanded) _head.hidden = NO;
    [self syncTick];
    _moving++;
    [self update];
    [self updateTrackingAreas];
    if (!animated || !self.window || NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) return [self settle];
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = expanded ? 0.32 : 0.26;
        context.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.3:0.8:0.2:1];
        [self placeCard:YES];
    } completionHandler:^{ [self settle]; }];
}

- (void)settle {
    if (--_moving) return;
    if (!self.expanded) _head.hidden = YES;  // Faded out isn't gone: hidden views can't be clicked or read out.
    [self update];
}

#pragma mark Layout

- (void)setFrameSize:(NSSize)size {
    BOOL changed = !NSEqualSizes(size, self.frame.size);
    [super setFrameSize:size];
    if (changed) [self placeContents];
}

// Without a position to show, what's left is centered in the space beside the row.
- (CGFloat)headTop { return (_tabBar ? DPTabBarRow : 0) + (self.media.duration <= 0 ? 12 : _tabBar ? 1 : 6); }

- (void)placeCard:(BOOL)animated {
    NSRect card = self.card;
    (animated ? _blur.animator : _blur).frame = card;
    (animated ? _fill.animator : _fill).frame = NSMakeRect(0, 0, NSWidth(card), NSHeight(card));
    // The artwork rides up next to the title, and the open button takes its place in the row.
    NSRect art = self.expanded ? NSMakeRect(8, self.headTop + 2, 28, 28) : NSMakeRect(9, self.rowTop + (self.rowHeight - 22) / 2, 22, 22);
    (animated ? _art.animator : _art).frame = art;
    (animated ? _air.animator : _air).frame = NSMakeRect(NSMaxX(art) - 5, NSMinY(art) + 2, 1, 1);
    if (!animated) {
        _head.alphaValue = self.expanded;
        return;
    }
    // The head stays put too. It fades in just behind the card's rising edge, and out ahead of it.
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = self.expanded ? 0.24 : 0.12;
        context.timingFunction = self.expanded ? [CAMediaTimingFunction functionWithControlPoints:0.4:0:0.5:1] : [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        self->_head.animator.alphaValue = self.expanded;
    }];
}

- (void)placeContents {
    CGFloat width = NSWidth(self.bounds);
    if (width < 1) return;
    _head.frame = self.bounds;

    // The row, spread evenly between the artwork and the edge.
    CGFloat side = 28, start = 38, top = self.rowTop + (self.rowHeight - side) / 2;
    _open.frame = NSMakeRect(6, top, side, side);
    NSArray<NSView *> *row = _mute.hidden ? @[ _back, _play, _forward ] : @[ _back, _play, _forward, _mute ];
    CGFloat slot = (width - start - 4) / row.count;
    for (NSUInteger i = 0; i < row.count; i++) row[i].frame = NSMakeRect(start + slot * i + (slot - side) / 2, top, side, side);

    BOOL timed = self.media.duration > 0, two = self.media.artist.length > 0;
    CGFloat y = self.headTop, small = 22, right = width - DPCloseInset - small, corner = (_tabBar ? DPTabBarRow : 0) + (_tabBar ? 2 : DPCloseInset);
    _close.frame = NSMakeRect(right, corner, small, small);
    if (!_pip.hidden) _pip.frame = NSMakeRect(right -= small + 1, corner, small, small);
    CGFloat text = 42, textWidth = MAX(right - text - 4, 20);
    _title.frame = NSMakeRect(text, two ? y : y + 7, textWidth, 17);
    _artist.frame = NSMakeRect(text, y + 15, textWidth, 15);

    CGFloat bar = y + 35, elapsed = self.media.duration >= 3600 ? 42 : 30, remaining = elapsed + 6;
    _elapsed.frame = NSMakeRect(9, bar, elapsed, 13);
    _progress.frame = NSMakeRect(12 + elapsed, bar, MAX(width - 24 - elapsed - remaining, 10), 13);
    _remaining.frame = NSMakeRect(width - 9 - remaining, bar, remaining, 13);
    for (NSView *view in @[ _progress, _elapsed, _remaining ]) view.hidden = !timed;
    if (!_moving) [self placeCard:NO];
}

#pragma mark Contents

static NSString *DPClock(double seconds) {
    long whole = MAX(lround(floor(seconds)), 0);
    return whole >= 3600 ? [NSString stringWithFormat:@"%ld:%02ld:%02ld", whole / 3600, whole / 60 % 60, whole % 60]
                         : [NSString stringWithFormat:@"%ld:%02ld", whole / 60, whole % 60];
}

- (void)updateTimes:(double)position {
    double duration = self.media.duration;
    _elapsed.stringValue = DPClock(position);
    _remaining.stringValue = [@"−" stringByAppendingString:DPClock(duration - position)];
}

- (void)updateProgress {
    double duration = self.media.duration, position = self.media.position;
    if (_progress.dragging || duration <= 0) return;
    _progress.fraction = position / duration;
    [self updateTimes:position];
}

- (void)syncTick {
    BOOL wanted = self.expanded && self.window;
    if (wanted == (_tick != nil)) return;
    [_tick invalidate];
    __weak DPMiniPlayerView *weak = self;
    _tick = wanted ? [NSTimer timerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *timer) { [weak updateProgress]; }] : nil;
    if (_tick) [NSRunLoop.mainRunLoop addTimer:_tick forMode:NSRunLoopCommonModes];
}

- (void)setMedia:(DPMedia *)media {
    if (media == _media) return;
    if (!_media) {
        _head.hidden = YES;
        [self placeCard:NO];
    }
    _media = media;
    if (media) return;
    // The card fades out at the size it had, and comes back collapsed.
    _hovering = NO;
    self.expanded = NO;
    [self syncTick];
}

- (void)update {
    DPMedia *media = self.media;
    if (!media) return [self syncNotes];
    NSImage *art = media.artwork ?: media.icon ?: [NSImage imageWithSystemSymbolName:@"music.note" accessibilityDescription:nil];
    if (_art.image != art) _art.image = art;
    _title.text = media.title ?: media.sourceName ?: @"";
    _artist.text = media.artist ?: @"";
    for (DPPlayerMarquee *line in @[ _title, _artist ]) {
        line.scrolls = !_head.hidden;
        [line refresh];
    }
    [_play setSymbol:media.playing ? @"pause.fill" : @"play.fill" size:16 label:media.playing ? @"Pause" : @"Play"];
    _back.enabled = media.canSkipBack || media.canSeek;
    _forward.enabled = media.canSkipForward;
    _mute.hidden = !media.canMute;
    BOOL muted = media.muted;
    [_mute setSymbol:muted ? @"speaker.slash.fill" : @"speaker.wave.2.fill" size:12 label:muted ? @"Unmute" : @"Mute"];
    _pip.hidden = !media.canPictureInPicture;
    BOOL inside = media.inPictureInPicture;
    [_pip setSymbol:inside ? @"pip.exit" : @"pip.enter" size:12 label:inside ? @"Close Picture in Picture" : @"Picture in Picture"];
    [_open setSymbol:@"arrow.up.left.and.arrow.down.right" size:12 label:media.revealTitle];
    _progress.seekable = media.canSeek;
    [self updateProgress];
    [self placeContents];
    [self syncNotes];
}

#pragma mark Notes

static NSColor *DPNoteColor(void) { return DPShade(0, 0.5, 1, 0.7); }

// Two notes drift up from the artwork while it plays.
- (void)syncNotes {
    BOOL wanted = DPMiniPlayerNotes.on && self.media.playing && !self.media.muted && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    if (wanted == (_notes != nil)) return;
    if (!wanted) {
        for (CALayer *note in _notes) [note removeFromSuperlayer];
        _notes = nil;
        return;
    }
    _notes = [NSMutableArray new];
    for (int i = 0; i < 2; i++) {
        CATextLayer *note = [CATextLayer layer];
        note.string = i ? @"♫" : @"♪";
        note.fontSize = 11;
        note.bounds = CGRectMake(0, 0, 14, 14);
        note.alignmentMode = kCAAlignmentCenter;
        note.contentsScale = self.window.backingScaleFactor ?: 2;
        note.opacity = 0;
        CABasicAnimation *rise = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
        rise.fromValue = @0;
        rise.toValue = @(-14);
        CAKeyframeAnimation *sway = [CAKeyframeAnimation animationWithKeyPath:@"transform.translation.x"];
        sway.values = i ? @[ @0, @3, @(-1), @2 ] : @[ @0, @(-3), @1, @(-2) ];
        CAKeyframeAnimation *fade = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
        fade.values = @[ @0, @0.9, @0.7, @0 ];
        CAAnimationGroup *group = [CAAnimationGroup animation];
        group.animations = @[ rise, sway, fade ];
        group.duration = 2.4;
        group.timeOffset = i * 1.2;
        group.repeatCount = HUGE_VALF;
        [note addAnimation:group forKey:@"drift"];
        [_air.layer addSublayer:note];
        [_notes addObject:note];
    }
    [self colorNotes];
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self colorNotes];
}

- (void)colorNotes {
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        for (CATextLayer *note in self->_notes) note.foregroundColor = DPNoteColor().CGColor;
    }];
}

#pragma mark Actions

- (void)back:(id)sender { [self.media skipBack]; }
- (void)play:(id)sender { [self.media playPause]; }
- (void)forward:(id)sender { [self.media skipForward]; }
- (void)mute:(id)sender { [self.media toggleMute]; }
- (void)pip:(id)sender { [self.media togglePictureInPicture]; }

- (void)open:(id)sender { [self.media reveal]; }

- (void)close:(id)sender {
    DPMedia *media = self.media;
    [media pause];
    media.dismissed = YES;
    DPMediaChanged();
}

// Anywhere that isn't a control goes to whatever is playing.
- (void)mouseDown:(NSEvent *)event {}
- (void)mouseUp:(NSEvent *)event { if ([self mouseInside]) [self.media reveal]; }

@end
