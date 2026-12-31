// -*- Mode: ObjC++; tab-width: 4; indent-tabs-mode: nil; c-basic-offset: 4 -*-
/*
 * Copyright the Collabora Online contributors.
 *
 * SPDX-License-Identifier: MPL-2.0
 */

#import "CalcSheetRenameController.h"
#import "../KeyboardAccessory.h"
#import "../Settings/AppChromeHelper.h"

static UIColor *CalcSheetRenameColor(CGFloat red, CGFloat green, CGFloat blue) {
    return [UIColor colorWithRed:red / 255.0 green:green / 255.0 blue:blue / 255.0 alpha:1.0];
}

@interface CalcSheetRenameController () <UITextFieldDelegate>
@property (copy, nonatomic) NSString *currentName;
@property (copy, nonatomic) NSArray<NSString *> *existingNames;
@property (copy, nonatomic) CalcSheetRenameHandler onConfirm;
@property (strong, nonatomic) UIView *cardView;
@property (strong, nonatomic) UILabel *titleLabel;
@property (strong, nonatomic) UIButton *closeButton;
@property (strong, nonatomic) UITextField *nameField;
@property (strong, nonatomic) UILabel *validationLabel;
@property (strong, nonatomic) UIButton *cancelButton;
@property (strong, nonatomic) UIButton *confirmButton;
@property (strong, nonatomic) NSLayoutConstraint *validationHeight;
@property (strong, nonatomic) NSArray<NSLayoutConstraint *> *portraitConstraints;
@property (strong, nonatomic) NSArray<NSLayoutConstraint *> *landscapeConstraints;
@property (assign, nonatomic) BOOL finishing;
@end

@implementation CalcSheetRenameController

