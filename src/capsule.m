// The pill at the bottom of the screen: a small wave, and one line that runs to the left as words come.
// It never takes the keyboard or the mouse.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#include "mac.h"

// Looks, matched in voice.blood.
enum { LOOK_LISTEN = 0, LOOK_WORK = 1, LOOK_NOTE = 2, LOOK_HINT = 3 };

/// The panel is always this large and clear. Only the pill inside changes.
static const CGFloat PANEL_WIDTH = 520, PANEL_HEIGHT = 80;
static const CGFloat WIDTH = 360, HEIGHT = 38, SIDE = 16, SIZE = 13;
static const CGFloat BAR = 2, GAP = 2.5, TALL = 14, MARK = SIDE + WAVE_BARS * BAR + (WAVE_BARS - 1) * GAP + 11;
/// The line melts at its ends. Its newest word rests clear of the right one.
static const CGFloat FADE_LEFT = 48, FADE_RIGHT = 24, REST = 12;
static const CFTimeInterval RUN_S = 0.45, GROW_S = 0.28, NOTE_S = 4;
/// A line this much shorter is another text, not a guess heard anew.
static const CGFloat ANOTHER = 120;
/// Only the end of a long speech is laid out. It is cut rarely, so the line can start anew unseen.
enum { KEPT = 300 };

static NSPanel *g_capsule;
static CALayer *g_pill, *g_wave, *g_box, *g_bars[WAVE_BARS];
static CATextLayer *g_line;
static CAGradientLayer *g_melt;
static NSTextField *g_note;
static CGFloat g_line_width;
static uint64_t g_shown_as;
/// Counts what was shown, so an old note doesn't hide what came after it.
static uint64_t g_turn;

static bool is_calm(void) { return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion; }

/// Runs `change` in `seconds`, or at once.
static void in(CFTimeInterval seconds, void (^change)(void)) {
    [CATransaction begin];
    CATransaction.disableActions = seconds == 0 || is_calm();
    CATransaction.animationDuration = seconds;
    CATransaction.animationTimingFunction = [CAMediaTimingFunction functionWithControlPoints:0.2 :0.8 :0.2 :1];
    change();
    [CATransaction commit];
}

static void lay_bars(const float *levels) {
    in(0.09, ^{ for (int i = 0; i < WAVE_BARS; i++) g_bars[i].bounds = CGRectMake(0, 0, BAR, BAR + (TALL - BAR) * (levels ? levels[i] : 0)); });
}

static void build(void) {
    g_capsule = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, PANEL_WIDTH, PANEL_HEIGHT) styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:YES];
    g_capsule.level = NSStatusWindowLevel;
    g_capsule.opaque = NO;
    g_capsule.backgroundColor = NSColor.clearColor;
    g_capsule.hasShadow = NO;
    g_capsule.ignoresMouseEvents = YES;
    g_capsule.hidesOnDeactivate = NO;
    g_capsule.alphaValue = 0;
    g_capsule.animationBehavior = NSWindowAnimationBehaviorNone;
    g_capsule.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorIgnoresCycle;
    g_capsule.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    NSView *view = g_capsule.contentView;
    view.wantsLayer = YES;

    // Flat and dark, to be read over anything.
    g_pill = [CALayer layer];
    g_pill.backgroundColor = [NSColor colorWithWhite:0 alpha:0.88].CGColor;
    g_pill.borderColor = [NSColor colorWithWhite:1 alpha:0.09].CGColor;
    g_pill.borderWidth = 1;
    g_pill.cornerRadius = HEIGHT / 2;
    g_pill.cornerCurve = kCACornerCurveContinuous;
    g_pill.anchorPoint = CGPointMake(0.5, 0);
    g_pill.masksToBounds = YES;
    [view.layer addSublayer:g_pill];

    g_wave = [CALayer layer];
    g_wave.frame = CGRectMake(SIDE, 0, MARK - SIDE, HEIGHT);
    for (int i = 0; i < WAVE_BARS; i++) {
        CALayer *bar = g_bars[i] = [CALayer layer];
        bar.backgroundColor = NSColor.whiteColor.CGColor;
        bar.cornerRadius = BAR / 2;
        bar.position = CGPointMake(BAR / 2 + i * (BAR + GAP), HEIGHT / 2);
        bar.bounds = CGRectMake(0, 0, BAR, BAR);
        [g_wave addSublayer:bar];
    }
    [g_pill addSublayer:g_wave];

    g_line = [CATextLayer layer];
    g_line.anchorPoint = CGPointZero;
    g_line.actions = @{ @"contents": NSNull.null, @"bounds": NSNull.null, @"position": NSNull.null };
    g_melt = [CAGradientLayer layer];
    g_melt.startPoint = CGPointMake(0, 0.5);
    g_melt.endPoint = CGPointMake(1, 0.5);
    CGFloat width = WIDTH - MARK - SIDE / 2;
    g_melt.locations = @[@0, @(FADE_LEFT / width), @(1 - FADE_RIGHT / width), @1];
    g_box = [CALayer layer];
    g_box.frame = CGRectMake(MARK, 0, width, HEIGHT);
    g_melt.frame = g_box.bounds;
    g_box.mask = g_melt;
    [g_box addSublayer:g_line];
    [g_pill addSublayer:g_box];

    g_note = [NSTextField wrappingLabelWithString:@""];
    g_note.font = [NSFont systemFontOfSize:SIZE];
    g_note.textColor = NSColor.whiteColor;
    g_note.alignment = NSTextAlignmentCenter;
    g_note.selectable = NO;
    [view addSubview:g_note];
}

