#import "MobileDocumentPanelLayout.h"
// -*- Mode: ObjC; tab-width: 4; indent-tabs-mode: nil; c-basic-offset: 4 -*-
/*
 * Copyright the Collabora Online contributors.
 *
 * SPDX-License-Identifier: MPL-2.0
 *
 * Native Impress outline overlay aligned with Android LOActivity
 * setupImpressOutlineDialog: input / generating / cards / template / PPT fill.
 */

#import "ImpressOutlineOverlayController.h"
#import "ImpressDropdownPopup.h"
#import "../KeyboardAccessory.h"

#import "AIService.h"
#import "ImpressModelJson.h"
#import "../Typeset/PptxTemplateService.h"
#import "../Typeset/TypesetService.h"
#import "../RecentDocumentsStore.h"
#import "../DocumentPresentation.h"
#import "../DocumentViewController.h"

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <PDFKit/PDFKit.h>
#import <objc/runtime.h>

typedef NS_ENUM(NSInteger, ImpressOutlineState) {
    ImpressOutlineStateInput = 0,
    ImpressOutlineStateGenerating = 1,
    ImpressOutlineStateCompleted = 2,
    ImpressOutlineStateError = 3,
    ImpressOutlineStateGeneratingPpt = 4,
    ImpressOutlineStateTemplateSelect = 5,
};

static UIColor *ImpressOrange(void) {
    return [UIColor colorWithRed:0xEC / 255.0 green:0x5D / 255.0 blue:0x1F / 255.0 alpha:1];
}

// The overlay panel is a fixed light surface (white), so every text color here
// is pinned instead of resolving through the system appearance.
static UIColor *ImpressInkColor(void) {
    return [UIColor colorWithWhite:0.08 alpha:1];
}

static UIColor *ImpressSecondaryColor(void) {
    return [UIColor colorWithWhite:0.45 alpha:1];
}

// 设计稿（Figma 生成PPT 弹窗）：输入框/下拉描边 #CBD1D7，正文 #333333，胶囊底 #F2F3F5。
static UIColor *ImpressFieldBorderColor(void) {
    return [UIColor colorWithRed:0xCB / 255.0 green:0xD1 / 255.0 blue:0xD7 / 255.0 alpha:1];
}

static UIColor *ImpressFieldInkColor(void) {
    return [UIColor colorWithRed:0x33 / 255.0 green:0x33 / 255.0 blue:0x33 / 255.0 alpha:1];
}

static UIColor *ImpressPillFillColor(void) {
    return [UIColor colorWithRed:0xF2 / 255.0 green:0xF3 / 255.0 blue:0xF5 / 255.0 alpha:1];
}

static NSString *PptxSafeType(id value) {
    return [value isKindOfClass:[NSString class]] ? value : @"section";
}

static NSString *PptxOutlineText(id value) {
    if ([value isKindOfClass:NSString.class]) return value;
    if ([value isKindOfClass:NSArray.class]) {
        NSMutableArray<NSString *> *lines = [NSMutableArray array];
        for (id line in value) {
            if ([line isKindOfClass:NSString.class] && [line length] > 0) [lines addObject:line];
        }
        return [lines componentsJoinedByString:@"\n"];
    }
    return @"";
}

@interface ImpressOutlineOverlayController () <UIDocumentPickerDelegate, UITextViewDelegate, UIGestureRecognizerDelegate>
@property (weak, nonatomic) UIViewController *host;
@property (strong, nonatomic) AIService *aiService;
@property (strong, nonatomic) UIView *overlay;
@property (strong, nonatomic) UIView *panel;
@property (strong, nonatomic) UILabel *titleLabel;
@property (strong, nonatomic) UIButton *backButton;
@property (strong, nonatomic) UIButton *closeButton;
@property (strong, nonatomic) UIView *inputGroup;
@property (strong, nonatomic) UIButton *modeCard;
@property (strong, nonatomic) UILabel *modeLabel;
@property (strong, nonatomic) UIImageView *modeChevron;
@property (strong, nonatomic) UIView *inputCard;
@property (strong, nonatomic) UITextView *quickInput;
@property (strong, nonatomic) UITextView *pasteInput;
@property (strong, nonatomic) UIView *docGroup;
@property (strong, nonatomic) UILabel *docLabel;
@property (strong, nonatomic) UILabel *docHintLabel;
@property (strong, nonatomic) UILabel *docFileNameLabel;
@property (strong, nonatomic) UILabel *docReselectLabel;
@property (strong, nonatomic) UIButton *pagePill;
@property (strong, nonatomic) UIButton *audiencePill;
@property (strong, nonatomic) UIButton *stylePill;
@property (strong, nonatomic) UIButton *generateBtn;
@property (strong, nonatomic) UIView *generatingGroup;
@property (strong, nonatomic) UILabel *generatingQuery;
@property (strong, nonatomic) UILabel *generatingPreview;
@property (strong, nonatomic) NSMutableString *streamedText;
@property (strong, nonatomic) UIView *generatingStatus;
@property (strong, nonatomic) UIView *spinner;
@property (strong, nonatomic) UIButton *stopBtn;
@property (strong, nonatomic) NSLayoutConstraint *panelHeightConstraint;
@property (strong, nonatomic) NSLayoutConstraint *panelWidthConstraint;
@property (strong, nonatomic) UIView *headerView;
@property (strong, nonatomic) UIView *pptSpinner;
@property (strong, nonatomic) NSLayoutConstraint *headerTop;
@property (strong, nonatomic) NSLayoutConstraint *headerHeight;
@property (strong, nonatomic) NSLayoutConstraint *bodyTop;
@property (strong, nonatomic) NSLayoutConstraint *bodyBottom;
@property (strong, nonatomic) NSLayoutConstraint *pptHeightFill;

@property (strong, nonatomic) NSLayoutConstraint *completedHeightFill;
@property (strong, nonatomic) NSLayoutConstraint *templateHeightFill;
@property (strong, nonatomic) UIView *completedGroup;
@property (strong, nonatomic) UIScrollView *completedScroll;
@property (strong, nonatomic) UIStackView *cardStack;
@property (strong, nonatomic) UIButton *outlineCopyButton;
@property (strong, nonatomic) UIButton *regenerateBtn;
@property (strong, nonatomic) UIButton *templateBtn;
@property (strong, nonatomic) UIView *errorGroup;
@property (strong, nonatomic) UILabel *errorText;
@property (strong, nonatomic) UIButton *errorRetryBtn;
@property (strong, nonatomic) UIView *templateGroup;
@property (strong, nonatomic) UIScrollView *templateScroll;
@property (strong, nonatomic) UIStackView *templateStack;
@property (strong, nonatomic) UIButton *templateGenerateBtn;
@property (strong, nonatomic) UIView *templateHeaderRow;
@property (copy, nonatomic) NSString *templateStyleId;
@property (strong, nonatomic) UILabel *templateStyleLabel;
@property (strong, nonatomic) UIButton *templateStyleChip;
@property (strong, nonatomic) UIView *generatingPptGroup;
@property (strong, nonatomic) UILabel *generatingPptText;
@property (copy, nonatomic) NSString *inputType;
@property (assign, nonatomic) BOOL directCreation;
@property (copy, nonatomic) NSString *creationTitle;
@property (assign, nonatomic) NSInteger pageIndex;
@property (assign, nonatomic) NSInteger audienceIndex;
@property (assign, nonatomic) NSInteger styleIndex;
@property (assign, nonatomic) ImpressOutlineState state;
@property (copy, nonatomic) NSString *lastInput;
@property (copy, nonatomic) NSString *docContent;
@property (copy, nonatomic) NSString *docDisplayName;
@property (copy, nonatomic) NSString *activeRequestId;
@property (copy, nonatomic) NSString *completedRequestId;
@property (copy, nonatomic) NSString *completedFinishReason;
@property (assign, nonatomic) NSInteger outlineRetryAttempt;
@property (copy, nonatomic) NSString *generateRequestId;
@property (copy, nonatomic) NSString *selectedTemplateId;
@property (strong, nonatomic) NSMutableArray<NSMutableDictionary *> *slides;
@property (strong, nonatomic) NSMutableDictionary<NSNumber *, NSDictionary *> *generatedByIndex;
@property (assign, nonatomic) NSInteger generateTotal;
@property (assign, nonatomic) NSInteger generateCurrent;
@property (assign, nonatomic) BOOL cancelled;
@property (assign, nonatomic) BOOL lastErrorWasPpt;
@property (assign, nonatomic) BOOL panelPinned;
@property (copy, nonatomic) NSString *fillRequestId;
- (id)jsonObjectFromModelText:(NSString *)raw truncated:(BOOL *)truncatedOut;
@end

/// 渐变胶囊按钮：图层随按钮尺寸变化（设计 714:35901 的「✦ 生成PPT」）
@interface ImpressGradientPillButton : UIButton
@end

/// 渐变文字（设计稿「大纲生成中...」：左紫 #DD00CE → 右蓝 #1DA8FF）
@interface ImpressGradientTextView : UIView
@property (copy, nonatomic) NSString *text;
@property (strong, nonatomic) UIFont *font;
@end

/// 模板风格列表弹窗：应用内自绘底部列表，替代系统 ActionSheet
/// （iOS 26 的 ActionSheet 是毛玻璃悬浮胶囊，和设计的白底列表不一致）。
@interface ImpressStyleListSheet : UIViewController <UIGestureRecognizerDelegate>
@property (copy, nonatomic) NSArray<NSString *> *items;
@property (assign, nonatomic) NSInteger selectedIndex;
@property (copy, nonatomic) void (^onSelect)(NSInteger index);
@property (strong, nonatomic) UIView *cardView;
@property (strong, nonatomic) NSLayoutConstraint *listHeight;
@end

@implementation ImpressStyleListSheet