- (instancetype)initWithCurrentName:(NSString *)currentName
                      existingNames:(NSArray<NSString *> *)existingNames
                          onConfirm:(CalcSheetRenameHandler)onConfirm {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _currentName = [currentName copy] ?: @"";
        _existingNames = [existingNames copy] ?: @[];
        _onConfirm = [onConfirm copy];
        self.modalPresentationStyle = UIModalPresentationOverFullScreen;
        self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];

    self.cardView = [[UIView alloc] init];
    self.cardView.translatesAutoresizingMaskIntoConstraints = NO;
    self.cardView.backgroundColor = UIColor.whiteColor;
    self.cardView.layer.cornerRadius = 12.0;
    self.cardView.clipsToBounds = YES;
    [self.view addSubview:self.cardView];

    UILabel *titleLabel = [[UILabel alloc] init];
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    titleLabel.text = @"重命名工作表";
    titleLabel.font = [UIFont systemFontOfSize:20 weight:UIFontWeightMedium];
    titleLabel.textColor = CalcSheetRenameColor(0x1F, 0x1F, 0x1F);
    titleLabel.textAlignment = NSTextAlignmentCenter;
    self.titleLabel = titleLabel;
    [self.cardView addSubview:titleLabel];

    UIButton *closeButton = [AppChromeHelper dialogCloseButtonWithTarget:self action:@selector(cancelTapped)];
    self.closeButton = closeButton;
    [self.cardView addSubview:closeButton];

    self.nameField = [[UITextField alloc] init];
    self.nameField.translatesAutoresizingMaskIntoConstraints = NO;
    self.nameField.text = self.currentName;
    self.nameField.font = [UIFont systemFontOfSize:16];
    self.nameField.textColor = CalcSheetRenameColor(0x1F, 0x1F, 0x1F);
    self.nameField.borderStyle = UITextBorderStyleNone;
    self.nameField.layer.cornerRadius = 12.0;
    self.nameField.layer.borderWidth = 0.5;
    self.nameField.layer.borderColor = CalcSheetRenameColor(0xCB, 0xD1, 0xD7).CGColor;
    self.nameField.clearButtonMode = UITextFieldViewModeWhileEditing;
    self.nameField.returnKeyType = UIReturnKeyDone;
    self.nameField.delegate = self;
    self.nameField.accessibilityIdentifier = @"calcSheetRename.name";
    self.nameField.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 1)];
    self.nameField.leftViewMode = UITextFieldViewModeAlways;
    self.nameField.rightView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 1)];
    self.nameField.rightViewMode = UITextFieldViewModeAlways;
    [KeyboardAccessory installOnInput:self.nameField];
    [self.nameField addTarget:self action:@selector(nameChanged) forControlEvents:UIControlEventEditingChanged];
    [self.cardView addSubview:self.nameField];

    self.validationLabel = [[UILabel alloc] init];
    self.validationLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.validationLabel.font = [UIFont systemFontOfSize:12];
    self.validationLabel.textColor = CalcSheetRenameColor(0xD9, 0x30, 0x25);
    self.validationLabel.numberOfLines = 1;
    self.validationLabel.hidden = YES;
    [self.cardView addSubview:self.validationLabel];

    UIButton *cancelButton = [self buttonWithTitle:@"取消"
                                       background:CalcSheetRenameColor(0xF0, 0xF0, 0xF0)
                                         titleColor:CalcSheetRenameColor(0x1F, 0x1F, 0x1F)
                                           action:@selector(cancelTapped)];
    cancelButton.accessibilityIdentifier = @"calcSheetRename.cancel";
    self.cancelButton = cancelButton;
    [self.cardView addSubview:cancelButton];

    UIButton *confirmButton = [self buttonWithTitle:@"确定"
                                         background:CalcSheetRenameColor(0x3B, 0x80, 0x40)
                                           titleColor:UIColor.whiteColor
                                             action:@selector(confirmTapped)];
    confirmButton.accessibilityIdentifier = @"calcSheetRename.confirm";
    self.confirmButton = confirmButton;
    [self.cardView addSubview:confirmButton];

    self.validationHeight = [self.validationLabel.heightAnchor constraintEqualToConstant:0];
    // Let UIKit track the keyboard and its accessory through rotation and input-mode changes.
    UILayoutGuide *visibleArea = [[UILayoutGuide alloc] init];
    [self.view addLayoutGuide:visibleArea];
    NSLayoutConstraint *aboveKeyboard = [self.cardView.bottomAnchor constraintLessThanOrEqualToAnchor:visibleArea.bottomAnchor constant:-12];
    aboveKeyboard.priority = 999;
    NSLayoutConstraint *portraitCenter = [self.cardView.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor];
    portraitCenter.priority = UILayoutPriorityDefaultHigh;
    NSLayoutConstraint *landscapeCenter = [self.cardView.centerYAnchor constraintEqualToAnchor:visibleArea.centerYAnchor];
    landscapeCenter.priority = UILayoutPriorityDefaultHigh;

    NSLayoutConstraint *portraitWidth = [self.cardView.widthAnchor constraintEqualToConstant:335];
    portraitWidth.priority = UILayoutPriorityDefaultHigh;
    self.portraitConstraints = @[
        [self.cardView.widthAnchor constraintLessThanOrEqualToConstant:335],
        portraitWidth,
        portraitCenter,
        [self.nameField.topAnchor constraintEqualToAnchor:titleLabel.bottomAnchor constant:30],
        [self.nameField.leadingAnchor constraintEqualToAnchor:self.cardView.leadingAnchor constant:12],
        [self.nameField.trailingAnchor constraintEqualToAnchor:self.cardView.trailingAnchor constant:-12],
        [cancelButton.topAnchor constraintEqualToAnchor:self.validationLabel.bottomAnchor constant:20],
        [cancelButton.leadingAnchor constraintEqualToAnchor:self.cardView.leadingAnchor constant:20],
        [confirmButton.leadingAnchor constraintEqualToAnchor:cancelButton.trailingAnchor constant:28],
        [confirmButton.trailingAnchor constraintEqualToAnchor:self.cardView.trailingAnchor constant:-20],
        [confirmButton.widthAnchor constraintEqualToAnchor:cancelButton.widthAnchor],
        [confirmButton.centerYAnchor constraintEqualToAnchor:cancelButton.centerYAnchor],
        [cancelButton.bottomAnchor constraintEqualToAnchor:self.cardView.bottomAnchor constant:-24],
    ];

    // Figma 7118:64730: landscape compact 540pt horizontal row [input] [取消 88pt] [确定 88pt].
    NSLayoutConstraint *landscapeWidth = [self.cardView.widthAnchor constraintEqualToConstant:540];
    landscapeWidth.priority = UILayoutPriorityDefaultHigh;
    self.landscapeConstraints = @[
        [self.cardView.widthAnchor constraintLessThanOrEqualToConstant:540],
        landscapeWidth,
        landscapeCenter,
        [self.nameField.topAnchor constraintEqualToAnchor:titleLabel.bottomAnchor constant:16],
        [self.nameField.leadingAnchor constraintEqualToAnchor:self.cardView.leadingAnchor constant:20],
        [cancelButton.leadingAnchor constraintEqualToAnchor:self.nameField.trailingAnchor constant:16],
        [cancelButton.centerYAnchor constraintEqualToAnchor:self.nameField.centerYAnchor],
        [cancelButton.widthAnchor constraintEqualToConstant:88],
        [confirmButton.leadingAnchor constraintEqualToAnchor:cancelButton.trailingAnchor constant:8],
        [confirmButton.trailingAnchor constraintEqualToAnchor:self.cardView.trailingAnchor constant:-20],
        [confirmButton.centerYAnchor constraintEqualToAnchor:self.nameField.centerYAnchor],
        [confirmButton.widthAnchor constraintEqualToConstant:88],
        [self.validationLabel.bottomAnchor constraintEqualToAnchor:self.cardView.bottomAnchor constant:-12],
    ];

    [NSLayoutConstraint activateConstraints:@[
        [self.cardView.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor constant:16],
        [self.cardView.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-16],
        [self.cardView.topAnchor constraintGreaterThanOrEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:12],
        [self.cardView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [visibleArea.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [visibleArea.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor],
        [visibleArea.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [visibleArea.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        aboveKeyboard,

        [titleLabel.topAnchor constraintEqualToAnchor:self.cardView.topAnchor constant:18],
        [titleLabel.leadingAnchor constraintEqualToAnchor:self.cardView.leadingAnchor constant:44],
        [titleLabel.trailingAnchor constraintEqualToAnchor:self.cardView.trailingAnchor constant:-44],
        [titleLabel.heightAnchor constraintEqualToConstant:24],
        [closeButton.centerYAnchor constraintEqualToAnchor:titleLabel.centerYAnchor],
        [closeButton.trailingAnchor constraintEqualToAnchor:self.cardView.trailingAnchor constant:-16],
        [closeButton.widthAnchor constraintEqualToConstant:40],
        [closeButton.heightAnchor constraintEqualToConstant:40],

        [self.nameField.heightAnchor constraintEqualToConstant:43],

        [self.validationLabel.topAnchor constraintEqualToAnchor:self.nameField.bottomAnchor constant:4],
        [self.validationLabel.leadingAnchor constraintEqualToAnchor:self.nameField.leadingAnchor],
        [self.validationLabel.trailingAnchor constraintEqualToAnchor:self.nameField.trailingAnchor],
        self.validationHeight,

        [cancelButton.heightAnchor constraintEqualToConstant:35],
        [confirmButton.heightAnchor constraintEqualToConstant:35],
    ]];
    [self updateOrientationForSize:self.view.bounds.size];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    [self updateOrientationForSize:self.view.bounds.size];
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [self updateOrientationForSize:size];
}

- (void)updateOrientationForSize:(CGSize)size {
    BOOL landscape = size.width > size.height;
    NSArray<NSLayoutConstraint *> *next = landscape ? self.landscapeConstraints : self.portraitConstraints;
    if (!next.count || next.firstObject.active) return;
    [NSLayoutConstraint deactivateConstraints:landscape ? self.portraitConstraints : self.landscapeConstraints];
    [NSLayoutConstraint activateConstraints:next];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self.nameField becomeFirstResponder];
}

- (UIButton *)buttonWithTitle:(NSString *)title
                   background:(UIColor *)background
                   titleColor:(UIColor *)titleColor
                       action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.backgroundColor = background;
    button.layer.cornerRadius = 17.5;
    button.titleLabel.font = [UIFont systemFontOfSize:16];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:titleColor forState:UIControlStateNormal];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [self confirmTapped];
    return NO;
}