static NSAttributedString *painted(NSString *all, NSUInteger sure) {
    NSFont *font = [NSFont systemFontOfSize:SIZE];
    NSMutableAttributedString *out = [[NSMutableAttributedString alloc] initWithString:all attributes:@{ NSFontAttributeName: font, NSForegroundColorAttributeName: NSColor.whiteColor }];
    // What may still change is dim.
    if (sure < all.length) [out addAttribute:NSForegroundColorAttributeName value:[NSColor colorWithWhite:1 alpha:0.45] range:NSMakeRange(sure, all.length - sure)];
    return out;
}

/// Puts `all` on the line, its end in sight. The first `sure` letters won't change any more.
static void run_line(NSString *all, NSUInteger sure, bool fresh) {
    all = [all stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    if (all.length > KEPT * 2) {
        NSUInteger cut = (all.length / KEPT - 1) * KEPT;
        NSRange blank = [all rangeOfString:@" " options:0 range:NSMakeRange(cut, all.length - cut)];
        cut = blank.location == NSNotFound ? [all rangeOfComposedCharacterSequenceAtIndex:cut].location : NSMaxRange(blank);
        all = [all substringFromIndex:cut];
        sure = sure > cut ? sure - cut : 0;
    }
    NSAttributedString *text = painted(all, MIN(sure, all.length));
    NSSize size = text.size;
    CGFloat width = ceil(size.width) + 1, tall = ceil(size.height), shrink = g_line_width - width;
    bool another = fresh || shrink > ANOTHER;
    CGFloat was = g_line.position.x, to = MIN(0, g_box.bounds.size.width - REST - width);
    // A guess that got a little shorter holds still, so the line never rocks back.
    if (!another && to > was) to = was;
    g_line_width = width;
    in(0, ^{
        g_line.contentsScale = g_capsule.backingScaleFactor;
        g_line.string = text;
        g_line.bounds = CGRectMake(0, 0, width, tall);
        g_line.position = CGPointMake(to, round((HEIGHT - tall) / 2));
    });
    if (another) [g_line removeAllAnimations];
    else if (to != was && !is_calm()) {
        // Added to those still running, so new words push the line on instead of starting it over.
        CABasicAnimation *run = [CABasicAnimation animationWithKeyPath:@"position.x"];
        run.additive = YES;
        run.fromValue = @(was - to);
        run.toValue = @0;
        run.duration = RUN_S;
        run.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.3 :0.6 :0.3 :1];
        [g_line addAnimation:run forKey:nil];
    }
    // The first words stay clear until the line moves.
    id clear = (id)NSColor.clearColor.CGColor, solid = (id)NSColor.blackColor.CGColor;
    in(another ? 0 : 0.3, ^{ g_melt.colors = @[to < 0 ? clear : solid, solid, solid, clear]; });
}

/// The wave that runs while there is nothing to hear.
static void set_working(bool on) {
    if (on == ([g_bars[0] animationForKey:@"work"] != nil)) return;
    if (on) lay_bars(NULL);
    for (int i = 0; i < WAVE_BARS; i++) {
        if (!on) { [g_bars[i] removeAnimationForKey:@"work"]; continue; }
        CAKeyframeAnimation *swell = [CAKeyframeAnimation animationWithKeyPath:@"bounds.size.height"];
        swell.values = is_calm() ? @[@(TALL * 0.4), @(TALL * 0.4)] : @[@(BAR), @(TALL * 0.7), @(BAR), @(BAR)];
        swell.keyTimes = is_calm() ? @[@0, @1] : @[@0, @0.2, @0.4, @1];
        swell.calculationMode = kCAAnimationCubic;
        swell.duration = 1.1;
        swell.repeatCount = HUGE_VALF;
        swell.timeOffset = 1.1 - i * 0.09;
        [g_bars[i] addAnimation:swell forKey:@"work"];
    }
}

