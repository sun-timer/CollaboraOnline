#import "MobileDocumentPanelLayout.h"
#import <objc/runtime.h>

static const void *MobilePanelTrackerKey = &MobilePanelTrackerKey;
static const void *MobilePanelTransitionKey = &MobilePanelTransitionKey;

@interface MobilePanelLayoutProbe : UIView
@property (nonatomic, copy) dispatch_block_t onLayout;
@end
@implementation MobilePanelLayoutProbe
- (void)layoutSubviews { [super layoutSubviews]; if (self.onLayout) self.onLayout(); }
@end

@interface MobilePanelConstraintTracker : NSObject
@property (nonatomic, weak) UIView *panel;
@property (nonatomic, weak) UIView *host;
@property (nonatomic, strong) MobilePanelLayoutProbe *probe;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *portrait;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *landscape;
@property (nonatomic) BOOL sidePanel;
- (void)update;
@end
@implementation MobilePanelConstraintTracker
- (void)update {
    UIView *host = self.host;
    if (!host || host.bounds.size.width <= 0 || host.bounds.size.height <= 0) return;
    BOOL landscape = host.bounds.size.width > host.bounds.size.height;
    if (landscape == self.sidePanel) return;
    self.sidePanel = landscape;
    [NSLayoutConstraint deactivateConstraints:landscape ? self.portrait : self.landscape];
    [NSLayoutConstraint activateConstraints:landscape ? self.landscape : self.portrait];
    self.panel.layer.cornerRadius = landscape ? 16 : 24;
    self.panel.layer.maskedCorners = landscape ? (kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner |
        kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner) : (kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner);
}
@end