- (instancetype)initWithItems:(NSArray<NSString *> *)items
                selectedIndex:(NSInteger)selectedIndex
                     onSelect:(void (^)(NSInteger))onSelect {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _items = [items copy];
        _selectedIndex = selectedIndex;
        _onSelect = [onSelect copy];
        self.modalPresentationStyle = UIModalPresentationOverFullScreen;
        self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];

    UITapGestureRecognizer *tap =
        [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(closeSheet)];
    tap.delegate = self;
    [self.view addGestureRecognizer:tap];

    UIView *card = [[UIView alloc] init];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = UIColor.whiteColor;
    card.layer.cornerRadius = 24;
    card.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    card.clipsToBounds = YES;
    [self.view addSubview:card];
    self.cardView = card;

    UILabel *title = [[UILabel alloc] init];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    title.text = @"模板风格";
    title.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    title.textColor = ImpressInkColor();
    title.textAlignment = NSTextAlignmentCenter;
    [card addSubview:title];

    UIView *hairline = [[UIView alloc] init];
    hairline.translatesAutoresizingMaskIntoConstraints = NO;
    hairline.backgroundColor = [UIColor colorWithWhite:0.93 alpha:1];
    [card addSubview:hairline];

    UIScrollView *scroll = [[UIScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.showsVerticalScrollIndicator = YES;
    scroll.alwaysBounceVertical = NO;
    [card addSubview:scroll];

    UIStackView *rows = [[UIStackView alloc] init];
    rows.translatesAutoresizingMaskIntoConstraints = NO;
    rows.axis = UILayoutConstraintAxisVertical;
    rows.spacing = 0;
    rows.alignment = UIStackViewAlignmentFill;
    [scroll addSubview:rows];

    for (NSInteger i = 0; i < (NSInteger)self.items.count; ++i) {
        [rows addArrangedSubview:[self rowForIndex:i]];
    }

    UIView *footer = [[UIView alloc] init];
    footer.translatesAutoresizingMaskIntoConstraints = NO;
    footer.backgroundColor = [UIColor colorWithRed:0xF5 / 255.0 green:0xF6 / 255.0 blue:0xF8 / 255.0 alpha:1];
    [card addSubview:footer];

    UIButton *cancel = [UIButton buttonWithType:UIButtonTypeSystem];
    cancel.translatesAutoresizingMaskIntoConstraints = NO;
    [cancel setTitle:@"取消" forState:UIControlStateNormal];
    [cancel setTitleColor:ImpressInkColor() forState:UIControlStateNormal];
    cancel.titleLabel.font = [UIFont systemFontOfSize:16];
    [cancel addTarget:self action:@selector(closeSheet) forControlEvents:UIControlEventTouchUpInside];
    [footer addSubview:cancel];

    self.listHeight = [scroll.heightAnchor constraintEqualToConstant:(CGFloat)MAX(1, (NSInteger)self.items.count) * 52.0];
    [NSLayoutConstraint activateConstraints:@[
        [card.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [card.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [card.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [title.topAnchor constraintEqualToAnchor:card.topAnchor],
        [title.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [title.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [title.heightAnchor constraintEqualToConstant:56],
        [hairline.topAnchor constraintEqualToAnchor:title.bottomAnchor],
        [hairline.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [hairline.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [hairline.heightAnchor constraintEqualToConstant:0.5],
        [scroll.topAnchor constraintEqualToAnchor:hairline.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        self.listHeight,
        [rows.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [rows.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [rows.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [rows.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [rows.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
        [footer.topAnchor constraintEqualToAnchor:scroll.bottomAnchor],
        [footer.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [footer.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [footer.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
        [cancel.topAnchor constraintEqualToAnchor:footer.topAnchor constant:8],
        [cancel.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [cancel.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [cancel.heightAnchor constraintEqualToConstant:52],
        [cancel.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor],
    ]];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    // 列表最多占屏幕 60%，超出后滚动；屏幕够高时按行数给足高度。
    CGFloat maxHeight = self.view.bounds.size.height * 0.6;
    self.listHeight.constant = MIN((CGFloat)MAX(1, (NSInteger)self.items.count) * 52.0, maxHeight);
}

- (UIView *)rowForIndex:(NSInteger)index {
    UIView *row = [[UIView alloc] init];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [row.heightAnchor constraintEqualToConstant:52].active = YES;

    UIButton *hit = [UIButton buttonWithType:UIButtonTypeCustom];
    hit.translatesAutoresizingMaskIntoConstraints = NO;
    hit.tag = index;
    [hit addTarget:self action:@selector(pickRow:) forControlEvents:UIControlEventTouchUpInside];
    [row addSubview:hit];

    UILabel *label = [[UILabel alloc] init];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = self.items[(NSUInteger)index];
    label.font = [UIFont systemFontOfSize:16];
    label.textColor = ImpressInkColor();
    label.textAlignment = NSTextAlignmentCenter;
    [row addSubview:label];

    NSMutableArray<NSLayoutConstraint *> *constraints = [NSMutableArray array];
    [constraints addObject:[hit.leadingAnchor constraintEqualToAnchor:row.leadingAnchor]];
    [constraints addObject:[hit.trailingAnchor constraintEqualToAnchor:row.trailingAnchor]];
    [constraints addObject:[hit.topAnchor constraintEqualToAnchor:row.topAnchor]];
    [constraints addObject:[hit.bottomAnchor constraintEqualToAnchor:row.bottomAnchor]];
    [constraints addObject:[label.centerXAnchor constraintEqualToAnchor:row.centerXAnchor]];
    [constraints addObject:[label.centerYAnchor constraintEqualToAnchor:row.centerYAnchor]];

    if (index == self.selectedIndex) {
        UIImageView *check = [[UIImageView alloc] initWithImage:
            [[UIImage systemImageNamed:@"checkmark"] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]];
        check.translatesAutoresizingMaskIntoConstraints = NO;
        check.tintColor = [UIColor colorWithRed:0x3B / 255.0 green:0x80 / 255.0 blue:0x40 / 255.0 alpha:1];
        check.contentMode = UIViewContentModeScaleAspectFit;
        [row addSubview:check];
        [constraints addObject:[check.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-16]];
        [constraints addObject:[check.centerYAnchor constraintEqualToAnchor:row.centerYAnchor]];
        [constraints addObject:[check.widthAnchor constraintEqualToConstant:16]];
        [constraints addObject:[check.heightAnchor constraintEqualToConstant:16]];
        label.textColor = check.tintColor;
    }

    if (index < (NSInteger)self.items.count - 1) {
        UIView *line = [[UIView alloc] init];
        line.translatesAutoresizingMaskIntoConstraints = NO;
        line.backgroundColor = [UIColor colorWithWhite:0.93 alpha:1];
        [row addSubview:line];
        [constraints addObject:[line.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:16]];
        [constraints addObject:[line.trailingAnchor constraintEqualToAnchor:row.trailingAnchor]];
        [constraints addObject:[line.bottomAnchor constraintEqualToAnchor:row.bottomAnchor]];
        [constraints addObject:[line.heightAnchor constraintEqualToConstant:0.5]];
    }
    [NSLayoutConstraint activateConstraints:constraints];
    return row;
}

- (void)pickRow:(UIButton *)sender {
    NSInteger index = sender.tag;
    void (^handler)(NSInteger) = self.onSelect;
    [self dismissViewControllerAnimated:YES completion:^{
        if (handler) handler(index);
    }];
}

- (void)closeSheet {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    return ![touch.view isDescendantOfView:self.cardView];
}

@end

// The selected mode uses the same blue-to-magenta palette as the action button.
@interface ImpressModeHighlight : UIView
@end

@implementation ImpressModeHighlight
+ (Class)layerClass { return CAGradientLayer.class; }
- (void)layoutSubviews {
    [super layoutSubviews];
    CAGradientLayer *gradient = (CAGradientLayer *)self.layer;
    gradient.colors = @[(id)[UIColor colorWithRed:0.11 green:0.66 blue:1 alpha:1].CGColor,
                        (id)[UIColor colorWithRed:0.87 green:0 blue:0.81 alpha:1].CGColor];
    gradient.startPoint = CGPointZero;
    gradient.endPoint = CGPointMake(1, 1);
    gradient.cornerRadius = 4;
    if (!self.subviews.count) {
        UIView *fill = [[UIView alloc] initWithFrame:CGRectInset(self.bounds, 1, 1)];
        fill.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        fill.backgroundColor = [UIColor colorWithWhite:1 alpha:0.93];
        fill.layer.cornerRadius = 3;
        [self addSubview:fill];
    }
}
@end

static __weak ImpressDropdownPopup *gImpressDropdownCurrent = nil;

@implementation ImpressDropdownPopup {
    UIView *_box;
    __weak UIImageView *_arrow;
    void (^_onSelect)(NSInteger);
}

+ (NSArray<NSString *> *)pageOptions {
    return @[@"1-10页", @"11-20页", @"21-30页", @"30+页"];
}

+ (NSArray<NSString *> *)audienceOptions {
    return @[@"大众", @"投资者", @"学生", @"教师", @"领导"];
}

+ (NSArray<NSString *> *)styleOptions {
    return @[@"通用", @"行业调研", @"市场推广", @"工作汇报", @"学术报告", @"教学课件"];
}

+ (NSArray<NSString *> *)modeLabels {
    return @[@"快速生成", @"文档生成", @"粘贴大纲"];
}

+ (ImpressDropdownPopup *)currentPopup {
    return gImpressDropdownCurrent;
}

+ (void)dismissCurrent {
    [[self currentPopup] close];
}

+ (instancetype)showInView:(UIView *)host
               belowAnchor:(UIView *)anchor
                     items:(NSArray<NSString *> *)items
                  selected:(NSInteger)selected
                     style:(ImpressDropdownStyle)style
                  onSelect:(void (^)(NSInteger))onSelect {
    if (host == nil || anchor.superview == nil || items.count == 0) return nil;
    [[self currentPopup] close];

    ImpressDropdownPopup *popup = [[ImpressDropdownPopup alloc] initWithFrame:host.bounds];
    popup->_onSelect = [onSelect copy];
    popup.backgroundColor = UIColor.clearColor;
    popup.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [host addSubview:popup];
    gImpressDropdownCurrent = popup;

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:popup action:@selector(outsideTap:)];
    tap.delegate = (id<UIGestureRecognizerDelegate>)popup;
    [popup addGestureRecognizer:tap];

    UIView *box = [[UIView alloc] init];
    // 首页创建演示（714:34138 / 714:34161 / 714:34434），非必要禁止修改。
    // 三个选项共用白底橙勾，依次靠左、居中、靠右向上展开，避免遮挡当前按钮。
    BOOL creationOption = style == ImpressDropdownStyleCreationPage ||
                          style == ImpressDropdownStyleCreationAudience ||
                          style == ImpressDropdownStyleCreationType;
    BOOL orangeCheck = creationOption || style == ImpressDropdownStyleTemplateCheck;
    CGFloat rowH = 48.5;
    box.backgroundColor = UIColor.whiteColor;
    box.layer.cornerRadius = 8;
    BOOL modeStyle = style == ImpressDropdownStyleGradient;
    for (UIView *child in anchor.subviews) {
        if ([child isKindOfClass:UIImageView.class]) {
            popup->_arrow = (UIImageView *)child;
            child.transform = CGAffineTransformMakeRotation(M_PI);
            break;
        }
    }
    box.layer.shadowColor = UIColor.blackColor.CGColor;
    box.layer.shadowOpacity = 0.12f;
    box.layer.shadowRadius = 12;
    box.layer.shadowOffset = CGSizeMake(0, 4);
    [popup addSubview:box];
    popup->_box = box;

    UIScrollView *scroll = [[UIScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.showsVerticalScrollIndicator = YES;
    scroll.alwaysBounceVertical = NO;
    [box addSubview:scroll];

    UIStackView *rows = [[UIStackView alloc] init];
    rows.translatesAutoresizingMaskIntoConstraints = NO;
    rows.axis = UILayoutConstraintAxisVertical;
    rows.spacing = 0;
    rows.alignment = UIStackViewAlignmentFill;
    [scroll addSubview:rows];

    for (NSInteger i = 0; i < (NSInteger)items.count; ++i) {
        UIButton *row = [UIButton buttonWithType:UIButtonTypeCustom];
        row.translatesAutoresizingMaskIntoConstraints = NO;
        row.tag = i;
        row.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        row.contentEdgeInsets = UIEdgeInsetsMake(0, orangeCheck ? 18 : 12, 0, modeStyle ? 12 : 30);
        [row setTitle:items[(NSUInteger)i] forState:UIControlStateNormal];
        row.titleLabel.font = [UIFont systemFontOfSize:style == ImpressDropdownStyleCheck ? 14 : 16];
        BOOL isSelected = (i == selected);
        [row setTitleColor:isSelected && style == ImpressDropdownStyleGradient ? ImpressFieldInkColor() : ImpressInkColor()
                  forState:UIControlStateNormal];
        [row addTarget:popup action:@selector(rowTapped:) forControlEvents:UIControlEventTouchUpInside];
        [row.heightAnchor constraintEqualToConstant:rowH].active = YES;
        if (isSelected && style == ImpressDropdownStyleGradient) {
            ImpressModeHighlight *highlight = [[ImpressModeHighlight alloc] initWithFrame:row.bounds];
            highlight.userInteractionEnabled = NO;
            highlight.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [row insertSubview:highlight atIndex:0];
        } else if (isSelected && !modeStyle) {
            UIImageView *check = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"checkmark"
                withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightSemibold]]];
            check.tintColor = orangeCheck
                ? ImpressOrange()
                : [UIColor colorWithRed:0x12 / 255.0 green:0x78 / 255.0 blue:0xD9 / 255.0 alpha:1];
            check.contentMode = UIViewContentModeScaleAspectFit;
            check.userInteractionEnabled = NO;
            check.translatesAutoresizingMaskIntoConstraints = NO;
            [row addSubview:check];
            [NSLayoutConstraint activateConstraints:@[
                [check.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-8],
                [check.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
                [check.widthAnchor constraintEqualToConstant:24],
                [check.heightAnchor constraintEqualToConstant:24],
            ]];
        }
        [rows addArrangedSubview:row];
    }

    CGFloat contentH = items.count * rowH + 16;
    CGFloat boxH = creationOption ? contentH : MIN(contentH, 280);
    CGRect anchorRect = [anchor convertRect:anchor.bounds toView:host];
    CGFloat width = MIN(orangeCheck ? 160 : MAX(120, anchorRect.size.width), host.bounds.size.width - 16);
    CGFloat x = CGRectGetMinX(anchorRect);
    if (style == ImpressDropdownStyleCreationAudience)
        x = CGRectGetMidX(anchorRect) - width / 2;
    else if (style == ImpressDropdownStyleCreationType || style == ImpressDropdownStyleTemplateCheck)
        x = CGRectGetMaxX(anchorRect) - width;
    x = MAX(8, MIN(x, host.bounds.size.width - 8 - width));
    CGFloat bottom = CGRectGetHeight(host.bounds) - host.safeAreaInsets.bottom;
    CGFloat keyboardTop = CGRectGetMinY(host.keyboardLayoutGuide.layoutFrame);
    if (keyboardTop > 0) bottom = MIN(bottom, keyboardTop);
    CGFloat y = CGRectGetMaxY(anchorRect) + (modeStyle ? 0 : 4);
    CGFloat above = CGRectGetMinY(anchorRect) - host.safeAreaInsets.top - 8;
    CGFloat below = bottom - y - 8;
    if ((creationOption && above >= boxH) || (boxH > below && above > below)) {
        boxH = MIN(boxH, above);
        y = CGRectGetMinY(anchorRect) - 4 - boxH;
    } else {
        boxH = MIN(boxH, below);
    }
    box.frame = CGRectMake(x, y, width, boxH);

    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:box.topAnchor constant:8],
        [scroll.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:modeStyle ? 8 : 0],
        [scroll.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:modeStyle ? -8 : 0],
        [scroll.bottomAnchor constraintEqualToAnchor:box.bottomAnchor constant:-8],
        [rows.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [rows.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [rows.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [rows.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [rows.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
    ]];

    if (creationOption && boxH < contentH && selected >= 0 && selected < (NSInteger)items.count) {
        [popup layoutIfNeeded];
        [scroll scrollRectToVisible:rows.arrangedSubviews[selected].frame animated:NO];
    }

    // Fade in.
    popup.alpha = 0;
    [UIView animateWithDuration:0.12 animations:^{ popup.alpha = 1; }];
    return popup;
}

- (void)rowTapped:(UIButton *)sender {
    NSInteger index = sender.tag;
    void (^handler)(NSInteger) = _onSelect;
    [self close];
    if (handler) handler(index);
}

- (void)outsideTap:(UITapGestureRecognizer *)recognizer {
    [self close];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    return ![touch.view isDescendantOfView:_box];
}

- (void)close {
    _arrow.transform = CGAffineTransformIdentity;
    _onSelect = nil;
    if (gImpressDropdownCurrent == self) gImpressDropdownCurrent = nil;
    [self removeFromSuperview];
}

@end

@implementation ImpressOutlineOverlayController

- (instancetype)initWithHostViewController:(UIViewController *)host aiService:(AIService *)aiService {
    self = [super init];
    if (self) {
        _host = host;
        _aiService = aiService;
        _inputType = @"quick";
        _pageIndex = 1;
        _audienceIndex = 0;
        _styleIndex = 4;
        _slides = [NSMutableArray array];
        _generatedByIndex = [NSMutableDictionary dictionary];
        [self buildUi];
    }
    return self;
}

- (NSArray<NSString *> *)pageOptions {
    return [ImpressDropdownPopup pageOptions];
}

- (NSArray<NSString *> *)audienceOptions {
    return [ImpressDropdownPopup audienceOptions];
}

- (NSArray<NSString *> *)styleOptions {
    return [ImpressDropdownPopup styleOptions];
}

- (NSArray<NSString *> *)modeLabels {
    return [ImpressDropdownPopup modeLabels];
}

- (NSArray<NSString *> *)modeTypes {
    return @[@"quick", @"document", @"outline"];
}

- (NSInteger)pageRangeValue {
    if (self.pageIndex == 1) return 20;
    if (self.pageIndex == 2) return 30;
    if (self.pageIndex >= 3) return 40;
    return 10;
}

- (NSString *)typeLabelForKey:(NSString *)key {
    if ([key isEqualToString:@"cover"]) return @"封面";
    if ([key isEqualToString:@"toc"]) return @"目录";
    if ([key isEqualToString:@"section_divider"]) return @"章节";
    if ([key isEqualToString:@"end"]) return @"结尾";
    return @"内容";
}

- (void)buildUi {
    self.overlay = [[UIView alloc] init];
    self.overlay.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.45];
    self.overlay.hidden = YES;
    self.overlay.translatesAutoresizingMaskIntoConstraints = YES;
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dismiss)];
    tap.delegate = self;
    tap.cancelsTouchesInView = NO;
    [self.overlay addGestureRecognizer:tap];

    self.panel = [[UIView alloc] init];
    self.panel.backgroundColor = [UIColor whiteColor];
    self.panel.layer.cornerRadius = 12;
    self.panel.clipsToBounds = YES;
    self.panel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.overlay addSubview:self.panel];

    self.backButton = [UIButton buttonWithType:UIButtonTypeSystem];
    // 设计 714:35901：左侧是一个 < 图标，不是「返回」文字
    UIImage *backChevron = [[UIImage systemImageNamed:@"chevron.left"] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    [self.backButton setImage:backChevron forState:UIControlStateNormal];
    self.backButton.tintColor = ImpressInkColor();
    [self.backButton addTarget:self action:@selector(onBack) forControlEvents:UIControlEventTouchUpInside];
    self.titleLabel = [[UILabel alloc] init];
    self.titleLabel.font = [UIFont boldSystemFontOfSize:20];
    self.titleLabel.textColor = ImpressInkColor();
    self.titleLabel.text = @"生成PPT";
    self.titleLabel.textAlignment = NSTextAlignmentCenter;
    self.closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
    // 设计 490:27559：右上角是一个 X 图标，而不是「关闭」文字
    UIImage *closeIcon = [[UIImage imageNamed:@"CardCloseX"] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    [self.closeButton setImage:closeIcon forState:UIControlStateNormal];
    self.closeButton.tintColor = ImpressInkColor();
    [self.closeButton addTarget:self action:@selector(dismiss) forControlEvents:UIControlEventTouchUpInside];

    // 设计稿：标题始终在面板内居中（Android 用左右 48dp padding 实现），与左右按钮显隐无关。
    UIView *header = [[UIView alloc] init];
    header.translatesAutoresizingMaskIntoConstraints = NO;
    self.headerView = header;
    self.backButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.closeButton.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:self.backButton];
    [header addSubview:self.titleLabel];
    [header addSubview:self.closeButton];
    [NSLayoutConstraint activateConstraints:@[
        [self.backButton.leadingAnchor constraintEqualToAnchor:header.leadingAnchor],
        [self.backButton.centerYAnchor constraintEqualToAnchor:header.centerYAnchor],
        [self.backButton.widthAnchor constraintEqualToConstant:52],
        [self.backButton.heightAnchor constraintEqualToAnchor:header.heightAnchor],
        [self.closeButton.trailingAnchor constraintEqualToAnchor:header.trailingAnchor],
        [self.closeButton.centerYAnchor constraintEqualToAnchor:header.centerYAnchor],
        [self.closeButton.widthAnchor constraintEqualToConstant:52],
        [self.closeButton.heightAnchor constraintEqualToAnchor:header.heightAnchor],
        [self.titleLabel.centerXAnchor constraintEqualToAnchor:header.centerXAnchor],
        [self.titleLabel.centerYAnchor constraintEqualToAnchor:header.centerYAnchor],
        [self.titleLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.backButton.trailingAnchor constant:4],
        [self.titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.closeButton.leadingAnchor constant:-4],
    ]];

    self.inputGroup = [[UIView alloc] init];
    self.modeCard = [UIButton buttonWithType:UIButtonTypeSystem];
    UIColor *inputBorder = [UIColor colorWithWhite:0.90 alpha:1];
    self.modeCard.backgroundColor = UIColor.whiteColor;
    self.modeCard.layer.cornerRadius = 12;
    self.modeCard.layer.borderWidth = 1;
    self.modeCard.layer.borderColor = inputBorder.CGColor;
    [self.modeCard addTarget:self action:@selector(pickMode) forControlEvents:UIControlEventTouchUpInside];
    self.modeLabel = [[UILabel alloc] init];
    self.modeLabel.text = @"快速生成";
    self.modeLabel.font = [UIFont systemFontOfSize:16];
    self.modeLabel.textColor = ImpressFieldInkColor();
    self.modeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.modeLabel.userInteractionEnabled = NO;
    [self.modeCard addSubview:self.modeLabel];
    self.modeChevron = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.down"
        withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightMedium]]];
    self.modeChevron.tintColor = ImpressFieldInkColor();
    self.modeChevron.contentMode = UIViewContentModeScaleAspectFit;
    self.modeChevron.translatesAutoresizingMaskIntoConstraints = NO;
    self.modeChevron.userInteractionEnabled = NO;
    [self.modeCard addSubview:self.modeChevron];
    [NSLayoutConstraint activateConstraints:@[
        [self.modeLabel.leadingAnchor constraintEqualToAnchor:self.modeCard.leadingAnchor constant:12],
        [self.modeLabel.centerYAnchor constraintEqualToAnchor:self.modeCard.centerYAnchor],
        [self.modeChevron.trailingAnchor constraintEqualToAnchor:self.modeCard.trailingAnchor constant:-16],
        [self.modeChevron.centerYAnchor constraintEqualToAnchor:self.modeCard.centerYAnchor],
        [self.modeChevron.widthAnchor constraintEqualToConstant:16],
        [self.modeChevron.heightAnchor constraintEqualToConstant:16],
        [self.modeCard.heightAnchor constraintEqualToConstant:50],
    ]];

    self.quickInput = [self makeTextViewPlaceholder:@"请输入PPT主题和要求"];
    self.pasteInput = [self makeTextViewPlaceholder:@"粘贴已有大纲文本…"];
    self.pasteInput.hidden = YES;
    self.docGroup = [[UIView alloc] init];
    self.docGroup.hidden = YES;
    self.docGroup.backgroundColor = [UIColor colorWithWhite:0.96 alpha:1];
    self.docGroup.layer.cornerRadius = 8;
    // Empty state ("点击选择文件") and selected-file state share one stack;
    // updateDocUi toggles rows, matching Android updateImpressOutlineDocUi.
    self.docLabel = [[UILabel alloc] init];
    self.docLabel.text = @"点击选择文件";
    self.docLabel.font = [UIFont systemFontOfSize:16];
    self.docLabel.textColor = [UIColor colorWithWhite:0.2 alpha:1];
    self.docLabel.textAlignment = NSTextAlignmentCenter;
    self.docHintLabel = [[UILabel alloc] init];
    self.docHintLabel.text = @"支持 TXT、DOCX、PDF 文档导入\n最多读取 15 万字";
    self.docHintLabel.numberOfLines = 0;
    self.docHintLabel.font = [UIFont systemFontOfSize:13];
    self.docHintLabel.textColor = [UIColor colorWithWhite:0.6 alpha:1];
    self.docHintLabel.textAlignment = NSTextAlignmentCenter;
    self.docFileNameLabel = [[UILabel alloc] init];
    self.docFileNameLabel.font = [UIFont systemFontOfSize:14];
    self.docFileNameLabel.textColor = [UIColor colorWithWhite:0.2 alpha:1];
    self.docFileNameLabel.textAlignment = NSTextAlignmentCenter;
    self.docFileNameLabel.numberOfLines = 2;
    self.docFileNameLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    self.docFileNameLabel.hidden = YES;
    self.docReselectLabel = [[UILabel alloc] init];
    self.docReselectLabel.text = @"重新选择";
    self.docReselectLabel.font = [UIFont systemFontOfSize:14];
    self.docReselectLabel.textColor = ImpressOrange();
    self.docReselectLabel.textAlignment = NSTextAlignmentCenter;
    self.docReselectLabel.hidden = YES;
    UIStackView *docStack = [[UIStackView alloc] initWithArrangedSubviews:@[
        self.docLabel, self.docHintLabel, self.docFileNameLabel, self.docReselectLabel
    ]];
    docStack.axis = UILayoutConstraintAxisVertical;
    docStack.alignment = UIStackViewAlignmentFill;
    docStack.spacing = 6;
    docStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.docGroup addSubview:docStack];
    UITapGestureRecognizer *docTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(pickDocument)];
    [self.docGroup addGestureRecognizer:docTap];
    [NSLayoutConstraint activateConstraints:@[
        [docStack.centerYAnchor constraintEqualToAnchor:self.docGroup.centerYAnchor],
        [docStack.leadingAnchor constraintEqualToAnchor:self.docGroup.leadingAnchor constant:16],
        [docStack.trailingAnchor constraintEqualToAnchor:self.docGroup.trailingAnchor constant:-16],
    ]];

    self.pagePill = [self pillWithTitle:self.pageOptions[self.pageIndex] action:@selector(pickPage)];
    self.audiencePill = [self pillWithTitle:self.audienceOptions[self.audienceIndex] action:@selector(pickAudience)];
    self.stylePill = [self pillWithTitle:self.styleOptions[self.styleIndex] action:@selector(pickStyle)];
    UIStackView *pills = [[UIStackView alloc] initWithArrangedSubviews:@[self.pagePill, self.audiencePill, self.stylePill]];
    pills.axis = UILayoutConstraintAxisHorizontal;
    pills.spacing = 8;
    pills.distribution = UIStackViewDistributionFillEqually;

    self.generateBtn = [self gradientPillButton:@"开始生成" action:@selector(onGenerate)];

    self.inputCard = [[UIView alloc] init];
    self.inputCard.backgroundColor = UIColor.whiteColor;
    self.inputCard.layer.cornerRadius = 12;
    self.inputCard.layer.borderWidth = 1;
    self.inputCard.layer.borderColor = inputBorder.CGColor;
    self.inputCard.translatesAutoresizingMaskIntoConstraints = NO;
    UIStackView *entryStack = [[UIStackView alloc] initWithArrangedSubviews:@[
        self.quickInput, self.pasteInput, self.docGroup, pills
    ]];
    entryStack.axis = UILayoutConstraintAxisVertical;
    entryStack.spacing = 12;
    entryStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.inputCard addSubview:entryStack];
    [NSLayoutConstraint activateConstraints:@[
        [entryStack.topAnchor constraintEqualToAnchor:self.inputCard.topAnchor constant:10],
        [entryStack.leadingAnchor constraintEqualToAnchor:self.inputCard.leadingAnchor constant:10],
        [entryStack.trailingAnchor constraintEqualToAnchor:self.inputCard.trailingAnchor constant:-10],
        [entryStack.bottomAnchor constraintEqualToAnchor:self.inputCard.bottomAnchor constant:-10],
        [self.inputCard.heightAnchor constraintEqualToConstant:160],
    ]];

    UIStackView *inputStack = [[UIStackView alloc] initWithArrangedSubviews:@[
        self.modeCard, self.inputCard, self.generateBtn
    ]];
    inputStack.axis = UILayoutConstraintAxisVertical;
    inputStack.spacing = 12;
    [inputStack setCustomSpacing:24 afterView:self.inputCard];
    inputStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.inputGroup addSubview:inputStack];
    [NSLayoutConstraint activateConstraints:@[
        [inputStack.topAnchor constraintEqualToAnchor:self.inputGroup.topAnchor],
        [inputStack.leadingAnchor constraintEqualToAnchor:self.inputGroup.leadingAnchor],
        [inputStack.trailingAnchor constraintEqualToAnchor:self.inputGroup.trailingAnchor],
        [inputStack.bottomAnchor constraintEqualToAnchor:self.inputGroup.bottomAnchor],
    ]];

    self.generatingGroup = [[UIView alloc] init];
    self.generatingQuery = [[UILabel alloc] init];
    self.generatingQuery.numberOfLines = 3;
    self.generatingQuery.textAlignment = NSTextAlignmentCenter;
    self.generatingQuery.font = [UIFont systemFontOfSize:15];
    // 设计稿生成中：用户输入 #CCCCCC，流式返回的大纲标题 #999999。
    self.generatingQuery.textColor = [UIColor colorWithWhite:0.8 alpha:1];
    self.generatingPreview = [[UILabel alloc] init];
    self.generatingPreview.numberOfLines = 4;
    self.generatingPreview.textAlignment = NSTextAlignmentCenter;
    self.generatingPreview.font = [UIFont systemFontOfSize:16];
    self.generatingPreview.textColor = [UIColor colorWithWhite:0.6 alpha:1];
    self.generatingPreview.hidden = YES;
    UIStackView *genTexts = [[UIStackView alloc] initWithArrangedSubviews:@[self.generatingQuery, self.generatingPreview]];
    genTexts.axis = UILayoutConstraintAxisVertical;
    genTexts.alignment = UIStackViewAlignmentCenter;
    genTexts.spacing = 13;
    self.spinner = [self outlineArcSpinner];
    ImpressGradientTextView *status = [[ImpressGradientTextView alloc] init];
    status.text = @"大纲生成中...";
    self.generatingStatus = status;
    self.stopBtn = [self stopPillButton];
    UIStackView *genStack = [[UIStackView alloc] initWithArrangedSubviews:@[genTexts, self.spinner, status, self.stopBtn]];
    genStack.axis = UILayoutConstraintAxisVertical;
    genStack.alignment = UIStackViewAlignmentCenter;
    genStack.spacing = 16;
    [genStack setCustomSpacing:43 afterView:genTexts];
    [genStack setCustomSpacing:40 afterView:status];
    genStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.generatingGroup addSubview:genStack];
    [NSLayoutConstraint activateConstraints:@[
        [genStack.topAnchor constraintEqualToAnchor:self.generatingGroup.topAnchor constant:32],
        [genStack.leadingAnchor constraintEqualToAnchor:self.generatingGroup.leadingAnchor],
        [genStack.trailingAnchor constraintEqualToAnchor:self.generatingGroup.trailingAnchor],
        [genStack.bottomAnchor constraintEqualToAnchor:self.generatingGroup.bottomAnchor],
    ]];

    self.completedGroup = [[UIView alloc] init];
    self.completedScroll = [[UIScrollView alloc] init];
    self.completedScroll.translatesAutoresizingMaskIntoConstraints = NO;
    self.completedScroll.showsVerticalScrollIndicator = YES;
    self.completedScroll.alwaysBounceVertical = NO;
    // 设计稿：整块大纲是一张白底 #CBD1D7 描边卡片，底部一行「复制」。
    UIView *outlineCard = [[UIView alloc] init];
    outlineCard.translatesAutoresizingMaskIntoConstraints = NO;
    outlineCard.backgroundColor = UIColor.whiteColor;
    outlineCard.layer.cornerRadius = 12;
    outlineCard.layer.borderWidth = 1;
    outlineCard.layer.borderColor = ImpressFieldBorderColor().CGColor;
    outlineCard.clipsToBounds = YES;
    [self.completedScroll addSubview:outlineCard];
    self.cardStack = [[UIStackView alloc] init];
    self.cardStack.axis = UILayoutConstraintAxisVertical;
    self.cardStack.spacing = 0;
    self.cardStack.translatesAutoresizingMaskIntoConstraints = NO;
    [outlineCard addSubview:self.cardStack];
    self.outlineCopyButton = [self copyRowButton];
    self.outlineCopyButton.translatesAutoresizingMaskIntoConstraints = NO;
    [outlineCard addSubview:self.outlineCopyButton];
    self.regenerateBtn = [self footerPillButton:@"重新生成" action:@selector(onGenerate)];
    self.templateBtn = [self footerGradientPillButton:@"选择模板" action:@selector(openTemplateSelect)];
    UIStackView *doneBar = [[UIStackView alloc] initWithArrangedSubviews:@[self.regenerateBtn, self.templateBtn]];
    doneBar.axis = UILayoutConstraintAxisHorizontal;
    doneBar.spacing = 56;
    doneBar.distribution = UIStackViewDistributionFillEqually;
    doneBar.translatesAutoresizingMaskIntoConstraints = NO;
    [self.completedGroup addSubview:self.completedScroll];
    [self.completedGroup addSubview:doneBar];
    [NSLayoutConstraint activateConstraints:@[
        [self.completedScroll.topAnchor constraintEqualToAnchor:self.completedGroup.topAnchor],
        [self.completedScroll.leadingAnchor constraintEqualToAnchor:self.completedGroup.leadingAnchor],
        [self.completedScroll.trailingAnchor constraintEqualToAnchor:self.completedGroup.trailingAnchor],
        [self.completedScroll.bottomAnchor constraintEqualToAnchor:doneBar.topAnchor constant:-24],
        [outlineCard.topAnchor constraintEqualToAnchor:self.completedScroll.contentLayoutGuide.topAnchor],
        [outlineCard.leadingAnchor constraintEqualToAnchor:self.completedScroll.contentLayoutGuide.leadingAnchor],
        [outlineCard.trailingAnchor constraintEqualToAnchor:self.completedScroll.contentLayoutGuide.trailingAnchor],
        [outlineCard.bottomAnchor constraintEqualToAnchor:self.completedScroll.contentLayoutGuide.bottomAnchor],
        [outlineCard.widthAnchor constraintEqualToAnchor:self.completedScroll.frameLayoutGuide.widthAnchor],
        [self.cardStack.topAnchor constraintEqualToAnchor:outlineCard.topAnchor constant:8],
        [self.cardStack.leadingAnchor constraintEqualToAnchor:outlineCard.leadingAnchor constant:12],
        [self.cardStack.trailingAnchor constraintEqualToAnchor:outlineCard.trailingAnchor constant:-12],
        [self.outlineCopyButton.topAnchor constraintEqualToAnchor:self.cardStack.bottomAnchor constant:2],
        [self.outlineCopyButton.leadingAnchor constraintEqualToAnchor:outlineCard.leadingAnchor constant:12],
        [self.outlineCopyButton.bottomAnchor constraintEqualToAnchor:outlineCard.bottomAnchor constant:-8],
        [self.outlineCopyButton.heightAnchor constraintEqualToConstant:36],
        [doneBar.bottomAnchor constraintEqualToAnchor:self.completedGroup.bottomAnchor],
        [doneBar.leadingAnchor constraintEqualToAnchor:self.completedGroup.leadingAnchor constant:8],
        [doneBar.trailingAnchor constraintEqualToAnchor:self.completedGroup.trailingAnchor constant:-8],
    ]];

    self.errorGroup = [[UIView alloc] init];
    self.errorText = [[UILabel alloc] init];
    self.errorText.numberOfLines = 0;
    self.errorText.font = [UIFont systemFontOfSize:14];
    self.errorText.textColor = ImpressInkColor();
    self.errorRetryBtn = [self primaryButton:@"重试" action:@selector(onErrorRetry)];
    UIStackView *errStack = [[UIStackView alloc] initWithArrangedSubviews:@[self.errorText, self.errorRetryBtn]];
    errStack.axis = UILayoutConstraintAxisVertical;
    errStack.spacing = 10;
    errStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.errorGroup addSubview:errStack];
    [NSLayoutConstraint activateConstraints:@[
        [errStack.topAnchor constraintEqualToAnchor:self.errorGroup.topAnchor],
        [errStack.leadingAnchor constraintEqualToAnchor:self.errorGroup.leadingAnchor],
        [errStack.trailingAnchor constraintEqualToAnchor:self.errorGroup.trailingAnchor],
        [errStack.bottomAnchor constraintEqualToAnchor:self.errorGroup.bottomAnchor],
    ]];

    self.templateGroup = [[UIView alloc] init];
    // 设计 714:35901：「推荐模板」+ 风格胶囊 + 模板网格在一张白底描边卡片里，
    // 生成按钮在卡片下方。
    UIView *templateCard = [[UIView alloc] init];
    templateCard.translatesAutoresizingMaskIntoConstraints = NO;
    templateCard.backgroundColor = UIColor.whiteColor;
    templateCard.layer.cornerRadius = 12;
    templateCard.layer.borderWidth = 1;
    templateCard.layer.borderColor = ImpressFieldBorderColor().CGColor;
    templateCard.clipsToBounds = YES;
    [self.templateGroup addSubview:templateCard];
    self.templateHeaderRow = [self templateHeaderRowView];
    self.templateScroll = [[UIScrollView alloc] init];
    self.templateScroll.translatesAutoresizingMaskIntoConstraints = NO;
    self.templateScroll.showsVerticalScrollIndicator = YES;
    self.templateScroll.alwaysBounceVertical = NO;
    self.templateStack = [[UIStackView alloc] init];
    self.templateStack.axis = UILayoutConstraintAxisVertical;
    self.templateStack.spacing = 13;
    self.templateStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.templateScroll addSubview:self.templateStack];
    self.templateGenerateBtn = [self gradientPillButton:@"生成PPT" action:@selector(onTemplateSelected)];
    self.templateGenerateBtn.accessibilityIdentifier = @"pptTemplateGenerate";
    [templateCard addSubview:self.templateHeaderRow];
    [templateCard addSubview:self.templateScroll];
    [self.templateGroup addSubview:self.templateGenerateBtn];
    [NSLayoutConstraint activateConstraints:@[
        [templateCard.topAnchor constraintEqualToAnchor:self.templateGroup.topAnchor],
        [templateCard.leadingAnchor constraintEqualToAnchor:self.templateGroup.leadingAnchor],
        [templateCard.trailingAnchor constraintEqualToAnchor:self.templateGroup.trailingAnchor],
        [self.templateHeaderRow.topAnchor constraintEqualToAnchor:templateCard.topAnchor],
        [self.templateHeaderRow.leadingAnchor constraintEqualToAnchor:templateCard.leadingAnchor constant:10],
        [self.templateHeaderRow.trailingAnchor constraintEqualToAnchor:templateCard.trailingAnchor constant:-10],
        [self.templateScroll.topAnchor constraintEqualToAnchor:self.templateHeaderRow.bottomAnchor constant:6],
        [self.templateScroll.leadingAnchor constraintEqualToAnchor:templateCard.leadingAnchor constant:10],
        [self.templateScroll.trailingAnchor constraintEqualToAnchor:templateCard.trailingAnchor constant:-10],
        [self.templateScroll.bottomAnchor constraintEqualToAnchor:templateCard.bottomAnchor constant:-10],
        [self.templateGenerateBtn.topAnchor constraintEqualToAnchor:templateCard.bottomAnchor constant:14],
        [self.templateGenerateBtn.leadingAnchor constraintEqualToAnchor:self.templateGroup.leadingAnchor],
        [self.templateGenerateBtn.trailingAnchor constraintEqualToAnchor:self.templateGroup.trailingAnchor],
        [self.templateGenerateBtn.bottomAnchor constraintEqualToAnchor:self.templateGroup.bottomAnchor],
        [self.templateStack.topAnchor constraintEqualToAnchor:self.templateScroll.contentLayoutGuide.topAnchor],
        [self.templateStack.leadingAnchor constraintEqualToAnchor:self.templateScroll.contentLayoutGuide.leadingAnchor],
        [self.templateStack.trailingAnchor constraintEqualToAnchor:self.templateScroll.contentLayoutGuide.trailingAnchor],
        [self.templateStack.bottomAnchor constraintEqualToAnchor:self.templateScroll.contentLayoutGuide.bottomAnchor],
        [self.templateStack.widthAnchor constraintEqualToAnchor:self.templateScroll.frameLayoutGuide.widthAnchor],
    ]];

    // Figma 7118:77395: compact blocking progress surface, without a header.
    self.generatingPptGroup = [[UIView alloc] init];
    self.generatingPptGroup.accessibilityIdentifier = @"pptGeneratingSurface";
    self.generatingPptText = [[UILabel alloc] init];
    self.generatingPptText.font = [UIFont systemFontOfSize:14];
    self.generatingPptText.textColor = ImpressInkColor();
    self.generatingPptText.textAlignment = NSTextAlignmentCenter;
    self.generatingPptText.text = @"正在使用AI生成";
    self.pptSpinner = [self outlineArcSpinner];
    UIStackView *pptStack = [[UIStackView alloc] initWithArrangedSubviews:@[self.pptSpinner, self.generatingPptText]];
    pptStack.axis = UILayoutConstraintAxisVertical;
    pptStack.alignment = UIStackViewAlignmentCenter;
    pptStack.spacing = 24;
    pptStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.generatingPptGroup addSubview:pptStack];
    [NSLayoutConstraint activateConstraints:@[
        [pptStack.centerYAnchor constraintEqualToAnchor:self.generatingPptGroup.centerYAnchor],
        [pptStack.leadingAnchor constraintEqualToAnchor:self.generatingPptGroup.leadingAnchor],
        [pptStack.trailingAnchor constraintEqualToAnchor:self.generatingPptGroup.trailingAnchor],
    ]];

    UIStackView *body = [[UIStackView alloc] initWithArrangedSubviews:@[
        self.inputGroup, self.generatingGroup, self.completedGroup, self.errorGroup,
        self.templateGroup, self.generatingPptGroup
    ]];
    body.axis = UILayoutConstraintAxisVertical;
    body.translatesAutoresizingMaskIntoConstraints = NO;
    [self.panel addSubview:header];
    UIScrollView *bodyScroll = [UIScrollView new];
    bodyScroll.translatesAutoresizingMaskIntoConstraints = NO;
    bodyScroll.showsVerticalScrollIndicator = NO;
    bodyScroll.alwaysBounceVertical = NO;
    [self.panel addSubview:bodyScroll];
    [bodyScroll addSubview:body];
    self.completedHeightFill = [self.completedGroup.heightAnchor constraintEqualToAnchor:bodyScroll.frameLayoutGuide.heightAnchor];
    self.completedHeightFill.active = NO;
    self.templateHeightFill = [self.templateGroup.heightAnchor constraintEqualToAnchor:bodyScroll.frameLayoutGuide.heightAnchor];
    self.templateHeightFill.active = NO;
    self.pptHeightFill = [self.generatingPptGroup.heightAnchor constraintEqualToAnchor:bodyScroll.frameLayoutGuide.heightAnchor];
    self.headerTop = [header.topAnchor constraintEqualToAnchor:self.panel.topAnchor constant:20];
    self.headerHeight = [header.heightAnchor constraintEqualToConstant:48];
    self.bodyTop = [bodyScroll.topAnchor constraintEqualToAnchor:header.bottomAnchor constant:4];
    self.bodyBottom = [bodyScroll.bottomAnchor constraintEqualToAnchor:self.panel.bottomAnchor constant:-24];
    [NSLayoutConstraint activateConstraints:@[
        self.headerTop,
        [header.leadingAnchor constraintEqualToAnchor:self.panel.leadingAnchor constant:16],
        [header.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor constant:-16],
        self.headerHeight,
        self.bodyTop,
        [bodyScroll.leadingAnchor constraintEqualToAnchor:self.panel.leadingAnchor constant:12],
        [bodyScroll.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor constant:-12],
        self.bodyBottom,
        [body.topAnchor constraintEqualToAnchor:bodyScroll.contentLayoutGuide.topAnchor],
        [body.leadingAnchor constraintEqualToAnchor:bodyScroll.contentLayoutGuide.leadingAnchor],
        [body.trailingAnchor constraintEqualToAnchor:bodyScroll.contentLayoutGuide.trailingAnchor],
        [body.bottomAnchor constraintEqualToAnchor:bodyScroll.contentLayoutGuide.bottomAnchor],
        [body.widthAnchor constraintEqualToAnchor:bodyScroll.frameLayoutGuide.widthAnchor],
    ]];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    // Only the dimmed backdrop dismisses. A recognizer on the panel used to
    // consume taps intended for outline editing and template controls.
    return self.state != ImpressOutlineStateGeneratingPpt && touch.view == self.overlay;
}

- (UITextView *)makeTextViewPlaceholder:(NSString *)placeholder {
    UITextView *view = [[UITextView alloc] init];
    // 设计稿：文本区在卡片内，无独立边框；16pt，占位 #999999，文字顶格到卡片内边距。
    view.font = [UIFont systemFontOfSize:16];
    view.backgroundColor = UIColor.clearColor;
    view.textContainerInset = UIEdgeInsetsZero;
    view.textContainer.lineFragmentPadding = 0;
    view.text = placeholder;
    view.textColor = [UIColor colorWithWhite:0.6 alpha:1];
    view.delegate = self;
    [KeyboardAccessory installOnInput:view];
    view.tag = 1;
    return view;
}

- (UIButton *)pillWithTitle:(NSString *)title action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    [btn setTitle:title forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:14];
    [btn setTitleColor:ImpressFieldInkColor() forState:UIControlStateNormal];
    // 设计稿：白底上的 #F2F3F5 圆角 8 胶囊，高 32，14pt #333333，右侧小箭头。
    btn.titleLabel.adjustsFontSizeToFitWidth = YES;
    btn.backgroundColor = ImpressPillFillColor();
    btn.layer.cornerRadius = 8;
    btn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    btn.contentEdgeInsets = UIEdgeInsetsMake(0, 4, 0, 20);
    UIImageView *chevron = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.down"
        withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:9 weight:UIImageSymbolWeightMedium]]];
    chevron.tintColor = ImpressFieldInkColor();
    chevron.contentMode = UIViewContentModeScaleAspectFit;
    chevron.userInteractionEnabled = NO;
    chevron.translatesAutoresizingMaskIntoConstraints = NO;
    [btn addSubview:chevron];
    [NSLayoutConstraint activateConstraints:@[
        [chevron.trailingAnchor constraintEqualToAnchor:btn.trailingAnchor constant:-4],
        [chevron.centerYAnchor constraintEqualToAnchor:btn.centerYAnchor],
        [chevron.widthAnchor constraintEqualToConstant:12],
        [chevron.heightAnchor constraintEqualToConstant:12],
    ]];
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [btn.heightAnchor constraintEqualToConstant:32].active = YES;
    return btn;
}

- (UIButton *)primaryButton:(NSString *)title action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    [btn setTitle:title forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    btn.backgroundColor = ImpressOrange();
    btn.layer.cornerRadius = 12;
    btn.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [btn.heightAnchor constraintEqualToConstant:48].active = YES;
    return btn;
}

- (UIButton *)secondaryButton:(NSString *)title action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    [btn setTitle:title forState:UIControlStateNormal];
    [btn setTitleColor:ImpressOrange() forState:UIControlStateNormal];
    btn.layer.cornerRadius = 12;
    btn.layer.borderWidth = 1;
    btn.layer.borderColor = ImpressOrange().CGColor;
    btn.titleLabel.font = [UIFont systemFontOfSize:15];
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [btn.heightAnchor constraintEqualToConstant:48].active = YES;
    return btn;
}

- (void)textViewDidBeginEditing:(UITextView *)textView {
    if (textView.tag == 1) {
        textView.text = @"";
        textView.textColor = [UIColor colorWithWhite:0.08 alpha:1];
        textView.tag = 0;
    }
}

- (NSString *)textFrom:(UITextView *)view {
    if (view.tag == 1) {
        return @"";
    }
    return [view.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

- (void)showWithPrefill:(NSString *)prefill {
    [self cancelActiveRequests];
    self.directCreation = NO;
    self.creationTitle = @"";
    UIView *hostView = self.host.view;
    if (self.overlay.superview != hostView) {
        self.overlay.frame = hostView.bounds;
        self.overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [hostView addSubview:self.overlay];
        if (!self.panelPinned) {
            self.panelHeightConstraint = [self.panel.heightAnchor constraintEqualToConstant:377];
            self.panelHeightConstraint.priority = 750;
            NSLayoutConstraint *centerY = [self.panel.centerYAnchor constraintEqualToAnchor:self.overlay.centerYAnchor];
            centerY.priority = 750;
            NSLayoutConstraint *width = [self.panel.widthAnchor constraintEqualToConstant:335];
            width.priority = 999;
            width.identifier = @"pptOutlinePanelWidth";
            self.panelWidthConstraint = width;
            NSArray<NSLayoutConstraint *> *portrait = @[
                self.panelHeightConstraint,
                [self.panel.topAnchor constraintGreaterThanOrEqualToAnchor:self.overlay.safeAreaLayoutGuide.topAnchor constant:12],
                [self.panel.bottomAnchor constraintLessThanOrEqualToAnchor:self.overlay.keyboardLayoutGuide.topAnchor constant:-12],
                [self.panel.centerXAnchor constraintEqualToAnchor:self.overlay.centerXAnchor],
                centerY,
                width,
                [self.panel.widthAnchor constraintLessThanOrEqualToAnchor:self.overlay.widthAnchor constant:-40],
                [self.panel.heightAnchor constraintLessThanOrEqualToAnchor:self.overlay.heightAnchor multiplier:0.92],
            ];
            if ([self.host isKindOfClass:NSClassFromString(@"DocumentViewController")])
                MobileTrackDocumentPanel(self.panel, self.overlay, portrait);
            else [NSLayoutConstraint activateConstraints:portrait];
            self.panelPinned = YES;
        }
    }
    self.inputType = @"quick";
    self.lastErrorWasPpt = NO;
    [self.slides removeAllObjects];
    [self.generatedByIndex removeAllObjects];
    self.docContent = @"";
    self.docDisplayName = @"";
    [self updateDocUi];
    [self switchInputType:@"quick"];
    if (prefill.length > 0) {
        self.quickInput.text = prefill;
        self.quickInput.textColor = [UIColor colorWithWhite:0.08 alpha:1];
        self.quickInput.tag = 0;
    }
    [self setState:ImpressOutlineStateInput];
    self.overlay.hidden = NO;
    if (self.host.view != nil) {
        [self.host.view bringSubviewToFront:self.overlay];
    }
}

- (void)startCreationWithInput:(NSString *)input options:(NSDictionary *)options {
    [self showWithPrefill:input];
    self.directCreation = YES;
    self.creationTitle = [options[@"title"] isKindOfClass:NSString.class] ? options[@"title"] : @"";
    self.pageIndex = MAX(0, MIN(3, [options[@"pageIndex"] respondsToSelector:@selector(integerValue)] ? [options[@"pageIndex"] integerValue] : 1));
    self.audienceIndex = MAX(0, MIN(4, [options[@"audienceIndex"] integerValue]));
    self.styleIndex = MAX(0, MIN(5, [options[@"styleIndex"] respondsToSelector:@selector(integerValue)] ? [options[@"styleIndex"] integerValue] : 4));
    [self.pagePill setTitle:self.pageOptions[self.pageIndex] forState:UIControlStateNormal];
    [self.audiencePill setTitle:self.audienceOptions[self.audienceIndex] forState:UIControlStateNormal];
    [self.stylePill setTitle:self.styleOptions[self.styleIndex] forState:UIControlStateNormal];
    NSString *type = [options[@"inputType"] isKindOfClass:NSString.class] ? options[@"inputType"] : @"quick";
    if (![self.modeTypes containsObject:type]) type = @"quick";
    [self switchInputType:type];
    if ([type isEqualToString:@"document"]) {
        self.docContent = input;
        self.docDisplayName = @"已导入新建演示时选择的文档正文";
        [self updateDocUi];
    }
    UITextView *field = [type isEqualToString:@"outline"] ? self.pasteInput : self.quickInput;
    field.text = input;
    field.tag = 0;
    field.textColor = ImpressInkColor();
    [self onGenerate];
}

- (BOOL)isVisible {
    return self.overlay.superview != nil && !self.overlay.hidden;
}

/// 设计稿的圆弧 loading：28pt 渐变开口圆环（#1DA8FF → #DD00CE）+ 旋转
- (UIView *)outlineArcSpinner {
    UIView *view = [[UIView alloc] init];
    view.translatesAutoresizingMaskIntoConstraints = NO;
    view.userInteractionEnabled = NO;
    [view.widthAnchor constraintEqualToConstant:28].active = YES;
    [view.heightAnchor constraintEqualToConstant:28].active = YES;
    view.backgroundColor = UIColor.clearColor;
    CAGradientLayer *ring = [CAGradientLayer layer];
    ring.frame = CGRectMake(0, 0, 28, 28);
    ring.startPoint = CGPointMake(0.5, 0.0);
    ring.endPoint = CGPointMake(0.15, 1.0);
    ring.colors = @[
        (id)[UIColor colorWithRed:0x1D / 255.0 green:0xA8 / 255.0 blue:0xFF / 255.0 alpha:1].CGColor,
        (id)[UIColor colorWithRed:0xDD / 255.0 green:0x00 / 255.0 blue:0xCE / 255.0 alpha:1].CGColor,
    ];
    [view.layer addSublayer:ring];
    CAShapeLayer *arc = [CAShapeLayer layer];
    arc.frame = CGRectMake(0, 0, 28, 28);
    arc.path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(14, 14)
                                              radius:12.5
                                          startAngle:-M_PI_2
                                            endAngle:-M_PI_2 + M_PI * 2.0 * 265.0 / 360.0
                                           clockwise:YES].CGPath;
    arc.fillColor = UIColor.clearColor.CGColor;
    arc.strokeColor = [UIColor whiteColor].CGColor;
    arc.lineWidth = 3;
    arc.lineCap = kCALineCapRound;
    ring.mask = arc;
    CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    spin.fromValue = @(0.0);
    spin.toValue = @(M_PI * 2.0);
    spin.duration = 0.9;
    spin.repeatCount = HUGE_VALF;
    [view.layer addAnimation:spin forKey:@"outlineArcSpin"];
    return view;
}

- (void)startOutlineSpinner {
    [self.spinner.layer removeAnimationForKey:@"outlineArcSpin"];
    CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    spin.fromValue = @(0.0);
    spin.toValue = @(M_PI * 2.0);
    spin.duration = 0.9;
    spin.repeatCount = HUGE_VALF;
    [self.spinner.layer addAnimation:spin forKey:@"outlineArcSpin"];
}

/// 设计稿的「停止生成」：红色圆形按钮（白色圆角方块）+ #1F1F1F 文字
- (UIButton *)stopPillButton {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.accessibilityLabel = @"停止生成";
    UIView *circle = [[UIView alloc] init];
    circle.translatesAutoresizingMaskIntoConstraints = NO;
    circle.backgroundColor = [UIColor colorWithRed:0xFE / 255.0 green:0x3A / 255.0 blue:0x3A / 255.0 alpha:1];
    circle.layer.cornerRadius = 17.5;
    circle.userInteractionEnabled = NO;
    UIView *square = [[UIView alloc] init];
    square.translatesAutoresizingMaskIntoConstraints = NO;
    square.backgroundColor = UIColor.whiteColor;
    square.layer.cornerRadius = 3;
    square.userInteractionEnabled = NO;
    [circle addSubview:square];
    [NSLayoutConstraint activateConstraints:@[
        [circle.widthAnchor constraintEqualToConstant:35],
        [circle.heightAnchor constraintEqualToConstant:35],
        [square.centerXAnchor constraintEqualToAnchor:circle.centerXAnchor],
        [square.centerYAnchor constraintEqualToAnchor:circle.centerYAnchor],
        [square.widthAnchor constraintEqualToConstant:12],
        [square.heightAnchor constraintEqualToConstant:12],
    ]];
    UILabel *label = [[UILabel alloc] init];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = @"停止生成";
    label.font = [UIFont systemFontOfSize:16];
    label.textColor = [UIColor colorWithWhite:0.12 alpha:1];
    label.userInteractionEnabled = NO;
    UIStackView *content = [[UIStackView alloc] initWithArrangedSubviews:@[circle, label]];
    content.axis = UILayoutConstraintAxisHorizontal;
    content.alignment = UIStackViewAlignmentCenter;
    content.spacing = 13;
    content.userInteractionEnabled = NO;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [button addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.topAnchor constraintEqualToAnchor:button.topAnchor],
        [content.bottomAnchor constraintEqualToAnchor:button.bottomAnchor],
        [content.leadingAnchor constraintEqualToAnchor:button.leadingAnchor],
        [content.trailingAnchor constraintEqualToAnchor:button.trailingAnchor],
        [button.heightAnchor constraintEqualToConstant:35],
    ]];
    [button addTarget:self action:@selector(onStop) forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)dismiss {
    [ImpressDropdownPopup dismissCurrent];
    [self cancelActiveRequests];
    self.overlay.hidden = YES;
    [self.overlay removeFromSuperview];
}

- (void)cancelActiveRequests {
    self.cancelled = YES;
    self.fillRequestId = nil;
    if (self.activeRequestId.length > 0) {
        [self.aiService cancelRequest:self.activeRequestId documentSessionId:@"impress-outline"];
        self.activeRequestId = @"";
    }
    if (self.generateRequestId.length > 0) {
        [self.aiService cancelRequest:self.generateRequestId documentSessionId:@"impress-generate"];
        self.generateRequestId = @"";
    }
}

- (void)onBack {
    if (self.state == ImpressOutlineStateTemplateSelect) {
        [self setState:ImpressOutlineStateCompleted];
        return;
    }
    [self setState:ImpressOutlineStateInput];
}

- (void)setState:(ImpressOutlineState)state {
    [ImpressDropdownPopup dismissCurrent];
    _state = state;
    self.inputGroup.hidden = state != ImpressOutlineStateInput;
    self.generatingGroup.hidden = state != ImpressOutlineStateGenerating;
    self.completedGroup.hidden = state != ImpressOutlineStateCompleted;
    self.errorGroup.hidden = state != ImpressOutlineStateError;
    self.templateGroup.hidden = state != ImpressOutlineStateTemplateSelect;
    self.generatingPptGroup.hidden = state != ImpressOutlineStateGeneratingPpt;
    self.backButton.hidden = state != ImpressOutlineStateCompleted && state != ImpressOutlineStateTemplateSelect;
    if (state == ImpressOutlineStateTemplateSelect) {
        self.titleLabel.text = @"选择模板";
    } else if (state == ImpressOutlineStateGeneratingPpt) {
        self.titleLabel.text = @"正在生成PPT";
    } else if (state == ImpressOutlineStateCompleted) {
        self.titleLabel.text = @"生成大纲";
    } else {
        self.titleLabel.text = @"生成PPT";
    }
    if (state == ImpressOutlineStateGenerating) {
        [self startOutlineSpinner];
    } else {
        [self.spinner.layer removeAnimationForKey:@"outlineArcSpin"];
    }
    BOOL pptGenerating = state == ImpressOutlineStateGeneratingPpt;
    self.headerView.hidden = pptGenerating;
    self.headerTop.constant = pptGenerating ? 0 : 20;
    self.headerHeight.constant = pptGenerating ? 0 : 48;
    self.bodyTop.constant = pptGenerating ? 0 : 4;
    self.bodyBottom.constant = pptGenerating ? 0 : -24;
    self.panelWidthConstraint.constant = pptGenerating ? 290 : 335;
    self.panel.layer.cornerRadius = pptGenerating ? 24 : 12;
    self.pptHeightFill.active = pptGenerating;
    [self.pptSpinner.layer removeAnimationForKey:@"outlineArcSpin"];
    if (pptGenerating) {
        CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
        spin.fromValue = @0; spin.toValue = @(M_PI * 2); spin.duration = 0.9;
        spin.repeatCount = HUGE_VALF;
        [self.pptSpinner.layer addAnimation:spin forKey:@"outlineArcSpin"];
    }
    self.completedHeightFill.active = (state == ImpressOutlineStateCompleted);
    self.templateHeightFill.active = (state == ImpressOutlineStateTemplateSelect);
    [self updatePanelHeightForState];
}

/// 设计稿各状态面板高度：输入 377；完成 592；模板 410；
/// 大纲生成中按内容自适应（Hug）；生成 PPT 160；失败 240。
- (void)updatePanelHeightForState {
    if (self.panelHeightConstraint == nil) {
        return;
    }
    CGFloat height = 377;
    switch (self.state) {
        case ImpressOutlineStateCompleted:
            height = 592;
            break;
        case ImpressOutlineStateTemplateSelect:
            height = 410;
            break;
        case ImpressOutlineStateGeneratingPpt:
            height = 160;
            break;
        case ImpressOutlineStateError:
            height = 240;
            break;
        case ImpressOutlineStateGenerating:
            height = 0;
            break;
        default:
            height = 377;
            break;
    }
    if (self.state == ImpressOutlineStateGenerating) {
        [self.overlay layoutIfNeeded];
        CGFloat width = self.generatingGroup.bounds.size.width;
        if (width <= 0) {
            width = 311;
        }
        CGSize fit = [self.generatingGroup systemLayoutSizeFittingSize:CGSizeMake(width, 0)
                                          withHorizontalFittingPriority:UILayoutPriorityRequired
                                                 verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
        height = ceil(fit.height) + 20 + 48 + 4 + 24;
    }
    if (fabs(self.panelHeightConstraint.constant - height) > 0.5) {
        self.panelHeightConstraint.constant = height;
    }
}

- (void)switchInputType:(NSString *)type {
    self.inputType = type;
    NSArray *types = [self modeTypes];
    NSInteger idx = [types indexOfObject:type];
    if (idx != NSNotFound) {
        self.modeLabel.text = self.modeLabels[idx];
        self.modeCard.accessibilityLabel = self.modeLabel.text;
    }
    self.quickInput.hidden = ![type isEqualToString:@"quick"];
    self.pasteInput.hidden = ![type isEqualToString:@"outline"];
    self.docGroup.hidden = ![type isEqualToString:@"document"];
}

- (void)pickMode {
    [ImpressDropdownPopup showInView:self.overlay belowAnchor:self.modeCard
                               items:self.modeLabels
                            selected:(NSInteger)[self.modeTypes indexOfObject:self.inputType]
                               style:ImpressDropdownStyleGradient
                            onSelect:^(NSInteger idx) {
        if (idx >= 0 && idx < (NSInteger)self.modeTypes.count) [self switchInputType:self.modeTypes[idx]];
    }];
}

- (void)pickPage {
    [ImpressDropdownPopup showInView:self.overlay belowAnchor:self.pagePill
                               items:self.pageOptions selected:self.pageIndex
                               style:ImpressDropdownStyleCheck
                            onSelect:^(NSInteger idx) {
        self.pageIndex = idx;
        [self.pagePill setTitle:self.pageOptions[idx] forState:UIControlStateNormal];
    }];
}

- (void)pickAudience {
    [ImpressDropdownPopup showInView:self.overlay belowAnchor:self.audiencePill
                               items:self.audienceOptions selected:self.audienceIndex
                               style:ImpressDropdownStyleCheck
                            onSelect:^(NSInteger idx) {
        self.audienceIndex = idx;
        [self.audiencePill setTitle:self.audienceOptions[idx] forState:UIControlStateNormal];
    }];
}

- (void)pickStyle {
    [ImpressDropdownPopup showInView:self.overlay belowAnchor:self.stylePill
                               items:self.styleOptions selected:self.styleIndex
                               style:ImpressDropdownStyleCheck
                            onSelect:^(NSInteger idx) {
        self.styleIndex = idx;
        [self.stylePill setTitle:self.styleOptions[idx] forState:UIControlStateNormal];
    }];
}

- (void)pickDocument {
    NSArray<UTType *> *types = @[
        UTTypePlainText, UTTypePDF, UTTypeData,
    ];
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self.host presentViewController:picker animated:YES completion:nil];
}

- (NSString *)plainTextFromPDFAtURL:(NSURL *)url {
    // Same page-walk as the create sheet: stop once we have enough text.
    PDFDocument *pdf = [[PDFDocument alloc] initWithURL:url];
    NSMutableString *pages = [NSMutableString string];
    for (NSUInteger page = 0; page < pdf.pageCount && pages.length < 150000; ++page) {
        NSString *pageText = [pdf pageAtIndex:page].string;
        if (pageText.length > 0) {
            if (pages.length > 0) [pages appendString:@"\n\n"];
            [pages appendString:pageText];
        }
    }
    return pages;
}

- (void)updateDocUi {
    BOOL hasFile = self.docContent.length > 0;
    self.docLabel.hidden = hasFile;
    self.docHintLabel.hidden = hasFile;
    self.docFileNameLabel.hidden = !hasFile;
    self.docReselectLabel.hidden = !hasFile;
    self.docFileNameLabel.text = self.docDisplayName ?: @"";
    if (!hasFile) {
        self.docLabel.text = @"点击选择文件";
    }
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) {
        return;
    }
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSString *ext = url.pathExtension.lowercaseString;
    NSString *content = @"";
    if ([ext isEqualToString:@"txt"] || [ext isEqualToString:@"md"]) {
        content = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:nil] ?: @"";
    } else if ([ext isEqualToString:@"docx"]) {
        NSDictionary *extracted = [TypesetService extractStructuredFromFile:url];
        content = [extracted[@"fullText"] isKindOfClass:[NSString class]] ? extracted[@"fullText"] : @"";
    } else if ([ext isEqualToString:@"pdf"]) {
        content = [self plainTextFromPDFAtURL:url];
    } else {
        content = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:nil] ?: @"";
    }
    if (scoped) {
        [url stopAccessingSecurityScopedResource];
    }
    if (content.length == 0) {
        // Unreadable or scanned PDF: drop any previous selection and show the empty state with the reason.
        self.docContent = @"";
        self.docDisplayName = @"";
        [self updateDocUi];
        self.docLabel.text = @"未读取到文字，请选择 TXT / DOCX / PDF 文件";
        return;
    }
    if (content.length > 150000) {
        content = [content substringToIndex:150000];
    }
    self.docContent = content;
    self.docDisplayName = url.lastPathComponent;
    [self updateDocUi];
}