/// The pill grows out of the bottom edge of its place, or sinks back into it.
static bool g_leaving;
static void swell(CGFloat from, CGFloat to, CFTimeInterval seconds, CGFloat bounce) {
    if (is_calm()) return;
    CASpringAnimation *grow = [[CASpringAnimation alloc] initWithPerceptualDuration:seconds bounce:bounce];
    grow.keyPath = @"transform.scale";
    grow.fromValue = @(from);
    grow.toValue = @(to);
    grow.duration = grow.settlingDuration;
    // Held small until the panel is gone, or it would jump back for a frame.
    grow.fillMode = kCAFillModeForwards;
    grow.removedOnCompletion = to == 1;
    [g_pill addAnimation:grow forKey:@"swell"];
}

static void hide(void) {
    uint64_t turn = ++g_turn;
    g_leaving = true;
    swell(1, 0.9, 0.2, 0);
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *how) { how.duration = 0.15; g_capsule.animator.alphaValue = 0; }
                        completionHandler:^{ if (turn == g_turn) { [g_capsule orderOut:nil]; set_working(false); } }];
}

void capsule_hide(void) { @autoreleasepool { if (g_capsule.visible) hide(); } }

/// Shows `text`: words being heard, words being worked on, a note that goes away by itself, or a hint
/// that waits for the first word. The first `sure` bytes of what is heard won't change any more.
void capsule_show(uint64_t look, const uint8_t *bytes, size_t len, uint64_t sure) {
    @autoreleasepool {
        if (!g_capsule) build();
        uint64_t turn = ++g_turn;
        NSString *all = text(bytes, len) ?: @"";
        NSUInteger settled = look == LOOK_HINT ? 0 : (text(bytes, MIN(sure, len)) ?: @"").length;
        bool was = g_capsule.visible && g_capsule.alphaValue > 0, note = look == LOOK_NOTE;
        bool fresh = !was || g_shown_as == LOOK_HINT || g_shown_as == LOOK_NOTE || look == LOOK_HINT;
        g_shown_as = look;
        if (!was) {
            lay_bars(NULL);
            NSScreen *screen = NSScreen.mainScreen;
            for (NSScreen *each in NSScreen.screens) if (NSMouseInRect(NSEvent.mouseLocation, each.frame, NO)) screen = each;
            [g_capsule setFrameOrigin:NSMakePoint(round(NSMidX(screen.visibleFrame) - PANEL_WIDTH / 2), NSMinY(screen.visibleFrame) + 24)];
        }
        CGFloat width = WIDTH, tall = HEIGHT;
        g_note.hidden = !note;
        g_note.stringValue = note ? all : @"";
        if (note) {
            NSSize size = [g_note.cell cellSizeForBounds:NSMakeRect(0, 0, PANEL_WIDTH - SIDE * 2 - 2, 60)];
            width = ceil(size.width) + SIDE * 2 + 2;
            tall = MAX(HEIGHT, ceil(size.height) + 20);
            g_note.frame = NSMakeRect((PANEL_WIDTH - width) / 2 + SIDE, (tall - ceil(size.height)) / 2, width - SIDE * 2, ceil(size.height));
        } else {
            run_line(all, settled, fresh);
            // Without words it is only as wide as it has to be.
            if (!all.length) width = MARK - 11 + SIDE;
            else if (look == LOOK_HINT) width = MIN(WIDTH, MARK + g_line_width + SIDE);
        }
        set_working(look == LOOK_WORK);
        in(was ? GROW_S : 0, ^{
            g_pill.position = CGPointMake(PANEL_WIDTH / 2, 0);
            g_pill.bounds = CGRectMake(0, 0, width, tall);
            g_wave.opacity = note ? 0 : 1;
            g_box.opacity = note || !all.length ? 0 : 1;
        });
        // A hint fits, so nothing of it melts.
        if (look == LOOK_HINT) in(0, ^{ id solid = (id)NSColor.blackColor.CGColor; g_melt.colors = @[solid, solid, solid, solid]; });
        if (!was) swell(0.86, 1, 0.3, 0.25);
        else if (g_leaving) swell(0.95, 1, 0.2, 0);
        g_leaving = false;
        [g_capsule orderFrontRegardless];
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *how) { how.duration = was ? 0 : 0.12; g_capsule.animator.alphaValue = 1; }];
        if (note) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NOTE_S * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (turn == g_turn) hide(); });
    }
}

void capsule_levels(const float *levels) {
    if (g_capsule.visible && (g_shown_as == LOOK_LISTEN || g_shown_as == LOOK_HINT)) lay_bars(levels);
}
