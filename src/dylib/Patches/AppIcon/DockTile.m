#import "AppIcon.h"
#import <objc/message.h>
#include <sys/stat.h>
#include <unistd.h>

static NSUInteger DPHandbacks, DPTileEpoch;
static BOOL DPSettingDockIcon, DPDrawsOwnTile;
static NSString *const DPOwnTileKey = @"appIconOwnTile";

// 0-2 default, 3-5 clear (3 auto, 5 dark), 6-8 tinted.
static unsigned DPIconStyle(void) {
    static Class configuration;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ configuration = NSClassFromString(@"SLSIconAppearanceConfiguration"); });
    SEL fetch = NSSelectorFromString(@"fetchCurrentIconAppearanceConfiguration"), theme = NSSelectorFromString(@"iconAppearanceTheme");
    id current = [configuration respondsToSelector:fetch] ? ((id (*)(id, SEL))objc_msgSend)(configuration, fetch) : nil;
    return [current respondsToSelector:theme] ? ((unsigned (*)(id, SEL))objc_msgSend)(current, theme) : 1;
}

static void DPSetTileImage(NSImage *image) {
    DPSettingDockIcon = YES;
    NSApp.applicationIconImage = image;
    if (!image) {
        NSApp.dockTile.contentView = nil;
        [NSApp.dockTile display];
    }
    DPSettingDockIcon = NO;
}

static NSString *DPLinkedCatalogFolder(struct stat *targetStat) {
    NSString *catalog = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Contents/Resources/Assets.car"];
    struct stat linkInfo;
    if (lstat(catalog.fileSystemRepresentation, &linkInfo) != 0 || !S_ISLNK(linkInfo.st_mode)) return nil;
    if (stat(catalog.fileSystemRepresentation, targetStat) != 0) return nil;
    return catalog.stringByResolvingSymlinksInPath.stringByDeletingLastPathComponent;
}

// LaunchServices pins the running app's icon to its launch-time catalog, so render a tiny bundle pointing at current.car instead.
// set-icon renames a fresh current.car into place, so its inode names the chosen icon.
static NSImage *DPTileIcon(unsigned style, BOOL dark) {
    NSBundle *bundle = NSBundle.mainBundle;
    NSString *bundlePath = bundle.bundlePath;
    struct stat currentStat;
    NSString *folder = DPLinkedCatalogFolder(&currentStat);
    NSString *currentCar = folder ? [folder stringByAppendingPathComponent:@"current.car"] : nil;
    NSFileManager *files = NSFileManager.defaultManager;
    if (!currentCar || ![files fileExistsAtPath:currentCar]) return [NSWorkspace.sharedWorkspace iconForFile:bundlePath];

    NSString *tiles = [folder stringByAppendingPathComponent:@"tiles"];
    NSString *name = [NSString stringWithFormat:@"%llu-%u-%d-%lu.app", (unsigned long long)currentStat.st_ino, style, dark, (unsigned long)DPTileEpoch];
    NSString *tile = [tiles stringByAppendingPathComponent:name];
    if (![files fileExistsAtPath:[tile stringByAppendingPathComponent:@"Contents/Info.plist"]]) {
        [files createDirectoryAtPath:tiles withIntermediateDirectories:YES attributes:nil error:NULL];
        for (NSString *old in [files contentsOfDirectoryAtPath:tiles error:NULL])
            if (![old isEqualToString:name]) [files removeItemAtPath:[tiles stringByAppendingPathComponent:old] error:NULL];
        NSString *incoming = [tile stringByAppendingString:@".new"];
        [files removeItemAtPath:incoming error:NULL];
        [files createDirectoryAtPath:[incoming stringByAppendingPathComponent:@"Contents/MacOS"] withIntermediateDirectories:YES attributes:nil error:NULL];
        [files createDirectoryAtPath:[incoming stringByAppendingPathComponent:@"Contents/Resources"] withIntermediateDirectories:YES attributes:nil error:NULL];
        // IconServices draws a generic icon unless the executable is a real Mach-O; a hard link costs nothing.
        NSString *home = folder.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
        NSString *stubDest = [incoming stringByAppendingPathComponent:@"Contents/MacOS/Stub"];
        for (NSString *stubSource in @[ [home stringByAppendingPathComponent:@"bin/diapatch"], DPAppSupport(@"DiaPatches/bin/diapatch") ?: @"", bundle.executablePath ?: @"" ]) {
            if (!stubSource.length || ![files isExecutableFileAtPath:stubSource]) continue;
            if (link(stubSource.fileSystemRepresentation, stubDest.fileSystemRepresentation) != 0) [files copyItemAtPath:stubSource toPath:stubDest error:NULL];
            break;
        }
        [files createSymbolicLinkAtPath:[incoming stringByAppendingPathComponent:@"Contents/Resources/Assets.car"] withDestinationPath:currentCar error:NULL];
        NSDictionary *info = @{
            @"CFBundleExecutable" : @"Stub",
            @"CFBundleIdentifier" : [NSString stringWithFormat:@"com.diapatches.tile.%llu.%u.%d.%lu", (unsigned long long)currentStat.st_ino, style, dark, (unsigned long)DPTileEpoch],
            @"CFBundlePackageType" : @"APPL",
            @"CFBundleIconName" : @"DiaChosenIcon",
        };
        [info writeToFile:[incoming stringByAppendingPathComponent:@"Contents/Info.plist"] atomically:YES];
        if (rename(incoming.fileSystemRepresentation, tile.fileSystemRepresentation) != 0) [files removeItemAtPath:incoming error:NULL];
    }
    NSImage *icon = [NSWorkspace.sharedWorkspace iconForFile:tile];
    return icon ?: [NSWorkspace.sharedWorkspace iconForFile:bundlePath];
}