- (void)onErrorRetry {
    if (self.directCreation && self.lastErrorWasPpt && self.selectedTemplateId.length > 0 && self.slides.count > 0) {
        [self onTemplateSelected];
        return;
    }
    if (self.lastErrorWasPpt && self.slides.count > 0) {
        [self setState:ImpressOutlineStateTemplateSelect];
        return;
    }
    [self onGenerate];
}

- (void)onGenerate {
    NSString *userInput = @"";
    if ([self.inputType isEqualToString:@"quick"]) {
        userInput = [self textFrom:self.quickInput];
    } else if ([self.inputType isEqualToString:@"document"]) {
        userInput = self.docContent ?: @"";
    } else {
        userInput = [self textFrom:self.pasteInput];
    }
    if (userInput.length == 0) {
        [self toast:[self.inputType isEqualToString:@"document"] ? @"请先选择文件" : @"请输入内容"];
        return;
    }
    self.lastInput = userInput;
    self.outlineRetryAttempt = 0;
    [self startOutlineRequest];
}

- (void)startOutlineRequest {
    [self.host.view endEditing:YES];
    NSString *userInput = self.lastInput ?: @"";
    self.generatingQuery.text = userInput;
    self.streamedText = [NSMutableString string];
    self.generatingPreview.text = nil;
    self.generatingPreview.hidden = YES;
    self.cancelled = NO;
    [self setState:ImpressOutlineStateGenerating];
    NSString *requestId = [NSString stringWithFormat:@"impress-outline-%@", [NSUUID UUID].UUIDString];
    self.activeRequestId = requestId;
    NSDictionary *payload = @{
        @"taskType": @"impress_outline",
        @"selection": userInput,
        @"context": @{
            @"inputType": self.inputType,
            @"compactOutline": @(self.outlineRetryAttempt > 0),
            @"userInput": userInput,
            @"pageRange": @([self pageRangeValue]),
            @"audience": self.audienceOptions[self.audienceIndex],
            @"style": self.styleOptions[self.styleIndex],
        },
    };
    __weak ImpressOutlineOverlayController *weakSelf = self;
    [self.aiService startRequest:payload
                       requestId:requestId
              documentSessionId:@"impress-outline"
                           emit:^(NSString *type, NSString *rid, NSString *sessionId, NSDictionary *payload) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf handleOutlineEvent:type requestId:rid payload:payload];
        });
    }];
}

