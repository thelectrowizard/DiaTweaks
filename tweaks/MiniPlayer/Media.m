#import "MiniPlayer.h"

@implementation DPMedia

- (double)position {
    double now = self.elapsed + (self.playing ? (CACurrentMediaTime() - self.sampledAt) * self.rate : 0);
    return self.duration > 0 ? MIN(MAX(now, 0), self.duration) : MAX(now, 0);
}

- (void)startedPlaying:(BOOL)playing {
    if (playing && !self.playing) {
        self.startedAt = CACurrentMediaTime();
        self.dismissed = NO;
    }
    if (playing != self.playing) {
        self.elapsed = self.position;
        self.sampledAt = CACurrentMediaTime();
    }
    self.playing = playing;
}

- (NSString *)sourceName { return nil; }
- (NSString *)revealTitle { return nil; }
- (BOOL)canMute { return NO; }
- (BOOL)muted { return NO; }
- (BOOL)canPictureInPicture { return NO; }
- (void)playPause {}
- (void)pause {}
- (void)skipBack {}
- (void)skipForward {}
- (void)seekTo:(double)seconds {}
- (void)toggleMute {}
- (void)togglePictureInPicture {}
- (void)reveal {}
- (BOOL)shownIn:(NSWindow *)window { return NO; }

@end
