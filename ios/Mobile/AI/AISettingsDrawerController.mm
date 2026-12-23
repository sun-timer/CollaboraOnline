#import "AppDelegate.h"
// -*- Mode: ObjC++; tab-width: 4; indent-tabs-mode: nil; c-basic-offset: 4 -*-
/*
 * Copyright the Collabora Online contributors.
 *
 * SPDX-License-Identifier: MPL-2.0
 */

#import "AISettingsDrawerController.h"
#import <math.h>
#import <limits.h>
#import "../KeyboardAccessory.h"
#import <WebKit/WebKit.h>

#import "AIModelConfigStore.h"
#import "AISettingsDrawerIcons.h"
#import "Settings/AboutViewController.h"
#import "Settings/AppIcons.h"
#import "Settings/ClearCacheViewController.h"
#import "LocalModelStore.h"
#import "LocalModelViewController.h"
#import "Settings/AppToastPresenter.h"
#import "Settings/ProfileSettingsViewController.h"

static const CGFloat kDrawerWidth = 320.0;

static UIColor *AIDrawerColorPanelBg(void) {
    return [UIColor colorWithRed:243.0 / 255.0 green:243.0 / 255.0 blue:243.0 / 255.0 alpha:1];
}
static UIColor *AIDrawerColorCardBg(void) {
    return [UIColor colorWithRed:242.0 / 255.0 green:243.0 / 255.0 blue:245.0 / 255.0 alpha:1];
}
static UIColor *AIDrawerColorOrange(void) {
    return [UIColor colorWithRed:250.0 / 255.0 green:98.0 / 255.0 blue:0 alpha:1];
}
static UIColor *AIDrawerColorTextPrimary(void) {
    return [UIColor colorWithRed:16.0 / 255.0 green:16.0 / 255.0 blue:16.0 / 255.0 alpha:1];
}
static UIColor *AIDrawerColorTextSecondary(void) {
    return [UIColor colorWithRed:106.0 / 255.0 green:106.0 / 255.0 blue:106.0 / 255.0 alpha:1];
}

static UIView *AIDrawerDivider(void) {
    UIView *line = [[UIView alloc] init];
    line.translatesAutoresizingMaskIntoConstraints = NO;
    line.backgroundColor = [UIColor colorWithWhite:0 alpha:0.1];
    [line.heightAnchor constraintEqualToConstant:1.0 / UIScreen.mainScreen.scale].active = YES;
    return line;
}

static UIView *AIDrawerHairline(void) {
    UIView *line = [[UIView alloc] init];
    line.translatesAutoresizingMaskIntoConstraints = NO;
    line.backgroundColor = [UIColor colorWithRed:216.0 / 255.0 green:216.0 / 255.0 blue:216.0 / 255.0 alpha:1];
    [line.heightAnchor constraintEqualToConstant:1.0 / UIScreen.mainScreen.scale].active = YES;
    return line;
}
static NSString *const kProfileNameKey = @"USER_PROFILE_NAME";
static NSString *const kAvatarFileName = @"ai_profile_avatar.jpg";

@interface AISettingsDrawerController () <UITextFieldDelegate, UIGestureRecognizerDelegate>
@property (nonatomic) MobileOrientationPolicy previousOrientationPolicy;
@property (nonatomic) BOOL orientationCaptured;
@property (weak, nonatomic) UIViewController *host;
@property (strong, nonatomic, readwrite) UIScreenEdgePanGestureRecognizer *edgePanGesture;
@property (strong, nonatomic) AIModelConfigStore *modelStore;
@property (assign, nonatomic) BOOL open;
@property (assign, nonatomic) BOOL modelsExpanded;
@property (assign, nonatomic) AIModelType editingType;
@property (strong, nonatomic) UIView *dimmingView;
@property (strong, nonatomic) UIView *panelView;
@property (strong, nonatomic) NSLayoutConstraint *panelLeading;
@property (strong, nonatomic) UIView *configPanel;
@property (strong, nonatomic) NSLayoutConstraint *configLeading;
@property (strong, nonatomic) UIImageView *avatarView;
@property (strong, nonatomic) UILabel *nameLabel;
@property (strong, nonatomic) UIView *modelsBody;
@property (strong, nonatomic) NSLayoutConstraint *modelsBodyHeight;
@property (strong, nonatomic) UIImageView *chevronView;
@property (strong, nonatomic) NSMutableDictionary<NSNumber *, UILabel *> *modelValueLabels;
@property (strong, nonatomic) NSMutableDictionary<NSNumber *, UIView *> *modelRowBackgrounds;
@property (strong, nonatomic) UIButton *profileEditButton;
@property (strong, nonatomic) UILabel *localStatusLabel;
@property (strong, nonatomic) UIButton *localRowButton;
@property (strong, nonatomic) UIStackView *configStack;
@property (strong, nonatomic) UIButton *configCancelButton;
@property (strong, nonatomic) UIButton *configSaveFooterButton;
@property (strong, nonatomic) UILabel *configTitleLabel;
@property (strong, nonatomic) UITextField *configNameField;
@property (strong, nonatomic) UITextField *providerField;
@property (strong, nonatomic) UITextField *urlField;
@property (strong, nonatomic) UISegmentedControl *endpointModeControl;
@property (strong, nonatomic) UILabel *endpointPreviewLabel;
@property (strong, nonatomic) UITextField *apiKeyField;
@property (strong, nonatomic) UITextField *modelNameField;
@property (assign, nonatomic) BOOL configDetailsVisible;
@property (strong, nonatomic) NSMutableDictionary<NSString *, UISlider *> *samplingSliders;
@property (strong, nonatomic) UITextField *topPParameterField;
@property (strong, nonatomic) UITextField *temperatureParameterField;
@property (strong, nonatomic) UITextField *presenceParameterField;
@property (strong, nonatomic) UITextField *frequencyParameterField;
@property (strong, nonatomic) UITextField *maxTokensParameterField;
@property (strong, nonatomic) UITextField *seedParameterField;
@property (strong, nonatomic) UILabel *topPValue;
@property (strong, nonatomic) UILabel *temperatureValue;
@property (strong, nonatomic) UILabel *presenceValue;
@property (strong, nonatomic) UILabel *frequencyValue;
@property (strong, nonatomic) UILabel *maxTokensValue;
@property (strong, nonatomic) UILabel *seedValue;
@end

@implementation AISettingsDrawerController

+ (instancetype)attachToHost:(UIViewController *)host {
    AISettingsDrawerController *drawer = [[AISettingsDrawerController alloc] init];
    drawer.host = host;
    drawer.modelStore = [[AIModelConfigStore alloc] init];
    drawer.modelValueLabels = [NSMutableDictionary dictionary];
    drawer.modelRowBackgrounds = [NSMutableDictionary dictionary];
    [host addChildViewController:drawer];
    drawer.view.frame = host.view.bounds;
    drawer.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [host.view addSubview:drawer.view];
    [drawer didMoveToParentViewController:host];
    UIScreenEdgePanGestureRecognizer *edge = [[UIScreenEdgePanGestureRecognizer alloc]
        initWithTarget:drawer action:@selector(handleEdgePan:)];
    edge.edges = UIRectEdgeLeft;
    edge.delegate = drawer;
    drawer.edgePanGesture = edge;
    [host.view addGestureRecognizer:edge];
    return drawer;
}

- (void)requireFailureOfScrollViewGestures:(UIScrollView *)scrollView {
    if (scrollView == nil || self.edgePanGesture == nil) {
        return;
    }
    [scrollView.panGestureRecognizer requireGestureRecognizerToFail:self.edgePanGesture];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return gestureRecognizer == self.edgePanGesture;
}

