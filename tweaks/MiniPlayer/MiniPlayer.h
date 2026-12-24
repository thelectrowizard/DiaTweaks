#import "StdPatch/StdPatch.h"

extern DPPatch DPMiniPlayer, DPMiniPlayerNotes;

// Something playing or paused: a page in Dia, or another app.
@interface DPMedia : NSObject
@property (nonatomic, copy) NSString *title, *artist;
@property (nonatomic, strong) NSImage *artwork, *icon;
@property (nonatomic) BOOL playing, dismissed, inPictureInPicture, canSkipBack, canSkipForward, canSeek;
@property (nonatomic) double elapsed, duration, rate;  // Seconds. The duration is 0 when it has none, as in a live stream.
@property (nonatomic) CFTimeInterval sampledAt, startedAt;
@property (nonatomic, readonly) double position;
@property (nonatomic, readonly) NSString *sourceName, *revealTitle;
@property (nonatomic, readonly) BOOL canMute, muted, canPictureInPicture;
- (void)startedPlaying:(BOOL)playing;
- (void)playPause;
- (void)pause;
- (void)skipBack;
- (void)skipForward;
- (void)seekTo:(double)seconds;
- (void)toggleMute;
- (void)togglePictureInPicture;
- (void)reveal;
- (BOOL)shownIn:(NSWindow *)window;  // Already on screen there, so its player would only repeat it.
@end

// The media changed, so every window's player should look again.
void DPMediaChanged(void);

void DPInstallTabMedia(void);
void DPRefreshTabMedia(DPMedia *media);
NSArray<DPMedia *> *DPTabMediaList(void);

void DPSyncSystemMedia(BOOL on);
DPMedia *DPSystemMedia(void);
NSString *DPSystemMediaProblem(void);

@interface DPMiniPlayerView : NSView
@property (nonatomic, strong) DPMedia *media;
@property (nonatomic, readonly) BOOL expanded;
@property (nonatomic, readonly) CGFloat rowHeight, fullHeight;
- (instancetype)initInTabBar:(BOOL)tabBar;  // There the card opens downwards, and is as tall as a tab.
- (void)update;
@end