- (void)onStop {
    [self cancelActiveRequests];
    if (self.directCreation) {
        [self dismiss];
        return;
    }
    [self setState:ImpressOutlineStateInput];
}

- (NSString *)aiResultText:(NSDictionary *)payload {
    // AIService emits the finished reply as fullText. Reading text always
    // looks empty and stops PPT generation on the first page.
    if ([payload[@"fullText"] isKindOfClass:[NSString class]] && [payload[@"fullText"] length] > 0) {
        return payload[@"fullText"];
    }
    if ([payload[@"text"] isKindOfClass:[NSString class]]) {
        return payload[@"text"];
    }
    return @"";
}

- (NSString *)sanitizeGenerateJson:(NSString *)json {
    if (json.length == 0) {
        return json ?: @"";
    }
    NSString *clean = json;
    NSArray<NSString *> *patterns = @[
        @"\"\\s*:\\s*,",
        @"\"\\s*:\\s*\\}",
        @"\"\\s*:\\s*\n\\s*,",
    ];
    NSArray<NSString *> *replacements = @[@"\":\"\",", @"\":\"\"}", @"\":\"\","];
    for (NSUInteger i = 0; i < patterns.count; i++) {
        NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:patterns[i]
                                                                            options:0
                                                                              error:nil];
        if (!re) {
            continue;
        }
        clean = [re stringByReplacingMatchesInString:clean
                                              options:0
                                                range:NSMakeRange(0, clean.length)
                                         withTemplate:replacements[i]];
    }
    return clean;
}