- (void)loadView {
    UIView *root = [[UIView alloc] init];
    root.backgroundColor = UIColor.clearColor;
    self.view = root;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.userInteractionEnabled = NO;

    self.dimmingView = [[UIView alloc] init];
    self.dimmingView.translatesAutoresizingMaskIntoConstraints = NO;
    self.dimmingView.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.35];
    self.dimmingView.alpha = 0;
    [self.view addSubview:self.dimmingView];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(closeDrawer)];
    [self.dimmingView addGestureRecognizer:tap];

    CGFloat width = MIN(kDrawerWidth, [UIScreen mainScreen].bounds.size.width * 0.92);
    self.panelView = [[UIView alloc] init];
    self.panelView.translatesAutoresizingMaskIntoConstraints = NO;
    self.panelView.backgroundColor = AIDrawerColorPanelBg();
    [self.view addSubview:self.panelView];

    self.configPanel = [[UIView alloc] init];
    self.configPanel.translatesAutoresizingMaskIntoConstraints = NO;
    self.configPanel.backgroundColor = UIColor.whiteColor;
    self.configPanel.userInteractionEnabled = NO;
    self.configPanel.accessibilityIdentifier = @"aiSettings.modelConfigDetail";
    self.configPanel.accessibilityElementsHidden = YES;
    [self.view addSubview:self.configPanel];

    self.panelLeading = [self.panelView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:-width];
    self.configLeading = [self.configPanel.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:-width];

    [NSLayoutConstraint activateConstraints:@[
        [self.dimmingView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.dimmingView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [self.dimmingView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.dimmingView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.panelView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.panelView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [self.panelView.widthAnchor constraintEqualToConstant:width],
        self.panelLeading,
        [self.configPanel.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.configPanel.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [self.configPanel.widthAnchor constraintEqualToConstant:width],
        self.configLeading,
    ]];

    [self buildDrawerContent];
    [self buildConfigContent];
    [self reloadProfile];
    [self reloadLocalModelStatus];
    [self reloadModelRows];
    self.modelsExpanded = YES;
    [self applyModelsExpandedStateAnimated:NO];
}

- (UIColor *)accentColor {
    return AIDrawerColorOrange();
}

- (void)buildDrawerContent {
    UILayoutGuide *safe = self.panelView.safeAreaLayoutGuide;

    UIView *profile = [[UIView alloc] init];
    profile.translatesAutoresizingMaskIntoConstraints = NO;
    profile.backgroundColor = UIColor.whiteColor;
    profile.accessibilityIdentifier = @"aiDrawerProfile";
    [self.panelView addSubview:profile];

    self.avatarView = [[UIImageView alloc] init];
    self.avatarView.translatesAutoresizingMaskIntoConstraints = NO;
    self.avatarView.backgroundColor = AIDrawerColorOrange();
    self.avatarView.layer.cornerRadius = 20;
    self.avatarView.clipsToBounds = YES;
    self.avatarView.contentMode = UIViewContentModeScaleAspectFill;
    [profile addSubview:self.avatarView];

    self.nameLabel = [[UILabel alloc] init];
    self.nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.nameLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    self.nameLabel.textColor = AIDrawerColorTextPrimary();
    self.nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    self.nameLabel.numberOfLines = 1;
    [self.nameLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow
                                                   forAxis:UILayoutConstraintAxisHorizontal];
    [profile addSubview:self.nameLabel];

    self.profileEditButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.profileEditButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.profileEditButton setImage:[AISettingsDrawerIcons iconNamed:@"profile-edit" size:20]
                            forState:UIControlStateNormal];
    self.profileEditButton.tintColor = AIDrawerColorTextPrimary();
    self.profileEditButton.accessibilityLabel = @"编辑昵称";
    [self.profileEditButton addTarget:self action:@selector(editProfile) forControlEvents:UIControlEventTouchUpInside];
    [profile addSubview:self.profileEditButton];

    UIView *profileDivider = AIDrawerHairline();
    [profile addSubview:profileDivider];

    UIScrollView *scroll = [[UIScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.panelView addSubview:scroll];

    UIView *card = [[UIView alloc] init];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.layer.cornerRadius = 8;
    card.backgroundColor = AIDrawerColorCardBg();
    [scroll addSubview:card];

    UIButton *header = [UIButton buttonWithType:UIButtonTypeCustom];
    header.translatesAutoresizingMaskIntoConstraints = NO;
    header.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [header addTarget:self action:@selector(toggleModels) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:header];

    UIImageView *headerIcon = [[UIImageView alloc] initWithImage:[AISettingsDrawerIcons iconNamed:@"config-header" size:48]];
    headerIcon.translatesAutoresizingMaskIntoConstraints = NO;
    headerIcon.contentMode = UIViewContentModeScaleAspectFit;
    headerIcon.userInteractionEnabled = NO;
    [header addSubview:headerIcon];

    UILabel *title = [[UILabel alloc] init];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    title.text = @"AI 模型配置";
    title.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    title.textColor = AIDrawerColorTextPrimary();
    title.userInteractionEnabled = NO;
    [header addSubview:title];

    UILabel *desc = [[UILabel alloc] init];
    desc.translatesAutoresizingMaskIntoConstraints = NO;
    desc.text = @"点击展开以添加或编辑模型";
    desc.font = [UIFont systemFontOfSize:10];
    desc.textColor = AIDrawerColorTextSecondary();
    desc.numberOfLines = 2;
    desc.userInteractionEnabled = NO;
    [header addSubview:desc];

    self.chevronView = [[UIImageView alloc] initWithImage:[AISettingsDrawerIcons iconNamed:@"chevron-up" size:20]];
    self.chevronView.translatesAutoresizingMaskIntoConstraints = NO;
    self.chevronView.contentMode = UIViewContentModeCenter;
    self.chevronView.userInteractionEnabled = NO;
    [header addSubview:self.chevronView];

    UIView *headerDivider = AIDrawerDivider();
    [card addSubview:headerDivider];

    self.modelsBody = [[UIView alloc] init];
    self.modelsBody.translatesAutoresizingMaskIntoConstraints = NO;
    self.modelsBody.clipsToBounds = YES;
    [card addSubview:self.modelsBody];

    UILabel *hint = [[UILabel alloc] init];
    hint.translatesAutoresizingMaskIntoConstraints = NO;
    hint.text = @"请选择要配置的模型";
    hint.font = [UIFont systemFontOfSize:12];
    hint.textColor = AIDrawerColorTextSecondary();
    [self.modelsBody addSubview:hint];

    UIStackView *rows = [[UIStackView alloc] init];
    rows.translatesAutoresizingMaskIntoConstraints = NO;
    rows.axis = UILayoutConstraintAxisVertical;
    rows.spacing = 4;
    [self.modelsBody addSubview:rows];

    NSArray *types = @[ @(AIModelTypeBase), @(AIModelTypeThink), @(AIModelTypeImage), @(AIModelTypeVision) ];
    for (NSNumber *boxed in types) {
        [rows addArrangedSubview:[self modelRowForType:(AIModelType)boxed.integerValue]];
    }

    UILabel *localHint = [[UILabel alloc] init];
    localHint.translatesAutoresizingMaskIntoConstraints = NO;
    localHint.text = @"本地模型";
    localHint.font = [UIFont systemFontOfSize:12];
    localHint.textColor = AIDrawerColorTextSecondary();
    [self.modelsBody addSubview:localHint];

    self.localRowButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.localRowButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.localRowButton.backgroundColor = UIColor.whiteColor;
    self.localRowButton.layer.cornerRadius = 8;
    self.localRowButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    self.localRowButton.accessibilityIdentifier = @"aiDrawerLocalModel";
    [self.localRowButton addTarget:self action:@selector(openLocalModel) forControlEvents:UIControlEventTouchUpInside];
    UILongPressGestureRecognizer *copyUrlLongPress =
        [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(copyLocalModelUrlLongPress:)];
    copyUrlLongPress.minimumPressDuration = 0.5;
    [self.localRowButton addGestureRecognizer:copyUrlLongPress];
    [self.modelsBody addSubview:self.localRowButton];

    UIImageView *localIcon = [[UIImageView alloc] initWithImage:[AISettingsDrawerIcons iconNamed:@"model-local-inference" size:24]];
    localIcon.translatesAutoresizingMaskIntoConstraints = NO;
    localIcon.userInteractionEnabled = NO;
    [self.localRowButton addSubview:localIcon];

    UILabel *localTitle = [[UILabel alloc] init];
    localTitle.translatesAutoresizingMaskIntoConstraints = NO;
    localTitle.text = @"本地推理";
    localTitle.font = [UIFont systemFontOfSize:14];
    localTitle.textColor = AIDrawerColorTextPrimary();
    localTitle.userInteractionEnabled = NO;
    [self.localRowButton addSubview:localTitle];

    self.localStatusLabel = [[UILabel alloc] init];
    self.localStatusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.localStatusLabel.font = [UIFont systemFontOfSize:12];
    self.localStatusLabel.textColor = AIDrawerColorTextSecondary();
    self.localStatusLabel.userInteractionEnabled = NO;
    [self.localRowButton addSubview:self.localStatusLabel];

    UIView *footer = [[UIView alloc] init];
    footer.translatesAutoresizingMaskIntoConstraints = NO;
    footer.backgroundColor = AIDrawerColorPanelBg();
    [self.panelView addSubview:footer];
    UIButton *cache = [self footerButton:@"清理缓存" icon:@"CommentInfoDelete" action:@selector(clearCache)];
    cache.accessibilityIdentifier = @"aiDrawerClearCache";
    UIButton *about = [self footerButton:@"关于" icon:@"DrawerInfoCircle" action:@selector(showAbout)];
    about.accessibilityIdentifier = @"aiDrawerAbout";
    [footer addSubview:cache];
    [footer addSubview:about];

    [NSLayoutConstraint activateConstraints:@[
        [profile.topAnchor constraintEqualToAnchor:self.panelView.topAnchor],
        [profile.leadingAnchor constraintEqualToAnchor:self.panelView.leadingAnchor],
        [profile.trailingAnchor constraintEqualToAnchor:self.panelView.trailingAnchor],
        [self.avatarView.leadingAnchor constraintEqualToAnchor:profile.leadingAnchor constant:20],
        [self.avatarView.topAnchor constraintEqualToAnchor:safe.topAnchor constant:16],
        [self.avatarView.widthAnchor constraintEqualToConstant:40],
        [self.avatarView.heightAnchor constraintEqualToConstant:40],
        [self.nameLabel.leadingAnchor constraintEqualToAnchor:self.avatarView.trailingAnchor constant:8],
        [self.nameLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.profileEditButton.leadingAnchor constant:-8],
        [self.nameLabel.centerYAnchor constraintEqualToAnchor:self.avatarView.centerYAnchor],
        [self.profileEditButton.trailingAnchor constraintEqualToAnchor:profile.trailingAnchor constant:-20],
        [self.profileEditButton.centerYAnchor constraintEqualToAnchor:self.avatarView.centerYAnchor],
        [self.profileEditButton.widthAnchor constraintEqualToConstant:44],
        [self.profileEditButton.heightAnchor constraintEqualToConstant:44],
        [profileDivider.leadingAnchor constraintEqualToAnchor:profile.leadingAnchor],
        [profileDivider.trailingAnchor constraintEqualToAnchor:profile.trailingAnchor],
        [profileDivider.topAnchor constraintEqualToAnchor:self.avatarView.bottomAnchor constant:16],
        [profileDivider.bottomAnchor constraintEqualToAnchor:profile.bottomAnchor],
        [footer.leadingAnchor constraintEqualToAnchor:self.panelView.leadingAnchor],
        [footer.trailingAnchor constraintEqualToAnchor:self.panelView.trailingAnchor],
        [footer.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [footer.heightAnchor constraintEqualToConstant:112],
        [cache.topAnchor constraintEqualToAnchor:footer.topAnchor constant:8],
        [cache.leadingAnchor constraintEqualToAnchor:footer.leadingAnchor],
        [cache.trailingAnchor constraintEqualToAnchor:footer.trailingAnchor],
        [cache.heightAnchor constraintEqualToConstant:48],
        [about.topAnchor constraintEqualToAnchor:cache.bottomAnchor],
        [about.leadingAnchor constraintEqualToAnchor:footer.leadingAnchor],
        [about.trailingAnchor constraintEqualToAnchor:footer.trailingAnchor],
        [about.heightAnchor constraintEqualToConstant:48],
        [scroll.topAnchor constraintEqualToAnchor:profile.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:self.panelView.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.panelView.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:footer.topAnchor],
        [card.topAnchor constraintEqualToAnchor:scroll.topAnchor constant:12],
        [card.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor constant:20],
        [card.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor constant:-20],
        [card.bottomAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:-12],
        [card.widthAnchor constraintEqualToAnchor:scroll.widthAnchor constant:-40],
        [header.topAnchor constraintEqualToAnchor:card.topAnchor constant:12],
        [header.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12],
        [header.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-12],
        [headerIcon.leadingAnchor constraintEqualToAnchor:header.leadingAnchor],
        [headerIcon.topAnchor constraintEqualToAnchor:header.topAnchor],
        [headerIcon.widthAnchor constraintEqualToConstant:48],
        [headerIcon.heightAnchor constraintEqualToConstant:48],
        [title.leadingAnchor constraintEqualToAnchor:headerIcon.trailingAnchor constant:12],
        [title.topAnchor constraintEqualToAnchor:header.topAnchor constant:4],
        [title.trailingAnchor constraintEqualToAnchor:self.chevronView.leadingAnchor constant:-8],
        [desc.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:4],
        [desc.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
        [desc.trailingAnchor constraintEqualToAnchor:title.trailingAnchor],
        [desc.bottomAnchor constraintEqualToAnchor:header.bottomAnchor constant:-4],
        [self.chevronView.centerYAnchor constraintEqualToAnchor:headerIcon.centerYAnchor],
        [self.chevronView.trailingAnchor constraintEqualToAnchor:header.trailingAnchor],
        [self.chevronView.widthAnchor constraintEqualToConstant:20],
        [self.chevronView.heightAnchor constraintEqualToConstant:20],
        [headerDivider.topAnchor constraintEqualToAnchor:header.bottomAnchor constant:12],
        [headerDivider.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12],
        [headerDivider.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-12],
        [self.modelsBody.topAnchor constraintEqualToAnchor:headerDivider.bottomAnchor],
        [self.modelsBody.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12],
        [self.modelsBody.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-12],
        [self.modelsBody.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-12],
        [hint.topAnchor constraintEqualToAnchor:self.modelsBody.topAnchor constant:12],
        [hint.leadingAnchor constraintEqualToAnchor:self.modelsBody.leadingAnchor],
        [hint.trailingAnchor constraintEqualToAnchor:self.modelsBody.trailingAnchor],
        [rows.topAnchor constraintEqualToAnchor:hint.bottomAnchor constant:8],
        [rows.leadingAnchor constraintEqualToAnchor:self.modelsBody.leadingAnchor],
        [rows.trailingAnchor constraintEqualToAnchor:self.modelsBody.trailingAnchor],
        [localHint.topAnchor constraintEqualToAnchor:rows.bottomAnchor constant:12],
        [localHint.leadingAnchor constraintEqualToAnchor:self.modelsBody.leadingAnchor],
        [self.localRowButton.topAnchor constraintEqualToAnchor:localHint.bottomAnchor constant:8],
        [self.localRowButton.leadingAnchor constraintEqualToAnchor:self.modelsBody.leadingAnchor],
        [self.localRowButton.trailingAnchor constraintEqualToAnchor:self.modelsBody.trailingAnchor],
        [self.localRowButton.heightAnchor constraintEqualToConstant:55],
        [self.localRowButton.bottomAnchor constraintEqualToAnchor:self.modelsBody.bottomAnchor],
        [localIcon.leadingAnchor constraintEqualToAnchor:self.localRowButton.leadingAnchor constant:12],
        [localIcon.centerYAnchor constraintEqualToAnchor:self.localRowButton.centerYAnchor],
        [localIcon.widthAnchor constraintEqualToConstant:24],
        [localIcon.heightAnchor constraintEqualToConstant:24],
        [localTitle.leadingAnchor constraintEqualToAnchor:localIcon.trailingAnchor constant:12],
        [localTitle.centerYAnchor constraintEqualToAnchor:self.localRowButton.centerYAnchor],
        [self.localStatusLabel.trailingAnchor constraintEqualToAnchor:self.localRowButton.trailingAnchor constant:-12],
        [self.localStatusLabel.centerYAnchor constraintEqualToAnchor:self.localRowButton.centerYAnchor],
    ]];
    self.modelsBodyHeight = [self.modelsBody.heightAnchor constraintEqualToConstant:0];
    self.modelsBodyHeight.active = NO;
}

- (void)modelRowPressed:(UIButton *)sender {
    self.modelRowBackgrounds[@(sender.tag)].backgroundColor = [UIColor colorWithWhite:0.94 alpha:1];
}

- (void)modelRowReleased:(UIButton *)sender {
    self.modelRowBackgrounds[@(sender.tag)].backgroundColor = UIColor.whiteColor;
}

- (UIView *)modelRowForType:(AIModelType)type {
    UIButton *row = [UIButton buttonWithType:UIButtonTypeCustom];
    row.tag = type;
    row.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [row addTarget:self action:@selector(openModel:) forControlEvents:UIControlEventTouchUpInside];
    row.accessibilityIdentifier = [NSString stringWithFormat:@"aiModelRow-%ld", (long)type];
    [row addTarget:self action:@selector(modelRowPressed:) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [row addTarget:self action:@selector(modelRowReleased:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];

    UIView *bg = [[UIView alloc] init];
    bg.translatesAutoresizingMaskIntoConstraints = NO;
    bg.userInteractionEnabled = NO;
    bg.layer.cornerRadius = 8;
    bg.backgroundColor = UIColor.whiteColor;
    [row insertSubview:bg atIndex:0];
    self.modelRowBackgrounds[@(type)] = bg;

    UIImageView *icon = [[UIImageView alloc] initWithImage:
        [AISettingsDrawerIcons iconNamed:[AISettingsDrawerIcons modelIconNameForType:type] size:24]];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    icon.contentMode = UIViewContentModeScaleAspectFit;
    icon.userInteractionEnabled = NO;
    [row addSubview:icon];

    UILabel *title = [[UILabel alloc] init];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    title.text = [self.modelStore defaultTitleForModelType:type];
    title.font = [UIFont systemFontOfSize:14];
    title.textColor = [UIColor colorWithRed:51.0 / 255.0 green:51.0 / 255.0 blue:51.0 / 255.0 alpha:1];
    title.userInteractionEnabled = NO;
    [row addSubview:title];

    UILabel *value = [[UILabel alloc] init];
    value.translatesAutoresizingMaskIntoConstraints = NO;
    value.font = [UIFont systemFontOfSize:12];
    value.textColor = AIDrawerColorTextSecondary();
    value.userInteractionEnabled = NO;
    [row addSubview:value];
    self.modelValueLabels[@(type)] = value;

    UIImageView *arrow = [[UIImageView alloc] initWithImage:[AISettingsDrawerIcons iconNamed:@"chevron-right" size:16]];
    arrow.translatesAutoresizingMaskIntoConstraints = NO;
    arrow.userInteractionEnabled = NO;
    [row addSubview:arrow];

    [NSLayoutConstraint activateConstraints:@[
        [row.heightAnchor constraintEqualToConstant:55],
        [bg.topAnchor constraintEqualToAnchor:row.topAnchor],
        [bg.bottomAnchor constraintEqualToAnchor:row.bottomAnchor],
        [bg.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
        [bg.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
        [icon.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:12],
        [icon.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [icon.widthAnchor constraintEqualToConstant:24],
        [icon.heightAnchor constraintEqualToConstant:24],
        [title.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:12],
        [title.topAnchor constraintEqualToAnchor:row.topAnchor constant:10],
        [value.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
        [value.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:4],
        [arrow.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [arrow.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-12],
        [arrow.widthAnchor constraintEqualToConstant:16],
        [arrow.heightAnchor constraintEqualToConstant:16],
    ]];
    return row;
}

static UIImage *AIDrawerScaledIcon(UIImage *image, CGFloat side) {
    if (image == nil || side <= 0) {
        return image;
    }
    UIGraphicsImageRenderer *renderer =
        [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [image drawInRect:CGRectMake(0, 0, side, side)];
    }];
}

- (UIButton *)footerButton:(NSString *)title icon:(NSString *)iconName action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    // 设计 417:22741：底部两行是「16pt 图标 + 9.5pt 间距 + 14pt 文字」，左侧内边距 28pt
    UIImage *icon = AIDrawerScaledIcon([UIImage imageNamed:iconName], 16);
    [button setImage:icon forState:UIControlStateNormal];
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    button.contentEdgeInsets = UIEdgeInsetsMake(0, 28, 0, 20);
    button.titleLabel.font = [UIFont systemFontOfSize:14];
    [button setTitleColor:[UIColor colorWithRed:0x33 / 255.0 green:0x33 / 255.0 blue:0x33 / 255.0 alpha:1]
                 forState:UIControlStateNormal];
    [button setTitle:title forState:UIControlStateNormal];
    button.titleEdgeInsets = UIEdgeInsetsMake(0, 9.5, 0, -9.5);
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (UIView *)makeSettingsCard {
    UIView *card = [[UIView alloc] init];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = UIColor.whiteColor;
    card.layer.cornerRadius = 8;
    card.layer.borderWidth = 1.0 / UIScreen.mainScreen.scale;
    card.layer.borderColor = [UIColor colorWithRed:203.0 / 255.0 green:209.0 / 255.0 blue:215.0 / 255.0 alpha:1].CGColor;
    return card;
}

- (UILabel *)makeSectionTitle:(NSString *)text icon:(NSString *)iconName {
    UILabel *label = [[UILabel alloc] init];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = text;
    label.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
    label.textColor = AIDrawerColorOrange();
    label.tag = 9001;
    return label;
}

- (void)buildConfigContent {
    UILayoutGuide *safe = self.configPanel.safeAreaLayoutGuide;

    UIView *header = [[UIView alloc] init];
    header.translatesAutoresizingMaskIntoConstraints = NO;
    header.backgroundColor = UIColor.whiteColor;
    [self.configPanel addSubview:header];

    UIButton *back = [UIButton buttonWithType:UIButtonTypeCustom];
    back.translatesAutoresizingMaskIntoConstraints = NO;
    [back setImage:[AISettingsDrawerIcons iconNamed:@"config-back" size:24] forState:UIControlStateNormal];
    back.accessibilityIdentifier = @"aiModelConfigBack";
    [back addTarget:self action:@selector(saveAndCloseConfig) forControlEvents:UIControlEventTouchUpInside];
    [header addSubview:back];

    self.configTitleLabel = [[UILabel alloc] init];
    self.configTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.configTitleLabel.font = [UIFont systemFontOfSize:20 weight:UIFontWeightSemibold];
    self.configTitleLabel.textColor = AIDrawerColorTextPrimary();
    [header addSubview:self.configTitleLabel];

    UIView *headerDivider = AIDrawerHairline();
    [self.configPanel addSubview:headerDivider];

    UIScrollView *scroll = [[UIScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.backgroundColor = UIColor.whiteColor;
    [self.configPanel addSubview:scroll];

    self.configStack = [[UIStackView alloc] init];
    self.configStack.translatesAutoresizingMaskIntoConstraints = NO;
    self.configStack.axis = UILayoutConstraintAxisVertical;
    self.configStack.spacing = 20;
    [scroll addSubview:self.configStack];

    UIView *connectionCard = [self makeSettingsCard];
    UIStackView *connectionStack = [[UIStackView alloc] init];
    connectionStack.translatesAutoresizingMaskIntoConstraints = NO;
    connectionStack.axis = UILayoutConstraintAxisVertical;
    connectionStack.spacing = 12;
    [connectionCard addSubview:connectionStack];

    UIStackView *connectionTitleRow = [[UIStackView alloc] init];
    connectionTitleRow.axis = UILayoutConstraintAxisHorizontal;
    connectionTitleRow.spacing = 8;
    connectionTitleRow.alignment = UIStackViewAlignmentCenter;
    UIImageView *connectionIcon = [[UIImageView alloc] initWithImage:[AISettingsDrawerIcons iconNamed:@"ai-connection" size:20]];
    connectionIcon.translatesAutoresizingMaskIntoConstraints = NO;
    connectionIcon.contentMode = UIViewContentModeScaleAspectFit;
    [NSLayoutConstraint activateConstraints:@[
        [connectionIcon.widthAnchor constraintEqualToConstant:20],
        [connectionIcon.heightAnchor constraintEqualToConstant:20],
    ]];
    [connectionTitleRow addArrangedSubview:connectionIcon];
    [connectionTitleRow addArrangedSubview:[self makeSectionTitle:@"连接" icon:@"ai-connection"]];
    [connectionStack addArrangedSubview:connectionTitleRow];
    [connectionStack setCustomSpacing:16 afterView:connectionTitleRow];

    self.configNameField = [self addField:@"配置名称（如：公司 API、个人 DeepSeek）" placeholder:@"请输入配置名称" to:connectionStack];
    self.configNameField.accessibilityIdentifier = @"aiModelConfig.name";
    self.providerField = [self addField:@"模型供应商（OpenAI / Azure / Ollama / Local / DeepSeek）" placeholder:@"OpenAI" to:connectionStack];
    self.providerField.accessibilityIdentifier = @"aiModelConfig.provider";
    self.urlField = [self addField:@"URL（接口地址）" placeholder:@"https://api.openai.com/v1/chat/completions" to:connectionStack];
    self.urlField.accessibilityIdentifier = @"aiModelConfig.url";
    self.urlField.keyboardType = UIKeyboardTypeURL;
    [self.urlField addTarget:self action:@selector(urlFieldDidChange:) forControlEvents:UIControlEventEditingChanged];
    self.endpointModeControl = [[UISegmentedControl alloc] initWithItems:@[@"自动补全", @"完整接口"]];
    self.endpointModeControl.accessibilityIdentifier = @"aiModelConfig.endpointMode";
    [self.endpointModeControl addTarget:self action:@selector(endpointModeDidChange:) forControlEvents:UIControlEventValueChanged];
    [connectionStack addArrangedSubview:self.endpointModeControl];
    self.endpointPreviewLabel = [[UILabel alloc] init];
    self.endpointPreviewLabel.font = [UIFont systemFontOfSize:12];
    self.endpointPreviewLabel.textColor = AIDrawerColorTextSecondary();
    self.endpointPreviewLabel.numberOfLines = 0;
    self.endpointPreviewLabel.accessibilityIdentifier = @"aiModelConfig.endpointPreview";
    [connectionStack addArrangedSubview:self.endpointPreviewLabel];
    self.apiKeyField = [self addField:@"API Key（密钥）" placeholder:@"sk-...（部分服务可留空）" to:connectionStack];
    self.apiKeyField.accessibilityIdentifier = @"aiModelConfig.apiKey";
    self.apiKeyField.secureTextEntry = YES;
    self.modelNameField = [self addField:@"模型名称（如 gpt-4o、llama3）" placeholder:@"请输入模型名称" to:connectionStack];
    self.modelNameField.accessibilityIdentifier = @"aiModelConfig.modelName";
    UIButton *modelPickerButton = [UIButton buttonWithType:UIButtonTypeSystem];
    modelPickerButton.frame = CGRectMake(0, 0, 56, 40);
    modelPickerButton.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    [modelPickerButton setTitle:@"获取" forState:UIControlStateNormal];
    [modelPickerButton setTitleColor:AIDrawerColorOrange() forState:UIControlStateNormal];
    [modelPickerButton addTarget:self action:@selector(fetchModelsForCurrentConfiguration)
                forControlEvents:UIControlEventTouchUpInside];
    self.modelNameField.rightView = modelPickerButton;
    self.modelNameField.rightViewMode = UITextFieldViewModeAlways;

    UIView *paramsCard = [self makeSettingsCard];
    UIStackView *paramsStack = [[UIStackView alloc] init];
    paramsStack.translatesAutoresizingMaskIntoConstraints = NO;
    paramsStack.axis = UILayoutConstraintAxisVertical;
    paramsStack.spacing = 14;
    [paramsCard addSubview:paramsStack];

    UIStackView *paramsTitleRow = [[UIStackView alloc] init];
    paramsTitleRow.axis = UILayoutConstraintAxisHorizontal;
    paramsTitleRow.spacing = 8;
    paramsTitleRow.alignment = UIStackViewAlignmentCenter;
    UIImageView *paramsIcon = [[UIImageView alloc] initWithImage:[AISettingsDrawerIcons iconNamed:@"ai-params" size:20]];
    paramsIcon.translatesAutoresizingMaskIntoConstraints = NO;
    paramsIcon.contentMode = UIViewContentModeScaleAspectFit;
    [NSLayoutConstraint activateConstraints:@[
        [paramsIcon.widthAnchor constraintEqualToConstant:20],
        [paramsIcon.heightAnchor constraintEqualToConstant:20],
    ]];
    [paramsTitleRow addArrangedSubview:paramsIcon];
    [paramsTitleRow addArrangedSubview:[self makeSectionTitle:@"参数" icon:@"ai-params"]];
    [paramsStack addArrangedSubview:paramsTitleRow];

    UILabel *topPValue = nil;
    UILabel *temperatureValue = nil;
    UILabel *presenceValue = nil;
    UILabel *frequencyValue = nil;
    UILabel *maxTokensValue = nil;
    UILabel *seedValue = nil;
    self.topPParameterField = [self addSamplingField:@"top_p" valueLabel:&topPValue to:paramsStack];
    self.temperatureParameterField = [self addSamplingField:@"temperature" valueLabel:&temperatureValue to:paramsStack];
    self.presenceParameterField = [self addSamplingField:@"presence_penalty" valueLabel:&presenceValue to:paramsStack];
    self.frequencyParameterField = [self addSamplingField:@"frequency_penalty" valueLabel:&frequencyValue to:paramsStack];
    self.maxTokensParameterField = [self addSamplingField:@"max_tokens" valueLabel:&maxTokensValue to:paramsStack];
    self.seedParameterField = [self addSamplingField:@"seed" valueLabel:&seedValue to:paramsStack];
    self.topPValue = topPValue;
    self.temperatureValue = temperatureValue;
    self.presenceValue = presenceValue;
    self.frequencyValue = frequencyValue;
    self.maxTokensValue = maxTokensValue;
    self.seedValue = seedValue;

    [self.configStack addArrangedSubview:connectionCard];
    [self.configStack addArrangedSubview:paramsCard];

    [NSLayoutConstraint activateConstraints:@[
        [connectionStack.topAnchor constraintEqualToAnchor:connectionCard.topAnchor constant:16],
        [connectionStack.leadingAnchor constraintEqualToAnchor:connectionCard.leadingAnchor constant:16],
        [connectionStack.trailingAnchor constraintEqualToAnchor:connectionCard.trailingAnchor constant:-16],
        [connectionStack.bottomAnchor constraintEqualToAnchor:connectionCard.bottomAnchor constant:-16],
        [paramsStack.topAnchor constraintEqualToAnchor:paramsCard.topAnchor constant:16],
        [paramsStack.leadingAnchor constraintEqualToAnchor:paramsCard.leadingAnchor constant:16],
        [paramsStack.trailingAnchor constraintEqualToAnchor:paramsCard.trailingAnchor constant:-16],
        [paramsStack.bottomAnchor constraintEqualToAnchor:paramsCard.bottomAnchor constant:-16],
    ]];

    UIView *footerDivider = AIDrawerHairline();
    [self.configPanel addSubview:footerDivider];

    UIView *footer = [[UIView alloc] init];
    footer.translatesAutoresizingMaskIntoConstraints = NO;
    footer.backgroundColor = UIColor.whiteColor;
    [self.configPanel addSubview:footer];

    self.configCancelButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.configCancelButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.configCancelButton setTitle:@"取消" forState:UIControlStateNormal];
    [self.configCancelButton setTitleColor:[UIColor colorWithWhite:0 alpha:0.9] forState:UIControlStateNormal];
    self.configCancelButton.backgroundColor = UIColor.whiteColor;
    self.configCancelButton.layer.cornerRadius = 17.5;
    self.configCancelButton.layer.borderWidth = 1;
    self.configCancelButton.layer.borderColor = [UIColor colorWithWhite:0.85 alpha:1].CGColor;
    [self.configCancelButton addTarget:self action:@selector(cancelConfig) forControlEvents:UIControlEventTouchUpInside];
    [footer addSubview:self.configCancelButton];

    self.configSaveFooterButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.configSaveFooterButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.configSaveFooterButton setTitle:@"保存" forState:UIControlStateNormal];
    [self.configSaveFooterButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    self.configSaveFooterButton.backgroundColor = AIDrawerColorOrange();
    self.configSaveFooterButton.layer.cornerRadius = 17.5;
    self.configSaveFooterButton.accessibilityIdentifier = @"aiModelConfigSave";
    [self.configSaveFooterButton addTarget:self action:@selector(saveAndCloseConfig) forControlEvents:UIControlEventTouchUpInside];
    [footer addSubview:self.configSaveFooterButton];

    [NSLayoutConstraint activateConstraints:@[
        [header.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [header.leadingAnchor constraintEqualToAnchor:self.configPanel.leadingAnchor],
        [header.trailingAnchor constraintEqualToAnchor:self.configPanel.trailingAnchor],
        [header.heightAnchor constraintEqualToConstant:56],
        [back.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:8],
        [back.centerYAnchor constraintEqualToAnchor:header.centerYAnchor],
        [back.widthAnchor constraintEqualToConstant:40],
        [back.heightAnchor constraintEqualToConstant:40],
        [self.configTitleLabel.leadingAnchor constraintEqualToAnchor:back.trailingAnchor constant:8],
        [self.configTitleLabel.centerYAnchor constraintEqualToAnchor:header.centerYAnchor],
        [headerDivider.topAnchor constraintEqualToAnchor:header.bottomAnchor],
        [headerDivider.leadingAnchor constraintEqualToAnchor:self.configPanel.leadingAnchor],
        [headerDivider.trailingAnchor constraintEqualToAnchor:self.configPanel.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:headerDivider.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:self.configPanel.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.configPanel.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:footerDivider.topAnchor],
        [self.configStack.topAnchor constraintEqualToAnchor:scroll.topAnchor constant:16],
        [self.configStack.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor constant:16],
        [self.configStack.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor constant:-16],
        [self.configStack.bottomAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:-16],
        [self.configStack.widthAnchor constraintEqualToAnchor:scroll.widthAnchor constant:-32],
        [footerDivider.leadingAnchor constraintEqualToAnchor:self.configPanel.leadingAnchor],
        [footerDivider.trailingAnchor constraintEqualToAnchor:self.configPanel.trailingAnchor],
        [footerDivider.bottomAnchor constraintEqualToAnchor:footer.topAnchor],
        [footer.leadingAnchor constraintEqualToAnchor:self.configPanel.leadingAnchor],
        [footer.trailingAnchor constraintEqualToAnchor:self.configPanel.trailingAnchor],
        [footer.bottomAnchor constraintEqualToAnchor:self.configPanel.bottomAnchor],
        [footer.heightAnchor constraintEqualToConstant:72],
        [self.configCancelButton.leadingAnchor constraintEqualToAnchor:footer.leadingAnchor constant:20],
        [self.configCancelButton.centerYAnchor constraintEqualToAnchor:footer.centerYAnchor constant:-8],
        [self.configCancelButton.heightAnchor constraintEqualToConstant:35],
        [self.configSaveFooterButton.trailingAnchor constraintEqualToAnchor:footer.trailingAnchor constant:-20],
        [self.configSaveFooterButton.centerYAnchor constraintEqualToAnchor:footer.centerYAnchor constant:-8],
        [self.configSaveFooterButton.heightAnchor constraintEqualToConstant:35],
        [self.configSaveFooterButton.leadingAnchor constraintEqualToAnchor:self.configCancelButton.trailingAnchor constant:20],
        [self.configCancelButton.widthAnchor constraintEqualToAnchor:self.configSaveFooterButton.widthAnchor],
    ]];
}

- (void)cancelConfig {
    [self hideConfigAnimated:YES];
}

- (UITextField *)addField:(NSString *)labelText placeholder:(NSString *)placeholder to:(UIStackView *)stack {
    UIStackView *fieldGroup = [[UIStackView alloc] init];
    fieldGroup.axis = UILayoutConstraintAxisVertical;
    fieldGroup.spacing = 8;
    UILabel *label = [[UILabel alloc] init];
    label.text = labelText;
    label.numberOfLines = 0;
    label.font = [UIFont systemFontOfSize:13];
    label.textColor = AIDrawerColorTextPrimary();
    [fieldGroup addArrangedSubview:label];
    UITextField *field = [[UITextField alloc] init];
    field.placeholder = placeholder;
    field.font = [UIFont systemFontOfSize:14];
    field.textColor = AIDrawerColorTextSecondary();
    field.delegate = self;
    field.translatesAutoresizingMaskIntoConstraints = NO;
    field.backgroundColor = AIDrawerColorCardBg();
    field.layer.cornerRadius = 8;
    field.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 12, 1)];
    field.leftViewMode = UITextFieldViewModeAlways;
    field.rightView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 12, 1)];
    field.rightViewMode = UITextFieldViewModeAlways;
    [KeyboardAccessory installOnInput:field];
    [field.heightAnchor constraintEqualToConstant:40].active = YES;
    [fieldGroup addArrangedSubview:field];
    [stack addArrangedSubview:fieldGroup];
    return field;
}

- (NSArray<UITextField *> *)samplingValueFields {
    return @[self.topPParameterField, self.temperatureParameterField, self.presenceParameterField,
        self.frequencyParameterField, self.maxTokensParameterField, self.seedParameterField];
}

- (UITextField *)addSamplingField:(NSString *)key valueLabel:(UILabel **)valueLabel to:(UIStackView *)stack {
    NSArray *keys = @[@"top_p", @"temperature", @"presence_penalty", @"frequency_penalty", @"max_tokens", @"seed"];
    NSArray *titles = @[@"Top P", @"Temperature", @"Presence Penalty", @"Frequency Penalty", @"Max Tokens", @"Seed"];
    NSArray *hints = @[@"默认 1", @"参考 0.7", @"默认 0", @"默认 0", @"参考 2048", @"随机"];
    NSUInteger index = [keys indexOfObject:key];
    UIStackView *group = [[UIStackView alloc] init]; group.axis = UILayoutConstraintAxisVertical; group.spacing = 4;
    UIStackView *header = [[UIStackView alloc] init]; header.alignment = UIStackViewAlignmentCenter; header.spacing = 8;
    UILabel *label = [[UILabel alloc] init]; label.text = titles[index]; label.font = [UIFont systemFontOfSize:14]; label.textColor = AIDrawerColorTextPrimary();
    UITextField *field = [[UITextField alloc] init]; field.textAlignment = NSTextAlignmentRight; field.font = [UIFont systemFontOfSize:14];
    field.placeholder = hints[index]; field.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    field.clearButtonMode = UITextFieldViewModeWhileEditing; field.accessibilityLabel = titles[index];
    [field addTarget:self action:@selector(samplingFieldChanged:) forControlEvents:UIControlEventEditingChanged];
    [field.widthAnchor constraintEqualToConstant:100].active = YES;
    [header addArrangedSubview:label]; [header addArrangedSubview:field]; [group addArrangedSubview:header];
    UISlider *slider = [[UISlider alloc] init]; slider.accessibilityIdentifier = key; slider.accessibilityLabel = titles[index];
    float minimum[] = {0, 0, -2, -2, 1, 0}; float maximum[] = {1, 2, 2, 2, 32768, 999999};
    slider.minimumValue = minimum[index]; slider.maximumValue = maximum[index];
    slider.minimumTrackTintColor = AIDrawerColorCardBg(); slider.maximumTrackTintColor = AIDrawerColorCardBg();
    slider.thumbTintColor = AIDrawerColorOrange();
    UIImage *thumb = [[UIImage systemImageNamed:@"circle.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightRegular]] imageWithTintColor:AIDrawerColorOrange() renderingMode:UIImageRenderingModeAlwaysOriginal];
    [slider setThumbImage:thumb forState:UIControlStateNormal];
    [slider setThumbImage:thumb forState:UIControlStateHighlighted];
    [slider.heightAnchor constraintEqualToConstant:16].active = YES;
    [slider addTarget:self action:@selector(samplingSliderChanged:) forControlEvents:UIControlEventValueChanged];
    if (!self.samplingSliders) self.samplingSliders = [NSMutableDictionary dictionary];
    self.samplingSliders[key] = slider;
    [group addArrangedSubview:slider]; [stack addArrangedSubview:group];
    *valueLabel = label;
    return field;
}

- (void)samplingFieldChanged:(UITextField *)field {
    [self synchronizeSamplingSliders];
}

- (void)samplingSliderChanged:(UISlider *)slider {
    NSArray *keys = @[@"top_p", @"temperature", @"presence_penalty", @"frequency_penalty", @"max_tokens", @"seed"];
    NSUInteger index = [keys indexOfObject:slider.accessibilityIdentifier];
    UITextField *field = [self samplingValueFields][index];
    field.text = index >= 4 ? [NSString stringWithFormat:@"%ld", (long)lroundf(slider.value)] : [NSString stringWithFormat:@"%.2f", roundf(slider.value * 100) / 100];
}

- (void)synchronizeSamplingSliders {
    NSArray *keys = @[@"top_p", @"temperature", @"presence_penalty", @"frequency_penalty", @"max_tokens", @"seed"];
    float suggestions[] = {1, 0.7, 0, 0, 2048, 0};
    NSArray *fields = [self samplingValueFields];
    for (NSUInteger index = 0; index < keys.count; index++) {
        UITextField *field = fields[index]; UISlider *slider = self.samplingSliders[keys[index]];
        slider.value = field.text.length ? field.text.floatValue : suggestions[index];
    }
}

- (void)handleEdgePan:(UIScreenEdgePanGestureRecognizer *)gesture {
    CGFloat width = self.panelView.bounds.size.width;
    CGFloat x = [gesture translationInView:self.host.view].x;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        [self capturePhoneOrientation];
        [self.host.view endEditing:YES];
        WKWebView *hostWebView = [self.host respondsToSelector:@selector(webView)] ? [self.host valueForKey:@"webView"] : nil;
        [hostWebView evaluateJavaScript:@"if(document.activeElement&&document.activeElement.blur)document.activeElement.blur();" completionHandler:nil];
        self.view.userInteractionEnabled = YES;
        [self.host.view bringSubviewToFront:self.view];
    } else if (gesture.state == UIGestureRecognizerStateChanged) {
        CGFloat leading = MIN(0, -width + x);
        self.panelLeading.constant = leading;
        self.dimmingView.alpha = MIN(1.0, MAX(0.0, (width + leading) / width));
    } else if (gesture.state == UIGestureRecognizerStateEnded || gesture.state == UIGestureRecognizerStateCancelled) {
        CGFloat vx = [gesture velocityInView:self.host.view].x;
        if (self.panelLeading.constant > -width * 0.5 || vx > 400) {
            [self openDrawer];
        } else {
            [self closeDrawer];
        }
    }
}

- (void)capturePhoneOrientation {
    if (self.orientationCaptured) return;
    AppDelegate *appDelegate = (AppDelegate *)UIApplication.sharedApplication.delegate;
    self.previousOrientationPolicy = [appDelegate orientationPolicyForWindow:self.host.view.window];
    self.orientationCaptured = YES;
    [appDelegate setOrientationPolicy:MobileOrientationPolicyHome forWindow:self.host.view.window];
}

- (void)openDrawer {
    [self capturePhoneOrientation];
    [self.host.view endEditing:YES];
    WKWebView *hostWebView = [self.host respondsToSelector:@selector(webView)] ? [self.host valueForKey:@"webView"] : nil;
    [hostWebView evaluateJavaScript:@"if(document.activeElement&&document.activeElement.blur)document.activeElement.blur();" completionHandler:nil];
    [self.host.view bringSubviewToFront:self.view];
    self.view.userInteractionEnabled = YES;
    self.open = YES;
    self.view.accessibilityIdentifier = @"aiSettings.drawer";
    [self reloadProfile];
    [self reloadLocalModelStatus];
    [self reloadModelRows];
    [self.view layoutIfNeeded];
    [UIView animateWithDuration:0.25 animations:^{
        self.panelLeading.constant = 0;
        self.dimmingView.alpha = 1;
        [self.view layoutIfNeeded];
    }];
}

- (void)closeDrawer {
    [self.host.view endEditing:YES];
    [self hideConfigAnimated:NO];
    CGFloat width = self.panelView.bounds.size.width;
    [UIView animateWithDuration:0.25 animations:^{
        self.panelLeading.constant = -width;
        self.dimmingView.alpha = 0;
        [self.view layoutIfNeeded];
    } completion:^(BOOL finished) {
        self.open = NO;
        self.view.userInteractionEnabled = NO;
        if (self.orientationCaptured) {
            [(AppDelegate *)UIApplication.sharedApplication.delegate setOrientationPolicy:self.previousOrientationPolicy forWindow:self.host.view.window];
            self.orientationCaptured = NO;
        }
    }];
}

- (void)toggleModels {
    self.modelsExpanded = !self.modelsExpanded;
    [self applyModelsExpandedStateAnimated:YES];
}

- (void)applyModelsExpandedStateAnimated:(BOOL)animated {
    self.modelsBodyHeight.active = !self.modelsExpanded;
    self.chevronView.image = [AISettingsDrawerIcons iconNamed:self.modelsExpanded ? @"chevron-up" : @"chevron-down"
                                                         size:20];
    void (^work)(void) = ^{
        [self.view layoutIfNeeded];
    };
    if (animated) {
        [UIView animateWithDuration:0.2 animations:work];
    } else {
        work();
    }
}

- (void)openModel:(UIButton *)sender {
    [self showConfigForType:(AIModelType)sender.tag];
}

- (void)showConfigForType:(AIModelType)type {
    [self.view endEditing:YES];
    self.editingType = type;
    AIModelConfigForm *form = [self.modelStore loadForm:type];
    self.configTitleLabel.text = [self.modelStore defaultTitleForModelType:type];
    self.configNameField.text = form.configName;
    self.providerField.text = form.provider;
    self.urlField.text = form.url;
    self.endpointModeControl.selectedSegmentIndex = [form.endpointMode isEqualToString:@"manual"] ? 1 : 0;
    self.endpointModeControl.hidden = type == AIModelTypeImage;
    [self updateEndpointPreview];
    [self updateURLFieldError:NO];
    self.apiKeyField.text = form.apiKey;
    self.modelNameField.text = form.modelName;
    self.topPParameterField.text = form.samplingParameters[@"top_p"] ? [form.samplingParameters[@"top_p"] stringValue] : @"";
    self.temperatureParameterField.text = form.samplingParameters[@"temperature"] ? [form.samplingParameters[@"temperature"] stringValue] : @"";
    self.presenceParameterField.text = form.samplingParameters[@"presence_penalty"] ? [form.samplingParameters[@"presence_penalty"] stringValue] : @"";
    self.frequencyParameterField.text = form.samplingParameters[@"frequency_penalty"] ? [form.samplingParameters[@"frequency_penalty"] stringValue] : @"";
    self.maxTokensParameterField.text = form.samplingParameters[@"max_tokens"] ? [form.samplingParameters[@"max_tokens"] stringValue] : @"";
    self.seedParameterField.text = form.samplingParameters[@"seed"] ? [form.samplingParameters[@"seed"] stringValue] : @"";
    [self synchronizeSamplingSliders];


    CGFloat width = self.panelView.bounds.size.width;
    self.configDetailsVisible = NO;
    self.configPanel.userInteractionEnabled = NO;
    self.configLeading.constant = -width;
    [self.view layoutIfNeeded];
    [UIView animateWithDuration:0.25 animations:^{
        self.configLeading.constant = 0;
        [self.view layoutIfNeeded];
    } completion:^(BOOL finished) {
        if (!finished || !self.open) return;
        self.configPanel.userInteractionEnabled = YES;
        self.configPanel.accessibilityElementsHidden = NO;
        self.configDetailsVisible = YES;
    }];
}

- (void)hideConfigAnimated:(BOOL)animated {
    [self.view endEditing:YES];
    [self.host.view endEditing:YES];
    self.configDetailsVisible = NO;
    self.configPanel.userInteractionEnabled = NO;
    self.configPanel.accessibilityElementsHidden = YES;
    CGFloat width = self.panelView.bounds.size.width;
    void (^work)(void) = ^{
        self.configLeading.constant = -width;
        [self.view layoutIfNeeded];
    };
    if (animated) {
        [UIView animateWithDuration:0.25 animations:work];
    } else {
        work();
    }
}

- (void)saveAndCloseConfig {
    if (![self isCompleteBaseURL:self.urlField.text]) {
        [self updateURLFieldError:YES];
        [self showConfigurationAlertWithTitle:@"接口地址不完整"
                                       message:@"请填写完整的 http:// 或 https:// 接口地址。"];
        return;
    }
    AIModelConfigForm *form = [[AIModelConfigForm alloc] init];
    form.configName = self.configNameField.text;
    form.provider = self.providerField.text;
    form.url = self.urlField.text;
    form.endpointMode = self.endpointModeControl.selectedSegmentIndex == 1 ? @"manual" : @"automatic";
    form.apiKey = self.apiKeyField.text;
    form.modelName = self.modelNameField.text;
    NSMutableDictionary *parameters = [NSMutableDictionary dictionary];
    NSArray *parameterFields = @[self.topPParameterField, self.temperatureParameterField, self.presenceParameterField, self.frequencyParameterField, self.maxTokensParameterField, self.seedParameterField];
    NSArray *names = @[@"top_p", @"temperature", @"presence_penalty", @"frequency_penalty", @"max_tokens", @"seed"];
    double minimum[] = {0, 0, -2, -2, 1, 0};
    double maximum[] = {1, 2, 2, 2, INT_MAX, INT_MAX};
    for (NSUInteger i = 0; i < names.count; i++) {
        NSString *text = [((UITextField *)parameterFields[i]).text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!text.length) continue;
        NSScanner *scanner = [NSScanner scannerWithString:text]; double value;
        if (![scanner scanDouble:&value] || !scanner.isAtEnd || !isfinite(value) || value < minimum[i] || value > maximum[i] || (i >= 4 && floor(value) != value)) {
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"参数无效" message:[NSString stringWithFormat:@"%@ 的范围为 %g 至 %g%@", names[i], minimum[i], maximum[i], i >= 4 ? @"，且必须为整数" : @""] preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:alert animated:YES completion:nil]; return;
        }
        parameters[names[i]] = i >= 4 ? @((NSInteger)value) : @(value);
    }
    form.samplingParameters = parameters;
    NSError *error = nil;
    if (![self.modelStore saveForm:form modelType:self.editingType error:&error]) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"保存失败"
                                                                       message:error.localizedDescription ?: @"请重试"
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    [self reloadModelRows];
    [self hideConfigAnimated:YES];
}

- (void)reloadModelRows {
    for (NSNumber *key in self.modelValueLabels) {
        self.modelValueLabels[key].text = [self.modelStore displayNameForModelType:(AIModelType)key.integerValue];
    }
}

- (NSURL *)avatarURL {
    NSString *path = [[NSUserDefaults standardUserDefaults] stringForKey:@"USER_PROFILE_AVATAR_PATH"];
    if (path.length > 0) {
        return [NSURL fileURLWithPath:path];
    }
    NSURL *support = [[[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask] lastObject];
    [[NSFileManager defaultManager] createDirectoryAtURL:support withIntermediateDirectories:YES attributes:nil error:nil];
    return [support URLByAppendingPathComponent:kAvatarFileName];
}

- (void)reloadProfile {
    NSString *name = [[NSUserDefaults standardUserDefaults] stringForKey:kProfileNameKey];
    self.nameLabel.text = name.length > 0 ? name : @"orangepi";
    UIImage *image = [UIImage imageWithContentsOfFile:[self avatarURL].path];
    if (image == nil) {
        image = [AppIcons iconNamed:@"avatar"];
    }
    self.avatarView.image = image;
}

- (void)reloadLocalModelStatus {
    self.localStatusLabel.text = [[LocalModelStore shared] drawerStatusText];
    BOOL supported = [LocalModelStore isDeviceSupported];
    self.localRowButton.alpha = supported ? 1.0 : 0.72;
    self.localRowButton.enabled = supported;
}

- (void)copyLocalModelUrlLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) {
        return;
    }
    LocalModelStore *store = [LocalModelStore shared];
    NSString *url = [store primaryDownloadURLForInstalledEntry];
    if (url.length == 0) {
        LocalModelCatalogEntry *entry = [store installedEntry];
        if (entry == nil) {
            entry = [LocalModelStore defaultCatalogEntry];
        }
        url = [LocalModelStore primaryDownloadURLForEntry:entry];
    }
    if (url.length == 0) {
        return;
    }
    [UIPasteboard generalPasteboard].string = url;
    [AppToastPresenter showMessage:@"URL 已复制" from:self];
}

- (void)openLocalModel {
    LocalModelViewController *page = [[LocalModelViewController alloc] init];
    __weak __typeof(self) weakSelf = self;
    page.onDismiss = ^{
        [weakSelf reloadLocalModelStatus];
    };
    [self presentViewController:page animated:YES completion:nil];
}

- (void)editProfile {
    ProfileSettingsViewController *page = [[ProfileSettingsViewController alloc] init];
    page.modalPresentationStyle = UIModalPresentationFullScreen;
    __weak __typeof(self) weakSelf = self;
    page.onProfileChanged = ^{
        [weakSelf reloadProfile];
    };
    [self presentViewController:page animated:YES completion:nil];
}

- (void)clearCache {
    ClearCacheViewController *page = [[ClearCacheViewController alloc] init];
    page.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:page animated:YES completion:nil];
}

- (void)showAbout {
    AboutViewController *page = [[AboutViewController alloc] init];
    page.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:page animated:YES completion:nil];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (BOOL)textFieldShouldBeginEditing:(UITextField *)textField {
    if ([textField isDescendantOfView:self.configPanel]) {
        return self.open && self.configDetailsVisible && self.configPanel.userInteractionEnabled;
    }
    return YES;
}

- (void)textFieldDidBeginEditing:(UITextField *)textField {
    if ((textField == self.providerField || textField == self.urlField) &&
        [textField.text isEqualToString:textField.placeholder]) {
        textField.text = @"";
    } else if (textField == self.modelNameField &&
               [textField.text isEqualToString:[self.modelStore defaultModelNameForModelType:self.editingType]]) {
        textField.text = @"";
    }
}

- (void)urlFieldDidChange:(UITextField *)textField {
    if ([self isCompleteBaseURL:textField.text]) {
        [self updateURLFieldError:NO];
    }
    [self updateEndpointPreview];
}

- (void)endpointModeDidChange:(UISegmentedControl *)sender {
    [self updateEndpointPreview];
}

- (void)updateEndpointPreview {
    if (self.editingType == AIModelTypeImage) {
        NSString *rawURL = [self.urlField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        self.endpointPreviewLabel.text = rawURL.length > 0
            ? [NSString stringWithFormat:@"实际图片请求地址：%@", rawURL]
            : @"实际图片请求地址：请填写图片生成接口地址";
        return;
    }
    AIModelConfigForm *form = [[AIModelConfigForm alloc] init];
    form.url = self.urlField.text ?: @"";
    form.endpointMode = self.endpointModeControl.selectedSegmentIndex == 1 ? @"manual" : @"automatic";
    NSURL *resolved = [self.modelStore chatCompletionsURLForForm:form error:nil];
    self.endpointPreviewLabel.text = resolved != nil
        ? [NSString stringWithFormat:@"实际请求地址：%@", resolved.absoluteString]
        : @"实际请求地址：请填写有效的 http:// 或 https:// 地址";
}

- (BOOL)isCompleteBaseURL:(NSString *)value {
    NSString *trimmed = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0 || [trimmed rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location != NSNotFound) {
        return NO;
    }
    NSURLComponents *components = [NSURLComponents componentsWithString:trimmed];
    NSString *scheme = components.scheme.lowercaseString;
    return components.host.length > 0 && ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]);
}

- (void)updateURLFieldError:(BOOL)hasError {
    self.urlField.layer.borderWidth = hasError ? 1.0 : 0.0;
    self.urlField.layer.borderColor = hasError ? UIColor.systemRedColor.CGColor : UIColor.clearColor.CGColor;
}

- (void)showConfigurationAlertWithTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)fetchModelsForCurrentConfiguration {
    NSString *endpoint = [self.urlField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (![self isCompleteBaseURL:endpoint]) {
        [self updateURLFieldError:YES];
        [self showConfigurationAlertWithTitle:@"接口地址不完整"
                                       message:@"请先填写完整的 http:// 或 https:// 接口地址，再获取模型列表。"];
        return;
    }

    NSString *provider = [self.providerField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    NSString *apiKey = [self.apiKeyField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    NSError *requestError = nil;
    NSDictionary *spec = [self modelListRequestSpecForProvider:provider endpoint:endpoint error:&requestError];
    NSURL *url = [spec[@"url"] isKindOfClass:[NSString class]] ? [NSURL URLWithString:spec[@"url"]] : nil;
    if (url == nil || requestError != nil) {
        [self showConfigurationAlertWithTitle:@"无法获取模型列表"
                                       message:@"请检查接口 URL，并使用正确的服务地址。"];
        return;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"GET";
    request.timeoutInterval = 15.0;
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    NSString *keyHeader = spec[@"keyHeader"];
    if (apiKey.length > 0) {
        if (keyHeader.length > 0) {
            [request setValue:apiKey forHTTPHeaderField:keyHeader];
            if ([keyHeader isEqualToString:@"x-api-key"]) {
                [request setValue:@"2023-06-01" forHTTPHeaderField:@"anthropic-version"];
            }
        } else if ([spec[@"bearer"] boolValue]) {
            [request setValue:[NSString stringWithFormat:@"Bearer %@", apiKey] forHTTPHeaderField:@"Authorization"];
        }
    }

    UIAlertController *progress = [UIAlertController alertControllerWithTitle:@"正在获取模型列表…"
                                                                      message:@"请稍候"
                                                               preferredStyle:UIAlertControllerStyleAlert];
    UIAlertAction *waitingAction = [UIAlertAction actionWithTitle:@"正在获取…"
                                                            style:UIAlertActionStyleDefault
                                                          handler:nil];
    waitingAction.enabled = NO;
    [progress addAction:waitingAction];
    [self presentViewController:progress animated:YES completion:nil];
    __weak __typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [NSURLSession.sharedSession dataTaskWithRequest:request
                                                               completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSArray<NSString *> *models = nil;
        NSString *failure = nil;
        NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]]
            ? ((NSHTTPURLResponse *)response).statusCode : 0;
        if (error != nil) {
            failure = @"网络连接失败";
        } else if (status < 200 || status >= 300) {
            failure = [NSString stringWithFormat:@"HTTP %ld", (long)status];
        } else if (data.length > 2 * 1024 * 1024) {
            failure = @"响应内容过大";
        } else {
            id payload = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            models = [weakSelf modelNamesFromPayload:payload];
            if (models.count == 0) {
                failure = @"接口没有返回可选模型";
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            AISettingsDrawerController *strongSelf = weakSelf;
            if (strongSelf == nil) {
                return;
            }
            [progress dismissViewControllerAnimated:YES completion:^{
                if (failure.length > 0) {
                    [strongSelf showModelPickerError:failure];
                } else {
                    [strongSelf showModelPickerWithNames:models];
                }
            }];
        });
    }];
    [task resume];
}

- (NSDictionary *)modelListRequestSpecForProvider:(NSString *)provider endpoint:(NSString *)endpoint error:(NSError **)error {
    NSURLComponents *components = [NSURLComponents componentsWithString:endpoint];
    if (components == nil || components.host.length == 0) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:@"AIModelPicker" code:1 userInfo:@{NSLocalizedDescriptionKey: @"Invalid URL"}];
        }
        return nil;
    }
    NSString *host = components.host.lowercaseString;
    NSString *path = components.path ?: @"";
    path = [self pathByTrimmingTrailingSlash:path];
    components.path = path;
    AIModelConfigForm *endpointForm = [[AIModelConfigForm alloc] init];
    endpointForm.url = endpoint;
    endpointForm.endpointMode = self.endpointModeControl.selectedSegmentIndex == 1 ? @"manual" : @"automatic";
    NSString *lowerProvider = provider.lowercaseString;
    BOOL azure = [lowerProvider containsString:@"azure"] || [host containsString:@"openai.azure.com"];
    BOOL anthropic = [lowerProvider containsString:@"anthropic"] || [host containsString:@"anthropic.com"];
    BOOL gemini = [lowerProvider containsString:@"gemini"] || [lowerProvider containsString:@"google"]
        || [host containsString:@"generativelanguage.googleapis.com"];
    BOOL ollama = [lowerProvider containsString:@"ollama"];
    BOOL nativeProviderRoute = azure || anthropic || gemini || ollama || self.editingType == AIModelTypeImage;
    BOOL alreadyModelRoute = [path hasSuffix:@"/models"] || [path hasSuffix:@"/completions"];
    if (!nativeProviderRoute && !alreadyModelRoute) {
        NSURL *resolvedChatURL = [self.modelStore chatCompletionsURLForForm:endpointForm error:nil];
        NSURLComponents *resolvedComponents = resolvedChatURL != nil
            ? [NSURLComponents componentsWithURL:resolvedChatURL resolvingAgainstBaseURL:NO] : nil;
        if (resolvedComponents.path.length > 0) {
            components = resolvedComponents;
            path = components.path;
        }
    }
    NSString *keyHeader = nil;
    BOOL bearer = YES;

    if (azure) {
        NSRange deployments = [path.lowercaseString rangeOfString:@"/openai/deployments/"];
        NSString *prefix = deployments.location != NSNotFound ? [path substringToIndex:deployments.location] : path;
        if ([prefix.lowercaseString hasSuffix:@"/openai"]) {
            prefix = [prefix substringToIndex:prefix.length - @"/openai".length];
        }
        path = [NSString stringWithFormat:@"%@/openai/models", [self pathByTrimmingTrailingSlash:prefix]];
        NSString *apiVersion = nil;
        for (NSURLQueryItem *item in components.queryItems) {
            if ([item.name.lowercaseString isEqualToString:@"api-version"]) {
                apiVersion = item.value;
                break;
            }
        }
        components.queryItems = @[[NSURLQueryItem queryItemWithName:@"api-version" value:apiVersion.length > 0 ? apiVersion : @"2024-10-21"]];
        keyHeader = @"api-key";
        bearer = NO;
    } else if (anthropic) {
        if (![path hasSuffix:@"/models"]) {
            NSRange messages = [path rangeOfString:@"/messages" options:NSBackwardsSearch];
            path = messages.location != NSNotFound
                ? [[path substringToIndex:messages.location] stringByAppendingString:@"/models"]
                : [NSString stringWithFormat:@"%@/v1/models", [self pathByTrimmingTrailingSlash:path]];
        }
        keyHeader = @"x-api-key";
        bearer = NO;
        components.query = nil;
    } else if (gemini && [host containsString:@"generativelanguage.googleapis.com"]
               && ![path containsString:@"/openai/"]) {
        NSRange version = [path rangeOfString:@"/v1beta"];
        NSString *prefix = version.location != NSNotFound ? [path substringToIndex:version.location] : @"";
        path = [prefix stringByAppendingString:@"/v1beta/models"];
        keyHeader = @"x-goog-api-key";
        bearer = NO;
        components.query = nil;
    } else if (ollama && [path hasSuffix:@"/api/tags"]) {
        // Keep Ollama's native local model list route.
        components.query = nil;
    } else if (ollama && ([path hasSuffix:@"/api/chat"] || [path hasSuffix:@"/api/generate"])) {
        NSRange apiPath = [path rangeOfString:@"/api/" options:NSBackwardsSearch];
        NSString *prefix = apiPath.location == NSNotFound ? @"" : [path substringToIndex:apiPath.location];
        path = [NSString stringWithFormat:@"%@/api/tags", [self pathByTrimmingTrailingSlash:prefix]];
        components.query = nil;
    } else if ([path hasSuffix:@"/models"]) {
        // Keep caller query parameters attached to the configured service URL.
    } else if ([path hasSuffix:@"/chat/completions"]) {
        path = [[path substringToIndex:path.length - @"/chat/completions".length] stringByAppendingString:@"/models"];
    } else if ([path hasSuffix:@"/completions"]) {
        path = [[path substringToIndex:path.length - @"/completions".length] stringByAppendingString:@"/models"];
    } else if ([path hasSuffix:@"/v1"] || [path hasSuffix:@"/v1beta/openai"]) {
        path = [path stringByAppendingString:@"/models"];
    } else if (path.length == 0 || [path isEqualToString:@"/"]) {
        path = gemini ? @"/v1beta/openai/models" : @"/v1/models";
    } else {
        path = [NSString stringWithFormat:@"%@/models", [self pathByTrimmingTrailingSlash:path]];
    }
    components.path = path;
    NSURL *url = components.URL;
    if (url == nil) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:@"AIModelPicker" code:2 userInfo:@{NSLocalizedDescriptionKey: @"Invalid model list URL"}];
        }
        return nil;
    }
    return @{@"url": url.absoluteString, @"keyHeader": keyHeader ?: @"", @"bearer": @(bearer)};
}