- (void)nameChanged {
    if (!self.validationLabel.hidden) {
        self.validationLabel.hidden = YES;
        self.validationHeight.constant = 0;
        self.nameField.layer.borderColor = CalcSheetRenameColor(0xCB, 0xD1, 0xD7).CGColor;
        [UIView animateWithDuration:0.2 animations:^{ [self.view layoutIfNeeded]; }];
    }
}

- (NSString *)trimmedName {
    return [self.nameField.text stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
}

- (BOOL)nameAlreadyExists:(NSString *)candidate {
    for (NSString *existingName in self.existingNames) {
        NSString *existing = [existingName stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        // The current sheet name is in the supplied list; it is not a duplicate of itself.
        if ([existing caseInsensitiveCompare:self.currentName] == NSOrderedSame) {
            continue;
        }
        if ([candidate caseInsensitiveCompare:existing] == NSOrderedSame) {
            return YES;
        }
    }
    return NO;
}

- (void)showValidationError:(NSString *)message {
    self.validationLabel.text = message;
    self.validationLabel.hidden = NO;
    self.validationHeight.constant = 16;
    self.nameField.layer.borderColor = CalcSheetRenameColor(0xD9, 0x30, 0x25).CGColor;
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, message);
    [UIView animateWithDuration:0.2 animations:^{ [self.view layoutIfNeeded]; }];
    // Keep editing active so the user can correct the name without reopening the keyboard.
}

- (void)cancelTapped {
    if (self.finishing) {
        return;
    }
    self.finishing = YES;
    [self.nameField resignFirstResponder];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)confirmTapped {
    if (self.finishing) {
        return;
    }
    NSString *newName = [self trimmedName];
    if (newName.length == 0) {
        [self showValidationError:@"请输入工作表名称"];
        return;
    }
    if (newName.length > 31 || [newName rangeOfCharacterFromSet:
        [NSCharacterSet characterSetWithCharactersInString:@"[]:*?/\\"]].location != NSNotFound
        || [newName hasPrefix:@"'"] || [newName hasSuffix:@"'"]) {
        [self showValidationError:@"名称不能超过31个字符或包含无效字符"];
        return;
    }
    if ([self nameAlreadyExists:newName]) {
        [self showValidationError:@"工作表名称已存在"];
        return;
    }

    self.finishing = YES;
    CalcSheetRenameHandler handler = self.onConfirm;
    [self.nameField resignFirstResponder];
    [self dismissViewControllerAnimated:YES completion:^{
        if (handler) {
            handler(newName);
        }
    }];
}

@end