- (id)jsonObjectFromModelText:(NSString *)raw {
    return [self jsonObjectFromModelText:raw truncated:NULL];
}

- (id)jsonObjectFromModelText:(NSString *)raw truncated:(BOOL *)truncatedOut {
    NSError *error = nil;
    id object = ImpressParseModelJson(raw, truncatedOut, &error);
    if (!object) {
        NSLog(@"[AI] impress_outline json_parse_error requestId=%@ domain=%@ code=%ld chars=%lu detail=%@",
              self.completedRequestId ?: @"unknown", error.domain ?: @"json", (long)error.code,
              (unsigned long)raw.length, error.userInfo[@"NSDebugDescription"] ?: @"unknown");
    }
    if ([object isKindOfClass:NSArray.class]) return @{@"slides": object};
    return object;
}

- (NSDictionary *)fallbackGeneratedSlideAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.slides.count) {
        return nil;
    }
    NSDictionary *outline = self.slides[index];
    NSString *type = PptxSafeType(outline[@"type"]);
    if (type.length == 0) {
        type = @"section";
    }
    NSString *content = [outline[@"content"] isKindOfClass:[NSString class]] ? outline[@"content"] : @"";
    NSMutableArray<NSString *> *points = [NSMutableArray array];
    NSMutableArray<NSString *> *detailed = [NSMutableArray array];
    for (NSString *line in [content componentsSeparatedByString:@"\n"]) {
        NSString *trimmed = [line stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (trimmed.length == 0) {
            continue;
        }
        [points addObject:trimmed];
        [detailed addObject:@""];
    }
    return @{
        @"page": @(index + 1),
        @"type": type,
        @"title": outline[@"title"] ?: @"",
        @"subtitle": @"",
        @"content": content,
        @"content_points": points,
        @"detailed_content": detailed,
    };
}