- (NSString *)pathByTrimmingTrailingSlash:(NSString *)path {
    NSString *result = path ?: @"";
    while ([result hasSuffix:@"/"] && result.length > 0) {
        result = [result substringToIndex:result.length - 1];
    }
    return result;
}

- (NSArray<NSString *> *)modelNamesFromPayload:(id)payload {
    NSArray *items = nil;
    if ([payload isKindOfClass:[NSDictionary class]]) {
        items = payload[@"data"];
        if (![items isKindOfClass:[NSArray class]]) {
            items = payload[@"models"];
        }
    }
    if (![items isKindOfClass:[NSArray class]]) {
        return @[];
    }
    NSMutableOrderedSet<NSString *> *names = [[NSMutableOrderedSet alloc] init];
    for (id item in items) {
        NSString *name = nil;
        if ([item isKindOfClass:[NSString class]]) {
            name = [item stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        } else if ([item isKindOfClass:[NSDictionary class]]) {
            NSDictionary *entry = item;
            for (NSString *key in @[@"id", @"name", @"model"]) {
                id candidate = entry[key];
                if ([candidate isKindOfClass:[NSString class]] && [candidate length] > 0) {
                    name = [candidate stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                    break;
                }
            }
        }
        if ([name hasPrefix:@"models/"]) {
            name = [name substringFromIndex:@"models/".length];
        }
        if (name.length > 0) {
            [names addObject:name];
        }
    }
    return names.array;
}

- (void)showModelPickerError:(NSString *)error {
    NSString *message = [NSString stringWithFormat:@"获取失败（%@）。请检查接口 URL 是否完整可用，并确认 API Key 正确；支持免 Key 的服务可以留空。也可以手动输入模型名称。", error ?: @"未知错误"];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"无法获取模型列表"
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"手动填写" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self showManualModelEntry];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)showModelPickerWithNames:(NSArray<NSString *> *)names {
    UIAlertController *picker = [UIAlertController alertControllerWithTitle:@"选择模型"
                                                                    message:nil
                                                             preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSString *name in names) {
        [picker addAction:[UIAlertAction actionWithTitle:name style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            self.modelNameField.text = name;
        }]];
    }
    [picker addAction:[UIAlertAction actionWithTitle:@"手动填写其他模型名称…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self showManualModelEntry];
    }]];
    [picker addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    UIPopoverPresentationController *popover = picker.popoverPresentationController;
    if (popover != nil) {
        popover.sourceView = self.modelNameField;
        popover.sourceRect = self.modelNameField.bounds;
    }
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)showManualModelEntry {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"手动填写模型名称"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        [KeyboardAccessory installOnInput:field];
        field.placeholder = @"输入模型名称";
        field.text = self.modelNameField.text;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *name = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (name.length > 0) {
            self.modelNameField.text = name;
        }
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
