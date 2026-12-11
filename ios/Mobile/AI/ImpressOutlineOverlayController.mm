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
@property (strong, nonatomic) UIView *spinner;
@property (strong, nonatomic) UIButton *stopBtn;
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
@property (strong, nonatomic) UIView *generatingPptGroup;
@property (strong, nonatomic) UILabel *generatingPptText;
@property (strong, nonatomic) UIProgressView *pptProgress;
@property (strong, nonatomic) UIButton *pptCancelBtn;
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
    return @[@"1-10页", @"11-20页", @"21-30页", @"30+页"];
}

- (NSArray<NSString *> *)audienceOptions {
    return @[@"大众", @"投资者", @"学生", @"教师", @"领导"];
}

- (NSArray<NSString *> *)styleOptions {
    return @[@"通用", @"行业调研", @"市场推广", @"工作汇报", @"学术报告", @"教学课件"];
}

- (NSArray<NSString *> *)modeLabels {
    return @[@"快速生成", @"粘贴大纲", @"文档生成"];
}

- (NSArray<NSString *> *)modeTypes {
    return @[@"quick", @"outline", @"document"];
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
    self.panel.layer.cornerRadius = 16;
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

    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[self.backButton, self.titleLabel, self.closeButton]];
    header.axis = UILayoutConstraintAxisHorizontal;
    header.alignment = UIStackViewAlignmentCenter;
    header.distribution = UIStackViewDistributionFill;
    header.translatesAutoresizingMaskIntoConstraints = NO;
    [self.backButton.widthAnchor constraintEqualToConstant:52].active = YES;
    [self.closeButton.widthAnchor constraintEqualToConstant:52].active = YES;

    self.inputGroup = [[UIView alloc] init];
    self.modeCard = [UIButton buttonWithType:UIButtonTypeSystem];
    self.modeCard.backgroundColor = [UIColor colorWithWhite:0.96 alpha:1];
    self.modeCard.layer.cornerRadius = 8;
    [self.modeCard addTarget:self action:@selector(pickMode) forControlEvents:UIControlEventTouchUpInside];
    self.modeLabel = [[UILabel alloc] init];
    self.modeLabel.text = @"快速生成";
    self.modeLabel.font = [UIFont systemFontOfSize:15];
    self.modeLabel.textColor = ImpressInkColor();
    self.modeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.modeCard addSubview:self.modeLabel];
    [NSLayoutConstraint activateConstraints:@[
        [self.modeLabel.leadingAnchor constraintEqualToAnchor:self.modeCard.leadingAnchor constant:12],
        [self.modeLabel.centerYAnchor constraintEqualToAnchor:self.modeCard.centerYAnchor],
        [self.modeCard.heightAnchor constraintEqualToConstant:40],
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
        [self.docGroup.heightAnchor constraintEqualToConstant:88],
    ]];

    self.pagePill = [self pillWithTitle:self.pageOptions[self.pageIndex] action:@selector(pickPage)];
    self.audiencePill = [self pillWithTitle:self.audienceOptions[self.audienceIndex] action:@selector(pickAudience)];
    self.stylePill = [self pillWithTitle:self.styleOptions[self.styleIndex] action:@selector(pickStyle)];
    UIStackView *pills = [[UIStackView alloc] initWithArrangedSubviews:@[self.pagePill, self.audiencePill, self.stylePill]];
    pills.axis = UILayoutConstraintAxisHorizontal;
    pills.spacing = 8;
    pills.distribution = UIStackViewDistributionFillEqually;

    self.generateBtn = [self primaryButton:@"开始生成" action:@selector(onGenerate)];

    UIStackView *inputStack = [[UIStackView alloc] initWithArrangedSubviews:@[
        self.modeCard, self.quickInput, self.pasteInput, self.docGroup, pills, self.generateBtn
    ]];
    inputStack.axis = UILayoutConstraintAxisVertical;
    inputStack.spacing = 10;
    inputStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.inputGroup addSubview:inputStack];
    [NSLayoutConstraint activateConstraints:@[
        [inputStack.topAnchor constraintEqualToAnchor:self.inputGroup.topAnchor],
        [inputStack.leadingAnchor constraintEqualToAnchor:self.inputGroup.leadingAnchor],
        [inputStack.trailingAnchor constraintEqualToAnchor:self.inputGroup.trailingAnchor],
        [inputStack.bottomAnchor constraintEqualToAnchor:self.inputGroup.bottomAnchor],
        [self.quickInput.heightAnchor constraintEqualToConstant:96],
        // Paste outline is a separate large input area.
        [self.pasteInput.heightAnchor constraintEqualToConstant:220],
    ]];

    self.generatingGroup = [[UIView alloc] init];
    self.generatingQuery = [[UILabel alloc] init];
    self.generatingQuery.numberOfLines = 3;
    self.generatingQuery.font = [UIFont systemFontOfSize:15];
    self.generatingQuery.textColor = [UIColor colorWithWhite:0.6 alpha:1];
    self.spinner = [self outlineArcSpinner];
    UILabel *status = [[UILabel alloc] init];
    status.text = @"大纲生成中";
    status.textColor = ImpressOrange();
    status.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    self.stopBtn = [self stopPillButton];
    UIStackView *genStack = [[UIStackView alloc] initWithArrangedSubviews:@[self.generatingQuery, self.spinner, status, self.stopBtn]];
    genStack.axis = UILayoutConstraintAxisVertical;
    genStack.alignment = UIStackViewAlignmentCenter;
    genStack.spacing = 10;
    genStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.generatingGroup addSubview:genStack];
    [NSLayoutConstraint activateConstraints:@[
        [genStack.topAnchor constraintEqualToAnchor:self.generatingGroup.topAnchor],
        [genStack.leadingAnchor constraintEqualToAnchor:self.generatingGroup.leadingAnchor],
        [genStack.trailingAnchor constraintEqualToAnchor:self.generatingGroup.trailingAnchor],
        [genStack.bottomAnchor constraintEqualToAnchor:self.generatingGroup.bottomAnchor],
    ]];

    self.completedScroll = [[UIScrollView alloc] init];
    self.cardStack = [[UIStackView alloc] init];
    self.cardStack.axis = UILayoutConstraintAxisVertical;
    self.cardStack.spacing = 8;
    self.cardStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.completedScroll addSubview:self.cardStack];
    [NSLayoutConstraint activateConstraints:@[
        [self.cardStack.topAnchor constraintEqualToAnchor:self.completedScroll.contentLayoutGuide.topAnchor],
        [self.cardStack.leadingAnchor constraintEqualToAnchor:self.completedScroll.contentLayoutGuide.leadingAnchor],
        [self.cardStack.trailingAnchor constraintEqualToAnchor:self.completedScroll.contentLayoutGuide.trailingAnchor],
        [self.cardStack.bottomAnchor constraintEqualToAnchor:self.completedScroll.contentLayoutGuide.bottomAnchor],
        [self.cardStack.widthAnchor constraintEqualToAnchor:self.completedScroll.frameLayoutGuide.widthAnchor],
    ]];
    self.outlineCopyButton = [self secondaryButton:@"复制" action:@selector(copyOutline)];
    self.regenerateBtn = [self secondaryButton:@"重新生成" action:@selector(onGenerate)];
    self.templateBtn = [self primaryButton:@"选择模板" action:@selector(openTemplateSelect)];
    UIStackView *doneBar = [[UIStackView alloc] initWithArrangedSubviews:@[self.outlineCopyButton, self.regenerateBtn, self.templateBtn]];
    doneBar.axis = UILayoutConstraintAxisHorizontal;
    doneBar.spacing = 8;
    doneBar.distribution = UIStackViewDistributionFillEqually;
    UIStackView *completedCol = [[UIStackView alloc] initWithArrangedSubviews:@[self.completedScroll, doneBar]];
    completedCol.axis = UILayoutConstraintAxisVertical;
    completedCol.spacing = 10;
    completedCol.translatesAutoresizingMaskIntoConstraints = NO;
    self.completedGroup = [[UIView alloc] init];
    [self.completedGroup addSubview:completedCol];
    [NSLayoutConstraint activateConstraints:@[
        [completedCol.topAnchor constraintEqualToAnchor:self.completedGroup.topAnchor],
        [completedCol.leadingAnchor constraintEqualToAnchor:self.completedGroup.leadingAnchor],
        [completedCol.trailingAnchor constraintEqualToAnchor:self.completedGroup.trailingAnchor],
        [completedCol.bottomAnchor constraintEqualToAnchor:self.completedGroup.bottomAnchor],
        [self.completedScroll.heightAnchor constraintEqualToConstant:220],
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
    self.templateScroll = [[UIScrollView alloc] init];
    self.templateStack = [[UIStackView alloc] init];
    self.templateStack.axis = UILayoutConstraintAxisVertical;
    self.templateStack.spacing = 8;
    self.templateStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.templateScroll addSubview:self.templateStack];
    // 设计 714:35901：滚动区上方是「推荐模板」+ 风格胶囊
    self.templateHeaderRow = [self templateHeaderRowView];
    self.templateGenerateBtn = [self gradientPillButton:@"生成PPT" action:@selector(onTemplateSelected)];
    UIStackView *tmplCol = [[UIStackView alloc] initWithArrangedSubviews:@[
        self.templateHeaderRow, self.templateScroll, self.templateGenerateBtn
    ]];
    tmplCol.axis = UILayoutConstraintAxisVertical;
    tmplCol.spacing = 10;
    tmplCol.translatesAutoresizingMaskIntoConstraints = NO;
    [self.templateGroup addSubview:tmplCol];
    [NSLayoutConstraint activateConstraints:@[
        [tmplCol.topAnchor constraintEqualToAnchor:self.templateGroup.topAnchor],
        [tmplCol.leadingAnchor constraintEqualToAnchor:self.templateGroup.leadingAnchor],
        [tmplCol.trailingAnchor constraintEqualToAnchor:self.templateGroup.trailingAnchor],
        [tmplCol.bottomAnchor constraintEqualToAnchor:self.templateGroup.bottomAnchor],
        [self.templateStack.topAnchor constraintEqualToAnchor:self.templateScroll.contentLayoutGuide.topAnchor],
        [self.templateStack.leadingAnchor constraintEqualToAnchor:self.templateScroll.contentLayoutGuide.leadingAnchor],
        [self.templateStack.trailingAnchor constraintEqualToAnchor:self.templateScroll.contentLayoutGuide.trailingAnchor],
        [self.templateStack.bottomAnchor constraintEqualToAnchor:self.templateScroll.contentLayoutGuide.bottomAnchor],
        [self.templateStack.widthAnchor constraintEqualToAnchor:self.templateScroll.frameLayoutGuide.widthAnchor],
        [self.templateScroll.heightAnchor constraintEqualToConstant:240],
    ]];

    self.generatingPptGroup = [[UIView alloc] init];
    self.generatingPptText = [[UILabel alloc] init];
    self.generatingPptText.font = [UIFont systemFontOfSize:15];
    self.generatingPptText.textColor = ImpressInkColor();
    self.generatingPptText.textAlignment = NSTextAlignmentCenter;
    self.generatingPptText.numberOfLines = 2;
    self.pptProgress = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    self.pptProgress.progressTintColor = ImpressOrange();
    self.pptCancelBtn = [self secondaryButton:@"取消" action:@selector(cancelPptGeneration)];
    UIStackView *pptStack = [[UIStackView alloc] initWithArrangedSubviews:@[self.generatingPptText, self.pptProgress, self.pptCancelBtn]];
    pptStack.axis = UILayoutConstraintAxisVertical;
    pptStack.spacing = 12;
    pptStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.generatingPptGroup addSubview:pptStack];
    [NSLayoutConstraint activateConstraints:@[
        [pptStack.topAnchor constraintEqualToAnchor:self.generatingPptGroup.topAnchor],
        [pptStack.leadingAnchor constraintEqualToAnchor:self.generatingPptGroup.leadingAnchor],
        [pptStack.trailingAnchor constraintEqualToAnchor:self.generatingPptGroup.trailingAnchor],
        [pptStack.bottomAnchor constraintEqualToAnchor:self.generatingPptGroup.bottomAnchor],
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
    [self.panel addSubview:bodyScroll];
    [bodyScroll addSubview:body];
    [NSLayoutConstraint activateConstraints:@[
        [header.topAnchor constraintEqualToAnchor:self.panel.topAnchor constant:12],
        [header.leadingAnchor constraintEqualToAnchor:self.panel.leadingAnchor constant:12],
        [header.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor constant:-12],
        [header.heightAnchor constraintEqualToConstant:36],
        [bodyScroll.topAnchor constraintEqualToAnchor:header.bottomAnchor constant:12],
        [bodyScroll.leadingAnchor constraintEqualToAnchor:self.panel.leadingAnchor constant:16],
        [bodyScroll.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor constant:-16],
        [bodyScroll.bottomAnchor constraintEqualToAnchor:self.panel.bottomAnchor constant:-16],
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
    return touch.view == self.overlay;
}

- (UITextView *)makeTextViewPlaceholder:(NSString *)placeholder {
    UITextView *view = [[UITextView alloc] init];
    view.font = [UIFont systemFontOfSize:15];
    view.backgroundColor = UIColor.whiteColor;
    view.layer.cornerRadius = 8;
    view.layer.borderWidth = 1;
    view.layer.borderColor = [UIColor colorWithWhite:0.9 alpha:1].CGColor;
    view.text = placeholder;
    view.textColor = [UIColor colorWithWhite:0.6 alpha:1];
    view.delegate = self;
    [KeyboardAccessory installOnInput:view];
    view.tag = 1;
    return view;
}

- (UIButton *)pillWithTitle:(NSString *)title action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    [btn setTitle:title forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:13];
    btn.backgroundColor = [UIColor colorWithWhite:0.96 alpha:1];
    btn.layer.cornerRadius = 14;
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
            NSLayoutConstraint *preferredHeight = [self.panel.heightAnchor constraintEqualToConstant:560];
            preferredHeight.priority = 750;
            NSLayoutConstraint *centerY = [self.panel.centerYAnchor constraintEqualToAnchor:self.overlay.centerYAnchor];
            centerY.priority = 750;
            NSLayoutConstraint *width = [self.panel.widthAnchor constraintEqualToConstant:670];
            width.priority = 750;
            NSArray<NSLayoutConstraint *> *portrait = @[
                preferredHeight,
                [self.panel.topAnchor constraintGreaterThanOrEqualToAnchor:self.overlay.safeAreaLayoutGuide.topAnchor constant:12],
                [self.panel.bottomAnchor constraintLessThanOrEqualToAnchor:self.overlay.keyboardLayoutGuide.topAnchor constant:-12],
                [self.panel.centerXAnchor constraintEqualToAnchor:self.overlay.centerXAnchor],
                centerY,
                width,
                [self.panel.widthAnchor constraintLessThanOrEqualToAnchor:self.overlay.widthAnchor constant:-48],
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

/// 设计稿的圆弧 loading：26pt 开口圆环 + 旋转
- (UIView *)outlineArcSpinner {
    UIView *view = [[UIView alloc] init];
    view.translatesAutoresizingMaskIntoConstraints = NO;
    view.userInteractionEnabled = NO;
    [view.widthAnchor constraintEqualToConstant:26].active = YES;
    [view.heightAnchor constraintEqualToConstant:26].active = YES;
    CAShapeLayer *arc = [CAShapeLayer layer];
    arc.frame = CGRectMake(0, 0, 26, 26);
    arc.path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(13, 13)
                                              radius:10.5
                                          startAngle:-M_PI_2
                                            endAngle:M_PI_2 * 1.15
                                           clockwise:YES].CGPath;
    arc.fillColor = UIColor.clearColor.CGColor;
    arc.strokeColor = [UIColor colorWithWhite:0.72 alpha:1].CGColor;
    arc.lineWidth = 2.6;
    arc.lineCap = kCALineCapRound;
    [view.layer addSublayer:arc];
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

/// 设计稿的「停止生成」：橙色描边胶囊
- (UIButton *)stopPillButton {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button setTitle:@"停止生成" forState:UIControlStateNormal];
    [button setTitleColor:ImpressOrange() forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    button.layer.cornerRadius = 17.5;
    button.layer.borderWidth = 1;
    button.layer.borderColor = ImpressOrange().CGColor;
    button.contentEdgeInsets = UIEdgeInsetsMake(0, 20, 0, 20);
    [button.heightAnchor constraintEqualToConstant:35].active = YES;
    [button addTarget:self action:@selector(onStop) forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)dismiss {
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
}

- (void)switchInputType:(NSString *)type {
    self.inputType = type;
    NSArray *types = [self modeTypes];
    NSInteger idx = [types indexOfObject:type];
    if (idx != NSNotFound) {
        self.modeLabel.text = self.modeLabels[idx];
    }
    self.quickInput.hidden = ![type isEqualToString:@"quick"];
    self.pasteInput.hidden = ![type isEqualToString:@"outline"];
    self.docGroup.hidden = ![type isEqualToString:@"document"];
}

- (void)pickMode {
    [self presentPicker:self.modeLabels selected:[self.modeTypes indexOfObject:self.inputType] completion:^(NSInteger idx) {
        [self switchInputType:self.modeTypes[idx]];
    }];
}

- (void)pickPage {
    [self presentPicker:self.pageOptions selected:self.pageIndex completion:^(NSInteger idx) {
        self.pageIndex = idx;
        [self.pagePill setTitle:self.pageOptions[idx] forState:UIControlStateNormal];
    }];
}

- (void)pickAudience {
    [self presentPicker:self.audienceOptions selected:self.audienceIndex completion:^(NSInteger idx) {
        self.audienceIndex = idx;
        [self.audiencePill setTitle:self.audienceOptions[idx] forState:UIControlStateNormal];
    }];
}

- (void)pickStyle {
    [self presentPicker:self.styleOptions selected:self.styleIndex completion:^(NSInteger idx) {
        self.styleIndex = idx;
        [self.stylePill setTitle:self.styleOptions[idx] forState:UIControlStateNormal];
    }];
}

- (void)presentPicker:(NSArray<NSString *> *)items selected:(NSInteger)selected completion:(void (^)(NSInteger))completion {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:nil message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [items enumerateObjectsUsingBlock:^(NSString *item, NSUInteger idx, BOOL *stop) {
        UIAlertAction *action = [UIAlertAction actionWithTitle:item style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            completion((NSInteger)idx);
        }];
        [sheet addAction:action];
    }];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    UIPopoverPresentationController *pop = sheet.popoverPresentationController;
    pop.sourceView = self.panel;
    pop.sourceRect = CGRectMake(CGRectGetMidX(self.panel.bounds), 40, 1, 1);
    [self.host presentViewController:sheet animated:YES completion:nil];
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
    NSString *userInput = self.lastInput ?: @"";
    self.generatingQuery.text = userInput;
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
    if ([type isEqualToString:@"ai.done"]) {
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
        UIView *card = [[UIView alloc] init];
        card.backgroundColor = [UIColor colorWithWhite:0.97 alpha:1];
        card.layer.cornerRadius = 8;
        UILabel *page = [[UILabel alloc] init];
        page.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
        page.textColor = ImpressOrange();
        page.text = [NSString stringWithFormat:@"P%ld", (long)(idx + 1)];
        UILabel *type = [[UILabel alloc] init];
        type.font = [UIFont systemFontOfSize:12];
        type.textColor = ImpressSecondaryColor();
        type.text = [self typeLabelForKey:PptxSafeType(slide[@"type"])];
        UITextField *title = [[UITextField alloc] init];
        title.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        title.textColor = ImpressInkColor();
        [KeyboardAccessory installOnInput:title];
        title.text = slide[@"title"] ?: @"";
        title.tag = (NSInteger)idx;
        [title addTarget:self action:@selector(titleChanged:) forControlEvents:UIControlEventEditingChanged];
        UITextView *content = [[UITextView alloc] init];
        content.font = [UIFont systemFontOfSize:14];
        content.textColor = ImpressInkColor();
        content.text = slide[@"content"] ?: @"";
        content.backgroundColor = [UIColor clearColor];
        content.tag = (NSInteger)idx + 1000;
        content.delegate = self;
        [KeyboardAccessory installOnInput:content];
        content.scrollEnabled = NO;
        [content.heightAnchor constraintGreaterThanOrEqualToConstant:36].active = YES;
        UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[page, type]];
        head.axis = UILayoutConstraintAxisHorizontal;
        head.spacing = 8;
        UIStackView *col = [[UIStackView alloc] initWithArrangedSubviews:@[head, title, content]];
        col.axis = UILayoutConstraintAxisVertical;
        col.spacing = 4;
        col.translatesAutoresizingMaskIntoConstraints = NO;
        [card addSubview:col];
        [NSLayoutConstraint activateConstraints:@[
            [col.topAnchor constraintEqualToAnchor:card.topAnchor constant:8],
            [col.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:10],
            [col.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-10],
            [col.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-8],
        ]];
        [self.cardStack addArrangedSubview:card];
    }];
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

/// 设计 714:35901：模板区头部「推荐模板」+ 右侧风格胶囊（当前只有一套模板，胶囊作静态展示）
- (UIView *)templateHeaderRowView {
    UIView *row = [[UIView alloc] init];
    row.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *title = [[UILabel alloc] init];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    title.text = @"推荐模板";
    title.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
    title.textColor = ImpressInkColor();
    [row addSubview:title];

    UIView *chip = [[UIView alloc] init];
    chip.translatesAutoresizingMaskIntoConstraints = NO;
    chip.backgroundColor = [UIColor colorWithRed:0xF5 / 255.0 green:0xF5 / 255.0 blue:0xF5 / 255.0 alpha:1];
    chip.layer.cornerRadius = 8;
    [row addSubview:chip];

    UILabel *chipLabel = [[UILabel alloc] init];
    chipLabel.translatesAutoresizingMaskIntoConstraints = NO;
    chipLabel.text = @"简约";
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
        [row.heightAnchor constraintEqualToConstant:36],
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
    ImpressGradientPillButton *button = [ImpressGradientPillButton buttonWithType:UIButtonTypeCustom];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    [button setImage:[[UIImage imageNamed:@"WriterIconAiSparkle"] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]
            forState:UIControlStateNormal];
    button.tintColor = UIColor.whiteColor;
    button.imageEdgeInsets = UIEdgeInsetsMake(0, -6, 0, 6);
    button.titleEdgeInsets = UIEdgeInsetsMake(0, 6, 0, -6);
    button.layer.cornerRadius = 24;
    button.clipsToBounds = YES;
    [button.heightAnchor constraintEqualToConstant:48].active = YES;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (UIButton *)templateGridCardForInfo:(PptxTemplateInfo *)info {
    UIButton *card = [UIButton buttonWithType:UIButtonTypeSystem];
    card.backgroundColor = UIColor.clearColor;
    card.layer.cornerRadius = 12;
    [card addTarget:self action:@selector(selectTemplateCard:) forControlEvents:UIControlEventTouchUpInside];
    UIImage *cover = [PptxTemplateService coverImageForTemplate:info];
    UIImageView *image = [[UIImageView alloc] initWithImage:cover];
    image.contentMode = UIViewContentModeScaleAspectFill;
    image.clipsToBounds = YES;
    image.backgroundColor = [UIColor colorWithWhite:0.9 alpha:1];
    image.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *name = [[UILabel alloc] init];
    name.text = info.name;
    name.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    name.textColor = ImpressInkColor();
    name.textAlignment = NSTextAlignmentCenter;
    name.numberOfLines = 2;
    UIStackView *col = [[UIStackView alloc] initWithArrangedSubviews:@[image, name]];
    col.axis = UILayoutConstraintAxisVertical;
    col.spacing = 6;
    col.userInteractionEnabled = NO;
    col.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:col];
    image.layer.cornerRadius = 8;
    [NSLayoutConstraint activateConstraints:@[
        // 设计：16:10 封面 + 14pt 标题，整块 150pt 高
        [image.heightAnchor constraintEqualToAnchor:image.widthAnchor multiplier:0.625],
        [col.topAnchor constraintEqualToAnchor:card.topAnchor constant:4],
        [col.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:4],
        [col.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-4],
        [col.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-4],
        [card.heightAnchor constraintEqualToConstant:150],
    ]];
    objc_setAssociatedObject(card, @selector(selectTemplateCard:), info.templateId, OBJC_ASSOCIATION_COPY_NONATOMIC);
    return card;
}

- (void)openTemplateSelect {
    self.selectedTemplateId = @"";
    for (UIView *view in self.templateStack.arrangedSubviews) {
        [self.templateStack removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    NSArray<PptxTemplateInfo *> *templates = [PptxTemplateService loadIndex];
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
            row.spacing = 10;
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
    [self updateTemplateGenerateEnabled];
    [self setState:ImpressOutlineStateTemplateSelect];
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
    sender.layer.borderWidth = 2;
    sender.layer.borderColor = ImpressOrange().CGColor;
    sender.layer.cornerRadius = 12;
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
    self.generatingPptText.text = [NSString stringWithFormat:@"正在生成 %ld/%ld  %@", (long)(batchIndex + 1), (long)self.generateTotal, title];
    self.pptProgress.progress = (float)batchIndex / (float)MAX(self.generateTotal, 1);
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
    self.pptProgress.progress = 1;
    self.generatingPptText.text = @"正在写入模板…";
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
            if (self.directCreation) {
                [self openGeneratedPresentation:output];
                return;
            }
            [self setState:ImpressOutlineStateCompleted];
            NSString *message = [NSString stringWithFormat:@"已生成文件：%@\n可立即打开查看，或稍后在首页「最近」中打开。", output.lastPathComponent];
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"PPT 已生成"
                                                                           message:message
                                                                    preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"稍后" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
                [self dismiss];
            }]];
            [alert addAction:[UIAlertAction actionWithTitle:@"立即打开" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                [self openGeneratedPresentation:output];
            }]];
            [self.host presentViewController:alert animated:YES completion:nil];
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
    _pillGradient.colors = @[(id)[UIColor colorWithRed:0.26 green:0.55 blue:1 alpha:1].CGColor,
                             (id)[UIColor colorWithRed:0.55 green:0.31 blue:1 alpha:1].CGColor,
                             (id)[UIColor colorWithRed:0.9 green:0 blue:0.92 alpha:1].CGColor];
    _pillGradient.startPoint = CGPointMake(0, 0.5);
    _pillGradient.endPoint = CGPointMake(1, 0.5);
    [self.layer insertSublayer:_pillGradient atIndex:0];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self setupPillGradient];
    _pillGradient.frame = self.bounds;
}

@end