- (void)handleOutlineEvent:(NSString *)type requestId:(NSString *)requestId payload:(NSDictionary *)payload {
    if (![requestId isEqualToString:self.activeRequestId]) {
        return;
    }
    if ([type isEqualToString:@"ai.stream"]) {
        NSString *delta = [payload[@"delta"] isKindOfClass:[NSString class]] ? payload[@"delta"] : @"";
        if (delta.length > 0) {
            if (self.streamedText == nil) {
                self.streamedText = [NSMutableString string];
            }
            [self.streamedText appendString:delta];
            [self updateGeneratingPreview];
        }
        return;
    }
    if ([type isEqualToString:@"ai.done"]) {
        if (self.streamedText.length == 0) {
            NSString *doneText = [self aiResultText:payload];
            if (doneText.length > 0) {
                self.streamedText = [doneText mutableCopy];
                [self updateGeneratingPreview];
            }
        }
        NSString *text = [self aiResultText:payload];
        self.completedRequestId = requestId;
        self.completedFinishReason = [payload[@"finishReason"] isKindOfClass:NSString.class]
            ? payload[@"finishReason"] : @"unknown";
        NSLog(@"[AI] impress_outline overlay_done requestId=%@ receivedChars=%lu finishReason=%@",
              requestId, (unsigned long)text.length, self.completedFinishReason);
        self.activeRequestId = @"";
        [self parseAndShowOutline:text];
    } else if ([type isEqualToString:@"ai.error"]) {
        NSLog(@"[AI] impress_outline overlay_error requestId=%@ code=%@",
              requestId, [payload[@"code"] isKindOfClass:NSString.class] ? payload[@"code"] : @"unknown");
        NSString *message = [payload[@"message"] isKindOfClass:[NSString class]] ? payload[@"message"] : @"大纲生成失败";
        self.activeRequestId = @"";
        self.errorText.text = [NSString stringWithFormat:@"大纲生成失败：%@", message];
        self.lastErrorWasPpt = NO;
        [self setState:ImpressOutlineStateError];
    }
}

/// 从流式 JSON 文本里取出已经完整的 "title":"..."（设计稿生成中展示大纲标题）。
- (NSArray<NSString *> *)streamedTitlesFromText:(NSString *)text {
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"\"title\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\""
                                                                         options:0
                                                                           error:nil];
    if (re == nil) {
        return titles;
    }
    [re enumerateMatchesInString:text options:0 range:NSMakeRange(0, text.length) usingBlock:^(NSTextCheckingResult *match, NSUInteger idx, BOOL *stop) {
        NSString *raw = [text substringWithRange:[match rangeAtIndex:1]];
        NSMutableString *clean = [raw mutableCopy];
        [clean replaceOccurrencesOfString:@"\\\"" withString:@"\"" options:0 range:NSMakeRange(0, clean.length)];
        [clean replaceOccurrencesOfString:@"\\n" withString:@" " options:0 range:NSMakeRange(0, clean.length)];
        [titles addObject:clean];
    }];
    return titles;
}

- (void)updateGeneratingPreview {
    NSArray<NSString *> *titles = [self streamedTitlesFromText:self.streamedText ?: @""];
    if (titles.count == 0) {
        self.generatingPreview.text = nil;
        self.generatingPreview.hidden = YES;
    } else {
        NSUInteger start = titles.count > 3 ? titles.count - 3 : 0;
        NSArray<NSString *> *tail = [titles subarrayWithRange:NSMakeRange(start, titles.count - start)];
        self.generatingPreview.text = [tail componentsJoinedByString:@"\n"];
        self.generatingPreview.hidden = NO;
    }
    [self updatePanelHeightForState];
}

- (NSString *)stripFences:(NSString *)text {
    return ImpressStripMarkdownFences(text);
}

- (void)parseAndShowOutline:(NSString *)jsonText {
    BOOL truncated = NO;
    id obj = [self jsonObjectFromModelText:jsonText truncated:&truncated];
    NSArray *slides = nil;
    if ([obj isKindOfClass:[NSDictionary class]]) {
        slides = obj[@"slides"];
    }
    if (![slides isKindOfClass:[NSArray class]] || slides.count == 0) {
        NSLog(@"[AI] impress_outline parse_failed requestId=%@ parseError=%@ chars=%lu truncated=%@ shape=%@",
              self.completedRequestId ?: @"unknown", @"missing_slides",
              (unsigned long)jsonText.length, truncated ? @"yes" : @"no",
              [obj isKindOfClass:NSDictionary.class] ? @"object" :
                  ([obj isKindOfClass:NSArray.class] ? @"array" : @"invalid"));
        if (!self.cancelled && self.outlineRetryAttempt == 0 && self.lastInput.length > 0) {
            self.outlineRetryAttempt++;
            NSLog(@"[AI] impress_outline retry_compact requestId=%@", self.completedRequestId ?: @"unknown");
            [self startOutlineRequest];
            return;
        }
        if ([self.completedFinishReason isEqualToString:@"length"]) {
            self.errorText.text = @"AI输出达到长度上限，大纲不完整，请减少页数后重试";
        } else {
            self.errorText.text = [self.completedFinishReason isEqualToString:@"stop"]
                ? @"AI返回的大纲格式不正确，请重试"
                : (truncated ? @"大纲解析失败，结果不完整，请重试" : @"大纲解析失败，请重试");
        }
        self.lastErrorWasPpt = NO;
        [self setState:ImpressOutlineStateError];
        return;
    }
    [self.slides removeAllObjects];
    for (id item in slides) {
        if ([item isKindOfClass:[NSDictionary class]]) {
            NSMutableDictionary *slide = [item mutableCopy];
            slide[@"title"] = PptxOutlineText(slide[@"title"]);
            NSString *content = PptxOutlineText(slide[@"content"]);
            slide[@"content"] = content.length > 0 ? content : PptxOutlineText(slide[@"content_points"]);
            slide[@"type"] = PptxSafeType(slide[@"type"]);
            if ([slide[@"title"] length] > 0 || [slide[@"content"] length] > 0) {
                [self.slides addObject:slide];
            }
        }
    }
    if (self.slides.count == 0) {
        self.errorText.text = @"大纲解析失败：没有有效的幻灯片，请重新生成";
        self.lastErrorWasPpt = NO;
        [self setState:ImpressOutlineStateError];
        return;
    }
    NSLog(@"[AI] impress_outline parse_succeeded requestId=%@ slides=%lu",
          self.completedRequestId ?: @"unknown", (unsigned long)self.slides.count);
    // Match Android: confirm/edit the outline, then choose a template. Creating
    // from Home must not skip those steps and silently choose a template.
    [self renderCards];
    [self setState:ImpressOutlineStateCompleted];
}