static void TrackPanel(UIView *panel, UIView *host, NSArray<NSLayoutConstraint *> *portraitConstraints, BOOL centered) {
    MobilePanelConstraintTracker *old = objc_getAssociatedObject(panel, MobilePanelTrackerKey);
    if (old) {
        [NSLayoutConstraint deactivateConstraints:old.landscape];
        [NSLayoutConstraint deactivateConstraints:old.portrait];
        [old.probe removeFromSuperview];
    }
    MobilePanelConstraintTracker *tracker = [MobilePanelConstraintTracker new];
    tracker.panel = panel; tracker.host = host; tracker.portrait = portraitConstraints;
    UILayoutGuide *safe = host.safeAreaLayoutGuide;
    NSLayoutConstraint *width = [panel.widthAnchor constraintEqualToConstant:375];
    width.priority = 750;
    tracker.landscape = @[
        [panel.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [panel.leadingAnchor constraintGreaterThanOrEqualToAnchor:safe.leadingAnchor constant:12],
        width,
        [panel.topAnchor constraintEqualToAnchor:safe.topAnchor constant:12],
        [panel.bottomAnchor constraintEqualToAnchor:host.keyboardLayoutGuide.topAnchor constant:-12],
    ];
    if (centered) {
        NSLayoutConstraint *height = [panel.heightAnchor constraintEqualToConstant:313];
        height.priority = 750;
        NSLayoutConstraint *centerY = [panel.centerYAnchor constraintEqualToAnchor:host.centerYAnchor];
        centerY.priority = 750;
        tracker.landscape = @[
            [panel.centerXAnchor constraintEqualToAnchor:host.centerXAnchor], centerY, width, height,
            [panel.leadingAnchor constraintGreaterThanOrEqualToAnchor:safe.leadingAnchor constant:12],
            [panel.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-12],
            [panel.topAnchor constraintGreaterThanOrEqualToAnchor:safe.topAnchor constant:12],
            [panel.bottomAnchor constraintLessThanOrEqualToAnchor:host.keyboardLayoutGuide.topAnchor constant:-12],
        ];
    }
    MobilePanelLayoutProbe *probe = [[MobilePanelLayoutProbe alloc] initWithFrame:host.bounds];
    probe.userInteractionEnabled = NO;
    probe.backgroundColor = UIColor.clearColor;
    probe.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    __weak MobilePanelConstraintTracker *weakTracker = tracker;
    probe.onLayout = ^{ [weakTracker update]; };
    tracker.probe = probe;
    [host insertSubview:probe atIndex:0];
    objc_setAssociatedObject(panel, MobilePanelTrackerKey, tracker, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [NSLayoutConstraint activateConstraints:portraitConstraints];
    [tracker update];
}

void MobileTrackDocumentPanel(UIView *panel, UIView *host, NSArray<NSLayoutConstraint *> *portraitConstraints) {
    TrackPanel(panel, host, portraitConstraints, NO);
}
void MobileTrackCenteredDocumentPanel(UIView *panel, UIView *host, NSArray<NSLayoutConstraint *> *portraitConstraints) {
    TrackPanel(panel, host, portraitConstraints, YES);
}

@interface MobileDocumentPresentation : UIPresentationController <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIView *dimming;
@property (nonatomic) CGRect keyboardFrame;
@property (nonatomic) BOOL expanded;
@end
@implementation MobileDocumentPresentation
- (CGRect)frameOfPresentedViewInContainerView {
    UIView *container = self.containerView;
    CGRect bounds = container.bounds;
    UIEdgeInsets safe = container.safeAreaInsets;
    CGFloat top = CGRectGetMinY(bounds) + safe.top + 12;
    CGFloat bottom = CGRectGetMaxY(bounds) - safe.bottom - 12;
    if (!CGRectIsEmpty(self.keyboardFrame)) {
        CGRect keyboard = [container convertRect:self.keyboardFrame fromView:nil];
        CGRect overlap = CGRectIntersection(bounds, keyboard);
        if (!CGRectIsNull(overlap) && CGRectGetMaxY(overlap) >= CGRectGetMaxY(bounds) - safe.bottom)
            bottom = MIN(bottom, CGRectGetMinY(overlap) - 12);
    }
    BOOL landscape = bounds.size.width > bounds.size.height;
    CGFloat width = landscape ? MIN(375, MAX(1, bounds.size.width - safe.left - safe.right - 24)) : bounds.size.width;
    CGFloat height = MAX(1, bottom - top);
    if (!landscape && !self.expanded) height = MIN(height, bounds.size.height * 0.5);
    return CGRectMake(landscape ? CGRectGetMaxX(bounds) - safe.right - 12 - width : CGRectGetMinX(bounds),
        landscape ? top : bottom - height + 12, width, height);
}
- (void)presentationTransitionWillBegin {
    self.dimming = [[UIView alloc] initWithFrame:self.containerView.bounds];
    self.dimming.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.dimming addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(close)]];
    [self.containerView insertSubview:self.dimming atIndex:0];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardChanged:)
        name:UIKeyboardWillChangeFrameNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardChanged:)
        name:UIKeyboardWillHideNotification object:nil];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pan:)];
    pan.delegate = self;
    [self.presentedView addGestureRecognizer:pan];
}
- (void)containerViewWillLayoutSubviews {
    [super containerViewWillLayoutSubviews];
    self.presentedView.frame = self.frameOfPresentedViewInContainerView;
    self.presentedView.layer.cornerRadius = 16;
    self.presentedView.clipsToBounds = YES;
    self.dimming.backgroundColor = [UIColor colorWithWhite:0 alpha:
        self.containerView.bounds.size.width > self.containerView.bounds.size.height ? 0 : 0.32];
}
- (void)keyboardChanged:(NSNotification *)notification {
    self.keyboardFrame = [notification.name isEqual:UIKeyboardWillHideNotification] ? CGRectZero :
        [notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    [UIView animateWithDuration:[notification.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue]
        animations:^{ [self.containerView setNeedsLayout]; [self.containerView layoutIfNeeded]; }];
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
    return [gesture locationInView:self.presentedView].y <= 48;
}
- (void)pan:(UIPanGestureRecognizer *)gesture {
    // Reserve only the header for sheet gestures; list/text scrolling keeps its own gestures.
    if (gesture.state != UIGestureRecognizerStateEnded) return;
    CGFloat movement = [gesture translationInView:self.presentedView].y;
    if (movement > 80) {
        if (self.expanded) { self.expanded = NO; [self.containerView setNeedsLayout]; }
        else [self close];
    }
    else if (movement < -30) { self.expanded = YES; [self.containerView setNeedsLayout]; }
}
- (void)close { [self.presentedViewController dismissViewControllerAnimated:YES completion:nil]; }
- (void)dismissalTransitionDidEnd:(BOOL)completed {
    if (completed) { [[NSNotificationCenter defaultCenter] removeObserver:self]; [self.dimming removeFromSuperview]; }
}
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }
@end

@interface MobileDocumentTransition : NSObject <UIViewControllerTransitioningDelegate>
@end
@implementation MobileDocumentTransition
- (UIPresentationController *)presentationControllerForPresentedViewController:(UIViewController *)presented
    presentingViewController:(UIViewController *)presenting sourceViewController:(UIViewController *)source {
    return [[MobileDocumentPresentation alloc] initWithPresentedViewController:presented presentingViewController:presenting];
}
@end

void MobilePresentDocumentPanel(UIViewController *panel, UIViewController *host) {
    MobileDocumentTransition *transition = [MobileDocumentTransition new];
    objc_setAssociatedObject(panel, MobilePanelTransitionKey, transition, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    panel.modalPresentationStyle = UIModalPresentationCustom;
    panel.transitioningDelegate = transition;
    [host presentViewController:panel animated:YES completion:nil];
}