static void DPDrawTile(void) {
    unsigned style = DPIconStyle();
    BOOL dark = style == 5 || (style == 3 && [NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]] == NSAppearanceNameDarkAqua);
    NSImage *icon = DPTileIcon(style, dark);
    icon.size = NSMakeSize(512, 512);
    DPSetTileImage(style >= 3 && style <= 5 ? DPClearTile(icon, dark) : icon);
}

static void DPIconStyleDidChange(NSNotification *note) {
    if (!DPDrawsOwnTile) return;
    DPTileEpoch++;
    DPDrawTile();
    NSUInteger current = ++DPHandbacks;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_MSEC * 500), dispatch_get_main_queue(), ^{
        if (current != DPHandbacks || !DPDrawsOwnTile) return;
        DPDrawsOwnTile = NO;
        [DPSettingsDefaults() removeObjectForKey:DPOwnTileKey];
        DPSetTileImage(nil);
        struct stat st;
        NSString *folder = DPLinkedCatalogFolder(&st);
        if (folder) [NSFileManager.defaultManager removeItemAtPath:[folder stringByAppendingPathComponent:@"tiles"] error:NULL];
    });
}

void DPDrawOwnTile(void) {
    DPDrawsOwnTile = YES;
    [DPSettingsDefaults() setBool:YES forKey:DPOwnTileKey];
    DPDrawTile();
}

BOOL DPOwnTileInDock(void) { return [DPSettingsDefaults() boolForKey:DPOwnTileKey]; }

static void DPDockTile_setContentView(NSDockTile *self, SEL _cmd, NSView *view) {
    if (!DPAppIcon.on || DPSettingDockIcon) DPCallOriginal(DPDockTile_setContentView, self, view);
}

void DPInstallDockTile(void) {
    DPHook("NSDockTile", @selector(setContentView:), (IMP)DPDockTile_setContentView);
    [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:@"NSWorkspaceIconAppearanceConfigurationDidChangeNotification" object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { DPIconStyleDidChange(note); }];
    [NSDistributedNotificationCenter.defaultCenter addObserverForName:@"AppleInterfaceThemeChangedNotification" object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { DPIconStyleDidChange(note); }];
}