- (void)renderCards {
    for (UIView *view in self.cardStack.arrangedSubviews) {
        [self.cardStack removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    [self.slides enumerateObjectsUsingBlock:^(NSMutableDictionary *slide, NSUInteger idx, BOOL *stop) {
        // 设计稿：每页一行——细体 P 序号 + 标题 + 右侧 #F2F3F5 类型胶囊，下方灰色要点。
        UILabel *page = [[UILabel alloc] init];
        page.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
        page.textColor = ImpressInkColor();
        page.text = [NSString stringWithFormat:@"P%ld", (long)(idx + 1)];
        page.translatesAutoresizingMaskIntoConstraints = NO;
        [page.widthAnchor constraintEqualToConstant:24].active = YES;
        UITextField *title = [[UITextField alloc] init];
        title.font = [UIFont systemFontOfSize:16 weight:UIFontWeightRegular];
        title.textColor = ImpressInkColor();
        title.borderStyle = UITextBorderStyleNone;
        [KeyboardAccessory installOnInput:title];
        title.text = slide[@"title"] ?: @"";
        title.tag = (NSInteger)idx;
        [title setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
        [title addTarget:self action:@selector(titleChanged:) forControlEvents:UIControlEventEditingChanged];
        UIView *tagBox = [[UIView alloc] init];
        tagBox.translatesAutoresizingMaskIntoConstraints = NO;
        tagBox.backgroundColor = ImpressPillFillColor();
        tagBox.layer.cornerRadius = 6;
        UILabel *tag = [[UILabel alloc] init];
        tag.translatesAutoresizingMaskIntoConstraints = NO;
        tag.font = [UIFont systemFontOfSize:12];
        tag.textColor = [UIColor colorWithRed:0x66 / 255.0 green:0x66 / 255.0 blue:0x66 / 255.0 alpha:1];
        tag.text = [self typeLabelForKey:PptxSafeType(slide[@"type"])];
        [tagBox addSubview:tag];
        [NSLayoutConstraint activateConstraints:@[
            [tag.topAnchor constraintEqualToAnchor:tagBox.topAnchor constant:4],
            [tag.bottomAnchor constraintEqualToAnchor:tagBox.bottomAnchor constant:-4],
            [tag.leadingAnchor constraintEqualToAnchor:tagBox.leadingAnchor constant:10],
            [tag.trailingAnchor constraintEqualToAnchor:tagBox.trailingAnchor constant:-10],
        ]];
        [tag setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [tag setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        UIButton *disclosure = [UIButton buttonWithType:UIButtonTypeSystem];
        disclosure.translatesAutoresizingMaskIntoConstraints = NO;
        [disclosure.widthAnchor constraintEqualToConstant:12].active = YES;
        [disclosure.heightAnchor constraintEqualToConstant:24].active = YES;
        disclosure.tintColor = ImpressInkColor();
        disclosure.tag = (NSInteger)idx;
        disclosure.hidden = NO;
        BOOL hasContent = [slide[@"content"] length] > 0;
        disclosure.enabled = hasContent;
        if (hasContent) [disclosure setImage:[UIImage systemImageNamed:@"arrowtriangle.down.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:5]] forState:UIControlStateNormal];
        disclosure.accessibilityLabel = @"折叠正文";
        disclosure.accessibilityIdentifier = [NSString stringWithFormat:@"pptOutlineDisclosure-%lu", (unsigned long)idx];
        [disclosure addTarget:self action:@selector(toggleOutlineContent:) forControlEvents:UIControlEventTouchUpInside];
        UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[page, disclosure, title, tagBox]];
        head.axis = UILayoutConstraintAxisHorizontal;
        head.alignment = UIStackViewAlignmentCenter;
        head.spacing = 6;
        UITextView *content = [[UITextView alloc] init];
        content.font = [UIFont systemFontOfSize:14];
        content.textColor = [UIColor colorWithRed:0x66 / 255.0 green:0x66 / 255.0 blue:0x66 / 255.0 alpha:1];
        content.text = slide[@"content"] ?: @"";
        content.backgroundColor = [UIColor clearColor];
        content.textContainerInset = UIEdgeInsetsMake(0, 48, 0, 0);
        content.textContainer.lineFragmentPadding = 0;
        content.tag = (NSInteger)idx + 1000;
        content.delegate = self;
        [KeyboardAccessory installOnInput:content];
        content.scrollEnabled = NO;
        content.hidden = (content.text.length == 0);
        [content.heightAnchor constraintGreaterThanOrEqualToConstant:18].active = YES;
        UIStackView *col = [[UIStackView alloc] initWithArrangedSubviews:@[head, content]];
        col.axis = UILayoutConstraintAxisVertical;
        col.spacing = 4;
        col.translatesAutoresizingMaskIntoConstraints = NO;
        UIView *row = [[UIView alloc] init];
        [row addSubview:col];
        [NSLayoutConstraint activateConstraints:@[
            [col.topAnchor constraintEqualToAnchor:row.topAnchor constant:9],
            [col.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
            [col.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
            [col.bottomAnchor constraintEqualToAnchor:row.bottomAnchor constant:-9],
        ]];
        [self.cardStack addArrangedSubview:row];
    }];
}

- (void)toggleOutlineContent:(UIButton *)sender {
    UIStackView *head = (UIStackView *)sender.superview;
    UIStackView *column = (UIStackView *)head.superview;
    UIView *content = column.arrangedSubviews.lastObject;
    content.hidden = !content.hidden;
    sender.accessibilityLabel = content.hidden ? @"展开正文" : @"折叠正文";
    [sender setImage:[UIImage systemImageNamed:content.hidden ? @"arrowtriangle.right.fill" : @"arrowtriangle.down.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:5]] forState:UIControlStateNormal];
}

- (void)titleChanged:(UITextField *)field {
    if (field.tag >= 0 && field.tag < (NSInteger)self.slides.count) {
        self.slides[field.tag][@"title"] = field.text ?: @"";
    }
}

- (void)textViewDidChange:(UITextView *)textView {
    if (textView.tag >= 1000) {
        NSInteger idx = textView.tag - 1000;
        if (idx >= 0 && idx < (NSInteger)self.slides.count) {
            self.slides[idx][@"content"] = textView.text ?: @"";
        }
    }
}

- (void)copyOutline {
    NSMutableString *sb = [NSMutableString string];
    [self.slides enumerateObjectsUsingBlock:^(NSMutableDictionary *slide, NSUInteger idx, BOOL *stop) {
        [sb appendFormat:@"P%ld %@\n%@\n\n", (long)(idx + 1), slide[@"title"] ?: @"", slide[@"content"] ?: @""];
    }];
    UIPasteboard.generalPasteboard.string = sb;
    [self toast:@"大纲已复制"];
}

/// 模板风格来自实际模板索引；筛选不改变模板 ID。
- (UIView *)templateHeaderRowView {
    UIView *row = [[UIView alloc] init];
    row.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *title = [[UILabel alloc] init];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    title.text = @"推荐模板";
    title.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    title.textColor = ImpressInkColor();
    [row addSubview:title];

    UIButton *chip = [UIButton buttonWithType:UIButtonTypeCustom];
    [chip addTarget:self action:@selector(chooseTemplateStyle:) forControlEvents:UIControlEventTouchUpInside];
    chip.translatesAutoresizingMaskIntoConstraints = NO;
    chip.accessibilityIdentifier = @"pptTemplateStyleFilter";
    chip.accessibilityLabel = @"全部风格";
    self.templateStyleChip = chip;
    chip.backgroundColor = ImpressPillFillColor();
    chip.layer.cornerRadius = 8;
    [row addSubview:chip];

    UILabel *chipLabel = [[UILabel alloc] init];
    chipLabel.translatesAutoresizingMaskIntoConstraints = NO;
    chipLabel.text = @"全部风格";
    self.templateStyleLabel = chipLabel;
    chipLabel.font = [UIFont systemFontOfSize:16];
    chipLabel.textColor = ImpressInkColor();
    [chip addSubview:chipLabel];

    UIImageView *chevron = [[UIImageView alloc] initWithImage:
        [[UIImage systemImageNamed:@"chevron.down"] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]];
    chevron.translatesAutoresizingMaskIntoConstraints = NO;
    chevron.tintColor = [UIColor colorWithWhite:0.35 alpha:1];
    chevron.contentMode = UIViewContentModeScaleAspectFit;
    [chip addSubview:chevron];

    [NSLayoutConstraint activateConstraints:@[
        [row.heightAnchor constraintEqualToConstant:52],
        [title.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
        [title.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [chip.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
        [chip.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [chip.heightAnchor constraintEqualToConstant:32],
        [chipLabel.leadingAnchor constraintEqualToAnchor:chip.leadingAnchor constant:12],
        [chipLabel.centerYAnchor constraintEqualToAnchor:chip.centerYAnchor],
        [chevron.leadingAnchor constraintEqualToAnchor:chipLabel.trailingAnchor constant:6],
        [chevron.trailingAnchor constraintEqualToAnchor:chip.trailingAnchor constant:-12],
        [chevron.centerYAnchor constraintEqualToAnchor:chip.centerYAnchor],
        [chevron.widthAnchor constraintEqualToConstant:16],
        [chevron.heightAnchor constraintEqualToConstant:16],
    ]];
    return row;
}

- (UIButton *)gradientPillButton:(NSString *)title action:(SEL)action {
    return [self gradientPillButton:title action:action icon:YES fontSize:16 weight:UIFontWeightMedium];
}

- (UIButton *)footerGradientPillButton:(NSString *)title action:(SEL)action {
    return [self gradientPillButton:title action:action icon:NO fontSize:16 weight:UIFontWeightMedium];
}

- (UIButton *)gradientPillButton:(NSString *)title
                          action:(SEL)action
                            icon:(BOOL)showIcon
                        fontSize:(CGFloat)fontSize
                          weight:(UIFontWeight)weight {
    ImpressGradientPillButton *button = [ImpressGradientPillButton buttonWithType:UIButtonTypeCustom];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.accessibilityLabel = title;
    // 设计稿：渐变胶囊按钮，高 35、圆角 17.5，白字（生成PPT 18pt 粗体 + 星芒图标；
    // 大纲底部「选择模板」16pt 常规，无图标）。
    // 渐变层盖在按钮自身绘制的内容上，所以图文用子视图排（按钮自带 setImage/setTitle 会看不到图标）。
    UIImageView *icon = [[UIImageView alloc] initWithImage:
        [[UIImage systemImageNamed:@"sparkles"
            withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightMedium]]
            imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]];
    icon.tintColor = UIColor.whiteColor;
    icon.contentMode = UIViewContentModeScaleAspectFit;
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    [icon.widthAnchor constraintEqualToConstant:20].active = YES;
    [icon.heightAnchor constraintEqualToConstant:20].active = YES;
    UILabel *label = [[UILabel alloc] init];
    label.text = title;
    label.font = [UIFont systemFontOfSize:fontSize weight:weight];
    label.textColor = UIColor.whiteColor;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    NSMutableArray<UIView *> *arranged = [NSMutableArray array];
    if (showIcon) {
        [arranged addObject:icon];
    }
    [arranged addObject:label];
    UIStackView *content = [[UIStackView alloc] initWithArrangedSubviews:arranged];
    content.axis = UILayoutConstraintAxisHorizontal;
    content.alignment = UIStackViewAlignmentCenter;
    content.spacing = 4;
    content.userInteractionEnabled = NO;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [button addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.centerXAnchor constraintEqualToAnchor:button.centerXAnchor],
        [content.centerYAnchor constraintEqualToAnchor:button.centerYAnchor],
    ]];
    button.layer.cornerRadius = 17.5;
    button.clipsToBounds = YES;
    [button.heightAnchor constraintEqualToConstant:35].active = YES;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

/// 大纲卡片底部的「复制」行（图标 + #333333 文字）
- (UIButton *)copyRowButton {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.accessibilityLabel = @"复制";
    UIImageView *icon = [[UIImageView alloc] initWithImage:
        [[UIImage systemImageNamed:@"doc.on.doc"
            withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightRegular]]
            imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]];
    icon.tintColor = ImpressFieldInkColor();
    icon.contentMode = UIViewContentModeScaleAspectFit;
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    [icon.widthAnchor constraintEqualToConstant:18].active = YES;
    [icon.heightAnchor constraintEqualToConstant:18].active = YES;
    UILabel *label = [[UILabel alloc] init];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = @"复制";
    label.font = [UIFont systemFontOfSize:14];
    label.textColor = ImpressFieldInkColor();
    label.userInteractionEnabled = NO;
    UIStackView *content = [[UIStackView alloc] initWithArrangedSubviews:@[icon, label]];
    content.axis = UILayoutConstraintAxisHorizontal;
    content.alignment = UIStackViewAlignmentCenter;
    content.spacing = 6;
    content.userInteractionEnabled = NO;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [button addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.leadingAnchor constraintEqualToAnchor:button.leadingAnchor],
        [content.trailingAnchor constraintEqualToAnchor:button.trailingAnchor],
        [content.centerYAnchor constraintEqualToAnchor:button.centerYAnchor],
    ]];
    [button addTarget:self action:@selector(copyOutline) forControlEvents:UIControlEventTouchUpInside];
    return button;
}

/// 大纲底部灰色胶囊按钮「重新生成」：#F0F0F0 底、#101010 文字、高 35
- (UIButton *)footerPillButton:(NSString *)title action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    [btn setTitle:title forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
    [btn setTitleColor:ImpressInkColor() forState:UIControlStateNormal];
    btn.backgroundColor = [UIColor colorWithWhite:0.94 alpha:1];
    btn.layer.cornerRadius = 17.5;
    [btn.heightAnchor constraintEqualToConstant:35].active = YES;
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (UIButton *)templateGridCardForInfo:(PptxTemplateInfo *)info {
    UIButton *card = [UIButton buttonWithType:UIButtonTypeSystem];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = UIColor.clearColor;
    card.layer.cornerRadius = 8;
    [card addTarget:self action:@selector(selectTemplateCard:) forControlEvents:UIControlEventTouchUpInside];
    UIImage *cover = [PptxTemplateService coverImageForTemplate:info];
    UIImageView *image = [[UIImageView alloc] initWithImage:cover];
    image.contentMode = UIViewContentModeScaleAspectFill;
    [image setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    image.clipsToBounds = YES;
    image.backgroundColor = [UIColor colorWithWhite:0.9 alpha:1];
    image.layer.cornerRadius = 8;
    image.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *name = [[UILabel alloc] init];
    name.text = info.name;
    name.font = [UIFont systemFontOfSize:12 weight:UIFontWeightRegular];
    name.textColor = ImpressInkColor();
    name.textAlignment = NSTextAlignmentCenter;
    name.numberOfLines = 1;
    name.lineBreakMode = NSLineBreakByTruncatingTail;
    [name setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *col = [[UIStackView alloc] initWithArrangedSubviews:@[image, name]];
    col.axis = UILayoutConstraintAxisVertical;
    col.spacing = 3;
    col.userInteractionEnabled = NO;
    col.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:col];
    [NSLayoutConstraint activateConstraints:@[
        // 设计：封面约 16:9，标题 16pt，整卡高度约 98pt。
        [image.heightAnchor constraintEqualToAnchor:image.widthAnchor multiplier:0.56],
        [col.topAnchor constraintEqualToAnchor:card.topAnchor],
        [col.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [col.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [col.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
    ]];
    objc_setAssociatedObject(card, @selector(selectTemplateCard:), info.templateId, OBJC_ASSOCIATION_COPY_NONATOMIC);
    return card;
}

- (void)openTemplateSelect {
    [self.host.view endEditing:YES];
    self.selectedTemplateId = @"";
    for (UIView *view in self.templateStack.arrangedSubviews) {
        [self.templateStack removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    NSArray<PptxTemplateInfo *> *templates = [PptxTemplateService loadIndex];
    if (self.templateStyleId.length) {
        templates = [templates filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(PptxTemplateInfo *info, NSDictionary *bindings) {
            return [info.templateId isEqualToString:self.templateStyleId];
        }]];
    }
    if (templates.count == 0) {
        UILabel *empty = [[UILabel alloc] init];
        empty.text = @"未找到模板资源";
        empty.textColor = [UIColor colorWithWhite:0.5 alpha:1];
        empty.textAlignment = NSTextAlignmentCenter;
        [self.templateStack addArrangedSubview:empty];
        [self updateTemplateGenerateEnabled];
        [self setState:ImpressOutlineStateTemplateSelect];
        return;
    }
    UIStackView * __block row = nil;
    [templates enumerateObjectsUsingBlock:^(PptxTemplateInfo *info, NSUInteger idx, BOOL *stop) {
        if (idx % 2 == 0) {
            row = [[UIStackView alloc] init];
            row.axis = UILayoutConstraintAxisHorizontal;
            row.spacing = 11;
            row.distribution = UIStackViewDistributionFillEqually;
            [self.templateStack addArrangedSubview:row];
        }
        [row addArrangedSubview:[self templateGridCardForInfo:info]];
    }];
    if (templates.count % 2 == 1) {
        UIView *pad = [[UIView alloc] init];
        pad.userInteractionEnabled = NO;
        [row addArrangedSubview:pad];
    }
    // Enter with a selected card and an enabled action, matching the page design.
    UIButton *firstCard = (UIButton *)[self templateCards].firstObject;
    if ([firstCard isKindOfClass:UIButton.class]) [self selectTemplateCard:firstCard];
    [self updateTemplateGenerateEnabled];
    [self setState:ImpressOutlineStateTemplateSelect];
}

- (void)chooseTemplateStyle:(UIButton *)sender {
    NSMutableArray<NSString *> *titles = [NSMutableArray arrayWithObject:@"全部风格"];
    NSMutableArray<NSString *> *ids = [NSMutableArray arrayWithObject:@""];
    for (PptxTemplateInfo *info in [PptxTemplateService loadIndex]) {
        [titles addObject:info.name ?: @""];
        [ids addObject:info.templateId ?: @""];
    }
    NSInteger selected = 0;
    NSString *currentId = self.templateStyleId ?: @"";
    for (NSUInteger i = 0; i < ids.count; ++i) {
        if ([ids[i] isEqualToString:currentId]) { selected = (NSInteger)i; break; }
    }
    __weak __typeof(self) weakSelf = self;
    [ImpressDropdownPopup showInView:self.overlay
                       belowAnchor:sender
                             items:titles
                          selected:selected
                             style:ImpressDropdownStyleTemplateCheck
                          onSelect:^(NSInteger index) {
        ImpressOutlineOverlayController *strongSelf = weakSelf;
        if (!strongSelf || index < 0 || (NSUInteger)index >= titles.count) return;
        strongSelf.templateStyleId = ids[(NSUInteger)index];
        strongSelf.templateStyleLabel.text = titles[(NSUInteger)index];
        strongSelf.templateStyleChip.accessibilityLabel = titles[(NSUInteger)index];
        [strongSelf openTemplateSelect];
    }];
}

- (NSArray<UIView *> *)templateCards {
    NSMutableArray<UIView *> *cards = [NSMutableArray array];
    for (UIView *row in self.templateStack.arrangedSubviews) {
        if ([row isKindOfClass:[UIStackView class]]) {
            [cards addObjectsFromArray:((UIStackView *)row).arrangedSubviews];
        } else {
            [cards addObject:row];
        }
    }
    return cards;
}

- (void)selectTemplateCard:(UIButton *)sender {
    self.selectedTemplateId = objc_getAssociatedObject(sender, @selector(selectTemplateCard:));
    for (UIView *view in [self templateCards]) {
        view.layer.borderWidth = 0;
    }
    sender.layer.borderWidth = 1.5;
    sender.layer.borderColor = ImpressOrange().CGColor;
    sender.layer.cornerRadius = 8;
    [self updateTemplateGenerateEnabled];
}

- (void)updateTemplateGenerateEnabled {
    BOOL enabled = self.selectedTemplateId.length > 0;
    self.templateGenerateBtn.enabled = enabled;
    self.templateGenerateBtn.alpha = enabled ? 1 : 0.45;
}

- (void)onTemplateSelected {
    if (self.selectedTemplateId.length == 0 || self.slides.count == 0) {
        [self toast:self.slides.count == 0 ? @"没有可生成的大纲" : @"请先选择模板"];
        return;
    }
    self.cancelled = NO;
    [self.generatedByIndex removeAllObjects];
    self.generateTotal = (NSInteger)self.slides.count;
    self.generateCurrent = 0;
    [self setState:ImpressOutlineStateGeneratingPpt];
    [self startBatch:0];
}

- (void)startBatch:(NSInteger)batchIndex {
    if (self.cancelled) {
        return;
    }
    if (batchIndex >= self.generateTotal) {
        [self finishPptFill];
        return;
    }
    self.generateCurrent = batchIndex;
    NSDictionary *slide = self.slides[batchIndex];
    NSString *title = slide[@"title"] ?: @"";
    self.generatingPptText.accessibilityValue = [NSString stringWithFormat:@"正在生成 %ld/%ld  %@", (long)(batchIndex + 1), (long)self.generateTotal, title];
    if ([PptxSafeType(slide[@"type"]) isEqualToString:@"section_divider"]) {
        self.generatedByIndex[@(batchIndex)] = slide;
        [self startBatch:batchIndex + 1];
        return;
    }
    NSString *requestId = [NSString stringWithFormat:@"impress-generate-%@", [NSUUID UUID].UUIDString];
    self.generateRequestId = requestId;
    NSDictionary *payload = @{
        @"taskType": @"impress_generate",
        @"selection": title,
        @"context": @{
            @"templateId": self.selectedTemplateId ?: @"",
            @"batchIndex": @(batchIndex),
            @"totalBatches": @(self.generateTotal),
            @"batchSlides": @[slide],
            @"outlineSlides": self.slides,
        },
    };
    __weak ImpressOutlineOverlayController *weakSelf = self;
    [self.aiService startRequest:payload
                       requestId:requestId
              documentSessionId:@"impress-generate"
                           emit:^(NSString *type, NSString *rid, NSString *sessionId, NSDictionary *payload) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf handleGenerateEvent:type requestId:rid payload:payload];
        });
    }];
}

- (void)handleGenerateEvent:(NSString *)type requestId:(NSString *)requestId payload:(NSDictionary *)payload {
    if (![requestId isEqualToString:self.generateRequestId] || self.cancelled) {
        return;
    }
    if ([type isEqualToString:@"ai.done"]) {
        NSString *text = [self aiResultText:payload];
        self.generateRequestId = @"";
        id obj = [self jsonObjectFromModelText:text];
        NSArray *slides = [obj isKindOfClass:[NSDictionary class]] ? obj[@"slides"] : nil;
        id first = [slides isKindOfClass:[NSArray class]] ? slides.firstObject : nil;
        NSDictionary *slide = [first isKindOfClass:[NSDictionary class]] ? first : nil;
        if (!slide) {
            // Same as Android: a bad page uses the outline and generation continues.
            slide = [self fallbackGeneratedSlideAtIndex:self.generateCurrent];
        }
        if (!slide) {
            [self failStop:@"生成失败：本页未返回有效内容"];
            return;
        }
        self.generatedByIndex[@(self.generateCurrent)] = slide;
        [self startBatch:self.generateCurrent + 1];
    } else if ([type isEqualToString:@"ai.error"]) {
        self.generateRequestId = @"";
        NSDictionary *slide = [self fallbackGeneratedSlideAtIndex:self.generateCurrent];
        if (!slide) {
            NSString *message = [payload[@"message"] isKindOfClass:[NSString class]] ? payload[@"message"] : @"生成失败";
            [self failStop:message];
            return;
        }
        self.generatedByIndex[@(self.generateCurrent)] = slide;
        [self startBatch:self.generateCurrent + 1];
    }
}

- (void)failStop:(NSString *)message {
    [self cancelActiveRequests];
    self.lastErrorWasPpt = YES;
    self.errorText.text = [NSString stringWithFormat:@"PPT 生成已停止：%@", message];
    [self setState:ImpressOutlineStateError];
}

- (void)cancelPptGeneration {
    [self cancelActiveRequests];
    if (self.directCreation) {
        [self dismiss];
        return;
    }
    [self setState:ImpressOutlineStateTemplateSelect];
}

- (void)finishPptFill {
    self.generatingPptText.accessibilityValue = @"正在写入模板";
    NSString *cover = self.directCreation && self.creationTitle.length > 0
        ? self.creationTitle : (self.slides.firstObject[@"title"] ?: @"AI生成PPT");
    NSString *fillRequestId = NSUUID.UUID.UUIDString;
    self.fillRequestId = fillRequestId;
    NSString *templateId = [self.selectedTemplateId copy];
    NSArray *outlineSlides = [[NSArray alloc] initWithArray:self.slides copyItems:YES];
    NSDictionary *generatedSlides = [self.generatedByIndex copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSURL *output = [PptxTemplateService fillAndAssembleTemplateId:templateId
                                                         outlineSlides:outlineSlides
                                                     generatedByIndex:generatedSlides
                                                           outputName:cover
                                                                error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.cancelled || ![self isVisible] || ![self.fillRequestId isEqualToString:fillRequestId]) {
                // This URL belongs exclusively to this generation job. A
                // cancelled/obsolete job must not leave an untracked document.
                if (output) [[NSFileManager defaultManager] removeItemAtURL:output error:nil];
                return;
            }
            self.fillRequestId = nil;
            if (!output) {
                [self failStop:error.localizedDescription ?: @"模板填充失败"];
                return;
            }
            RecentDocumentsStore *store = [[RecentDocumentsStore alloc] init];
            [store recordURL:output];
            [self openGeneratedPresentation:output];
        });
    });
}

- (void)openGeneratedPresentation:(NSURL *)url {
    [self dismiss];
    UIViewController *host = self.host;
    if ([host isKindOfClass:DocumentViewController.class]) {
        DocumentViewController *document = (DocumentViewController *)host;
        UIViewController *presenter = document.presentingViewController;
        [document requestCloseWithCompletion:^{
            if (presenter) [DocumentPresentation presentDocumentAtURL:url from:presenter];
        }];
    } else if (host) {
        [DocumentPresentation presentDocumentAtURL:url from:host];
    }
}

- (void)toast:(NSString *)text {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:nil message:text preferredStyle:UIAlertControllerStyleAlert];
    [self.host presentViewController:alert animated:YES completion:^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [alert dismissViewControllerAnimated:YES completion:nil];
        });
    }];
}

@end

@implementation ImpressGradientPillButton {
    CAGradientLayer *_pillGradient;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        [self setupPillGradient];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super initWithCoder:coder];
    if (self) {
        [self setupPillGradient];
    }
    return self;
}

- (void)setupPillGradient {
    if (_pillGradient != nil) {
        return;
    }
    _pillGradient = [CAGradientLayer layer];
    // Figma 1689:60205：左上 #1DA8FF → 右下 #DD00CE（方向与 Android FigmaAiButtonDrawable 一致）。
    _pillGradient.colors = @[(id)[UIColor colorWithRed:0x1D / 255.0 green:0xA8 / 255.0 blue:0xFF / 255.0 alpha:1].CGColor,
                             (id)[UIColor colorWithRed:0xDD / 255.0 green:0x00 / 255.0 blue:0xCE / 255.0 alpha:1].CGColor];
    _pillGradient.startPoint = CGPointMake(0.0575, 0.0);
    _pillGradient.endPoint = CGPointMake(0.0797, 1.865);
    [self.layer insertSublayer:_pillGradient atIndex:0];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self setupPillGradient];
    _pillGradient.frame = self.bounds;
    // Figma 1689:60205 的渐变坐标是按 622×70 的按钮在像素空间给的；
    // CAGradientLayer 按归一化坐标算方向，宽扁按钮会变成纯竖向，这里换算成等价起止点。
    CGFloat w = MAX(self.bounds.size.width, 1);
    CGFloat h = MAX(self.bounds.size.height, 1);
    const CGFloat bw = 622.0, bh = 70.0;
    const CGFloat sx = 35.7471 / bw, sy = 0.0;
    const CGFloat vx = (49.5584 - 35.7471) / bw; // 单位宽
    const CGFloat vy = 130.557 / bh;             // 单位高
    CGFloat Vx = vx * w, Vy = vy * h;            // 像素空间的梯度向量
    CGFloat dx = Vx * w, dy = Vy * h;            // CAGradientLayer 需要的方向
    CGFloat denom = MAX(dx * dx + dy * dy, 1e-9);
    CGFloat lambda = (Vx * Vx + Vy * Vy) / denom;
    _pillGradient.startPoint = CGPointMake(sx, sy);
    _pillGradient.endPoint = CGPointMake(sx + lambda * dx, sy + lambda * dy);
}

@end

@implementation ImpressGradientTextView {
    CAGradientLayer *_textGradient;
    CALayer *_textMask;
    CGSize _measuredSize;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.translatesAutoresizingMaskIntoConstraints = NO;
        _font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
        _textGradient = [CAGradientLayer layer];
        _textGradient.startPoint = CGPointMake(0.0, 0.5);
        _textGradient.endPoint = CGPointMake(1.0, 0.5);
        _textGradient.colors = @[
            (id)[UIColor colorWithRed:0x1D / 255.0 green:0xA8 / 255.0 blue:0xFF / 255.0 alpha:1].CGColor,
            (id)[UIColor colorWithRed:0xDD / 255.0 green:0x00 / 255.0 blue:0xCE / 255.0 alpha:1].CGColor,
        ];
        [self.layer addSublayer:_textGradient];
        _textMask = [CALayer layer];
        _textMask.contentsGravity = kCAGravityResize;
        _textGradient.mask = _textMask;
    }
    return self;
}

- (CGSize)intrinsicContentSize {
    return _measuredSize;
}

- (void)setText:(NSString *)text {
    _text = [text copy];
    [self rebuildTextMask];
}

- (void)setFont:(UIFont *)font {
    _font = font;
    [self rebuildTextMask];
}

- (void)rebuildTextMask {
    if (self.text.length == 0) {
        _textMask.contents = nil;
        _measuredSize = CGSizeZero;
        [self invalidateIntrinsicContentSize];
        return;
    }
    NSDictionary<NSAttributedStringKey, id> *attrs = @{NSFontAttributeName: self.font};
    CGSize size = [self.text sizeWithAttributes:attrs];
    size.width = ceil(size.width);
    size.height = ceil(size.height);
    _measuredSize = size;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [self.text drawAtPoint:CGPointZero withAttributes:@{
            NSFontAttributeName: self.font,
            NSForegroundColorAttributeName: UIColor.whiteColor,
        }];
    }];
    _textMask.contents = (__bridge id)image.CGImage;
    [self invalidateIntrinsicContentSize];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _textGradient.frame = self.bounds;
    _textMask.frame = self.bounds;
}

@end
