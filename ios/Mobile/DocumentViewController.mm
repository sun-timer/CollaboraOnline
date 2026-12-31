// -*- Mode: ObjC; tab-width: 4; indent-tabs-mode: nil; c-basic-offset: 4; fill-column: 100 -*-
/*
 * Copyright the Collabora Online contributors.
 *
 * SPDX-License-Identifier: MPL-2.0
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */

#import "config.h"

#import <cstdio>
#import <cstdlib>
#import <string>
#import <vector>
#import <algorithm>
#import <climits>
#import <comphelper/solarmutex.hxx>
#import <rtl/ustring.hxx>
#include <rtl/ref.hxx>
// Generated UNO headers specialize this trait, while the bundled SDK's
// cppu/unotype.hxx predates its primary declaration. A forward declaration
// also remains valid when building against SDKs that already define it.
namespace cppu::detail { template<typename> struct IsUnoInterfaceType; }
using rtl::OUString;
#import <comphelper/dispatchcommand.hxx>
#import <com/sun/star/beans/PropertyValue.hpp>
#import <com/sun/star/uno/Sequence.hxx>

#import <objc/message.h>
#import <objc/runtime.h>

#import <poll.h>
#import <sys/stat.h>

#import "ios.h"
#import "AppDelegate.h"
#import "FakeSocket.hpp"
#import "COOLWSD.hpp"
#import "Log.hpp"
#import "MobileApp.hpp"
#import "SigUtil.hpp"
#import "Util.hpp"
#import "Clipboard.hpp"
#import "CoolURLSchemeHandler.h"
#import "AI/AIConfigurationStore.h"
#import "AI/AIModelConfigStore.h"
#import "AI/AIService.h"
#import "AI/AISettingsDrawerController.h"
#import "Bridge/NativeBridgeHandler.h"
#import "Toolbar/BottomToolbarController.h"
#import "Toolbar/PreviewFunctionSheetController.h"
#import "Toolbar/CommentListSheetController.h"
#import "Toolbar/DocumentTabsSheetController.h"
#import "Toolbar/CalcSheetTabMenuController.h"
#import "Toolbar/CalcSheetRenameController.h"
#import "DocumentPresentation.h"
#import "DocumentPresentationLaunchOptions.h"
#import "RecentDocumentsStore.h"
#import "Toolbar/TopToolbarController.h"

#import "DocumentViewController.h"
#import "KeyboardAccessory.h"
#import "AI/WriterAIComponents.h"
#import "AI/AiConversationStore.h"
#import "AI/ImpressOutlineOverlayController.h"
#import "AI/ImpressTypesetOverlayController.h"
#import "AI/ImpressTypesetPlan.h"
#include <memory>
#include <atomic>
#include <cppuhelper/implbase.hxx>
#include <com/sun/star/frame/XDispatchResultListener.hpp>
#include <com/sun/star/frame/DispatchResultEvent.hpp>
#include <com/sun/star/uno/Exception.hpp>
#include <com/sun/star/frame/DispatchResultState.hpp>
#import "Settings/AppIcons.h"
#import "Typeset/TypesetService.h"

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <AVFoundation/AVFoundation.h>
#import <Poco/MemoryStream.h>
#import <PhotosUI/PhotosUI.h>

// Keep the native confirmation tied to the core transaction's request ID.
class IOSImpressTypesetResultListener final : public cppu::WeakImplHelper<css::frame::XDispatchResultListener>
{
    OUString expected;
    void (^completion)(BOOL, NSString *);
    std::atomic<bool> finished{false};
public:
    IOSImpressTypesetResultListener(NSString *requestId, void (^callback)(BOOL, NSString *))
        : expected(OUString::fromUtf8(requestId.UTF8String)), completion([callback copy]) {}
    void complete(BOOL success, NSString *message) {
        if (!finished.exchange(true)) completion(success, message);
    }
    void SAL_CALL dispatchFinished(const css::frame::DispatchResultEvent& event) override {
        OUString returned;
        const bool success = event.State == css::frame::DispatchResultState::SUCCESS
            && (event.Result >>= returned) && returned == expected;
        complete(success, success ? nil : @"内核未确认排版成功，请检查文档后重新生成");
    }
    void SAL_CALL disposing(const css::lang::EventObject&) override {
        complete(NO, @"文档会话已关闭");
    }
};

@interface DocumentViewController() <WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, WKScriptMessageHandlerWithReply, UIScrollViewDelegate, UIDocumentPickerDelegate, UIFontPickerViewControllerDelegate, PHPickerViewControllerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate, IOSTopToolbarControllerDelegate, IOSBottomToolbarControllerDelegate, PreviewFunctionSheetControllerDelegate, CommentListSheetControllerDelegate, DocumentTabsSheetControllerDelegate> {
    __weak UIWindow *orientationWindow;
    int closeNotificationPipeForForwardingThread[2];
    NSURL *downloadAsTmpURL;
    NativeBridgeHandler *nativeBridgeHandler;
    WriterAIPanelView *aiPanel;
    WriterAAIResultModal *aiResultModal;
    WriterALanguagePicker *languagePicker;
    NSString *lastSelection;
    NSString *lastTaskType;
    NSString *aiTaskTitle;
    NSString *aiRequestId;
    NSString *translateTargetLang;
    NSString *aiFullText;
    CGFloat keyboardHeight;
    BOOL keyboardVisibleForCanvas;
    BOOL assistantVisible;
    BOOL editorPanelVisible;
    BOOL overlaySheetVisible;
    BOOL keyboardOverlayPanelVisible;
    BOOL assistantChromeHidden;
    BOOL keyboardTransitionActive;
    NSInteger keyboardTransitionDepth;
    AIService *aiService;
    IOSTopToolbarController *topToolbarController;
    IOSBottomToolbarController *bottomToolbarController;
    UIView *bottomToolbarContainer;
    NSLayoutConstraint *webViewTopConstraint;
    NSLayoutConstraint *webViewBottomConstraint;
    NSLayoutConstraint *bottomToolbarBottomConstraint;
    BOOL nativeEditMode;
    NSString *nativeDocumentType;
    AISettingsDrawerController *aiDrawer;
    BOOL isClosing;
    BOOL cancelledWhileOpening;
    BOOL kitConnectionTornDown;
    UIView *documentKeyboardAccessory;
    BOOL documentPickerOpeningDocument;
    BOOL pendingAutoGenerateHandled;
    BOOL autoGenerateChatPromptActive;
    BOOL autoGenerateInsertPending;
    BOOL autoGenerateInserted;
    NSUInteger autoGenerateGeneration;
    int autoGenerateDocumentId;
    int imagePickerDocumentId;
    NSString *impressBackgroundPickerToken;
    int cameraPickerDocumentId;
    int writerCommentInfoDocumentId;
    NSUInteger writerCommentInfoGeneration;
    NSString *writerCommentInfoActiveId;
    BOOL writerCommentInfoActionInFlight;
    NSString *autoGenerateRequestId;
    BOOL documentReady;
    NSUInteger iosUserNameSyncGeneration;
    BOOL documentPageDidAppear;
    AiConversationStore *aiConversationStore;
    ImpressOutlineOverlayController *impressOutlineOverlay;
    ImpressTypesetOverlayController *impressTypesetOverlay;
    dispatch_group_t forwardingThreadGroup;
    BOOL documentUiCloseStarted;
    BOOL replacingDocument;
    int documentOpenGeneration;
    NSNumber *writerCutPasteboardChange;
    int writerCutGeneration;
    int documentOpenStartedGeneration;
    void (^pendingCloseCompletion)(void);
    CGSize lastWebViewLayoutSize;
    int documentCanvasRecoverAttempts;
    BOOL documentCanvasRecoverSucceeded;
    BOOL documentCanvasRecoverInFlight;
    UIView *documentOpeningOverlay;
    UIActivityIndicatorView *documentOpeningIndicator;
    BOOL documentOpeningStateWanted;
    BOOL documentOpeningCanvasMayHide;
    int documentOpeningEpoch;
    NSMutableSet<NSString *> *calcTextFormatRequests;
    NSString *impressTextBoxDiagnosticOperationId;
    NSDate *impressTextBoxDiagnosticExpiry;
    NSString *impressBackgroundDiagnosticOperationId;
    NSDate *impressBackgroundDiagnosticExpiry;
    NSNumber *impressBackgroundDiagnosticPart;
}

- (NSDictionary *)readImpressTypesetContext:(NSError **)error;
- (void)applyImpressTypesetContext:(NSDictionary *)context transform:(NSDictionary *)transform
                       requestId:(NSString *)requestId completion:(void (^)(BOOL, NSString *))completion;
- (void)updateToolbarDocumentTitle;
- (void)insertAutoGeneratedChatPromptForRequestId:(NSString *)requestId generation:(NSUInteger)generation;
- (void)invalidateAutoGenerateChatPrompt;
- (void)updateNativeDocumentTypeForURL:(NSURL *)documentURL;
- (void)installDocumentWebView;
- (void)pinDocumentWebViewToChrome;
- (void)ensureKeyboardFrameObserver;
- (void)installCalcTouchDiagnosticsIntoWebView;
- (void)installImpressTextBoxDiagnosticsIntoWebView;
- (void)openCurrentDocumentWhenKitIdleFromAttempt:(int)attempt;
- (void)replaceDocumentInPlaceAtURL:(NSURL *)url;
- (void)finishReplacingDocumentWithURL:(NSURL *)url;
- (void)showDocumentOpeningState;
- (void)hideDocumentOpeningState;
- (BOOL)isDocumentOpeningStateVisible;
- (void)attachDocumentOpeningOverlay;
- (void)retryDocumentCanvasRecover;
- (void)extractDocumentTextForDocQaWithCompletion:(void (^)(NSString * _Nullable text))completion;
- (void)extractCurrentSelectionWithCompletion:(void (^)(NSString *text))completion;
- (NSString *)extractFullTextViaLokSelection;
- (NSString *)lokClipboardPlainText;
- (NSString *)extractDocumentTextFromFile;
- (NSString * _Nullable)extractWriterTextViaExport;
- (NSString *)extractPresentationTextViaExport;
- (NSString *)textFromStructuredExtract:(NSDictionary *)extracted;
- (UIView *)documentKeyboardAccessory;
- (void)moveDocumentFocusPrevious;
- (void)moveDocumentFocusNext;
- (void)dismissDocumentAccessoryKeyboard;
- (void)attachKeyboardAccessoryToWebContentView;
- (void)injectIOSUserNameIntoWebView:(NSString *)name retryCount:(NSUInteger)retryCount generation:(NSUInteger)generation;
- (void)openWriterCamera;
- (void)showWriterCameraPermissionNotice;
- (void)showWriterCommentInfoFromJSON:(NSString *)json;
- (void)hideWriterCommentInfoClearingWebState;
- (void)runWriterCommentInfoAction:(NSString *)functionName commentId:(NSString *)commentId text:(NSString *)text;

@end

static const void *DocumentKeyboardAccessoryWeakOwnerKey = &DocumentKeyboardAccessoryWeakOwnerKey;
static IMP DocumentOriginalInputAccessoryImplementation = NULL;

@interface DocumentKeyboardAccessoryWeakOwner : NSObject
@property (weak, nonatomic) DocumentViewController *owner;
@end
@implementation DocumentKeyboardAccessoryWeakOwner
@end

static UIView *FindSubviewWithClassName(UIView *view, NSString *className) {
    if ([NSStringFromClass(view.class) isEqualToString:className]) return view;
    for (UIView *child in view.subviews) {
        UIView *match = FindSubviewWithClassName(child, className);
        if (match) return match;
    }
    return nil;
}

// From https://gist.github.com/myell0w/d8dfabde43f8da543f9c
// Must match the notification posted by refreshIOSUserName() in ios/ios.mm.
static NSString *const kCOIOSUserNameDidChangeNotification = @"COIOSUserNameDidChange";

static BOOL isExternalKeyboardAttached()
{
    BOOL externalKeyboardAttached = NO;

    @try {
        NSString *keyboardClassName = [@[@"UI", @"Key", @"boa", @"rd", @"Im", @"pl"] componentsJoinedByString:@""];
        Class c = NSClassFromString(keyboardClassName);
        SEL sharedInstanceSEL = NSSelectorFromString(@"sharedInstance");
        if (c == Nil || ![c respondsToSelector:sharedInstanceSEL]) {
            return NO;
        }

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        id sharedKeyboardInstance = [c performSelector:sharedInstanceSEL];
#pragma clang diagnostic pop

        if (![sharedKeyboardInstance isKindOfClass:NSClassFromString(keyboardClassName)]) {
            return NO;
        }

        NSString *externalKeyboardSelectorName = [@[@"is", @"InH", @"ardw", @"areK", @"eyb", @"oard", @"Mode"] componentsJoinedByString:@""];
        SEL externalKeyboardSEL = NSSelectorFromString(externalKeyboardSelectorName);
        if (![sharedKeyboardInstance respondsToSelector:externalKeyboardSEL]) {
            return NO;
        }

        externalKeyboardAttached = ((BOOL ( *)(id, SEL))objc_msgSend)(sharedKeyboardInstance, externalKeyboardSEL);
    } @catch(__unused NSException *ex) {
        externalKeyboardAttached = NO;
    }

    return externalKeyboardAttached;
}

@implementation DocumentViewController

// 产品锁定：用户于 2026-10-22 确认键盘栏必须是单个全宽白色胶囊，左侧灰色上下箭头、
// 右侧黑色勾号；箭头继续发送 Shift+Tab/Tab，勾号收起键盘。除修复可复现的 bug 外，
// 禁止因风格偏好改成系统分组按钮、玻璃效果或蓝色按钮。
- (UIView *)documentKeyboardAccessory {
    if (assistantChromeHidden) return nil;
    if (documentKeyboardAccessory) return documentKeyboardAccessory;
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, UIScreen.mainScreen.bounds.size.width, 64)];
    bar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    bar.backgroundColor = UIColor.clearColor;
    bar.opaque = NO;

    UIView *capsule = [[UIView alloc] initWithFrame:CGRectZero];
    capsule.translatesAutoresizingMaskIntoConstraints = NO;
    capsule.backgroundColor = UIColor.whiteColor;
    capsule.layer.cornerRadius = 24.0;
    capsule.layer.borderWidth = 1.0;
    capsule.layer.borderColor = [UIColor colorWithWhite:0.0 alpha:0.08].CGColor;
    capsule.layer.shadowColor = UIColor.blackColor.CGColor;
    capsule.layer.shadowOpacity = 0.08;
    capsule.layer.shadowRadius = 8.0;
    capsule.layer.shadowOffset = CGSizeMake(0, 2);
    [bar addSubview:capsule];

    UIButton *previous = [UIButton buttonWithType:UIButtonTypeCustom];
    previous.translatesAutoresizingMaskIntoConstraints = NO;
    UIImageSymbolConfiguration *chevronConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:20.0 weight:UIImageSymbolWeightRegular];
    [previous setImage:[[UIImage systemImageNamed:@"chevron.up"] imageWithConfiguration:chevronConfiguration] forState:UIControlStateNormal];
    previous.tintColor = [UIColor colorWithWhite:0.42 alpha:1.0];
    [previous addTarget:self action:@selector(moveDocumentFocusPrevious) forControlEvents:UIControlEventTouchUpInside];
    previous.accessibilityIdentifier = @"document.keyboard.previous";
    previous.accessibilityLabel = @"上一个输入框";
    UIButton *next = [UIButton buttonWithType:UIButtonTypeCustom];
    next.translatesAutoresizingMaskIntoConstraints = NO;
    [next setImage:[[UIImage systemImageNamed:@"chevron.down"] imageWithConfiguration:chevronConfiguration] forState:UIControlStateNormal];
    next.tintColor = [UIColor colorWithWhite:0.42 alpha:1.0];
    [next addTarget:self action:@selector(moveDocumentFocusNext) forControlEvents:UIControlEventTouchUpInside];
    next.accessibilityIdentifier = @"document.keyboard.next";
    next.accessibilityLabel = @"下一个输入框";
    UIButton *done = [UIButton buttonWithType:UIButtonTypeCustom];
    done.translatesAutoresizingMaskIntoConstraints = NO;
    UIImageSymbolConfiguration *checkConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:22.0 weight:UIImageSymbolWeightRegular];
    [done setImage:[[UIImage systemImageNamed:@"checkmark"] imageWithConfiguration:checkConfiguration] forState:UIControlStateNormal];
    done.tintColor = UIColor.blackColor;
    [done addTarget:self action:@selector(dismissDocumentAccessoryKeyboard) forControlEvents:UIControlEventTouchUpInside];
    done.accessibilityIdentifier = @"document.keyboard.dismiss";
    done.accessibilityLabel = @"收起键盘";
    [capsule addSubview:previous];
    [capsule addSubview:next];
    [capsule addSubview:done];
    [NSLayoutConstraint activateConstraints:@[
        [capsule.topAnchor constraintEqualToAnchor:bar.topAnchor constant:8.0],
        [capsule.bottomAnchor constraintEqualToAnchor:bar.bottomAnchor constant:-8.0],
        [capsule.leadingAnchor constraintEqualToAnchor:bar.safeAreaLayoutGuide.leadingAnchor constant:16.0],
        [capsule.trailingAnchor constraintEqualToAnchor:bar.safeAreaLayoutGuide.trailingAnchor constant:-16.0],
        [previous.leadingAnchor constraintEqualToAnchor:capsule.leadingAnchor constant:12.0],
        [previous.centerYAnchor constraintEqualToAnchor:capsule.centerYAnchor],
        [previous.widthAnchor constraintEqualToConstant:44.0],
        [previous.heightAnchor constraintEqualToConstant:44.0],
        [next.leadingAnchor constraintEqualToAnchor:previous.trailingAnchor constant:12.0],
        [next.centerYAnchor constraintEqualToAnchor:capsule.centerYAnchor],
        [next.widthAnchor constraintEqualToConstant:44.0],
        [next.heightAnchor constraintEqualToConstant:44.0],
        [done.trailingAnchor constraintEqualToAnchor:capsule.trailingAnchor constant:-8.0],
        [done.centerYAnchor constraintEqualToAnchor:capsule.centerYAnchor],
        [done.widthAnchor constraintEqualToConstant:44.0],
        [done.heightAnchor constraintEqualToConstant:44.0],
    ]];
    documentKeyboardAccessory = bar;
    return bar;
}

- (void)postDocumentTabWithShift:(BOOL)shift {
    if (!self.webView) return;
    // UNOKey.TAB is 0x0502; SHIFT is UNO modifier 0x1000. Route both the
    // press and release through the same document key path as a hardware key.
    NSInteger keyCode = 0x0502 | (shift ? 0x1000 : 0);
    NSString *script = [NSString stringWithFormat:
        @"(function(){var l=window.app&&window.app.map&&window.app.map._docLayer;"
         "if(!l||!l.postKeyboardEvent)return false;"
         "l.postKeyboardEvent('input',0,%ld);l.postKeyboardEvent('up',0,%ld);return true;})()",
        (long)keyCode, (long)keyCode];
    [self.webView evaluateJavaScript:script completionHandler:nil];
}

- (void)moveDocumentFocusPrevious { [self postDocumentTabWithShift:YES]; }
- (void)moveDocumentFocusNext { [self postDocumentTabWithShift:NO]; }
- (void)dismissDocumentAccessoryKeyboard {
    [self.webView endEditing:YES];
    [self.view endEditing:YES];
}
- (void)attachKeyboardAccessoryToWebContentView {
    UIView *contentView = self.webView ? FindSubviewWithClassName(self.webView, @"WKContentView") : nil;
    if (!contentView) return;
    DocumentKeyboardAccessoryWeakOwner *weakOwner = objc_getAssociatedObject(contentView, DocumentKeyboardAccessoryWeakOwnerKey);
    if (weakOwner.owner == self) return;
    if (!weakOwner) weakOwner = [DocumentKeyboardAccessoryWeakOwner new];
    weakOwner.owner = self;
    objc_setAssociatedObject(contentView, DocumentKeyboardAccessoryWeakOwnerKey, weakOwner, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (contentView.isFirstResponder) [contentView reloadInputViews];
}

static const int kDocumentOpenKitIdleAttempts = 60;
static const int kDocumentOpenKitIdleIntervalMs = 50;

- (void)viewDidLoad {
    [super viewDidLoad];

    closeNotificationPipeForForwardingThread[0] = -1;
    closeNotificationPipeForForwardingThread[1] = -1;
    isClosing = NO;
    kitConnectionTornDown = NO;
    forwardingThreadGroup = dispatch_group_create();
    documentUiCloseStarted = NO;
    replacingDocument = NO;
    documentOpenGeneration = 0;
    documentOpenStartedGeneration = -1;
    pendingCloseCompletion = nil;
    lastWebViewLayoutSize = CGSizeZero;
    documentCanvasRecoverAttempts = 0;
    documentCanvasRecoverSucceeded = NO;
    documentCanvasRecoverInFlight = NO;
    documentReady = NO;
    documentPageDidAppear = NO;

    self.view.backgroundColor = UIColor.whiteColor;
    [self installDocumentWebView];

    UIView *topToolbarContainer = [[UIView alloc] init];
    topToolbarContainer.translatesAutoresizingMaskIntoConstraints = NO;
    topToolbarContainer.backgroundColor = [UIColor colorWithRed:242.0 / 255.0
                                                          green:242.0 / 255.0
                                                           blue:242.0 / 255.0
                                                          alpha:1.0];
    [self.view addSubview:topToolbarContainer];
    UIView *statusBarBackground = [[UIView alloc] init];
    statusBarBackground.translatesAutoresizingMaskIntoConstraints = NO;
    statusBarBackground.userInteractionEnabled = NO;
    statusBarBackground.backgroundColor = topToolbarContainer.backgroundColor;
    [self.view insertSubview:statusBarBackground belowSubview:topToolbarContainer];
    [NSLayoutConstraint activateConstraints:@[
        [statusBarBackground.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [statusBarBackground.bottomAnchor constraintEqualToAnchor:topToolbarContainer.topAnchor],
        [statusBarBackground.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [statusBarBackground.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
    ]];

    bottomToolbarContainer = [[UIView alloc] init];
    bottomToolbarContainer.translatesAutoresizingMaskIntoConstraints = NO;
    bottomToolbarContainer.backgroundColor = UIColor.whiteColor;
    [self.view addSubview:bottomToolbarContainer];

    nativeEditMode = NO;
    topToolbarController = [[IOSTopToolbarController alloc] initWithDelegate:self];
    bottomToolbarController = [[IOSBottomToolbarController alloc] initWithDelegate:self];
    [self updateNativeDocumentTypeForURL:self.document.fileURL];
    [self updateToolbarDocumentTitle];
    [self showDocumentOpeningState];
    [self refreshOpenDocumentCount];
    [topToolbarContainer addSubview:topToolbarController.view];
    [bottomToolbarContainer addSubview:bottomToolbarController.view];

    [NSLayoutConstraint activateConstraints:@[
        [topToolbarContainer.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [topToolbarContainer.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [topToolbarContainer.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [topToolbarContainer.heightAnchor constraintEqualToConstant:56.0],
        [topToolbarController.view.topAnchor constraintEqualToAnchor:topToolbarContainer.topAnchor],
        [topToolbarController.view.leadingAnchor constraintEqualToAnchor:topToolbarContainer.leadingAnchor],
        [topToolbarController.view.trailingAnchor constraintEqualToAnchor:topToolbarContainer.trailingAnchor],
        [topToolbarController.view.bottomAnchor constraintEqualToAnchor:topToolbarContainer.bottomAnchor],
        [bottomToolbarContainer.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [bottomToolbarContainer.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [bottomToolbarController.view.topAnchor constraintEqualToAnchor:bottomToolbarContainer.topAnchor],
        [bottomToolbarController.view.leadingAnchor constraintEqualToAnchor:bottomToolbarContainer.leadingAnchor],
        [bottomToolbarController.view.trailingAnchor constraintEqualToAnchor:bottomToolbarContainer.trailingAnchor],
        [bottomToolbarController.view.bottomAnchor constraintEqualToAnchor:bottomToolbarContainer.bottomAnchor],
    ]];
    self.view.keyboardLayoutGuide.usesBottomSafeArea = YES;
    self.view.keyboardLayoutGuide.followsUndockedKeyboard = NO;
    bottomToolbarBottomConstraint = [bottomToolbarContainer.bottomAnchor
        constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor];
    bottomToolbarBottomConstraint.active = YES;
    [bottomToolbarContainer.heightAnchor constraintEqualToConstant:bottomToolbarController.preferredHeight].active = YES;

    [self ensureKeyboardFrameObserver];
    // Posted by refreshIOSUserName() (ios.mm) after the Settings nickname is saved.
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(iosUserNameDidChange:)
                                                 name:kCOIOSUserNameDidChangeNotification
                                               object:nil];

    Class webBrowserClass = NSClassFromString(@"WKContentView");

    // Keep this WebKit override: WKContentView's own accessory is suppressed so
    // the document can provide its navigation/dismiss controls. Native UITextField
    // and UITextView accessories remain owned by KeyboardAccessory.
    Method accessoryMethod = class_getInstanceMethod(webBrowserClass, @selector(inputAccessoryView));
    static bool accessorySwizzled = false;
    if (!accessorySwizzled && accessoryMethod != nil) {
        accessorySwizzled = true;
        DocumentOriginalInputAccessoryImplementation = method_getImplementation(accessoryMethod);
        IMP newImp = imp_implementationWithBlock(^id(id _s) {
            DocumentKeyboardAccessoryWeakOwner *weakOwner = objc_getAssociatedObject(_s, DocumentKeyboardAccessoryWeakOwnerKey);
            DocumentViewController *owner = weakOwner.owner;
            if (owner) return [owner documentKeyboardAccessory];
            return DocumentOriginalInputAccessoryImplementation
                ? ((id (*)(id, SEL))DocumentOriginalInputAccessoryImplementation)(_s, @selector(inputAccessoryView))
                : nil;
        });
        method_setImplementation(accessoryMethod, newImp);
    }

    // Hack to make the on-screen keyboard pop up when JavaScript focuses the
    // textarea during native edit mode.
    // From https://stackoverflow.com/questions/32449870/programmatically-focus-on-a-form-in-a-webview-wkwebview/32845699
    static bool doneThisAlready = false;
    if (!doneThisAlready) {
        const char * methodSignature;
        doneThisAlready = true;

        if ([[NSProcessInfo processInfo] isOperatingSystemAtLeastVersion: (NSOperatingSystemVersion){13, 0, 0}]) {
            methodSignature = "_elementDidFocus:userIsInteracting:blurPreviousNode:activityStateChanges:userObject:";
        } else {
            methodSignature = "_elementDidFocus:userIsInteracting:blurPreviousNode:changingActivityState:userObject:";
        }

        // userIsInteracting TRUE lets an explicit edit-mode focus() raise the keyboard.
        // Reading mode never focuses the clipboard field, so this does not pop it on open.
        SEL selector = sel_getUid(methodSignature);
        Method focusMethod = class_getInstanceMethod(webBrowserClass, selector);
        if (focusMethod != nil) {
            IMP original = method_getImplementation(focusMethod);
            IMP override = imp_implementationWithBlock(^void(id me, void* arg0, BOOL arg1, BOOL arg2, BOOL arg3, id arg4) {
                    ((void (*)(id, SEL, void*, BOOL, BOOL, BOOL, id))original)(me, selector, arg0, TRUE, arg2, arg3, arg4);
                });
            method_setImplementation(focusMethod, override);
        }
    }

    [self pinDocumentWebViewToChrome];
    aiDrawer = [AISettingsDrawerController attachToHost:self];
    [aiDrawer requireFailureOfScrollViewGestures:self.webView.scrollView];

    // Local AI requests use the ObjC AIService with per-request emit (see
    // launchAIRequestWithTaskType:); no global event emitter needed.
}

#pragma mark - Ticket 07: AI panel, result modal, language picker

- (void)dismissAIPanel
{
    [aiPanel dismiss];
    aiPanel = nil;
}

- (void)aiTileTapped:(NSString *)taskType
{
    [self dismissAIPanel];
    NSString *title = @"AI 处理中";
    if ([taskType isEqualToString:@"summarize"]) {
        title = @"总结大纲";
    } else if ([taskType isEqualToString:@"continue_write"]) {
        title = @"AI 续写";
    } else if ([taskType isEqualToString:@"polish"]) {
        title = @"文案润色";
    } else if ([taskType isEqualToString:@"translate"]) {
        title = @"翻译";
    }
    [self startAIRequestWithTaskType:taskType title:title];
}

- (void)startAIRequestWithTaskType:(NSString *)taskType title:(NSString *)title
{
    if ([taskType isEqualToString:@"translate"]) {
        [self showLanguagePickerForTranslateWithTitle:title];
        return;
    }
    [self launchAIRequestWithTaskType:taskType title:title];
}

- (void)startTranslateRequestWithTitle:(NSString *)title
{
    [self launchAIRequestWithTaskType:@"translate" title:title];
}

- (void)launchAIRequestWithTaskType:(NSString *)taskType title:(NSString *)title
{
    [self invalidateAutoGenerateChatPrompt];
    aiTaskTitle = title;
    lastTaskType = taskType;
    aiRequestId = [[NSUUID UUID] UUIDString];
    aiFullText = @"";

    [self dismissAIPanel];
    __weak DocumentViewController *weakSelf = self;
    aiResultModal = [[WriterAAIResultModal alloc] initWithTitle:title
        onClose:^{
            DocumentViewController *strongSelf = weakSelf;
            [strongSelf cancelAIGeneration];
            [strongSelf dismissAIResultModal];
        }
        onStop:^{
            DocumentViewController *strongSelf = weakSelf;
            [strongSelf cancelAIGeneration];
            if (strongSelf->aiResultModal) {
                [strongSelf->aiResultModal setReadyWithFullText:strongSelf->aiFullText ?: @""];
            }
        }
        onRetry:^{
            DocumentViewController *strongSelf = weakSelf;
            [strongSelf retryAIGeneration];
        }
        onInsert:^{
            DocumentViewController *strongSelf = weakSelf;
            [strongSelf insertAIText];
        }
        onCopy:^{
            DocumentViewController *strongSelf = weakSelf;
            [strongSelf copyAIText];
        }];
    [aiResultModal showIn:self.view];

    NSMutableDictionary *payload = [@{
        @"taskType": taskType,
        @"selection": lastSelection ?: @"",
        @"modelMode": @"cloud",
    } mutableCopy];
    if ([taskType isEqualToString:@"translate"] && translateTargetLang.length > 0) {
        payload[@"context"] = @{@"targetLang": translateTargetLang};
    }
    __weak DocumentViewController *aiWeakSelf = self;
    [self->aiService startRequest:payload
                       requestId:aiRequestId
              documentSessionId:@"ai-panel-local"
                           emit:^(NSString *type, NSString *reqId, NSString *dsid, NSDictionary *eventPayload) {
        DocumentViewController *strongSelf = aiWeakSelf;
        if (strongSelf) {
            [strongSelf aiEventReceived:type requestId:reqId payload:eventPayload];
        }
    }];
}

- (void)aiEventReceived:(NSString *)type requestId:(NSString *)reqId payload:(NSDictionary *)payload
{
    if (!aiResultModal || ![reqId isEqualToString:aiRequestId]) {
        return;
    }
    if (autoGenerateChatPromptActive && autoGenerateInsertPending) {
        return;
    }
    if ([type isEqualToString:@"ai.stream"]) {
        NSString *delta = payload[@"delta"];
        if ([delta isKindOfClass:[NSString class]]) {
            aiFullText = [aiFullText stringByAppendingString:delta];
            [aiResultModal setStreamingText:aiFullText];
        }
    } else if ([type isEqualToString:@"ai.done"]) {
        id fullText = payload[@"fullText"];
        aiFullText = [fullText isKindOfClass:[NSString class]] ? fullText : @"";
        if (autoGenerateChatPromptActive) {
            NSString *trimmedText = [aiFullText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (trimmedText.length == 0) {
                [aiResultModal setErrorWithMessage:@"AI 未返回可插入的内容，请重试"];
            } else {
                [aiResultModal setInsertingText:aiFullText];
                [self insertAutoGeneratedChatPromptForRequestId:reqId generation:autoGenerateGeneration];
            }
        } else {
            [aiResultModal setReadyWithFullText:aiFullText];
        }
    } else if ([type isEqualToString:@"ai.error"]) {
        NSString *message = [payload[@"message"] isKindOfClass:[NSString class]]
                                ? payload[@"message"]
                                : @"AI 请求失败";
        [aiResultModal setErrorWithMessage:message];
    }
}

- (void)insertAutoGeneratedChatPromptForRequestId:(NSString *)requestId generation:(NSUInteger)generation
{
    if (!autoGenerateChatPromptActive || autoGenerateInsertPending || autoGenerateInserted
        || aiFullText.length == 0 || isClosing || generation != autoGenerateGeneration
        || ![requestId isEqualToString:autoGenerateRequestId] || ![requestId isEqualToString:aiRequestId]
        || !self.document || self.document->appDocId != autoGenerateDocumentId) {
        return;
    }
    autoGenerateInsertPending = YES;
    WKWebView *expectedWebView = self.webView;
    int expectedDocumentId = autoGenerateDocumentId;
    NSMutableString *escaped = [aiFullText mutableCopy];
    [escaped replaceOccurrencesOfString:@"&" withString:@"&amp;" options:0 range:NSMakeRange(0, escaped.length)];
    [escaped replaceOccurrencesOfString:@"<" withString:@"&lt;" options:0 range:NSMakeRange(0, escaped.length)];
    [escaped replaceOccurrencesOfString:@">" withString:@"&gt;" options:0 range:NSMakeRange(0, escaped.length)];
    [escaped replaceOccurrencesOfString:@"\n" withString:@"<br>" options:0 range:NSMakeRange(0, escaped.length)];
    NSString *html = [NSString stringWithFormat:@"<p>%@</p>", escaped];
    __weak DocumentViewController *weakSelf = self;
    [expectedWebView evaluateJavaScript:@"(function(){var id=window.app&&app.map&&app.map._docLayer?app.map._docLayer._viewId:null;return Number.isInteger(id)?id:-1;})();"
                    completionHandler:^(id result, NSError *error) {
        DocumentViewController *strongSelf = weakSelf;
        if (!strongSelf || !strongSelf->autoGenerateChatPromptActive || strongSelf->isClosing
            || generation != strongSelf->autoGenerateGeneration
            || ![requestId isEqualToString:strongSelf->autoGenerateRequestId]
            || ![requestId isEqualToString:strongSelf->aiRequestId]
            || strongSelf.webView != expectedWebView || !strongSelf.document
            || strongSelf.document->appDocId != expectedDocumentId) return;
        NSInteger viewId = [result respondsToSelector:@selector(integerValue)] ? [result integerValue] : -1;
        // viewId stays -1 when the web layer cannot resolve `_viewId`; the
        // inserter then resolves the active view itself instead of failing.
        if (error || !strongSelf->nativeBridgeHandler.documentTextInserter) {
            strongSelf->autoGenerateInsertPending = NO;
            [strongSelf->aiResultModal setErrorWithMessage:@"无法定位文档插入位置，请重试"];
            return;
        }
        strongSelf->nativeBridgeHandler.documentTextInserter(html, viewId, @"insertAtEnd", ^(BOOL inserted, NSString *message) {
            DocumentViewController *completionSelf = weakSelf;
            if (!completionSelf) return;
            if (completionSelf->isClosing || !completionSelf->autoGenerateChatPromptActive
                || generation != completionSelf->autoGenerateGeneration
                || ![requestId isEqualToString:completionSelf->autoGenerateRequestId]
                || ![requestId isEqualToString:completionSelf->aiRequestId]
                || completionSelf.webView != expectedWebView || !completionSelf.document
                || completionSelf.document->appDocId != expectedDocumentId) return;
            completionSelf->autoGenerateInsertPending = NO;
            if (inserted) {
                completionSelf->autoGenerateInserted = YES;
                completionSelf->autoGenerateChatPromptActive = NO;
                if (completionSelf.document->fakeClientFd >= 0) {
                    const char *saveMessage = "save dontTerminateEdit=1 dontSaveIfUnmodified=1";
                    fakeSocketWriteQueue(completionSelf.document->fakeClientFd, saveMessage, strlen(saveMessage));
                }
                [completionSelf dismissAIResultModal];
            } else {
                [completionSelf->aiResultModal setErrorWithMessage:message ?: @"插入失败，请重试"];
            }
        });
    }];
}

- (void)invalidateAutoGenerateChatPrompt
{
    if (!autoGenerateChatPromptActive) return;
    autoGenerateChatPromptActive = NO;
    autoGenerateInsertPending = NO;
    autoGenerateInserted = NO;
    ++autoGenerateGeneration;
    autoGenerateRequestId = nil;
    [self cancelAIGeneration];
    [self dismissAIResultModal];
}

- (void)cancelAIGeneration
{
    if (aiRequestId) {
        [self->aiService cancelRequest:aiRequestId documentSessionId:@"ai-panel-local"];
    }
}

- (void)retryAIGeneration
{
    [self dismissAIResultModal];
    if (lastTaskType) {
        [self startAIRequestWithTaskType:lastTaskType title:aiTaskTitle ?: @"AI 处理中"];
    }
}

- (void)insertAIText
{
    if (aiFullText.length > 0) {
        UIPasteboard.generalPasteboard.string = aiFullText;
    }
    [self execScript:@"if(window.app&&app.map&&app.map._clip){app.map._clip._execCopyCutPaste('paste');}"];
    [self dismissAIResultModal];
}

- (void)copyAIText
{
    if (aiFullText.length > 0) {
        UIPasteboard.generalPasteboard.string = aiFullText;
    }
}

- (void)dismissAIResultModal
{
    WriterAAIResultModal *modal = aiResultModal;
    aiResultModal = nil;
    [modal dismiss];
}

- (void)maybeAutoGenerateAiContentAfterLoad
{
    if (isClosing || !documentReady || !documentPageDidAppear
        || pendingAutoGenerateHandled || self.launchOptions == nil) {
        return;
    }
    BOOL wantsAuto = self.launchOptions.autoOpenImpressOutline
        || self.launchOptions.autoGenerateAiContent;
    if (!wantsAuto) {
        return;
    }
    if (self.launchOptions.autoOpenImpressOutline) {
        pendingAutoGenerateHandled = YES;
        DocumentPresentationLaunchOptions *opts = self.launchOptions;
        self.launchOptions = nil;
        NSString *prefill = opts.autoAiPrompt.length > 0 ? opts.autoAiPrompt : @"";
        [impressOutlineOverlay showWithPrefill:prefill];
        return;
    }
    if (!self.launchOptions.autoGenerateAiContent) {
        return;
    }
    pendingAutoGenerateHandled = YES;
    DocumentPresentationLaunchOptions *opts = self.launchOptions;
    self.launchOptions = nil;

    if (opts.autoGenerateImpress) {
        [impressOutlineOverlay startCreationWithInput:opts.autoUserDescription ?: @""
                                              options:opts.impressCreationOptions ?: @{}];
        return;
    }
    if (opts.autoIsCalcNewTable) {
        [self startAutoGenerateCalcNewTable:opts.autoUserDescription ?: @""];
        return;
    }
    NSString *prompt = opts.autoAiPrompt.length > 0
        ? opts.autoAiPrompt
        : @"请先生成文档大纲（章节标题），再基于大纲输出完整正文，风格专业、结构清晰。";
    [self startAutoGenerateChatPrompt:prompt title:@"AI 生成内容"];
}

- (void)startAutoGenerateCalcNewTable:(NSString *)userDescription
{
    [self invalidateAutoGenerateChatPrompt];
    aiTaskTitle = @"生成表格";
    lastTaskType = @"calc_new_table";
    aiRequestId = [[NSUUID UUID] UUIDString];
    aiFullText = @"";
    [self dismissAIPanel];
    __weak DocumentViewController *weakSelf = self;
    aiResultModal = [[WriterAAIResultModal alloc] initWithTitle:aiTaskTitle
        onClose:^{
            DocumentViewController *strongSelf = weakSelf;
            [strongSelf cancelAIGeneration];
            [strongSelf dismissAIResultModal];
        }
        onStop:^{
            DocumentViewController *strongSelf = weakSelf;
            [strongSelf cancelAIGeneration];
            if (strongSelf->aiResultModal) {
                [strongSelf->aiResultModal setReadyWithFullText:strongSelf->aiFullText ?: @""];
            }
        }
        onRetry:^{
            DocumentViewController *strongSelf = weakSelf;
            [strongSelf retryAIGeneration];
        }
        onInsert:^{
            DocumentViewController *strongSelf = weakSelf;
            [strongSelf insertAIText];
        }
        onCopy:^{
            DocumentViewController *strongSelf = weakSelf;
            [strongSelf copyAIText];
        }];
    [aiResultModal showIn:self.view];
    NSDictionary *payload = @{
        @"taskType": @"calc_new_table",
        @"selection": userDescription,
        @"modelMode": @"cloud",
    };
    __weak DocumentViewController *aiWeakSelf = self;
    [self->aiService startRequest:payload
                       requestId:aiRequestId
              documentSessionId:@"ai-panel-local"
                           emit:^(NSString *type, NSString *reqId, NSString *dsid, NSDictionary *eventPayload) {
        DocumentViewController *strongSelf = aiWeakSelf;
        if (strongSelf) {
            [strongSelf aiEventReceived:type requestId:reqId payload:eventPayload];
        }
    }];
}

- (void)startAutoGenerateChatPrompt:(NSString *)prompt title:(NSString *)title
{
    [self invalidateAutoGenerateChatPrompt];
    ++autoGenerateGeneration;
    autoGenerateChatPromptActive = YES;
    autoGenerateInsertPending = NO;
    autoGenerateInserted = NO;
    aiTaskTitle = title;
    lastTaskType = @"chat";
    aiRequestId = [[NSUUID UUID] UUIDString];
    autoGenerateRequestId = aiRequestId;
    autoGenerateDocumentId = self.document ? self.document->appDocId : -1;
    NSString *requestId = aiRequestId;
    NSUInteger generation = autoGenerateGeneration;
    aiFullText = @"";
    [self dismissAIPanel];
    [self sendToolbarJavaScript:@"if(window.__coolWriterAiPanel){window.__coolWriterAiPanel.close();}"];
    __weak DocumentViewController *weakSelf = self;
    aiResultModal = [[WriterAAIResultModal alloc] initWithTitle:title
        onClose:^{
            DocumentViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            if (generation != strongSelf->autoGenerateGeneration
                || ![requestId isEqualToString:strongSelf->autoGenerateRequestId]) return;
            if (strongSelf->autoGenerateChatPromptActive) {
                strongSelf->autoGenerateChatPromptActive = NO;
                strongSelf->autoGenerateInsertPending = NO;
                strongSelf->autoGenerateInserted = NO;
                ++strongSelf->autoGenerateGeneration;
                strongSelf->autoGenerateRequestId = nil;
                [strongSelf cancelAIGeneration];
            }
            strongSelf->aiResultModal = nil;
        }
        onStop:^{
            DocumentViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            [strongSelf cancelAIGeneration];
            [strongSelf invalidateAutoGenerateChatPrompt];
        }
        onRetry:^{
            DocumentViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            [strongSelf startAutoGenerateChatPrompt:prompt title:title];
        }
        onInsert:^{
            DocumentViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            if (!strongSelf->autoGenerateChatPromptActive) {
                [strongSelf insertAIText];
            }
        }
        onCopy:^{
            DocumentViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            if (!strongSelf->autoGenerateChatPromptActive && !strongSelf->autoGenerateInsertPending) {
                [strongSelf copyAIText];
            }
        }];
    [aiResultModal showIn:self.view];
    [aiResultModal setStreamingText:@""];
    NSDictionary *payload = @{
        @"taskType": @"chat",
        @"selection": @"",
        @"modelMode": @"cloud",
        @"context": @{ @"prompt": prompt },
    };
    __weak DocumentViewController *aiWeakSelf = self;
    [self->aiService startRequest:payload
                       requestId:aiRequestId
              documentSessionId:@"ai-panel-local"
                           emit:^(NSString *type, NSString *reqId, NSString *dsid, NSDictionary *eventPayload) {
        DocumentViewController *strongSelf = aiWeakSelf;
        if (strongSelf) {
            if (generation == strongSelf->autoGenerateGeneration
                && [reqId isEqualToString:strongSelf->autoGenerateRequestId]
                && strongSelf.document && strongSelf.document->appDocId == strongSelf->autoGenerateDocumentId) {
                [strongSelf aiEventReceived:type requestId:reqId payload:eventPayload];
            }
        }
    }];
}

- (void)showLanguagePickerForTranslateWithTitle:(NSString *)title
{
    [self dismissLanguagePicker];
    __weak DocumentViewController *weakSelf = self;
    languagePicker = [[WriterALanguagePicker alloc] initWithOnSelect:^(NSString *lang) {
        DocumentViewController *strongSelf = weakSelf;
        strongSelf->translateTargetLang = lang;
        [strongSelf dismissLanguagePicker];
        [strongSelf startTranslateRequestWithTitle:title];
    }];
    [languagePicker showIn:self.view];
}

- (void)dismissLanguagePicker
{
    [languagePicker dismiss];
    languagePicker = nil;
}

- (void)execScript:(NSString *)script
{
    [self.webView evaluateJavaScript:script completionHandler:nil];
}

// Only this iOS WebView reports presentation state; shared browser code stays unchanged.
- (void)updateSlideshowOrientation:(BOOL)active {
    UIWindow *window = self.viewIfLoaded.window ?: orientationWindow;
    if (window) orientationWindow = window;
    if ([(AppDelegate *)UIApplication.sharedApplication.delegate orientationPolicyForWindow:window] == MobileOrientationPolicyHome) return;
    [(AppDelegate *)UIApplication.sharedApplication.delegate setSlideshowActive:active forWindow:window];
}

- (void)resyncSlideshowOrientation:(NSNotification *)notification {
    if (notification.object != self.viewIfLoaded.window.windowScene || isClosing) return;
    [self.webView evaluateJavaScript:@"window.__iosSyncSlideshowOrientation && window.__iosSyncSlideshowOrientation(true)"
        completionHandler:nil];
}

- (void)updateAssistantChrome {
    BOOL landscape = self.view.bounds.size.width > self.view.bounds.size.height;
    BOOL overlayKeyboard = keyboardOverlayPanelVisible && landscape;
    // On short landscape screens the 64pt document accessory would cover the comment input.
    BOOL hidden = (assistantVisible || overlaySheetVisible || keyboardOverlayPanelVisible) && landscape;
    // Hide the document actions for every software keyboard. Keep the input
    // accessory independent and give the freed space back to the WebView.
    BOOL hideToolbar = keyboardVisibleForCanvas || hidden || editorPanelVisible;
    bottomToolbarContainer.hidden = hideToolbar;
    // The replacement web sheet supplies its own safe-area padding.
    self.view.keyboardLayoutGuide.usesBottomSafeArea = !(editorPanelVisible || hidden);
    // Landscape comments and AI tasks keep their full panel height behind the keyboard.
    // Other sheets, including chat and search, still end at the keyboard guide.
    id bottomItem = overlayKeyboard ? (id)self.view :
        (hideToolbar ? (id)self.view.keyboardLayoutGuide : bottomToolbarContainer);
    BOOL anchorChanged = self.webView && webViewBottomConstraint && webViewBottomConstraint.secondItem != bottomItem;
    BOOL assistantChanged = hidden != assistantChromeHidden;
    if (!anchorChanged && !assistantChanged) return;
    assistantChromeHidden = hidden;
    if (anchorChanged) {
        webViewBottomConstraint.active = NO;
        NSLayoutYAxisAnchor *bottom = overlayKeyboard ? self.view.bottomAnchor :
            (hideToolbar ? self.view.keyboardLayoutGuide.topAnchor : bottomToolbarContainer.topAnchor);
        webViewBottomConstraint = [self.webView.bottomAnchor constraintEqualToAnchor:bottom];
        webViewBottomConstraint.active = YES;
    }
    UIView *contentView = self.webView ? FindSubviewWithClassName(self.webView, @"WKContentView") : nil;
    if (assistantChanged && contentView.isFirstResponder) [contentView reloadInputViews];
    [self.view setNeedsLayout];
    [self.view layoutIfNeeded];
}

- (void)installDocumentWebView {
    if (self.webView != nil) {
        return;
    }

    WKWebViewConfiguration *configuration = [[WKWebViewConfiguration alloc] init];
    WKUserContentController *userContentController = [[WKUserContentController alloc] init];

    [userContentController addScriptMessageHandler:self name:@"debug"];
    [userContentController addScriptMessageHandler:self name:@"lok"];
    [userContentController addScriptMessageHandler:self name:@"error"];
    [userContentController addScriptMessageHandler:self name:@"editorChrome"];
    NSString *editorChromeScript =
        @"(function(){let previous;function sync(){"
         "const visible=!!document.querySelector('.writer-function-sheet');"
         "const overlay=!!document.querySelector('.writer-find-sheet, .mobile-ai-sheet-root');"
         "const overlayKeyboard=!!document.querySelector('.writer-function-sheet .writer-comment-sheet, .mobile-ai-sheet-root:not(.mobile-ai-assistant-root)');"
         "const quick=document.querySelector('.writer-quick-action-bar');"
         "const active=visible?'功能':(quick&&quick.dataset.toolbarEntry)||'';"
         "const state={panel:visible,overlay:overlay,overlayKeyboard:overlayKeyboard,active:active};"
         "const key=JSON.stringify(state);if(key!==previous){previous=key;"
         "window.webkit.messageHandlers.editorChrome.postMessage(state);}}"
         "new MutationObserver(sync).observe(document.documentElement,{childList:true,subtree:true});"
         "sync();})();";
    [userContentController addUserScript:[[WKUserScript alloc] initWithSource:editorChromeScript
        injectionTime:WKUserScriptInjectionTimeAtDocumentEnd forMainFrameOnly:YES]];
    [userContentController addScriptMessageHandler:self name:@"assistantChrome"];
    NSString *assistantChromeScript =
        @"(function(){let previous;function sync(){"
         "const marker=document.querySelector('.mobile-ai-assistant-clear');"
         "const visible=!!(marker&&marker.closest('.mobile-ai-sheet-root'));"
         "if(visible!==previous){previous=visible;"
         "window.webkit.messageHandlers.assistantChrome.postMessage(visible);}}"
         "new MutationObserver(sync).observe(document.documentElement,{childList:true,subtree:true});"
         "sync();})();";
    [userContentController addUserScript:[[WKUserScript alloc] initWithSource:assistantChromeScript
        injectionTime:WKUserScriptInjectionTimeAtDocumentEnd forMainFrameOnly:YES]];

    if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone) {
        [userContentController addScriptMessageHandler:self name:@"slideshowOrientation"];
        NSString *orientationScript =
            @"(function(){let previous;"
             "function sync(force){"
             "const canvas=document.getElementById('slideshow-canvas');"
             "const frame=document.querySelector('iframe.leaflet-slideshow');"
             "const active=!!((canvas&&canvas.isConnected)||(frame&&frame.isConnected&&frame.getAttribute('src')));"
             "if(force||active!==previous){previous=active;"
             "window.webkit.messageHandlers.slideshowOrientation.postMessage(active);}}"
             "window.__iosSyncSlideshowOrientation=sync;"
             "new MutationObserver(function(){sync(false);}).observe(document.documentElement,"
             "{childList:true,subtree:true,attributes:true,attributeFilter:['src']});"
             "document.addEventListener('fullscreenchange',function(){sync(false);});"
             "document.addEventListener('webkitfullscreenchange',function(){sync(false);});"
             "sync(true);})();";
        [userContentController addUserScript:[[WKUserScript alloc] initWithSource:orientationScript
            injectionTime:WKUserScriptInjectionTimeAtDocumentEnd forMainFrameOnly:YES]];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(resyncSlideshowOrientation:)
            name:UISceneDidActivateNotification object:nil];
    }

    __weak DocumentViewController *weakSelf = self;
    aiService = [[AIService alloc] init];
    nativeBridgeHandler = [[NativeBridgeHandler alloc]
        initWithSessionIdProvider:^NSString * {
            DocumentViewController *strongSelf = weakSelf;
            return strongSelf
                ? [NSString stringWithFormat:@"ios-document-%u", strongSelf.document->appDocId]
                : nil;
        }
        emitter:^(NSDictionary *message) {
            DocumentViewController *strongSelf = weakSelf;
            if (!strongSelf.webView) {
                return;
            }
            NSData *data = [NSJSONSerialization dataWithJSONObject:message options:0 error:nil];
            NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            if (!json) {
                return;
            }
            NSString *script = [NSString stringWithFormat:
                @"if(window.NativeBridge&&typeof window.NativeBridge.onMessage==='function'){window.NativeBridge.onMessage(%@);}",
                json];
            [strongSelf.webView evaluateJavaScript:script completionHandler:nil];
        }
        aiService:aiService];
    impressOutlineOverlay = [[ImpressOutlineOverlayController alloc]
        initWithHostViewController:self
                         aiService:aiService];
    impressTypesetOverlay = [[ImpressTypesetOverlayController alloc] initWithHost:self aiService:aiService
        contextProvider:^NSDictionary *(NSError **error) {
            DocumentViewController *owner = weakSelf;
            return owner ? [owner readImpressTypesetContext:error] : nil;
        } applyHandler:^(NSDictionary *context, NSDictionary *transform, NSString *requestId, void (^completion)(BOOL, NSString *)) {
            DocumentViewController *owner = weakSelf;
            if (!owner) { completion(NO, @"文档已关闭"); return; }
            [owner applyImpressTypesetContext:context transform:transform requestId:requestId completion:completion];
        }];
    nativeBridgeHandler.typesetSnapshotURLProvider = ^NSURL * {
        DocumentViewController *strongSelf = weakSelf;
        if (!strongSelf.document || strongSelf->isClosing) {
            return nil;
        }
        // copyFileURL and the opening backup can both predate recent edits.
        // Export the live model without changing its URL or original format.
        lok::Document *doc = [strongSelf loKitDocumentOrNull];
        if (!doc) return nil;
        NSURL *snapshotURL = [NSURL fileURLWithPath:[NSTemporaryDirectory()
            stringByAppendingPathComponent:[NSString stringWithFormat:@"ai-typeset-current-%@.docx", NSUUID.UUID.UUIDString]]];
        BOOL exported = NO;
        {
            auto *mutex = comphelper::SolarMutex::get();
            if (!mutex) return nil;
            osl::Guard<comphelper::SolarMutex> guard(mutex);
            exported = doc->saveAs(snapshotURL.absoluteString.UTF8String, "docx", nullptr);
        }
        if (!exported) {
            [[NSFileManager defaultManager] removeItemAtURL:snapshotURL error:nil];
            return nil;
        }
        return snapshotURL;
    };
    nativeBridgeHandler.originalDocumentURLProvider = ^NSURL * {
        DocumentViewController *strongSelf = weakSelf;
        return strongSelf.document.fileURL;
    };
    nativeBridgeHandler.reloadDocumentHandler = ^(NSURL *replacementURL) {
        DocumentViewController *strongSelf = weakSelf;
        if (!strongSelf.document || strongSelf->isClosing) {
            return NO;
        }
        CODocument *closingDocument = strongSelf.document;
        NSURL *fileURL = closingDocument.fileURL;
        UIViewController *presenter = strongSelf.presentingViewController;
        if (!presenter || !fileURL || !replacementURL) {
            return NO;
        }
        [strongSelf requestCloseWithCompletion:^{
            // requestCloseWithCompletion waits for UIDocument/LOK teardown and
            // any old save to finish. Only then atomically replace the source.
            // The shared close callback also runs after a failed UIDocument
            // close. Never replace a file while that document can still save.
            if (!(closingDocument.documentState & UIDocumentStateClosed)
                || ![TypesetService copyDocxToOriginalURL:replacementURL originalURL:fileURL]) {
                LOG_ERR("Could not atomically replace typeset document at " << [fileURL.path UTF8String]);
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"排版写入失败"
                    message:@"原文件未被替换，已保留原文档内容。请重试或另存后操作。"
                    preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault
                    handler:^(UIAlertAction *action) {
                        [DocumentPresentation presentDocumentAtURL:fileURL from:presenter];
                    }]];
                [presenter presentViewController:alert animated:YES completion:nil];
                return;
            }
            [DocumentPresentation presentDocumentAtURL:fileURL from:presenter];
        }];
        return YES;
    };
    long long loadDocumentMillis = (long long)([NSDate date].timeIntervalSince1970 * 1000.0);
    aiConversationStore = [[AiConversationStore alloc]
        initWithDocumentCopyURL:self.document ? self.document->copyFileURL : nil
           originalDocumentURL:self.document.fileURL
                     urlToLoad:nil
              loadDocumentMillis:loadDocumentMillis];
    nativeBridgeHandler.conversationStoreProvider = ^AiConversationStore * {
        DocumentViewController *strongSelf = weakSelf;
        return strongSelf ? strongSelf->aiConversationStore : nil;
    };
    nativeBridgeHandler.documentTextExtractor = ^(NativeBridgeDocumentTextCompletion completion) {
        DocumentViewController *strongSelf = weakSelf;
        if (!strongSelf || !completion) {
            if (completion) {
                completion(nil);
            }
            return;
        }
        [strongSelf extractDocumentTextForDocQaWithCompletion:completion];
    };
    nativeBridgeHandler.documentSelectionExtractor = ^(NativeBridgeDocumentTextCompletion completion) {
        DocumentViewController *strongSelf = weakSelf;
        if (!strongSelf || !completion) {
            if (completion) {
                completion(@"");
            }
            return;
        }
        [strongSelf extractCurrentSelectionWithCompletion:completion];
    };
    nativeBridgeHandler.documentTextInserter = ^(NSString *html, NSInteger viewId, NSString *resultMode, NativeBridgeTextInsertCompletion completion) {
        DocumentViewController *strongSelf = weakSelf;
        if (!strongSelf || strongSelf->isClosing) {
            completion(NO, @"文档正在关闭，无法插入内容");
            return;
        }
        // AI 生成可能在阅读模式下触发：先自动切到编辑模式，再插入，
        // 避免“请先进入编辑模式”这类用户无法自助解决的失败。
        if (!strongSelf->nativeEditMode) {
            [strongSelf applyNativeEditMode:YES];
        }
        lok::Document *doc = [strongSelf loKitDocumentOrNull];
        NSData *data = [html dataUsingEncoding:NSUTF8StringEncoding];
        if (!doc || data.length == 0) {
            completion(NO, @"文档未准备好，暂时无法插入");
            return;
        }
        BOOL inserted = NO;
        BOOL undoRose = NO;
        {
            auto *mutex = comphelper::SolarMutex::get();
            if (!mutex) { completion(NO, @"文档未准备好"); return; }
            osl::Guard<comphelper::SolarMutex> guard(mutex);
            // The web layer resolves this from `_docLayer._viewId`, which can
            // stay undefined on the iOS load path whose status messages omit
            // `viewid` (the web side then posts -1). Single-view documents are
            // unambiguous, so fall back to the first view rather than refusing
            // the insertion the user just asked for.
            int targetViewId = static_cast<int>(viewId);
            std::vector<int> viewIds(std::max(1, doc->getViewsCount()));
            BOOL haveViewIds = doc->getViewIds(viewIds.data(), viewIds.size());
            if (haveViewIds) {
                if (std::find(viewIds.begin(), viewIds.end(), targetViewId) == viewIds.end()) {
                    LOG_INF("ai.text.insert: view " << viewId << " unknown, using view "
                            << viewIds.front() << " of " << doc->getViewsCount());
                    targetViewId = viewIds.front();
                }
            } else if (targetViewId < 0) {
                completion(NO, @"文档视图已失效，请重新打开后重试");
                return;
            }
            doc->setView(targetViewId);
            auto dispatchSynchronously = [&](const char *command) -> BOOL {
                css::uno::Sequence<css::beans::PropertyValue> arguments(1);
                arguments[0].Name = "SynchronMode";
                arguments[0].Value <<= true;
                // doc->setView() makes the requested document view active; the
                // active-frame overload dispatches into that view synchronously.
                return comphelper::dispatchCommand(OUString::fromUtf8(command), arguments);
            };
            if ([resultMode isEqualToString:@"insertAtEnd"]) {
                // postUnoCommand is asynchronous; SynchronMode guarantees the
                // caret is at document end before the paste below begins.
                if (!dispatchSynchronously(".uno:GoToEndOfDoc")) {
                    completion(NO, @"无法定位到文档末尾");
                    return;
                }
            } else if ([resultMode isEqualToString:@"appendAfterSelection"]) {
                // Right collapses the active Writer selection to its end before
                // the HTML is pasted. This preserves the selected source text.
                if (!dispatchSynchronously(".uno:GoRight")) {
                    completion(NO, @"无法定位到原文选区末尾");
                    return;
                }
            } else if ([resultMode isEqualToString:@"replaceDocument"]) {
                // Replace the complete Writer body for AI typesetting. This is
                // a selection change followed by one HTML paste undo action.
                if (!dispatchSynchronously(".uno:SelectAll")) {
                    completion(NO, @"无法选择全文进行排版");
                    return;
                }
            }
            auto undoCount = [doc]() -> long {
                char *raw = doc->getCommandValues(".uno:UndoCount");
                if (!raw) return -1;
                long value = std::strtol(raw, nullptr, 10);
                std::free(raw);
                return value;
            };
            long before = undoCount();
            BOOL dispatched = doc->paste("text/html", static_cast<const char *>(data.bytes), data.length);
            long after = undoCount();
            // Success = paste dispatched. The undo count can lag a frame behind
            // (first paste after focus change), so it only drives the undo hint.
            inserted = dispatched;
            undoRose = dispatched && before >= 0 && after > before;
        }
        if (undoRose) [strongSelf->topToolbarController recordUndoableNativeEdit:@"ai_text_insert"];
        // Synchronous on the same main-queue turn as the paste; NativeBridgeHandler
        // emits ai.text.insert.done/error from this completion.
        completion(inserted, inserted ? nil : @"未能插入当前文本框，请选择文本后重试");
    };
    [userContentController addScriptMessageHandler:nativeBridgeHandler name:@"nativeBridge"];
    [userContentController addScriptMessageHandlerWithReply:self contentWorld:[WKContentWorld pageWorld] name:@"clipboard"];
    [userContentController addScriptMessageHandlerWithReply:self contentWorld:[WKContentWorld pageWorld] name:@"aiConfiguration"];

    configuration.userContentController = userContentController;

    CoolURLSchemeHandler * schemeHandler = [[CoolURLSchemeHandler alloc] initWithDocument:self.document];
    [configuration setURLSchemeHandler:schemeHandler forURLScheme:@"cool"];
    self.schemeHandler = (__bridge void*)schemeHandler;

    self.webView = [[WKWebView alloc] initWithFrame:CGRectZero configuration:configuration];
    self.webView.translatesAutoresizingMaskIntoConstraints = NO;
    self.webView.allowsLinkPreview = NO;
    [self attachKeyboardAccessoryToWebContentView];

    // Prevent the WebView from scrolling. Sadly I couldn't figure out how to do it in the JS,
    // so the problem is still there when using Online from Mobile Safari.
    self.webView.scrollView.scrollEnabled = NO;
    self.webView.scrollView.pinchGestureRecognizer.enabled = NO;

    // Reenable debugging from Safari
    // The new WKWebView.inspectable property must be set to YES in order
    // for Safari to connect to a debug version of the iOS app whether the
    // app is running on an iOS device or on macOS.
    if (@available(macOS 13.3, iOS 16.4, tvOS 16.4, *)) {
#if ENABLE_DEBUG == 1
        self.webView.inspectable = YES;
#else
        self.webView.inspectable = NO;
#endif
    }

    // Prevent the user from zooming the WebView by assigning ourselves as the delegate, and
    // stopping any zoom attempt in scrollViewWillBeginZooming: below. (The zooming of the document
    // contents is handled fully in JavaScript, the WebView has no knowledge of that.)
    self.webView.scrollView.delegate = self;

    self.webView.navigationDelegate = self;
    self.webView.UIDelegate = self;
    // First load adds the web view, then the toolbars. A later replace already
    // has chrome on screen, so keep that chrome above the new web view.
    if (topToolbarController != nil && topToolbarController.view.superview != nil) {
        [self.view insertSubview:self.webView atIndex:0];
    } else {
        [self.view addSubview:self.webView];
    }
}

- (void)updateToolbarDocumentTitle {
    NSString *filename = self.document.fileURL.lastPathComponent;
    if (filename.length > 0) {
        NSString *decoded = filename.stringByRemovingPercentEncoding;
        if (decoded.length > 0) {
            filename = decoded;
        }
    }
    NSString *title = [RecentDocumentItem stripExtensionFromFilename:filename ?: @""];
    [topToolbarController setDocumentTitle:title];
}

- (void)updateNativeDocumentTypeForURL:(NSURL *)documentURL {
    NSString *extension = documentURL.pathExtension.lowercaseString;
    if ([extension isEqualToString:@"xls"] || [extension isEqualToString:@"xlsx"]
        || [extension isEqualToString:@"ods"] || [extension isEqualToString:@"csv"]) {
        nativeDocumentType = @"spreadsheet";
    } else if ([extension isEqualToString:@"ppt"] || [extension isEqualToString:@"pptx"]
               || [extension isEqualToString:@"odp"]) {
        nativeDocumentType = @"presentation";
    } else {
        nativeDocumentType = @"text";
    }
    [topToolbarController setDocumentType:nativeDocumentType];
    [bottomToolbarController setDocumentType:nativeDocumentType];
}

- (void)pinDocumentWebViewToChrome {
    if (self.webView == nil || topToolbarController.view.superview == nil
        || bottomToolbarContainer == nil) {
        return;
    }
    UIView *topToolbarContainer = topToolbarController.view.superview;
    if (webViewTopConstraint != nil) {
        webViewTopConstraint.active = NO;
    }
    if (webViewBottomConstraint != nil) {
        webViewBottomConstraint.active = NO;
    }
    webViewTopConstraint = [self.webView.topAnchor constraintEqualToAnchor:topToolbarContainer.bottomAnchor];
    webViewBottomConstraint = [self.webView.bottomAnchor constraintEqualToAnchor:bottomToolbarContainer.topAnchor];
    [NSLayoutConstraint activateConstraints:@[
        [self.webView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.webView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        webViewTopConstraint,
        webViewBottomConstraint,
    ]];
}

- (void)ensureKeyboardFrameObserver {
    [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:UIKeyboardWillChangeFrameNotification
                                                  object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:UIKeyboardWillShowNotification
                                                  object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:UIKeyboardWillHideNotification
                                                  object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyboardWillChangeFrame:)
                                                 name:UIKeyboardWillChangeFrameNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyboardWillShow:)
                                                 name:UIKeyboardWillShowNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyboardWillHide:)
                                                 name:UIKeyboardWillHideNotification
                                               object:nil];
}

- (void)openCurrentDocumentWhenKitIdleFromAttempt:(int)attempt {
    const int generation = documentOpenGeneration;
    if (attempt == 0 && documentOpenStartedGeneration == generation) {
        return;
    }
    if (self.document == nil || self.document->fakeClientFd >= 0 || isClosing || replacingDocument) {
        return;
    }
    if (attempt == 0) {
        documentOpenStartedGeneration = generation;
    }
    // First open: the kit map is empty, so polling cannot help. Wait only
    // while a previous kit document is still allocated (in-place replace).
    if (DocumentData::isAnyDocumentOpen() && attempt < kDocumentOpenKitIdleAttempts) {
        __weak DocumentViewController *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                     (int64_t)(kDocumentOpenKitIdleIntervalMs * NSEC_PER_MSEC)),
                       dispatch_get_main_queue(), ^{
            DocumentViewController *strongSelf = weakSelf;
            if (strongSelf == nil || strongSelf->documentOpenGeneration != generation) {
                return;
            }
            [strongSelf openCurrentDocumentWhenKitIdleFromAttempt:attempt + 1];
        });
        return;
    }

    __weak DocumentViewController *weakSelf = self;
    CODocument *openingDocument = self.document;
    [openingDocument openWithCompletionHandler:^(BOOL success) {
        dispatch_async(dispatch_get_main_queue(), ^{
            DocumentViewController *owner = weakSelf;
            if (success && (!owner || owner->isClosing || owner->documentOpenGeneration != generation))
                [openingDocument closeWithCompletionHandler:nil];
        });
        if (!success) {
            dispatch_async(dispatch_get_main_queue(), ^{
                DocumentViewController *strongSelf = weakSelf;
                if (strongSelf == nil || strongSelf->documentOpenGeneration != generation) {
                    return;
                }
                if (strongSelf->documentOpenStartedGeneration == generation) {
                    strongSelf->documentOpenStartedGeneration = -1;
                }
                strongSelf.launchOptions = nil;
                strongSelf->documentReady = NO;
                [strongSelf hideDocumentOpeningState];
            });
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            DocumentViewController *strongSelf = weakSelf;
            if (strongSelf == nil || strongSelf->isClosing
                || strongSelf->documentOpenGeneration != generation) {
                return;
            }
            [strongSelf updateToolbarDocumentTitle];
        });
    }];
}

- (void)replaceDocumentInPlaceAtURL:(NSURL *)url {
    if (url == nil || self.document == nil || isClosing || replacingDocument) {
        return;
    }
    NSString *nextPath = url.path.stringByStandardizingPath;
    NSString *currentPath = self.document.fileURL.path.stringByStandardizingPath;
    if (nextPath.length > 0 && currentPath.length > 0 && [nextPath isEqualToString:currentPath]) {
        return;
    }

    [url startAccessingSecurityScopedResource];
    RecentDocumentsStore *store = [[RecentDocumentsStore alloc] init];
    [store noteSessionOpenedURL:url];
    [store recordURL:url];
    [self refreshOpenDocumentCount];

    // Drop any kit-idle poll that belongs to the document we are leaving.
    documentOpenGeneration++;
    replacingDocument = YES;
    __weak DocumentViewController *weakSelf = self;
    [self requestCloseWithCompletion:^{
        DocumentViewController *strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        [strongSelf finishReplacingDocumentWithURL:url];
    }];
}

- (void)finishReplacingDocumentWithURL:(NSURL *)url {
    isClosing = NO;
    documentUiCloseStarted = NO;
    kitConnectionTornDown = NO;
    replacingDocument = NO;
    documentReady = NO;
    documentPageDidAppear = NO;
    documentCanvasRecoverAttempts = 0;
    documentCanvasRecoverSucceeded = NO;
    documentCanvasRecoverInFlight = NO;
    lastWebViewLayoutSize = CGSizeZero;
    [self showDocumentOpeningState];
    nativeEditMode = NO;
    if (closeNotificationPipeForForwardingThread[0] >= 0) {
        fakeSocketClose(closeNotificationPipeForForwardingThread[0]);
        closeNotificationPipeForForwardingThread[0] = -1;
    }
    if (closeNotificationPipeForForwardingThread[1] >= 0) {
        fakeSocketClose(closeNotificationPipeForForwardingThread[1]);
        closeNotificationPipeForForwardingThread[1] = -1;
    }
    if (self.document != nil) {
        self.document->fakeClientFd = -1;
        self.document.viewController = nil;
    }

    CODocument *nextDocument = [[CODocument alloc] initWithFileURL:url];
    nextDocument->fakeClientFd = -1;
    nextDocument->readOnly = false;
    nextDocument.viewController = self;
    self.document = nextDocument;

    [topToolbarController setEditMode:NO];
    [bottomToolbarController setEditMode:NO];
    [bottomToolbarController setCompact:NO];
    [self updateToolbarDocumentTitle];
    [self refreshOpenDocumentCount];
    [self updateNativeDocumentTypeForURL:url];

    if (self.webView == nil) {
        [self installDocumentWebView];
        [self pinDocumentWebViewToChrome];
    }
    [self ensureKeyboardFrameObserver];
    if (aiDrawer != nil && self.webView != nil) {
        [aiDrawer requireFailureOfScrollViewGestures:self.webView.scrollView];
    }
    [self openCurrentDocumentWhenKitIdleFromAttempt:0];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    documentPageDidAppear = NO;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];

    // When the user uses the camer to insert a photo, when the camera is displayed, this view is
    // removed. After the photo is taken it is then added back to the hierarchy. Our Document object
    // is still there intact, however, so no need to re-open the document when we re-appear.

    // Check whether the Document object is an already initialised one.
    if (self.document->fakeClientFd >= 0)
        return;

    [self openCurrentDocumentWhenKitIdleFromAttempt:0];
}

- (void)tearDownKitConnectionIfNeeded {
    if (kitConnectionTornDown) {
        return;
    }
    kitConnectionTornDown = YES;

    if (closeNotificationPipeForForwardingThread[0] >= 0) {
        fakeSocketClose(closeNotificationPipeForForwardingThread[0]);
        closeNotificationPipeForForwardingThread[0] = -1;
    } else if (self.document != nil && self.document->fakeClientFd >= 0) {
        // HULLO never ran: no forwarding thread, close the client fd directly.
        fakeSocketClose(self.document->fakeClientFd);
        self.document->fakeClientFd = -1;
    }
}

- (void)removeDocumentCopyIfNeeded {
    if (self.document == nil || self.document->copyFileURL == nil) {
        return;
    }
    if (![[NSFileManager defaultManager] removeItemAtURL:self.document->copyFileURL error:nil]) {
        LOG_SYS("Could not remove copy of document at "
                << [[self.document->copyFileURL path] UTF8String]);
    }
}

- (void)tearDownWebView {
    assistantVisible = NO;
    editorPanelVisible = NO;
    overlaySheetVisible = NO;
    keyboardOverlayPanelVisible = NO;
    [self updateAssistantChrome];
    [(AppDelegate *)UIApplication.sharedApplication.delegate setOrientationPolicy:MobileOrientationPolicyHome forWindow:(self.viewIfLoaded.window ?: orientationWindow)];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:UISceneDidActivateNotification object:nil];
    [self hideWriterCommentInfoClearingWebState];
    if (self.webView == nil) {
        return;
    }
    [self.webView.configuration.userContentController removeScriptMessageHandlerForName:@"debug"];
    [self.webView.configuration.userContentController removeScriptMessageHandlerForName:@"lok"];
    [self.webView.configuration.userContentController removeScriptMessageHandlerForName:@"error"];
    [self.webView.configuration.userContentController removeScriptMessageHandlerForName:@"assistantChrome"];
    [self.webView.configuration.userContentController removeScriptMessageHandlerForName:@"slideshowOrientation"];
    [self.webView.configuration.userContentController removeScriptMessageHandlerForName:@"nativeBridge"];
    [self.webView.configuration.userContentController removeScriptMessageHandlerForName:@"aiConfiguration"];
    nativeBridgeHandler = nil;
    aiService = nil;
    webViewTopConstraint.active = NO;
    webViewBottomConstraint.active = NO;
    webViewTopConstraint = nil;
    webViewBottomConstraint = nil;
    [self.webView removeFromSuperview];
    self.webView = nil;
}

- (void)enqueueCloseCompletion:(void (^)(void))completion {
    if (completion == nil) {
        return;
    }
    void (^previousCompletion)(void) = pendingCloseCompletion;
    pendingCloseCompletion = ^{
        if (previousCompletion != nil) {
            previousCompletion();
        }
        completion();
    };
}

- (void)notifyWebViewAiConversationDocumentReady {
    if (self.webView == nil) {
        return;
    }
    NSString *script =
        @"(function(){try{if(window.MobileAiConversationController&&"
         "typeof MobileAiConversationController.shared==='function'){"
         "MobileAiConversationController.shared().onDocumentOpened();}"
         "}catch(e){}})();";
    [self.webView evaluateJavaScript:script completionHandler:nil];
}

- (void)notifyWebViewAiConversationDocumentClosed {
    if (self.webView == nil) {
        return;
    }
    NSString *script =
        @"(function(){try{if(window.MobileAiConversationController&&"
         "typeof MobileAiConversationController.shared==='function'){"
         "MobileAiConversationController.shared().clearDocumentSession();}"
         "}catch(e){}})();";
    [self.webView evaluateJavaScript:script completionHandler:nil];
}

- (void)finishDocumentUiCloseWithCompletion:(void (^)(void))completion {
    [self enqueueCloseCompletion:completion];
    if (documentUiCloseStarted) {
        return;
    }
    documentUiCloseStarted = YES;

    [self notifyWebViewAiConversationDocumentClosed];
    if (aiConversationStore != nil) {
        [aiConversationStore clearHistoriesForCurrentDocument];
        aiConversationStore = nil;
    }
    [nativeBridgeHandler cancelAllRequests];
    [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:UIKeyboardWillChangeFrameNotification
                                                  object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:UIKeyboardWillShowNotification
                                                  object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:UIKeyboardWillHideNotification
                                                  object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:kCOIOSUserNameDidChangeNotification
                                                  object:nil];
    [self removeDocumentCopyIfNeeded];
    if (cancelledWhileOpening) {
        RecentDocumentsStore *store = [[RecentDocumentsStore alloc] init];
        [store endSession];
        [self dismissViewControllerAnimated:YES completion:^{
            void (^done)(void) = self->pendingCloseCompletion;
            self->pendingCloseCompletion = nil;
            if (done) done();
        }];
    }
    dispatch_group_notify(forwardingThreadGroup, dispatch_get_main_queue(), ^{
        [self.document closeWithCompletionHandler:^(BOOL success) {
            LOG_TRC("close completion handler gets " << (success ? "YES" : "NO"));
            [self tearDownWebView];
            if (self->cancelledWhileOpening) return;
            if (self->replacingDocument) {
                void (^closeCompletion)(void) = self->pendingCloseCompletion;
                self->pendingCloseCompletion = nil;
                if (closeCompletion != nil) {
                    closeCompletion();
                }
                return;
            }
            [self dismissViewControllerAnimated:YES completion:^{
                RecentDocumentsStore *store = [[RecentDocumentsStore alloc] init];
                [store endSession];
                void (^closeCompletion)(void) = self->pendingCloseCompletion;
                self->pendingCloseCompletion = nil;
                if (closeCompletion != nil) {
                    closeCompletion();
                }
            }];
        }];
    });
}

- (void)requestCloseWithCompletion:(void (^)(void))completion {
    [self hideWriterCommentInfoClearingWebState];
    if (!isClosing) cancelledWhileOpening = !documentReady;
    self.launchOptions = nil;
    documentReady = NO;
    documentPageDidAppear = NO;
    if (isClosing) {
        [self enqueueCloseCompletion:completion];
        return;
    }
    isClosing = YES;
    [(AppDelegate *)UIApplication.sharedApplication.delegate setOrientationPolicy:MobileOrientationPolicyHome forWindow:(self.viewIfLoaded.window ?: orientationWindow)];
    documentOpenGeneration++;
    documentOpeningEpoch++;
    [self hideDocumentOpeningState];
    [impressOutlineOverlay dismiss];
    [impressTypesetOverlay dismiss];
    [self dismissAIPanel];
    [self dismissAIResultModal];
    [self dismissLanguagePicker];
    [self dismissWriterOverlayUi];

    void (^proceedToNativeTeardown)(void) = ^{
        [self tearDownKitConnectionIfNeeded];
        [self finishDocumentUiCloseWithCompletion:completion];
    };

    if (!cancelledWhileOpening && self.webView != nil && self.document != nil && self.document->fakeClientFd >= 0) {
        NSString *script =
            @"(function(){"
             // Close native-backed Web overlays before asking the document
             // dispatcher to tear down the map and its socket.
             "try{"
             "function c(o){if(o&&typeof o.close==='function'){o.close();}}"
             "c(window.__coolWriterEditorPanel);"
             "c(window.__coolImpressEditorPanel);"
             "c(window.__coolCalcEditorPanel);"
             "c(window.__coolWriterCharPanel);"
             "c(window.__coolWriterParaPanel);"
             "c(window.__coolWriterFindReplace);"
             "if(window.WriterWordCountSheet&&WriterWordCountSheet.closeActive){WriterWordCountSheet.closeActive();}"
             "if(window.WriterSpellingSheet&&WriterSpellingSheet.closeActive){WriterSpellingSheet.closeActive();}"
             "c(window.__coolWriterAiPanel);"
             "}catch(e){}"
             "try{if(window.app&&app.dispatcher){app.dispatcher.dispatch('closeapp');return;}}"
             "catch(e){}"
             "try{if(window.app&&app.socket){app.socket.sendMessage('closedocument');}}"
             "catch(e){}"
             "try{if(window.postMobileMessage){window.postMobileMessage('BYE');}}"
             "catch(e){}"
             "})();";
        [self.webView evaluateJavaScript:script
                       completionHandler:^(__unused id _Nonnull, __unused NSError *_Nullable error) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(150 * NSEC_PER_MSEC)),
                           dispatch_get_main_queue(), proceedToNativeTeardown);
        }];
    } else {
        proceedToNativeTeardown();
    }
}

- (IBAction)dismissDocumentViewController {
    [self requestCloseWithCompletion:nil];
}

- (void)webView:(WKWebView *)webView didCommitNavigation:(WKNavigation *)navigation {
    LOG_TRC("didCommitNavigation: " << [[navigation description] UTF8String]);
}

- (void)webView:(WKWebView *)webView didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    LOG_ERR("didFailNavigation: " << [[navigation description] UTF8String]
            << " domain=" << [[error.domain description] UTF8String]
            << " code=" << error.code
            << " message=" << [[error.localizedDescription description] UTF8String]
            << " url=" << [[webView.URL.absoluteString description] UTF8String]);
    if (!([error.domain isEqualToString:NSURLErrorDomain] && error.code == NSURLErrorCancelled)) {
        [self hideDocumentOpeningState];
    }
}

- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    LOG_ERR("didFailProvisionalNavigation: " << [[navigation description] UTF8String]
            << " domain=" << [[error.domain description] UTF8String]
            << " code=" << error.code
            << " message=" << [[error.localizedDescription description] UTF8String]
            << " url=" << [[webView.URL.absoluteString description] UTF8String]);
    if (!([error.domain isEqualToString:NSURLErrorDomain] && error.code == NSURLErrorCancelled)) {
        [self hideDocumentOpeningState];
    }
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    LOG_TRC("didFinishNavigation: " << [[navigation description] UTF8String]
            << " url=" << [[webView.URL.absoluteString description] UTF8String]);
    [self notifyWebViewAiConversationDocumentReady];
    [self syncDocumentWindowGeometry];
    [self syncIosNativeEditingFlag];
    if ([self isDocumentOpeningStateVisible]) {
        // The new page is committed. Earlier "visible" results belong to the
        // document we just replaced, so the 24-attempt budget starts here.
        documentOpeningCanvasMayHide = YES;
        documentCanvasRecoverAttempts = 0;
        documentCanvasRecoverSucceeded = NO;
    }
    [self scheduleDocumentCanvasRecover];
}

- (void)webView:(WKWebView *)webView didReceiveServerRedirectForProvisionalNavigation:(WKNavigation *)navigation {
    LOG_TRC("didReceiveServerRedirectForProvisionalNavigation: " << [[navigation description] UTF8String]);
}

- (void)webView:(WKWebView *)webView didStartProvisionalNavigation:(WKNavigation *)navigation {
    [self updateSlideshowOrientation:NO];
    LOG_TRC("didStartProvisionalNavigation: " << [[navigation description] UTF8String]);
}

- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
    LOG_TRC("decidePolicyForNavigationAction: " << [[navigationAction description] UTF8String]);
    decisionHandler(WKNavigationActionPolicyAllow);
}

- (void)webView:(WKWebView *)webView decidePolicyForNavigationResponse:(WKNavigationResponse *)navigationResponse decisionHandler:(void (^)(WKNavigationResponsePolicy))decisionHandler {
    LOG_TRC("decidePolicyForNavigationResponse: " << [[navigationResponse description] UTF8String]);
    decisionHandler(WKNavigationResponsePolicyAllow);
}

- (WKWebView *)webView:(WKWebView *)webView createWebViewWithConfiguration:(WKWebViewConfiguration *)configuration forNavigationAction:(WKNavigationAction *)navigationAction windowFeatures:(WKWindowFeatures *)windowFeatures {
    LOG_TRC("createWebViewWithConfiguration");
    return webView;
}

- (void)webView:(WKWebView *)webView runJavaScriptAlertPanelWithMessage:(NSString *)message initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(void))completionHandler {
    LOG_TRC("runJavaScriptAlertPanelWithMessage: " << [message UTF8String]);
    //    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:@""
    //                                                    message:message
    //                                                   delegate:nil
    //                                          cancelButtonTitle:nil
    //                                          otherButtonTitles:@"OK", nil];
    //    [alert show];
    completionHandler();
}

- (void)webView:(WKWebView *)webView runJavaScriptConfirmPanelWithMessage:(NSString *)message initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(BOOL result))completionHandler {
    LOG_TRC("runJavaScriptConfirmPanelWithMessage: " << [message UTF8String]);
    completionHandler(YES);
}

- (void)webView:(WKWebView *)webView runJavaScriptTextInputPanelWithPrompt:(NSString *)prompt defaultText:(NSString *)defaultText initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(NSString *result))completionHandler {
    LOG_TRC("runJavaScriptTextInputPanelWithPrompt: " << [prompt UTF8String]);
    completionHandler(@"Something happened.");
}

- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView {
    // Fix issue #5876 by closing the document if the content process dies
    [self bye];
    LOG_ERR("WebContent process terminated! Is closing the document enough?");
}

- (lok::Document *)loKitDocumentOrNull {
    if (!self.document) {
        return nullptr;
    }
    return DocumentData::get(self.document->appDocId).loKitDocument;
}

- (NSDictionary *)readImpressTypesetContext:(NSError **)error {
    NSString *failure = nil;
    NSDictionary *context = nil;
    if (isClosing || !self.document || ![nativeDocumentType isEqualToString:@"presentation"])
        failure = @"当前演示文稿尚未准备好";
    auto *mutex = comphelper::SolarMutex::get();
    if (!failure && !mutex) failure = @"文档内核尚未准备好";
    if (!failure) {
        osl::Guard<comphelper::SolarMutex> guard(mutex);
        lok::Document *doc = [self loKitDocumentOrNull];
        if (!doc) failure = @"文档内核尚未准备好";
        else {
            try {
                std::unique_ptr<char, decltype(&std::free)> raw(doc->getCommandValues(
                    ".uno:ExtractDocumentStructure?filter=slides&typeset=1"), &std::free);
                NSData *data = raw ? [NSData dataWithBytes:raw.get() length:strlen(raw.get())] : nil;
                id root = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
                if (![root isKindOfClass:NSDictionary.class] || ![root[@"DocStructure"][@"Slides"] isKindOfClass:NSDictionary.class])
                    failure = @"无法读取当前页，请确认 iOS 排版内核已更新";
                else {
                    NSDictionary *slide = root[@"DocStructure"][@"Slides"][[NSString stringWithFormat:@"Slide %d", doc->getPart()]];
                    NSDictionary *objects = slide[@"Objects"];
                    BOOL hasText = NO;
                    for (NSDictionary *object in objects.allValues)
                        if ([object[@"TextCount"] integerValue] == 1) { hasText = YES; break; }
                    if (!slide) failure = @"当前幻灯片尚未加载完成";
                    else if ([slide[@"TypesetVersion"] integerValue] < 2) failure = @"请先更新并重编 iOS 排版内核";
                    else if (!hasText) failure = @"当前页没有可排版的文本";
                    else context = @{@"structure":root, @"part":@(doc->getPart()), @"view":@(doc->getView()),
                        @"generation":@(documentOpenGeneration),
                        @"sessionId":[NSString stringWithFormat:@"ios-impress-typeset-%u-%d", self.document->appDocId, documentOpenGeneration]};
                }
            } catch (const css::uno::Exception&) { failure = @"内核读取幻灯片结构失败"; }
              catch (const std::exception& exception) { failure = [NSString stringWithUTF8String:exception.what()]; }
        }
    }
    if (failure && error) *error = [NSError errorWithDomain:@"ImpressTypeset" code:1 userInfo:@{NSLocalizedDescriptionKey:failure}];
    return context;
}

- (void)applyImpressTypesetContext:(NSDictionary *)context transform:(NSDictionary *)transform
                       requestId:(NSString *)requestId completion:(void (^)(BOOL, NSString *))completion {
    if (isClosing || !self.document || self.document->readOnly) { completion(NO, @"文档已关闭或处于只读状态"); return; }
    if ([context[@"generation"] intValue] != documentOpenGeneration) { completion(NO, @"文档已变化，请重新生成"); return; }
    if (!nativeEditMode) [self applyNativeEditMode:YES];
    auto *mutex = comphelper::SolarMutex::get();
    if (!mutex) { completion(NO, @"文档内核尚未准备好"); return; }
    osl::Guard<comphelper::SolarMutex> guard(mutex);
    NSError *readError = nil;
    NSDictionary *current = [self readImpressTypesetContext:&readError];
    if (!current || ![current[@"sessionId"] isEqual:context[@"sessionId"]]
        || ![current[@"part"] isEqual:context[@"part"]] || ![current[@"view"] isEqual:context[@"view"]]
        || ![[ImpressTypesetPlan contentSnapshot:current[@"structure"]] isEqual:[ImpressTypesetPlan contentSnapshot:context[@"structure"]]]) {
        completion(NO, readError.localizedDescription ?: @"页面、文字或格式已变化，请重新生成");
        return;
    }
    [self loKitDocumentOrNull]->setView([context[@"view"] intValue]);
    NSData *data = [NSJSONSerialization dataWithJSONObject:transform options:0 error:nil];
    NSString *json = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
    if (!json) { completion(NO, @"排版参数无效"); return; }
    NSCharacterSet *unreserved = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.~"];
    NSString *encoded = [json stringByAddingPercentEncodingWithAllowedCharacters:unreserved];
    css::uno::Sequence<css::beans::PropertyValue> arguments(2);
    arguments[0].Name = "DataJson";
    arguments[0].Value <<= OUString::fromUtf8(encoded.UTF8String);
    arguments[1].Name = "SynchronMode";
    arguments[1].Value <<= true;
    __weak DocumentViewController *weakSelf = self;
    NSInteger generation = documentOpenGeneration;
    rtl::Reference<IOSImpressTypesetResultListener> listener = new IOSImpressTypesetResultListener(requestId, ^(BOOL success, NSString *message) {
        dispatch_async(dispatch_get_main_queue(), ^{
            DocumentViewController *owner = weakSelf;
            if (!owner || owner->isClosing || owner->documentOpenGeneration != generation) {
                completion(NO, @"文档会话已变化"); return;
            }
            if (success) [owner->topToolbarController recordUndoableNativeEdit:@"impress_typeset"];
            NSLog(@"[ImpressTypeset] apply_ack request=%@ success=%d", requestId, success);
            completion(success, message);
        });
    });
    try {
        NSLog(@"[ImpressTypeset] apply_start request=%@ part=%@", requestId, context[@"part"]);
        if (!comphelper::dispatchCommand(OUString::fromUtf8(".uno:TransformDocumentStructure"), arguments,
                css::uno::Reference<css::frame::XDispatchResultListener>(listener.get())))
            listener->complete(NO, @"无法执行排版命令，请重新打开文档后重试");
    } catch (const css::uno::Exception&) { listener->complete(NO, @"内核应用排版失败，本次修改已回滚"); }
      catch (const std::exception& exception) { listener->complete(NO, [NSString stringWithUTF8String:exception.what()]); }
}

- (NSString *)lokClipboardPlainText {
    lok::Document *doc = [self loKitDocumentOrNull];
    if (!doc) {
        return @"";
    }
    const char *mimeTypes[] = { "text/plain;charset=utf-8", "text/plain", nullptr };
    size_t outCount = 0;
    char **outMimeTypes = nullptr;
    size_t *outSizes = nullptr;
    char **outStreams = nullptr;
    if (!doc->getClipboard(mimeTypes, &outCount, &outMimeTypes, &outSizes, &outStreams) || outCount == 0) {
        return @"";
    }
    NSString *text = @"";
    for (size_t i = 0; i < outCount; ++i) {
        NSString *mime = outMimeTypes[i] ? [NSString stringWithUTF8String:outMimeTypes[i]] : @"";
        if (![mime hasPrefix:@"text/plain"] || !outStreams[i] || outSizes[i] == 0) {
            continue;
        }
        NSData *data = [NSData dataWithBytes:outStreams[i] length:outSizes[i]];
        NSString *candidate = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        candidate = [candidate stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (candidate.length > 0) {
            text = candidate;
            break;
        }
    }
    return text;
}

- (NSURL *)documentExtractFileURL {
    if (self.document && self.document->typesetSourceBackupURL
        && [[NSFileManager defaultManager] fileExistsAtPath:self.document->typesetSourceBackupURL.path]) {
        return self.document->typesetSourceBackupURL;
    }
    if (self.document && self.document->copyFileURL
        && [[NSFileManager defaultManager] fileExistsAtPath:self.document->copyFileURL.path]) {
        return self.document->copyFileURL;
    }
    return self.document.fileURL;
}

- (NSString *)textFromStructuredExtract:(NSDictionary *)extracted {
    NSString *fullText = [extracted[@"fullText"] isKindOfClass:[NSString class]]
        ? extracted[@"fullText"] : @"";
    return [fullText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

// 演示文稿全选选中的是形状，getTextSelection 为空。
// 先把当前文稿导出成 odp，再读文本框。不要改回 SelectAll。
- (NSString *)extractPresentationTextViaExport {
    __weak DocumentViewController *weakSelf = self;
    __block NSURL *exportURL = nil;
    dispatch_sync(dispatch_get_main_queue(), ^{
        DocumentViewController *strongSelf = weakSelf;
        lok::Document *doc = strongSelf ? [strongSelf loKitDocumentOrNull] : nullptr;
        if (!doc) {
            return;
        }
        NSString *name = [NSString stringWithFormat:@"ai-doc-extract-%@.odp", [[NSUUID UUID] UUIDString]];
        NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
        [[NSFileManager defaultManager] removeItemAtURL:url error:nil];
        doc->saveAs([[url absoluteString] UTF8String], "odp", nullptr);
        NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:url.path error:nil];
        unsigned long long fileSize = [attrs[NSFileSize] unsignedLongLongValue];
        NSLog(@"[AIExtract] impress export path=%@ size=%llu", url.path, fileSize);
        if (fileSize > 0) {
            exportURL = url;
        } else {
            [[NSFileManager defaultManager] removeItemAtURL:url error:nil];
        }
    });
    if (!exportURL) {
        return @"";
    }
    NSString *text = [self textFromStructuredExtract:[TypesetService extractStructuredFromFile:exportURL]];
    [[NSFileManager defaultManager] removeItemAtURL:exportURL error:nil];
    NSLog(@"[AIExtract] impress export chars=%lu", (unsigned long)text.length);
    return text;
}

- (NSString * _Nullable)extractWriterTextViaExport {
    __weak DocumentViewController *weakSelf = self;
    __block NSURL *exportURL = nil;
    __block BOOL exported = NO;
    dispatch_sync(dispatch_get_main_queue(), ^{
        DocumentViewController *strongSelf = weakSelf;
        lok::Document *doc = strongSelf ? [strongSelf loKitDocumentOrNull] : nullptr;
        if (!doc) return;
        NSString *name = [NSString stringWithFormat:@"ai-writer-extract-%@.txt", [[NSUUID UUID] UUIDString]];
        NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
        [[NSFileManager defaultManager] removeItemAtURL:url error:nil];
        // The default LOK saveAs mode stores a snapshot without changing the
        // open document URL; unlike package extraction this includes unsaved edits.
        exported = doc->saveAs([[url absoluteString] UTF8String], "txt", "UTF8,LF,,,FALSE");
        if (exported) exportURL = url;
    });
    if (!exported || !exportURL) return nil;
    NSError *readError = nil;
    NSString *text = [NSString stringWithContentsOfURL:exportURL
        encoding:NSUTF8StringEncoding error:&readError];
    [[NSFileManager defaultManager] removeItemAtURL:exportURL error:nil];
    if (!text || readError) return nil;
    NSLog(@"[AIExtract] writer current export chars=%lu", (unsigned long)text.length);
    return [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

- (NSString *)extractDocumentTextFromFile {
    NSURL *fileURL = [self documentExtractFileURL];
    unsigned long long fileSize = 0;
    if (fileURL.path.length > 0) {
        NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:fileURL.path error:nil];
        fileSize = [attrs[NSFileSize] unsignedLongLongValue];
    }
    NSLog(@"[AIExtract] file path=%@ exists=%d size=%llu",
          fileURL.path ?: @"(nil)",
          fileURL.path.length > 0 && [[NSFileManager defaultManager] fileExistsAtPath:fileURL.path],
          fileSize);
    return [self textFromStructuredExtract:[TypesetService extractStructuredFromFile:fileURL]];
}

- (NSString *)extractFullTextViaLokSelection {
    NSAssert(![NSThread isMainThread], @"LOK extract poll must not run on main (dispatch_sync would deadlock)");
    __weak DocumentViewController *weakSelf = self;
    __block NSInteger partCount = 1;
    __block NSInteger originalPart = 0;
    __block BOOL isPresentation = NO;
    __block BOOL extractionFailed = NO;
    __block BOOL gotAnySelectionResult = NO;
    dispatch_sync(dispatch_get_main_queue(), ^{
        DocumentViewController *strongSelf = weakSelf;
        lok::Document *doc = strongSelf ? [strongSelf loKitDocumentOrNull] : nullptr;
        if (!doc) {
            extractionFailed = YES;
            return;
        }
        isPresentation = [strongSelf->nativeDocumentType isEqualToString:@"presentation"];
        if (isPresentation) {
            partCount = MAX(1, doc->getParts());
            originalPart = doc->getPart();
        }
    });

    NSMutableArray<NSString *> *partTexts = [NSMutableArray array];
    for (NSInteger part = 0; part < partCount; ++part) {
        __block BOOL selectAllOk = NO;
        dispatch_sync(dispatch_get_main_queue(), ^{
            DocumentViewController *strongSelf = weakSelf;
            lok::Document *doc = strongSelf ? [strongSelf loKitDocumentOrNull] : nullptr;
            if (!doc) {
                extractionFailed = YES;
                return;
            }
            if (isPresentation) {
                doc->setPart((int)part);
            }
            doc->postUnoCommand(".uno:SelectAll", "{}", false);
            selectAllOk = YES;
        });
        if (!selectAllOk) {
            continue;
        }

        NSString *prev = nil;
        NSInteger stableCount = 0;
        NSString *result = nil;
        const NSTimeInterval timeout = isPresentation ? 0.9 : 2.5;
        const NSTimeInterval deadline = [NSDate date].timeIntervalSince1970 + timeout;

        while ([NSDate date].timeIntervalSince1970 < deadline) {
            [NSThread sleepForTimeInterval:0.120];

            __block NSString *cur = @"";
            dispatch_sync(dispatch_get_main_queue(), ^{
                DocumentViewController *strongSelf = weakSelf;
                lok::Document *doc = strongSelf ? [strongSelf loKitDocumentOrNull] : nullptr;
                if (!doc) {
                    return;
                }
                char *raw = doc->getTextSelection("text/plain;charset=utf-8", nullptr);
                if (raw) {
                    gotAnySelectionResult = YES;
                    cur = [[NSString alloc] initWithUTF8String:raw] ?: @"";
                    free(raw);
                }
            });

            if (cur.length > 0) {
                if (prev != nil && prev.length == cur.length) {
                    stableCount++;
                    if (stableCount >= 1) {
                        result = cur;
                        break;
                    }
                } else {
                    stableCount = 0;
                }
                prev = cur;
            }
        }

        if (!result && prev.length > 0) {
            result = prev;
        }
        if (result.length > 0) {
            [partTexts addObject:isPresentation
                ? [NSString stringWithFormat:@"【幻灯片 %ld】\n%@", (long)(part + 1), result]
                : result];
        }
    }

    dispatch_sync(dispatch_get_main_queue(), ^{
        DocumentViewController *strongSelf = weakSelf;
        lok::Document *doc = strongSelf ? [strongSelf loKitDocumentOrNull] : nullptr;
        if (doc) {
            doc->postUnoCommand(".uno:Deselect", "{}", false);
            if (isPresentation) {
                doc->setPart((int)originalPart);
            }
        } else {
            extractionFailed = YES;
        }
    });

    NSString *text = [partTexts componentsJoinedByString:@"\n\n"];
    NSLog(@"[AIExtract] lok parts=%ld extractedParts=%lu chars=%lu",
          (long)partCount,
          (unsigned long)partTexts.count,
          (unsigned long)text.length);
    return extractionFailed || !gotAnySelectionResult ? nil : text;
}

- (void)extractCurrentSelectionWithCompletion:(void (^)(NSString *text))completion {
    if (!completion) {
        return;
    }
    __weak DocumentViewController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        DocumentViewController *strongSelf = weakSelf;
        lok::Document *doc = strongSelf ? [strongSelf loKitDocumentOrNull] : nullptr;
        if (!doc) {
            completion(@"");
            return;
        }

        char *raw = doc->getTextSelection("text/plain;charset=utf-8", nullptr);
        NSString *text = raw ? ([[NSString alloc] initWithUTF8String:raw] ?: @"") : @"";
        if (raw) {
            free(raw);
        }
        text = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSLog(@"[AISelection] current selection chars=%lu", (unsigned long)text.length);
        completion(text);
    });
}

- (void)extractDocumentTextForDocQaWithCompletion:(void (^)(NSString * _Nullable text))completion {
    if (!completion) {
        return;
    }
    NSLog(@"[AIExtract] start");
    __weak DocumentViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        DocumentViewController *strongSelf = weakSelf;
        if (!strongSelf) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil);
            });
            return;
        }

        NSString *docType = strongSelf->nativeDocumentType ?: @"text";
        const BOOL isSpreadsheet = [docType isEqualToString:@"spreadsheet"];
        const BOOL isPresentation = [docType isEqualToString:@"presentation"];
        NSLog(@"[AIExtract] type=%@ skipZip=%d", docType, isSpreadsheet);
        NSString *fileText = @"";
        // 演示文稿与 Writer/Calc 分开：先导出读文本框，全选读不到字。
        NSString *result = nil;
        NSString *used = @"failed";
        if (!isPresentation && !isSpreadsheet) {
            // Writer's saved file can lag behind unsaved edits. Export a
            // temporary snapshot from the live LOK document without moving its selection.
            result = [strongSelf extractWriterTextViaExport];
            used = result ? @"writer-current-export" : @"writer-export-failed";
        } else {
            if (isPresentation) fileText = [strongSelf extractPresentationTextViaExport];
            if (fileText.length == 0 && !isSpreadsheet) {
                fileText = [strongSelf extractDocumentTextFromFile];
            }
            if (fileText.length > 0) {
                result = fileText;
                used = @"file";
            } else {
                result = [strongSelf extractFullTextViaLokSelection];
                used = result ? @"lok" : @"lok-failed";
            }
        }

        NSLog(@"[AIExtract] done fileChars=%lu used=%@",
              (unsigned long)fileText.length,
              used);
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(result);
        });
    });
}

// This is the same method as Java_org_libreoffice_androidlib_LOActivity_getClipboardContent, with minimal editing to work with objective C
- (bool)getClipboardContent:(out NSMutableDictionary *)content {
    const char** mimeTypes = nullptr;
    size_t outCount = 0;
    char  **outMimeTypes = nullptr;
    size_t *outSizes = nullptr;
    char  **outStreams = nullptr;
    bool bResult = false;
    size_t validFlavorCount = 0;
    size_t emptyFlavorCount = 0;
    size_t pngByteCount = 0;

    if (!self.document || !documentReady ||
        !DocumentData::get(self.document->appDocId).loKitDocument) {
        LOG_INF("iOS clipboard copy skipped: document not ready");
        return false;
    }

    if (DocumentData::get(self.document->appDocId).loKitDocument->getClipboard(mimeTypes,
                                                     &outCount, &outMimeTypes,
                                                     &outSizes, &outStreams))
    {
        for (size_t i = 0; i < outCount; ++i)
        {
            // LOK advertises every available flavor, including internal formats
            // whose serialization is not implemented and therefore has no bytes.
            // Do not publish those empty placeholders to UIPasteboard: iOS may
            // select one ahead of the usable PNG/HTML representation on paste.
            if (!outMimeTypes[i] || !outStreams[i] || outSizes[i] == 0) {
                ++emptyFlavorCount;
                continue;
            }

            NSString * identifier = [NSString stringWithUTF8String:outMimeTypes[i]];
            if (!identifier) {
                ++emptyFlavorCount;
                continue;
            }
            ++validFlavorCount;
            if ([identifier caseInsensitiveCompare:@"image/png"] == NSOrderedSame)
                pngByteCount += outSizes[i];
            LOG_DBG("clipboard copy MIME " << outMimeTypes[i] << " bytes=" << outSizes[i]);

            // For interop with other apps, if this mime-type is known we can export it
            UTType * uti = [UTType typeWithMIMEType:identifier];
            if (uti != nil && !uti.dynamic) {
                if ([uti conformsToType:UTTypePlainText]) {
                    NSString *text = [[NSString alloc] initWithBytes:outStreams[i] length:outSizes[i] encoding:NSUTF8StringEncoding];
                    if (text) [content setValue:text forKey:uti.identifier];
                } else if (uti != nil && [uti conformsToType:UTTypeImage]) {
                    [content setValue:[NSData dataWithBytes:outStreams[i] length:outSizes[i]] forKey:uti.identifier];
                } else {
                    [content setValue:[NSData dataWithBytes:outStreams[i] length:outSizes[i]] forKey:uti.identifier];
                }
            }
            
            // But to preserve the data we need, we'll always also export the raw, unaltered bytes
            [content setValue:[NSData dataWithBytes:outStreams[i] length:outSizes[i]] forKey:identifier];
        }
        bResult = content.count > 0;
    }
    else
        LOG_DBG("failed to fetch mime-types");

    const char* mimeTypesHTML[] = { "text/plain;charset=utf-8", "text/html", nullptr };

    if (DocumentData::get(self.document->appDocId).loKitDocument->getClipboard(mimeTypesHTML,
                                                     &outCount, &outMimeTypes,
                                                     &outSizes, &outStreams))
    {
        for (size_t i = 0; i < outCount; ++i)
        {
            if (!outMimeTypes[i] || !outStreams[i] || outSizes[i] == 0)
                continue;

            NSString * identifier = [NSString stringWithUTF8String:outMimeTypes[i]];
            if (!identifier)
                continue;
            LOG_DBG("clipboard copy MIME " << outMimeTypes[i] << " bytes=" << outSizes[i]);

            // For interop with other apps, if this mime-type is known we can export it
            UTType * uti = [UTType typeWithMIMEType:identifier];
            if (uti != nil && !uti.dynamic) {
                if ([uti conformsToType:UTTypePlainText]) {
                    NSString *text = [[NSString alloc] initWithBytes:outStreams[i] length:outSizes[i] encoding:NSUTF8StringEncoding];
                    if (text) [content setValue:text forKey:uti.identifier];
                } else if (uti != nil && [uti conformsToType:UTTypeImage]) {
                    [content setValue:[NSData dataWithBytes:outStreams[i] length:outSizes[i]] forKey:uti.identifier];
                } else {
                    [content setValue:[NSData dataWithBytes:outStreams[i] length:outSizes[i]] forKey:uti.identifier];
                }
            }
            
            // But to preserve the data we need, we'll always also export the raw, unaltered bytes
            [content setValue:[NSData dataWithBytes:outStreams[i] length:outSizes[i]] forKey:identifier];
        }
        bResult = content.count > 0;
    }
    else
        LOG_DBG("failed to fetch mime-types");

    // In Impress an exported clipboard can be an empty HTML shell or an
    // older transfer. Copy keeps its source selected, so verify against the
    // actual range and retain that range's rich HTML when available.
    auto *copyDoc = DocumentData::get(self.document->appDocId).loKitDocument;
    if (copyDoc->getDocumentType() == LOK_DOCTYPE_PRESENTATION) {
        char *rawText = copyDoc->getTextSelection("text/plain;charset=utf-8", nullptr);
        NSString *selectedText = rawText ? [NSString stringWithUTF8String:rawText] : nil;
        free(rawText);
        NSData *plainData = content[@"text/plain;charset=utf-8"];
        NSString *exportedText = plainData ? [[NSString alloc] initWithData:plainData encoding:NSUTF8StringEncoding] : nil;
        NSCharacterSet *space = NSCharacterSet.whitespaceAndNewlineCharacterSet;
        if (selectedText.length > 0 &&
            ![[exportedText stringByTrimmingCharactersInSet:space]
                isEqualToString:[selectedText stringByTrimmingCharactersInSet:space]]) {
            char *rawHTML = copyDoc->getTextSelection("text/html", nullptr);
            NSString *selectedHTML = rawHTML ? [NSString stringWithUTF8String:rawHTML] : nil;
            free(rawHTML);
            // A plain fallback is always usable; HTML from the same selected
            // range preserves formatting and never reuses the stale transfer.
            [content removeAllObjects];
            content[UTTypeUTF8PlainText.identifier] = selectedText;
            content[@"text/plain;charset=utf-8"] = [selectedText dataUsingEncoding:NSUTF8StringEncoding];
            if (selectedHTML.length > 0) {
                NSData *htmlData = [selectedHTML dataUsingEncoding:NSUTF8StringEncoding];
                content[UTTypeHTML.identifier] = htmlData;
                content[@"text/html"] = htmlData;
            }
            bResult = true;
            LOG_INF("iOS clipboard PPT text repaired: chars=" << selectedText.length);
        }
    }

    LOG_INF("iOS clipboard copy: validFlavors=" << validFlavorCount
            << " pngBytes=" << pngByteCount << " emptySkipped=" << emptyFlavorCount
            << " exported=" << bResult);
    return bResult;
}

- (BOOL)setClipboardContent:(UIPasteboard *)pasteboard {
    NSMutableDictionary * pasteboardItems = [NSMutableDictionary new];
    BOOL hasImageRepresentation = NO;
    if (!self.document || !documentReady ||
        !DocumentData::get(self.document->appDocId).loKitDocument) {
        LOG_INF("iOS clipboard paste: flavors=0 setClipboard=false (document not ready)");
        return NO;
    }
    
    if (pasteboard.numberOfItems != 0) {
        for (NSString * identifier in pasteboard.items[0])
        {
            BOOL isMimeType = [identifier containsString:@"/"];
            UTType * uti = isMimeType ? nil : [UTType typeWithIdentifier:identifier];
            NSString * mime = identifier;
            
            if (uti != nil) {
                mime = uti.preferredMIMEType;
            }
            
            NSData * value = [pasteboard dataForPasteboardType:identifier];
            if (mime == nil && uti != nil && [uti conformsToType:UTTypeImage] && pasteboard.image) {
                mime = @"image/png";
                value = UIImagePNGRepresentation(pasteboard.image);
            }
            if (mime == nil) {
                LOG_WRN("UTI " << [identifier UTF8String] << " did not have associated mime type when deserializing clipboard, skipping...");
                continue;
            }
            // Never hand LOK an empty image flavor: it can take precedence over
            // the non-empty fallback image flavor and make .uno:Paste a no-op.
            if (value.length == 0) continue;
            if ([mime hasPrefix:@"image/"]) hasImageRepresentation = YES;
            
            if (uti != nil && [pasteboardItems objectForKey:mime] != nil) {
                // We export both mime and UTI keys, don't overwrite the mime-type ones with the UTI ones
                continue;
            }
            
            if (value != nil) {
                [pasteboardItems setObject:value forKey:mime];
            }
        }
    }

    if (pasteboard.hasImages && !hasImageRepresentation && pasteboard.image) {
        NSData *pngData = UIImagePNGRepresentation(pasteboard.image);
        if (pngData.length > 0) [pasteboardItems setObject:pngData forKey:@"image/png"];
    }

    if (pasteboardItems.count == 0) {
        LOG_INF("iOS clipboard paste: flavors=0 setClipboard=false");
        return NO;
    }
    
    const char * pInMimeTypes[pasteboardItems.count];
    size_t pInSizes[pasteboardItems.count];
    const char * pInStreams[pasteboardItems.count];
    
    size_t i = 0;
    
    for (NSString * mime in pasteboardItems) {
        pInMimeTypes[i] = [mime UTF8String];
        pInStreams[i] = (const char*)[pasteboardItems[mime] bytes];
        pInSizes[i] = [pasteboardItems[mime] length];
        LOG_DBG("clipboard paste MIME " << [mime UTF8String] << " bytes=" << pInSizes[i]);
        i++;
    }
    
    BOOL accepted = DocumentData::get(self.document->appDocId).loKitDocument->setClipboard(
        pasteboardItems.count, pInMimeTypes, pInSizes, pInStreams);
    LOG_DBG("clipboard paste setClipboard success=" << accepted << " flavors=" << pasteboardItems.count);
    LOG_INF("iOS clipboard paste: flavors=" << pasteboardItems.count << " setClipboard=" << accepted);
    return accepted;
}

- (void)userContentController:(WKUserContentController *)userContentController didReceiveScriptMessage:(WKScriptMessage *)message replyHandler:(nonnull void (^)(id _Nullable, NSString * _Nullable))replyHandler {

    if ([message.name isEqualToString:@"aiConfiguration"]) {
        AIConfigurationStore *store = [[AIConfigurationStore alloc] init];
        NSDictionary *body = [message.body isKindOfClass:[NSDictionary class]]
            ? message.body : @{};
        NSString *action = [body[@"action"] isKindOfClass:[NSString class]]
            ? body[@"action"] : @"";
        if ([action isEqualToString:@"get"]) {
            NSError *error = nil;
            AIConfiguration *configuration = [store configurationWithError:&error];
            replyHandler(@{
                @"configured": @(configuration != nil && store.isConfigured),
                @"endpoint": configuration.endpoint ?: @"",
                @"model": configuration.model ?: @"",
            }, nil);
        } else if ([action isEqualToString:@"save"]) {
            NSString *endpoint = [body[@"endpoint"] isKindOfClass:[NSString class]]
                ? body[@"endpoint"] : @"";
            NSString *model = [body[@"model"] isKindOfClass:[NSString class]]
                ? body[@"model"] : @"";
            NSString *apiKey = [body[@"apiKey"] isKindOfClass:[NSString class]]
                ? body[@"apiKey"] : @"";
            NSError *error = nil;
            AIModelConfigStore *modelStore = [[AIModelConfigStore alloc] init];
            AIModelConfigForm *form = [modelStore loadForm:AIModelTypeBase];
            form.url = endpoint;
            form.modelName = model;
            form.apiKey = apiKey;
            BOOL saved = [modelStore saveForm:form modelType:AIModelTypeBase error:&error];
            replyHandler(@{
                @"configured": @(saved && store.isConfigured),
            }, saved ? nil : (error.localizedDescription ?: @"Failed to save AI configuration"));
        } else {
            replyHandler(nil, @"Unsupported AI configuration action");
        }
    } else if ([message.name isEqualToString:@"clipboard"]) {
        if ([message.body isEqualToString:@"read"]) {
            UIPasteboard * pasteboard = [UIPasteboard generalPasteboard];
            
            // Reimporting exported flavors replaces Writer's original graphic transfer.
            // Keep it only for an unchanged clipboard in this document session.
            BOOL localGraphic = writerCutPasteboardChange && documentReady && self.document &&
                writerCutGeneration == documentOpenGeneration &&
                writerCutPasteboardChange.integerValue == pasteboard.changeCount;
            if (!localGraphic) writerCutPasteboardChange = nil;
            BOOL hasContent = localGraphic || [self setClipboardContent:pasteboard];
            replyHandler(hasContent ? @"(internal)" : nil,
                         hasContent ? nil : @"Clipboard contains no supported data");
        } else if ([message.body isEqualToString:@"write"] || [message.body isEqualToString:@"writeGraphicCut"]) {
            writerCutPasteboardChange = nil;
            NSMutableDictionary * pasteboardItem = [NSMutableDictionary dictionaryWithCapacity:2];
            bool success = [self getClipboardContent:pasteboardItem];
            
            if (!success) {
                replyHandler(nil, @"Failed to get clipboard contents...");
                return;
            }
            
            UIPasteboard * pasteboard = [UIPasteboard generalPasteboard];

            [pasteboard setItems:[NSArray arrayWithObject:pasteboardItem]];
            if ([message.body isEqualToString:@"writeGraphicCut"]) {
                writerCutPasteboardChange = @(pasteboard.changeCount);
                writerCutGeneration = documentOpenGeneration;
            }
            
            replyHandler(nil, nil);
        } else if ([message.body hasPrefix:@"sendToInternal "]) {
            writerCutPasteboardChange = nil;
            ClipboardData data;
            NSString * content = [message.body substringFromIndex:[@"sendToInternal " length]];
            std::vector<char> html;
            
            size_t nInCount;
            
            if ([content hasPrefix:@"<!DOCTYPE html>"]) {
                // Content is just HTML
                const char * _Nullable content_cstr = [content cStringUsingEncoding:NSUTF8StringEncoding];
                html = std::vector(content_cstr, content_cstr + [content lengthOfBytesUsingEncoding:NSUTF8StringEncoding]);
                nInCount = 1;
            } else {
                Poco::MemoryInputStream stream([content cStringUsingEncoding:NSUTF8StringEncoding], [content lengthOfBytesUsingEncoding:NSUTF8StringEncoding]);
                data.read(stream);
                nInCount = data.size();
            }
            
            std::vector<size_t> pInSizes(nInCount);
            std::vector<const char*> pInMimeTypes(nInCount);
            std::vector<const char*> pInStreams(nInCount);
            
            if (html.empty()) {
                for (size_t i = 0; i < nInCount; ++i) {
                    pInSizes[i] = data._content[i].length();
                    pInStreams[i] = data._content[i].c_str();
                    pInMimeTypes[i] = data._mimeTypes[i].c_str();
                }
            } else {
                pInSizes[0] = html.size();
                pInStreams[0] = html.data();
                pInMimeTypes[0] = "text/html";
            }
            
            if (!DocumentData::get(self.document->appDocId).loKitDocument->setClipboard(nInCount, pInMimeTypes.data(), pInSizes.data(),
                                                                                        pInStreams.data())) {
                LOG_ERR("set clipboard returned failure");
                replyHandler(nil, @"set clipboard returned failure");
            } else {
                LOG_TRC("set clipboard succeeded");
                replyHandler(nil, nil);
            }
        } else {
            replyHandler(nil, [NSString stringWithFormat:@"Invalid clipboard action %@", message.body]);
        }
    } else {
        LOG_ERR("Unrecognized kind of message received from WebView: " << [message.name UTF8String] << ":" << [message.body UTF8String]);
        replyHandler(nil, [NSString stringWithFormat:@"Message of type %@ does not exist or is not replyable", message.name]);
    }
}

- (void)userContentController:(WKUserContentController *)userContentController didReceiveScriptMessage:(WKScriptMessage *)message {
    int rc;
    struct pollfd p;

    if ([message.name isEqualToString:@"editorChrome"]) {
        if (message.webView == self.webView && message.frameInfo.isMainFrame && !isClosing &&
            [message.body isKindOfClass:NSDictionary.class]) {
            NSDictionary *state = message.body;
            if ([state[@"panel"] isKindOfClass:NSNumber.class] && [state[@"active"] isKindOfClass:NSString.class]) {
                editorPanelVisible = [state[@"panel"] boolValue];
                overlaySheetVisible = [state[@"overlay"] isKindOfClass:NSNumber.class] && [state[@"overlay"] boolValue];
                keyboardOverlayPanelVisible = [state[@"overlayKeyboard"] isEqual:@YES];
                [bottomToolbarController setActiveAction:state[@"active"]];
                [self updateAssistantChrome];
            }
        }
        return;
    }
    if ([message.name isEqualToString:@"assistantChrome"]) {
        if (message.webView == self.webView && message.frameInfo.isMainFrame && !isClosing && message.body &&
            CFGetTypeID((__bridge CFTypeRef)message.body) == CFBooleanGetTypeID()) {
            assistantVisible = [message.body boolValue];
            [self updateAssistantChrome];
        }
        return;
    }
    if ([message.name isEqualToString:@"slideshowOrientation"]) {
        if (message.webView == self.webView && message.frameInfo.isMainFrame && !isClosing && message.body &&
            CFGetTypeID((__bridge CFTypeRef)message.body) == CFBooleanGetTypeID()) {
            [self updateSlideshowOrientation:[message.body boolValue]];
        }
        return;
    }
    if ([message.name isEqualToString:@"error"]) {
        NSString *body = [message.body isKindOfClass:[NSString class]]
            ? message.body : [message.body description];
        LOG_ERR("Error from WebView: " << [body UTF8String]);
    } else if ([message.name isEqualToString:@"debug"]) {
        NSLog(@"[JS] %@", message.body);
        NSString *body = [message.body isKindOfClass:[NSString class]]
            ? message.body : [message.body description];
#if ENABLE_DEBUG == 1
        static NSString * const textBoxDiagPrefix = @"impress_textbox_diag ";
        if ([body hasPrefix:textBoxDiagPrefix]) {
            NSData *jsonData = [[body substringFromIndex:textBoxDiagPrefix.length]
                dataUsingEncoding:NSUTF8StringEncoding];
            id payload = jsonData ? [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:nil] : nil;
            if ([payload isKindOfClass:[NSDictionary class]] &&
                [payload[@"stage"] isEqual:@"feature"] &&
                [payload[@"op"] isKindOfClass:[NSString class]]) {
                impressTextBoxDiagnosticOperationId = [payload[@"op"] copy];
                impressTextBoxDiagnosticExpiry = [NSDate dateWithTimeIntervalSinceNow:10.0];
            }
        }
        static NSString * const backgroundDiagPrefix = @"impress_background ";
        if ([body hasPrefix:backgroundDiagPrefix]) {
            NSData *jsonData = [[body substringFromIndex:backgroundDiagPrefix.length]
                dataUsingEncoding:NSUTF8StringEncoding];
            id payload = jsonData ? [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:nil] : nil;
            if ([payload isKindOfClass:[NSDictionary class]] &&
                [payload[@"operation"] respondsToSelector:@selector(stringValue)]) {
                impressBackgroundDiagnosticOperationId = [payload[@"operation"] stringValue];
                impressBackgroundDiagnosticExpiry = [NSDate dateWithTimeIntervalSinceNow:10.0];
                impressBackgroundDiagnosticPart = [payload[@"part"] isKindOfClass:[NSNumber class]]
                    ? payload[@"part"] : nil;
            }
        }
#endif
        std::cerr << "==> " << [body UTF8String] << std::endl;
    } else if ([message.name isEqualToString:@"lok"]) {
        if (![message.body isKindOfClass:[NSString class]]) {
            LOG_ERR("Ignoring non-string legacy WebView message body: "
                    << ([message.body isKindOfClass:[NSNull class]] ? "NSNull" : "other"));
            return;
        }
        NSString *body = (NSString *)message.body;
#if ENABLE_DEBUG == 1
        if ([body isEqualToString:@"uno .uno:Text?CreateDirectly:bool=true"] &&
            impressTextBoxDiagnosticOperationId && impressTextBoxDiagnosticExpiry &&
            [impressTextBoxDiagnosticExpiry timeIntervalSinceNow] > 0) {
            NSLog(@"[impress_textbox_diag] op=%@ stage=lok_received command=CreateDirectlyText",
                  impressTextBoxDiagnosticOperationId);
        }
        if (impressBackgroundDiagnosticOperationId && impressBackgroundDiagnosticExpiry &&
            [impressBackgroundDiagnosticExpiry timeIntervalSinceNow] > 0) {
            for (NSString *prefix in @[@"uno .uno:FillPageStyle ",
                                       @"uno .uno:FillPageColor ",
                                       @"uno .uno:DisplayMasterBackground "]) {
                if (![body hasPrefix:prefix]) continue;
                NSLog(@"[impress_background] operation=%@ part=%@ stage=lok_received command=%@",
                      impressBackgroundDiagnosticOperationId, impressBackgroundDiagnosticPart,
                      [prefix substringFromIndex:@"uno .uno:".length]);
                break;
            }
        }
#endif
        NSString *subBody = [body substringToIndex:std::min(100ul, body.length)];
        if (subBody.length < body.length)
            subBody = [subBody stringByAppendingString:@"..."];

        LOG_DBG("To Online: " << [subBody UTF8String]);

#if 0
        static int n = 0;

        if ((n++ % 10) == 0) {
            auto enumerator = [[NSFileManager defaultManager] enumeratorAtPath:NSHomeDirectory()];
            NSString *file;
            long long total = 0;
            while ((file = [enumerator nextObject])) {
                if ([enumerator fileAttributes][NSFileType] == NSFileTypeRegular)
                    total += [[enumerator fileAttributes][NSFileSize] longLongValue];
            }
            NSLog(@"==== Total size of app home directory: %lld", total);
        }
#endif

        if ([message.body isEqualToString:@"HULLO"]) {
            // Now we know that the JS has started completely

            // A close request may race with the WebView's initial HULLO. The
            // close path owns teardown in that case; do not start a new
            // forwarding thread after its notification pipe was closed.
            if (isClosing) {
                [self tearDownKitConnectionIfNeeded];
                return;
            }

            // Contact the permanently (during app lifetime) listening COOLWSD server
            // "public" socket
            assert(coolwsd_server_socket_fd != -1);
            rc = fakeSocketConnect(self.document->fakeClientFd, coolwsd_server_socket_fd);
            assert(rc != -1);

            // Create a socket pair to notify the below thread when the document has been closed
            fakeSocketPipe2(closeNotificationPipeForForwardingThread);

            // Start another thread to read responses and forward them to the JavaScript
            dispatch_group_enter(forwardingThreadGroup);
            dispatch_async(dispatch_get_global_queue( DISPATCH_QUEUE_PRIORITY_DEFAULT, 0),
                           ^{
                               Util::setThreadName("app2js");
                               void (^finishForwarding)(void) = ^{
                                   if (self->closeNotificationPipeForForwardingThread[1] >= 0) {
                                       fakeSocketClose(self->closeNotificationPipeForForwardingThread[1]);
                                       self->closeNotificationPipeForForwardingThread[1] = -1;
                                   }
                                   if (self.document != nil && self.document->fakeClientFd >= 0) {
                                       // Do not let Document's close/destructor race with
                                       // this forwarding thread's last socket access.
                                       fakeSocketClose(self.document->fakeClientFd);
                                       self.document->fakeClientFd = -1;
                                   }
                                   dispatch_group_leave(self->forwardingThreadGroup);
                               };
                               while (true) {
                                   struct pollfd p[2];
                                   p[0].fd = self.document->fakeClientFd;
                                   p[0].events = POLLIN;
                                   p[1].fd = self->closeNotificationPipeForForwardingThread[1];
                                   p[1].events = POLLIN;
                                   if (fakeSocketPoll(p, 2, -1) > 0) {
                                       if (p[1].revents == POLLIN) {
                                           // The code below handling the "BYE" fake Websocket
                                           // message has closed the other end of the
                                           // closeNotificationPipeForForwardingThread. Let's close
                                           // the other end too just for cleanliness, even if a
                                           // FakeSocket as such is not a system resource so nothing
                                           // is saved by closing it.
                                           fakeSocketClose(self->closeNotificationPipeForForwardingThread[1]);
                                           self->closeNotificationPipeForForwardingThread[1] = -1;

                                           // Close our end of the fake socket connection to the
                                           // ClientSession thread, so that it terminates
                                           fakeSocketClose(self.document->fakeClientFd);
                                           self.document->fakeClientFd = -1;
                                           dispatch_group_leave(self->forwardingThreadGroup);

                                           return;
                                       }
                                       if (p[0].revents == POLLIN) {
                                           int n = fakeSocketAvailableDataLength(self.document->fakeClientFd);
                                           // I don't want to check for n being -1 here, even if
                                           // that will lead to a crash (std::length_error from the
                                           // below std::vector constructor), as n being -1 is a
                                           // sign of something being wrong elsewhere anyway, and I
                                           // prefer to fix the root cause. Let's see how well this
                                           // works out. See tdf#122543 for such a case.
                                           if (n == 0) {
                                               finishForwarding();
                                               return;
                                           }
                                           std::vector<char> buf(n);
                                           n = fakeSocketRead(self.document->fakeClientFd, buf.data(), n);
                                           [self.document send2JS:buf.data() length:n];
                                       }
                                   }
                                   else {
                                       finishForwarding();
                                       assert(false);
                                       break;
                                   }
                               }
                           });

            // First we simply send the Online C++ parts the URL and the appDocId. This corresponds
            // to the GET request with Upgrade to WebSocket.
            std::string url([[self.document->copyFileURL absoluteString] UTF8String]);
            p.fd = self.document->fakeClientFd;
            p.events = POLLOUT;
            fakeSocketPoll(&p, 1, -1);

            // This is read in the iOS-specific code in ClientRequestDispatcher::handleIncomingMessage() in COOLWSD.cpp
            std::string message(url + " " + std::to_string(self.document->appDocId));
            fakeSocketWrite(self.document->fakeClientFd, message.c_str(), message.size());

            return;
        } else if ([message.body isEqualToString:@"BYE"]) {
            LOG_TRC("Document window terminating on JavaScript side. Closing our end of the socket.");

            [self bye];
            return;
        } else if ([message.body isEqualToString:@"PRINT"]) {

            // Create the PDF to print.

            std::string printFile = FileUtil::createRandomTmpDir() + "/print.pdf";
            NSURL *printURL = [NSURL fileURLWithPath:[NSString stringWithUTF8String:printFile.c_str()] isDirectory:NO];
            DocumentData::get(self.document->appDocId).loKitDocument->saveAs([[printURL absoluteString] UTF8String], "pdf", nullptr);

            UIPrintInteractionController *pic = [UIPrintInteractionController sharedPrintController];
            UIPrintInfo *printInfo = [UIPrintInfo printInfo];
            printInfo.outputType = UIPrintInfoOutputGeneral;
            printInfo.orientation = UIPrintInfoOrientationPortrait; // FIXME Check the document?
            printInfo.jobName = @"Document"; // FIXME

            pic.printInfo = printInfo;
            pic.printingItem = printURL;

            [pic presentFromRect:CGRectZero
                          inView:self.webView
                        animated:YES
               completionHandler:^(UIPrintInteractionController *pic, BOOL completed, NSError *error) {
                    LOG_TRC("print completion handler gets " << (completed?"YES":"NO"));
                    std::remove(printFile.c_str());
                }];

            return;
        } else if ([message.body isEqualToString:@"FOCUSIFHWKBD"]) {
            if (isExternalKeyboardAttached()) {
                NSString *hwKeyboardMagic = @"{"
                    "    if (window.MagicToGetHWKeyboardWorking) {"
                    "        window.MagicToGetHWKeyboardWorking();"
                    "    }"
                    "}";
                [self.webView evaluateJavaScript:hwKeyboardMagic
                               completionHandler:^(id _Nullable obj, NSError * _Nullable error)
                     {
                         if (error) {
                             LOG_ERR("Error after " << [hwKeyboardMagic UTF8String] << ": " << [[error localizedDescription] UTF8String]);
                             NSString *jsException = error.userInfo[@"WKJavaScriptExceptionMessage"];
                             if (jsException != nil)
                                 LOG_ERR("JavaScript exception: " << [jsException UTF8String]);
                         }
                     }
                 ];
            }

            return;
        } else if ([message.body hasPrefix:@"NATIVEDOCTYPE "]) {
            NSString *type = [message.body substringFromIndex:[@"NATIVEDOCTYPE " length]];
            if ([type isEqualToString:@"spreadsheet"]
                || [type isEqualToString:@"presentation"]
                || [type isEqualToString:@"text"]) {
                nativeDocumentType = type;
                [topToolbarController setDocumentType:nativeDocumentType];
                [bottomToolbarController setDocumentType:nativeDocumentType];
            }
            return;
        } else if ([message.body hasPrefix:@"EDITMODE "]) {
            [self applyNativeEditMode:[message.body isEqualToString:@"EDITMODE on"]];
            return;
        } else if ([message.body hasPrefix:@"UNDOREDO "]) {
            [self applyNativeUndoRedoState:message.body];
            return;
        } else if ([message.body hasPrefix:@"NATIVE_UNDO_RECORD "]) {
            [self recordNativeUndoableEdit:message.body];
            return;
        } else if ([message.body isEqualToString:@"DOCUMENT_READY"]) {
            if (!isClosing) {
                documentReady = YES;
                impressTextBoxDiagnosticOperationId = nil;
                impressTextBoxDiagnosticExpiry = nil;
                impressBackgroundDiagnosticOperationId = nil;
                impressBackgroundDiagnosticExpiry = nil;
                impressBackgroundDiagnosticPart = nil;
                [self injectIOSUserNameIntoWebView:[self currentIOSUserNameForWeb]];
                [self installCalcTouchDiagnosticsIntoWebView];
                [self installImpressTextBoxDiagnosticsIntoWebView];
                [self installCaretKeyboardHookIntoWebView];
                [self maybeAutoGenerateAiContentAfterLoad];
            }
            return;
        } else if ([message.body isEqualToString:@"hideProgressbar"]) {
            return;
        } else if ([message.body hasPrefix:@"COMMENTCOUNT "]) {
            [self applyNativeCommentCount:message.body];
            return;
        } else if ([message.body hasPrefix:@"SHOWCOMMENTINFO "]) {
            [self showWriterCommentInfoFromJSON:[message.body substringFromIndex:[@"SHOWCOMMENTINFO " length]]];
            return;
        } else if ([message.body isEqualToString:@"HIDECOMMENTINFO"]) {
            [self hideWriterCommentInfoClearingWebState];
            return;
        } else if ([message.body isEqualToString:@"SHOWCOMMENTLIST"]) {
            [self topToolbarDidPressComment];
            return;
        } else if ([message.body hasPrefix:@"SHEET_TAB_POPUP"]) {
            [self presentSheetTabPopupFromMessage:message.body];
            return;
        } else if ([message.body hasPrefix:@"CALC_TEXT_FORMAT "]) {
            [self applyCalcTextFormatMessage:message.body];
            return;
        } else if ([message.body hasPrefix:@"IMPRESS_SHAPE_FORMAT "]) {
            [self applyImpressShapeFormatMessage:message.body];
            return;
        } else if ([message.body hasPrefix:@"IMPRESS_SHAPE_FORMAT_STATE "]) {
            [self readImpressShapeFormatStatesMessage:message.body];
            return;
        } else if ([message.body hasPrefix:@"IMPRESS_MASTER_BACKGROUND "]) {
            [self applyImpressMasterBackgroundMessage:message.body];
            return;
        } else if ([message.body hasPrefix:@"IMPRESS_BACKGROUND_PICK_IMAGE "]) {
            if (nativeEditMode && [nativeDocumentType isEqualToString:@"presentation"]) {
                [self bottomToolbarDidPressInsertImage];
                impressBackgroundPickerToken = [message.body substringFromIndex:[@"IMPRESS_BACKGROUND_PICK_IMAGE " length]];
            }
            return;
        } else if ([message.body hasPrefix:@"CALC_FORMAT_STATE "]) {
            [self readCalcFormatStateMessage:message.body];
            return;
        } else if ([message.body hasPrefix:@"CALC_CELL_TAP"]
                   || [message.body hasPrefix:@"CALC_CELL_DISPATCH"]
                   || [message.body hasPrefix:@"CALC_CELL_POPUP"]
                   || [message.body hasPrefix:@"CALC_HEADER_DISPATCH"]
                   || [message.body hasPrefix:@"CALC_HEADER_POPUP"]) {
            // Android-only diagnostic/gesture bridge messages.  The shared
            // browser bundle may still emit them; never send them to Core.
            LOG_TRC("Ignoring Android-only calc bridge message from WebView");
            return;
        } else if ([message.body hasPrefix:@"OPENLINK"] || [message.body hasPrefix:@"HYPERLINK"]) {
            NSArray *messageBodyItems = [message.body componentsSeparatedByString:@" "];
            if ([messageBodyItems count] >= 2) {
                NSURL *url = [[NSURL alloc] initWithString:messageBodyItems[1]];
                if (url != nil) {
                    UIApplication *application = [UIApplication sharedApplication];
                    [application openURL:url options:@{} completionHandler:nil];
                }
            }
            // Consume the native link command even when its payload is malformed;
            // it must never fall through to the Core/FakeSocket protocol.
            return;
        } else if ([message.body isEqualToString:@"FONTPICKER"]) {
            UIFontPickerViewControllerConfiguration *configuration = [[UIFontPickerViewControllerConfiguration alloc] init];
            configuration.includeFaces = NO;
            UIFontPickerViewController *picker = [[UIFontPickerViewController alloc] initWithConfiguration:configuration];
            picker.delegate = self;
            [self presentViewController:picker
                               animated:YES
                             completion:nil];
            return;
        } else if ([message.body isEqualToString:@"IMPRESS_OPEN_OUTLINE"]) {
            [impressOutlineOverlay showWithPrefill:@""];
            return;
        } else if ([message.body isEqualToString:@"IMPRESS_OPEN_TYPESET"]) {
            if (!isClosing && [nativeDocumentType isEqualToString:@"presentation"])
                [impressTypesetOverlay show];
            return;
        } else if ([message.body isEqualToString:@"WRITER_OPEN_IMAGE_PICKER"]) {
            [self bottomToolbarDidPressInsertImage];
            return;
        } else if ([message.body isEqualToString:@"WRITER_OPEN_IMAGE_CAMERA"]) {
            [self openWriterCamera];
            return;
        } else if ([message.body hasPrefix:@"save "]) {
            if (self.document->fakeClientFd >= 0) {
                const char *buf = [message.body UTF8String];
                fakeSocketWriteQueue(self.document->fakeClientFd, buf, strlen(buf));
            }
            return;
        } else if ([message.body hasPrefix:@"uno .uno:Save"]) {
            // DocumentBroker rejects client-originated uno Save (assert in forwardToChild).
            if (self.document->fakeClientFd >= 0) {
                const char *saveMessage = "save dontTerminateEdit=1 dontSaveIfUnmodified=1";
                fakeSocketWriteQueue(self.document->fakeClientFd, saveMessage, strlen(saveMessage));
            }
            return;
        } else if ([message.body hasPrefix:@"downloadas "]) {
            NSArray<NSString*> *messageBodyItems = [message.body componentsSeparatedByString:@" "];
            NSString *format = nil;
            if ([messageBodyItems count] >= 2) {
                for (int i = 1; i < [messageBodyItems count]; i++) {
                    if ([messageBodyItems[i] hasPrefix:@"format="])
                        format = [messageBodyItems[i] substringFromIndex:[@"format=" length]];
                }

                if (format == nil)
                    return;     // Warn?

                // Handle special "direct-" formats
                NSRange range = [format rangeOfString:@"direct-"];
                if (range.location == 0)
                    format = [format substringFromIndex:range.length];

                // First save it in the requested format to a temporary location. First remove any
                // leftover identically named temporary file.

                NSURL *tmpFileDirectory = [[NSFileManager.defaultManager temporaryDirectory] URLByAppendingPathComponent:@"export"];
                if (![NSFileManager.defaultManager createDirectoryAtURL:tmpFileDirectory withIntermediateDirectories:YES attributes:nil error:nil]) {
                    LOG_ERR("Could not create directory " << [[tmpFileDirectory path] UTF8String]);
                    return;
                }
                NSString *tmpFileName = [[[self.document->copyFileURL lastPathComponent] stringByDeletingPathExtension] stringByAppendingString:[@"." stringByAppendingString:format]];
                downloadAsTmpURL = [tmpFileDirectory URLByAppendingPathComponent:tmpFileName];

                std::remove([[downloadAsTmpURL path] UTF8String]);

                DocumentData::get(self.document->appDocId).loKitDocument->saveAs([[downloadAsTmpURL absoluteString] UTF8String], [format UTF8String], nullptr);

                // Then verify that it indeed was saved, and then use an
                // UIDocumentPickerViewController to ask the user where to store the exported
                // document.

                struct stat statBuf;
                if (stat([[downloadAsTmpURL path] UTF8String], &statBuf) == -1) {
                    LOG_ERR("Could apparently not save to '" <<  [[downloadAsTmpURL path] UTF8String] << "'");
                    return;
                }
                UIDocumentPickerViewController *picker =
                    [[UIDocumentPickerViewController alloc] initForExportingURLs:[NSArray arrayWithObject:downloadAsTmpURL] asCopy:YES];
                picker.delegate = self;
                [self presentViewController:picker
                                   animated:YES
                                 completion:nil];
                return;
            }
        }

        const char *buf = [message.body UTF8String];
        fakeSocketWriteQueue(self.document->fakeClientFd, buf, strlen(buf));
    } else {
        LOG_ERR("Unrecognized kind of message received from WebView: " << [message.name UTF8String] << ":" << [message.body UTF8String]);
    }
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (documentPickerOpeningDocument) {
        documentPickerOpeningDocument = NO;
        NSURL *url = urls.firstObject;
        if (url != nil) {
            [self switchToDocumentAtURL:url];
        }
        return;
    }
    std::remove([[downloadAsTmpURL path] UTF8String]);
    std::remove([[[downloadAsTmpURL URLByDeletingLastPathComponent] path] UTF8String]);
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    if (documentPickerOpeningDocument) {
        documentPickerOpeningDocument = NO;
        return;
    }
    std::remove([[downloadAsTmpURL path] UTF8String]);
    std::remove([[[downloadAsTmpURL URLByDeletingLastPathComponent] path] UTF8String]);
}

- (void)scrollViewWillBeginZooming:(UIScrollView *)scrollView withView:(UIView *)view {
    scrollView.pinchGestureRecognizer.enabled = NO;
}

- (void)recoverCalcCanvasAfterKeyboardHidden
{
    // Same sequence as Android LOActivity.recoverCanvasAfterImeHidden.
    // The web view grows again when the toolbar drops, but the tile canvas
    // keeps the keyboard-height size until this runs.
    if (![nativeDocumentType isEqualToString:@"spreadsheet"]) {
        return;
    }
    NSString *script =
        @"(function(){try{"
         "function sync(){"
           "if(!(window.app&&app.map&&app.map._docLayer)){return;}"
           "var layer=app.map._docLayer;"
           "if(typeof layer._syncTileContainerSize==='function'){layer._syncTileContainerSize(true);}"
           "if(typeof layer._resetClientVisArea==='function'){layer._resetClientVisArea();}"
           "if(typeof layer._requestNewTiles==='function'){layer._requestNewTiles();}"
           "if(window.app.sectionContainer&&typeof app.sectionContainer.requestReDraw==='function'){app.sectionContainer.requestReDraw();}"
         "}"
         "setTimeout(sync,80);"
         "setTimeout(sync,400);"
         "}catch(e){}})();";
    [self sendToolbarJavaScript:script];
}

- (NSString *)currentIOSUserNameForWeb
{
    // Read USER_PROFILE_NAME (and the same fallbacks as Settings). Do not use
    // the LOK user_name pointer: that is still LocalUser#N when LocalStorage
    // captured an empty name at document load.
    return iosSettingsUserName();
}

// Exposes the Settings nickname to the web layer as window.__coolIOSUserName.
// WriterEditorCommentDialog reads it before the core view name.
- (void)injectIOSUserNameIntoWebView:(NSString *)name
{
    NSUInteger generation = ++iosUserNameSyncGeneration;
    [self injectIOSUserNameIntoWebView:name retryCount:0 generation:generation];
}

- (void)injectIOSUserNameIntoWebView:(NSString *)name retryCount:(NSUInteger)retryCount generation:(NSUInteger)generation
{
    if (name.length == 0 || [name hasPrefix:@"LocalUser#"]) {
        name = iosSettingsUserName();
    }
    if (name.length == 0 || isClosing || self.webView == nil) {
        return;
    }
    NSData *data = [NSJSONSerialization dataWithJSONObject:@[name] options:0 error:nil];
    NSString *encodedArray = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
    if (encodedArray.length < 2) {
        return;
    }
    // ["name"] -> "name": a JSON string literal that is safe to embed in JS.
    NSString *literal = [encodedArray substringWithRange:NSMakeRange(1, encodedArray.length - 2)];
    NSURL *support = [[[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask] firstObject];
    UIImage *avatar = [UIImage imageWithContentsOfFile:[[support URLByAppendingPathComponent:@"ai_profile_avatar.jpg"] path]] ?: [AppIcons iconNamed:@"avatar"];
    NSString *avatarData = @"";
    if (avatar) {
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(80, 80), NO, 1);
        [avatar drawInRect:CGRectMake(0, 0, 80, 80)];
        UIImage *thumbnail = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        NSData *png = UIImagePNGRepresentation(thumbnail);
        if (png) avatarData = [@"data:image/png;base64," stringByAppendingString:[png base64EncodedStringWithOptions:0]];
    }
    NSString *script = [NSString stringWithFormat:
        @"(function(){if(typeof window.__coolRegisterOwnCommentAuthorAlias==='function'){window.__coolRegisterOwnCommentAuthorAlias(%@);}window.__coolIOSUserName=%@;window.__coolIOSUserAvatar='%@';var id=window.app&&app.map&&app.map._docLayer?app.map._docLayer._viewId:null;return Number.isInteger(id)?id:-1;})();",
        literal, literal, avatarData];
    WKWebView *targetWebView = self.webView;
    __weak DocumentViewController *weakSelf = self;
    [targetWebView evaluateJavaScript:script completionHandler:^(id result, NSError *error) {
        DocumentViewController *owner = weakSelf;
        if (!owner || owner->isClosing || !owner->documentReady ||
            owner->iosUserNameSyncGeneration != generation || owner.webView != targetWebView) return;
        BOOL synced = NO;
        if (!error && [result isKindOfClass:NSNumber.class] && [result intValue] >= 0) {
            lok::Document *doc = [owner loKitDocumentOrNull];
            synced = doc && setIOSViewAuthor(doc, [result intValue], name.UTF8String);
            if (synced) {
                NSLog(@"[Comments] view_author_synced viewId=%d", [result intValue]);
            }
        }
        // DOCUMENT_READY can precede creation of the LOK view id. Retry only
        // this bounded initialization race; settings updates use the same path.
        if (!synced && owner->documentReady && retryCount < 20) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(100 * NSEC_PER_MSEC)),
                           dispatch_get_main_queue(), ^{
                if (!owner || owner->isClosing) return;
                if (owner->iosUserNameSyncGeneration != generation || owner.webView != targetWebView) return;
                [owner injectIOSUserNameIntoWebView:name retryCount:retryCount + 1 generation:generation];
            });
        }
    }];
}

- (void)iosUserNameDidChange:(NSNotification *)notification
{
    id name = notification.userInfo[@"name"];
    NSString *newName = [name isKindOfClass:[NSString class]] ? name : nil;
    if (newName.length == 0 || [newName hasPrefix:@"LocalUser#"]) {
        newName = iosSettingsUserName();
    }
    // refreshIOSUserName() may run off the main thread; WKWebView must be touched on main.
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf injectIOSUserNameIntoWebView:newName];
    });
}

// Keep touch diagnostics in the iOS Debug shell so device logs do not depend on
// Safari's console forwarding or require a shared Browser change to investigate.
- (void)installCalcTouchDiagnosticsIntoWebView
{
#if ENABLE_DEBUG == 1
    NSString *script = [NSString stringWithUTF8String:R"CALCDIAG(
(function () {
    if (window.__coolIOSCalcTouchDiagnostics || !window.app || !app.map) return;
    window.__coolIOSCalcTouchDiagnostics = true;
    var tap = window.AndroidCalcTap;
    var menu = window.AndroidCalcCellMenu;
    var input = window.AndroidSelectionMenu;
    function active() { return app.map && app.map._docLayer && app.map._docLayer._docType === 'spreadsheet'; }
    function state() {
        var last = tap && tap.iosLastCellTap;
        var down = tap && tap.iosDown;
        var request = input && input.pendingTextInputRequest;
        return {
            edit: app.map.isEditMode(), part: app.map._docLayer._selectedPart,
            address: app.calc && app.calc.cellAddress && app.calc.cellAddress.toArray(),
            cursor: !!(app.calc && app.calc.cellCursorVisible),
            caret: !!(app.file && app.file.textCursor && app.file.textCursor.visible),
            insertMode: !!app.map._docLayer.insertMode,
            down: down && {x: down.x, y: down.y, age: Date.now() - down.at, section: down.section.name},
            last: last && {cell: last.cell, age: Date.now() - last.at},
            dragging: app.sectionContainer && app.sectionContainer.isDraggingSomething(),
            menuRequest: !!(menu && menu.iosTapRequest),
            menuShown: !!(menu && menu.calcMenuShownOnIOS),
            input: request && {resolved: request.tapResolved, caret: request.caretConfirmed, cell: request.calcCell},
            socket: window.socket && {ready: window.socket.readyState, inflight: window.socket.msgInflight},
            focus: document.activeElement && (document.activeElement.id || document.activeElement.tagName)
        };
    }
    function log(stage, extra) {
        try {
            if (!active()) return;
            window.postMobileDebug('calc_touch_diag ' + JSON.stringify({stage: stage, state: state(), extra: extra}));
        } catch (_) { /* Diagnostics must never interrupt document events. */ }
    }
    function wrap(owner, name) {
        if (!owner || typeof owner[name] !== 'function') return;
        var original = owner[name];
        owner[name] = function () {
            log(name + ':before');
            try {
                var result = original.apply(this, arguments);
                log(name + ':after', {result: result});
                return result;
            } catch (error) {
                log(name + ':error', String(error && (error.stack || error.message) || error));
                throw error;
            }
        };
    }
    ['beginIOSTouch', 'endIOSTouch', 'dispatchIOSTapAt', 'resetIOSState', 'onIOSCellCursor'].forEach(function (name) { wrap(tap, name); });
    ['showForIOSTap', 'tryShow'].forEach(function (name) { wrap(menu, name); });
    ['beginTextInputRequest', 'resolveTextInputTap', 'onTextCaretUpdate', 'maybeShowKeyboardForTextInput'].forEach(function (name) { wrap(input, name); });
    ['apply', 'onResult'].forEach(function (name) { wrap(window.CalcTextFormatBridge, name); });
    ['touchstart', 'touchend', 'touchcancel'].forEach(function (name) {
        document.addEventListener(name, function (event) {
            try {
                if (!active()) return;
                var touch = event.changedTouches[0];
                var section = touch && app.sectionContainer.getIOSCalcSectionAtClient(touch.clientX, touch.clientY, event.target);
                log(name + ':capture', {target: event.target && (event.target.id || event.target.tagName), touches: event.touches.length,
                    x: touch && touch.clientX, y: touch && touch.clientY, section: section && section.name});
            } catch (error) { log(name + ':diagnostic_error', String(error)); }
        }, true);
    });
    window.addEventListener('error', function (event) { log('window_error', String(event.error && event.error.stack || event.message)); });
    window.addEventListener('unhandledrejection', function (event) { log('promise_error', String(event.reason && event.reason.stack || event.reason)); });
    if (window.socket && typeof window.socket.doSend === 'function') {
        var receive = window.socket.doSend;
        window.socket.doSend = function () {
            try { return receive.apply(this, arguments); }
            catch (error) {
                log('receive:error', String(error && (error.stack || error.message) || error));
                throw error;
            }
        };
    }
    wrap(app.map, 'focus');
    log('installed', {tap: !!tap, menu: !!menu, input: !!input, ios: !!window.ThisIsTheiOSApp});
})();
)CALCDIAG"];
    [self sendToolbarJavaScript:script];
#endif
}

// Trace only the iOS Impress text-box insertion path. Messages contain no
// document text or generic socket payloads and are sent through the existing
// DEBUG-only mobile console bridge.
- (void)installImpressTextBoxDiagnosticsIntoWebView
{
#if ENABLE_DEBUG == 1
    NSString *script = [NSString stringWithUTF8String:R"IMPTEXTBOXDIAG(
(function () {
    try {
        if (!window.app || !app.map) return;
        window.__coolIOSAppDebugEnabled = true;
        if (window.__coolIOSImpressTextBoxDiagInstalled) return;
        var panel = window.__coolImpressEditorPanel;
        var command = 'uno .uno:Text?CreateDirectly:bool=true';
        if (!panel || typeof panel.onFeature !== 'function') return;
        window.__coolIOSImpressTextBoxDiagInstalled = true;
        var sequence = 0;
        var active = null;
        function presentation() {
            return !!(app.map && app.map._docLayer && app.map._docLayer._docType === 'presentation');
        }
        function state() {
            var map = app.map, socket = app.socket, transport = socket && socket.socket;
            var blocked;
            try { blocked = !!(map.uiManager && map.uiManager.isUIBlocked && map.uiManager.isUIBlocked()); }
            catch (_) { blocked = null; }
            return {
                edit: !!(map.isEditMode && map.isEditMode()), uiBlocked: blocked,
                idleActive: !!(app.idleHandler && app.idleHandler._active),
                socketReadyState: transport && transport.readyState,
                inflight: transport && transport.msgInflight,
                docType: map._docLayer && map._docLayer._docType
            };
        }
        function log(stage, details, operation) {
            try {
                var target = operation || active;
                if (!target || !presentation()) return;
                var data = {op: target.id, stage: stage, state: state()};
                if (details) Object.keys(details).forEach(function (key) { data[key] = details[key]; });
                window.postMobileDebug('impress_textbox_diag ' + JSON.stringify(data));
            } catch (_) { /* Diagnostics must not affect editor behavior. */ }
        }
        function instrument(owner, name, kind) {
            if (!owner || typeof owner[name] !== 'function') return;
            var original = owner[name];
            var wrapped = function () {
                var operation = active;
                var isSendStage = kind === 'sendMessage' || kind === 'queue' || kind === 'doSend';
                var isGateStage = kind === 'sendUno_gate';
                var matching = operation && (!isSendStage && !isGateStage ||
                    (isSendStage && arguments[0] === command) ||
                    (isGateStage && arguments[0] === '.uno:Text?CreateDirectly:bool=true'));
                if (matching) log(kind + '_enter', null, operation);
                if (matching && kind === 'doSend') operation.dispatched = true;
                try {
                    var result = original.apply(this, arguments);
                    if (matching) {
                        if (kind === 'queue') operation.queued = true;
                        log(kind + '_return', {returnDefined: result !== undefined}, operation);
                        if (kind === 'sendMessage') {
                            log('sendMessage_result', {
                                dispatchEntered: !!operation.dispatched,
                                queued: !!operation.queued,
                                disposition: operation.dispatched ? 'doSend_entered' :
                                    (operation.queued ? 'queued' : 'no_dispatch_or_queue_observed')
                            }, operation);
                        }
                    }
                    return result;
                } catch (error) {
                    if (matching) log(kind + '_throw', {error: !!error}, operation);
                    throw error;
                }
            };
            owner[name] = wrapped;
            active.restores.push(function () { if (owner[name] === wrapped) owner[name] = original; });
        }
        function finish() {
            if (!active) return;
            var op = active;
            log('window_end', {queued: !!op.queued, doSendEntered: !!op.dispatched}, op);
            active = null;
            if (op.timer) window.clearTimeout(op.timer);
            try { if (app.events && app.events.off) app.events.off('TextCursorVisibility', op.cursorHandler); } catch (_) {}
            op.restores.reverse().forEach(function (restore) { try { restore(); } catch (_) {} });
        }
        var originalOnFeature = panel.onFeature;
        var wrappedOnFeature = function (feature) {
            try {
                if (feature && feature.id === 'insert-textbox' && feature.unocmd === '.uno:Text?CreateDirectly:bool=true' && presentation()) {
                    if (active) finish();
                    active = {id: 'iosppt-textbox-' + Date.now() + '-' + (++sequence), restores: [], queued: false, dispatched: false};
                    active.timer = window.setTimeout(finish, 10000);
                    var op = active;
                    log('feature', {featureId: feature.id}, op);
                    if (app.events && app.events.on) {
                        op.cursorHandler = function (event) {
                            log('text_cursor_visibility', {visible: !!(event && event.detail && event.detail.visible)}, op);
                        };
                        app.events.on('TextCursorVisibility', op.cursorHandler);
                    }
                    var selection = app.definitions && app.definitions.graphicSelection;
                    if (selection && typeof selection.onMessage === 'function') {
                        var originalSelection = selection.onMessage;
                        var wrappedSelection = function (message) {
                            var isSelection = typeof message === 'string' && message.indexOf('graphicselection:') === 0;
                            var result = originalSelection.apply(this, arguments);
                            if (isSelection && active === op) {
                                var has = false;
                                try { has = !!selection.hasActiveSelection(); } catch (_) {}
                                log('graphic_selection', {hasSelection: has}, op);
                            }
                            return result;
                        };
                        selection.onMessage = wrappedSelection;
                        op.restores.push(function () { if (selection.onMessage === wrappedSelection) selection.onMessage = originalSelection; });
                    }
                    instrument(panel, 'close', 'panel_close');
                    instrument(app.map, 'sendUnoCommand', 'sendUno_gate');
                    instrument(app.socket, 'sendMessage', 'sendMessage');
                    instrument(app.socket, '_enqueueMessageForReconnect', 'queue');
                    instrument(app.socket, '_doSend', 'doSend');
                }
            } catch (_) { /* Keep the feature handler independent of diagnostics. */ }
            return originalOnFeature.apply(this, arguments);
        };
        panel.onFeature = wrappedOnFeature;
        log('installed', {panelHooked: true});
    } catch (_) { /* Never let DEBUG instrumentation break document startup. */ }
})();
)IMPTEXTBOXDIAG"];
    [self sendToolbarJavaScript:script];
#endif
}

// Shows the on-screen keyboard when the core reports a text caret appearing in edit mode.
// This replaces the old manual "呼出键盘" action. Only the hidden -> visible transition
// calls focus(true), so the keyboard is not re-raised on every cursor message.
- (void)installCaretKeyboardHookIntoWebView
{
    [self sendToolbarJavaScript:
     @"(function(){"
      "if(window.__coolIOSCaretKeyboardHooked){return;}"
      "if(!(window.app&&app.events&&app.map)){return;}"
      "window.__coolIOSCaretKeyboardHooked=true;"
      "var caretVisible=false;"
      "app.events.on('TextCursorVisibility',function(e){"
      "var visible=!!(e&&e.detail&&e.detail.visible);"
      "var caretAppeared=visible&&!caretVisible;"
      "caretVisible=visible;"
      "if(!caretAppeared||window.__coolIOSKeyboardDismissed||document.querySelector('.writer-function-sheet')){return;}"
      "var map=app.map;"
      "if(!map||typeof map.isEditMode!=='function'||!map.isEditMode()){return;}"
      "if(typeof window.__coolShouldSuppressDocumentKeyboard==='function'&&window.__coolShouldSuppressDocumentKeyboard()){return;}"
      "if(document.querySelector('[data-cool-mobile-ai-ui=\"1\"]')){return;}"
      "if(typeof map.focus==='function'){map.focus(true);}"
      "});"
      "})();"];
}


// A hardware keyboard can leave just the input accessory on screen. Hide the
// document actions for that frame too, without reserving a software keyboard.
- (BOOL)keyboardFrameCoversDocument:(CGRect)frame
{
    UIWindow *window = self.view.window;
    CGRect local = window
        ? [self.view convertRect:frame fromCoordinateSpace:window.screen.coordinateSpace]
        : [self.view convertRect:frame fromView:nil];
    return !CGRectIsEmpty(local) && CGRectIntersectsRect(self.view.bounds, local);
}

// Keep toolbar visibility and selection state in sync across repeated keyboard notifications.
- (void)applyKeyboardVisibleState:(BOOL)keyboardVisible
{
    if (keyboardVisibleForCanvas == keyboardVisible) {
        return;
    }
    keyboardVisibleForCanvas = keyboardVisible;
    [self updateAssistantChrome];
    [self sendToolbarJavaScript:keyboardVisible
        ? @"if(window.__coolMobileSelectionMenu&&__coolMobileSelectionMenu.setKeyboardVisible){__coolMobileSelectionMenu.setKeyboardVisible(true);}"
        : @"if(window.__coolMobileSelectionMenu&&__coolMobileSelectionMenu.setKeyboardVisible){__coolMobileSelectionMenu.setKeyboardVisible(false);}"];
}

- (void)publishPanelKeyboardFrame:(NSNotification *)notification hiding:(BOOL)hiding
{
    BOOL overlayKeyboard = keyboardOverlayPanelVisible && self.view.bounds.size.width > self.view.bounds.size.height;
    if (isClosing || !self.webView ||
        (!overlayKeyboard && ![nativeDocumentType isEqualToString:@"spreadsheet"]))
        return;
    CGRect endFrame = [notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect local = self.view.window
        ? [self.webView convertRect:endFrame fromCoordinateSpace:self.view.window.screen.coordinateSpace]
        : [self.webView convertRect:endFrame fromView:nil];
    CGFloat webHeight = CGRectGetHeight(self.webView.bounds);
    // Measure within the WebView, not the screen: the toolbar/keyboard guide
    // may already have reduced the WebView's frame.
    CGFloat overlap = !hiding && !CGRectIsEmpty(local)
        && CGRectIntersectsRect(self.webView.bounds, local)
        ? MAX(0, webHeight - MAX(0, CGRectGetMinY(local))) : 0;
    CGFloat visibleHeight = MAX(0, webHeight - overlap);
    NSString *script = [NSString stringWithFormat:
        @"window.dispatchEvent(new CustomEvent('cool-ios-keyboard-frame',{detail:{visibleHeight:%.3f,keyboardOverlap:%.3f,webViewHeight:%.3f}}));",
        (double)visibleHeight, (double)overlap, (double)webHeight];
    [self.webView evaluateJavaScript:script completionHandler:nil];
}

// Animates the layout pass that lets keyboardLayoutGuide move the bottom toolbar.
// The toolbar's vertical position comes from the guide, so no constant is set here.
- (void)animateKeyboardLayoutForNotification:(NSNotification *)notification
                                  completion:(void (^)(void))completion
{
    NSTimeInterval duration = [notification.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    UIViewAnimationOptions options =
        ([notification.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue] << 16)
        | UIViewAnimationOptionBeginFromCurrentState;

    // WillShow and a covering WillChange are delivered together. A single flag
    // would be cleared by the first completion while the second animation is
    // still running, and viewSafeAreaInsetsDidChange would then lay the toolbar out.
    keyboardTransitionDepth += 1;
    keyboardTransitionActive = YES;
    [UIView animateWithDuration:duration
                          delay:0.0
                        options:options
                     animations:^{
        [self.view layoutIfNeeded];
    }
                     completion:^(BOOL finished) {
        if (self->keyboardTransitionDepth > 0)
            self->keyboardTransitionDepth -= 1;
        self->keyboardTransitionActive = self->keyboardTransitionDepth > 0;
        if (completion != nil) {
            completion();
        }
    }];
}

- (void)keyboardWillShow:(NSNotification *)notification
{
    [self attachKeyboardAccessoryToWebContentView];
    CGRect keyboardFrame = [notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
#if ENABLE_DEBUG == 1
    if ([nativeDocumentType isEqualToString:@"spreadsheet"])
        NSLog(@"calc_touch_diag native_keyboard_show height=%.1f", CGRectGetHeight(keyboardFrame));
#endif
    if ([self keyboardFrameCoversDocument:keyboardFrame]) {
        [self applyKeyboardVisibleState:YES];
    }
    [self publishPanelKeyboardFrame:notification hiding:NO];
    [self animateKeyboardLayoutForNotification:notification completion:^{
        [self publishPanelKeyboardFrame:notification hiding:NO];
    }];
}

- (void)keyboardWillHide:(NSNotification *)notification
{
    BOOL keyboardWasVisible = keyboardVisibleForCanvas;
    if (keyboardWasVisible) [self sendToolbarJavaScript:@"window.__coolIOSKeyboardDismissed=true;"];
    [self applyKeyboardVisibleState:NO];
    [self publishPanelKeyboardFrame:notification hiding:YES];
    [self animateKeyboardLayoutForNotification:notification completion:^{
        [self publishPanelKeyboardFrame:notification hiding:YES];
        if (keyboardWasVisible) {
            [self recoverCalcCanvasAfterKeyboardHidden];
        }
    }];
}

// Some keyboards only send WillChange. Hide the toolbar when their frame covers the view.
- (void)keyboardWillChangeFrame:(NSNotification *)notification
{
    CGRect keyboardFrame = [notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    // A second show often delivers a frame that misses the view. Laying out
    // against that frame lets keyboardLayoutGuide drop the toolbar. WillHide
    // owns a real dismiss.
    if (![self keyboardFrameCoversDocument:keyboardFrame]) {
        // With no transition in flight, a missing frame means the keyboard is gone
        // (external keyboard, floating keyboard, or a dismiss without WillHide), so
        // restore the document toolbar. An in-flight transition may report a
        // transient miss, so leave it alone.
        if (!keyboardTransitionActive && keyboardVisibleForCanvas) {
            [self applyKeyboardVisibleState:NO];
        }
        [self publishPanelKeyboardFrame:notification hiding:YES];
        return;
    }
    if (!keyboardVisibleForCanvas)
        [self applyKeyboardVisibleState:YES];
    [self publishPanelKeyboardFrame:notification hiding:NO];
    [self animateKeyboardLayoutForNotification:notification completion:^{
        [self publishPanelKeyboardFrame:notification hiding:NO];
    }];
}

- (void)viewSafeAreaInsetsDidChange
{
    [super viewSafeAreaInsetsDidChange];
    [topToolbarController relayout];
    // During a keyboard animation the guide drives the bottom toolbar; do not lay it out here.
    if (!keyboardTransitionActive) {
        [bottomToolbarController relayout];
    }
    [self sendToolbarJavaScript:@"if(window.app&&app.map&&typeof app.map.invalidateSize==='function'){app.map.invalidateSize();}"];
}

- (void)syncDocumentWindowGeometry {
    [self updateAssistantChrome];
    BOOL landscape = self.view.bounds.size.width > self.view.bounds.size.height;
    [self sendToolbarJavaScript:[NSString stringWithFormat:
        @"window.__coolDocumentWindowLandscape=%@;window.dispatchEvent(new Event('resize'));"
         "if(window.app&&app.map&&typeof app.map.invalidateSize==='function'){app.map.invalidateSize();}",
        landscape ? @"true" : @"false"]];
}

- (void)viewWillTransitionToSize:(CGSize)size
       withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator
{
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        [topToolbarController relayout];
        [bottomToolbarController relayout];
    } completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        [self syncDocumentWindowGeometry];
    }];
}

- (void)fontPickerViewControllerDidPickFont:(UIFontPickerViewController *)viewController {
    // Partial fix #5885 Close the font picker when a font is tapped
    // This matches the behavior of Apple apps such as Pages and Mail.
    [viewController dismissViewControllerAnimated:YES completion:nil];

    // NSLog(@"Picked font: %@", [viewController selectedFontDescriptor]);
    NSDictionary<UIFontDescriptorAttributeName, id> *attribs = [[viewController selectedFontDescriptor] fontAttributes];
    NSString *family = attribs[UIFontDescriptorFamilyAttribute];
    if (family && [family length] > 0) {
        NSString *js = [[@"window.MagicFontNameCallback('" stringByAppendingString:family] stringByAppendingString:@"');"];
        [self.webView evaluateJavaScript:js
                       completionHandler:^(id _Nullable obj, NSError * _Nullable error)
             {
                 if (error) {
                     LOG_ERR("Error after " << [js UTF8String] << ": " << [[error localizedDescription] UTF8String]);
                     NSString *jsException = error.userInfo[@"WKJavaScriptExceptionMessage"];
                     if (jsException != nil)
                         LOG_ERR("JavaScript exception: " << [jsException UTF8String]);
                 }
             }
         ];
    }
}

- (NSString *)documentCanvasRecoverJavaScript
{
    // The first iOS layout can finish before LOK has a usable canvas.  A single
    // invalidateSize() is not enough in that case: the first tile request can
    // be made with stale client zoom/viewport values and leave the preview
    // white until the document is reopened.  Keep this in parity with the
    // Android visible-tile recovery sequence and retry while the socket/core
    // is still connecting.
    return @"(function(){try{"
            "var maxRetries=75;"
            "function mapReady(){"
              "var map=window.app&&app.map;"
              "if(!map||typeof map.invalidateSize!=='function'||!map._loaded){return null;}"
              "var size=typeof map.getSize==='function'?map.getSize():null;"
              "var canvas=document.getElementById('canvas-container');"
              "var rect=canvas&&typeof canvas.getBoundingClientRect==='function'?canvas.getBoundingClientRect():null;"
              "if((!size||size.x<1||size.y<1)&&(!rect||rect.width<1||rect.height<1)){return null;}"
              "if(window.app&&app.socket&&typeof app.socket.isTemporarilyReconnecting==='function'&&app.socket.isTemporarilyReconnecting()){return null;}"
              "return map;"
            "}"
            "function recover(tag,hard,retry){"
                "try{"
                "var map=mapReady();"
                "if(!map){if(retry<maxRetries){setTimeout(function(){recover(tag,hard,retry+1);},120);}return;}"
                "if(typeof window.dispatchEvent==='function'&&typeof Event==='function'){window.dispatchEvent(new Event('resize'));}"
                "map._sizeChanged=true;"
                "map.invalidateSize(false);"
                "var layer=map._docLayer;"
                "if(layer&&typeof layer._resetClientVisArea==='function'){layer._resetClientVisArea();}"
                "if(layer&&typeof layer._sendClientZoom==='function'){layer._sendClientZoom(true);}"
                "if(layer&&typeof layer._requestNewTiles==='function'){layer._requestNewTiles();}"
                "var tm=window.TileManager||(typeof TileManager!=='undefined'?TileManager:null);"
                "if(tm&&typeof tm.refreshTilesInBackground==='function'){tm.refreshTilesInBackground();}"
                "if(tm&&typeof tm.update==='function'){tm.update();}"
                "if(window.app&&app.sectionContainer&&typeof app.sectionContainer.requestReDraw==='function'){app.sectionContainer.requestReDraw();}"
                "if(hard&&tm&&typeof tm.redraw==='function'){tm.redraw();}"
                "if(hard){var canvas=document.getElementById('document-canvas');"
                "var box=document.getElementById('canvas-container');"
                "var boxRect=box&&typeof box.getBoundingClientRect==='function'?box.getBoundingClientRect():null;"
                "if(canvas&&((canvas.width>0&&canvas.height>0)||(boxRect&&boxRect.width>1&&boxRect.height>1))){canvas.style.visibility='visible';}}"
                "if(window.app&&app.console&&typeof app.console.debug==='function'){app.console.debug('ios canvas recover tag='+tag+' hard='+hard);}"
              "}catch(e){"
                "if(retry<maxRetries){setTimeout(function(){recover(tag,hard,retry+1);},120);}"
                "else if(window.console&&console.warn){console.warn('ios_canvas_recover_failed',e);}"
              "}"
            "}"
            "function canvasShown(){"
              "var canvas=document.getElementById('document-canvas');"
              "if(!canvas||canvas.style.visibility==='hidden'){return false;}"
              "var box=document.getElementById('canvas-container');"
              "var boxRect=box&&typeof box.getBoundingClientRect==='function'?box.getBoundingClientRect():null;"
              "return (canvas.width>0&&canvas.height>0)||(boxRect&&boxRect.width>1&&boxRect.height>1);"
            "}"
            "if(canvasShown()){return 'visible';}"
            "setTimeout(function(){recover('soon',false,0);},120);"
            "setTimeout(function(){recover('mid',false,0);},420);"
            "setTimeout(function(){recover('late',false,0);},900);"
            "setTimeout(function(){recover('final',true,0);},1700);"
            "return 'pending';"
            "}catch(e){console.error('canvas_recover '+String(e&&e.message||e));return 'err';}})();";
}

- (BOOL)isDocumentOpeningStateVisible
{
    return documentOpeningStateWanted;
}

- (void)attachDocumentOpeningOverlay
{
    if (!documentOpeningStateWanted || self.webView == nil) {
        return;
    }
    if (documentOpeningOverlay == nil) {
        UIView *overlay = [[UIView alloc] init];
        overlay.translatesAutoresizingMaskIntoConstraints = NO;
        overlay.backgroundColor = UIColor.clearColor;
        overlay.opaque = NO;

        UILabel *label = [[UILabel alloc] init];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        label.text = @"正在打开";
        label.textAlignment = NSTextAlignmentCenter;
        label.textColor = [UIColor colorWithRed:32.0 / 255.0
                                           green:33.0 / 255.0
                                            blue:36.0 / 255.0
                                           alpha:1.0];
        label.font = [UIFont systemFontOfSize:16.0];

        UIActivityIndicatorView *indicator = [[UIActivityIndicatorView alloc]
            initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        indicator.translatesAutoresizingMaskIntoConstraints = NO;
        indicator.color = label.textColor;
        indicator.hidesWhenStopped = YES;

        UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[ label, indicator ]];
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        stack.axis = UILayoutConstraintAxisVertical;
        stack.alignment = UIStackViewAlignmentCenter;
        stack.spacing = 12.0;
        [overlay addSubview:stack];
        [NSLayoutConstraint activateConstraints:@[
            [stack.centerXAnchor constraintEqualToAnchor:overlay.centerXAnchor],
            [stack.centerYAnchor constraintEqualToAnchor:overlay.centerYAnchor],
        ]];

        documentOpeningOverlay = overlay;
        documentOpeningIndicator = indicator;
    }
    if (documentOpeningOverlay.superview != self.view) {
        [documentOpeningOverlay removeFromSuperview];
        [self.view insertSubview:documentOpeningOverlay aboveSubview:self.webView];
        [NSLayoutConstraint activateConstraints:@[
            [documentOpeningOverlay.topAnchor constraintEqualToAnchor:self.webView.topAnchor],
            [documentOpeningOverlay.leadingAnchor constraintEqualToAnchor:self.webView.leadingAnchor],
            [documentOpeningOverlay.trailingAnchor constraintEqualToAnchor:self.webView.trailingAnchor],
            [documentOpeningOverlay.bottomAnchor constraintEqualToAnchor:self.webView.bottomAnchor],
        ]];
    }
    documentOpeningOverlay.hidden = NO;
    [documentOpeningIndicator startAnimating];
}

- (void)showDocumentOpeningState
{
    documentOpeningEpoch += 1;
    documentOpeningStateWanted = YES;
    documentOpeningCanvasMayHide = NO;
    documentCanvasRecoverAttempts = 0;
    documentCanvasRecoverSucceeded = NO;
    documentCanvasRecoverInFlight = NO;
    const int epoch = documentOpeningEpoch;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!self->isClosing && self->documentOpeningStateWanted && self->documentOpeningEpoch == epoch)
            [self attachDocumentOpeningOverlay];
    });
}

- (void)hideDocumentOpeningState
{
    documentOpeningStateWanted = NO;
    documentOpeningCanvasMayHide = NO;
    [documentOpeningIndicator stopAnimating];
    documentOpeningOverlay.hidden = YES;
}

- (void)retryDocumentCanvasRecover
{
    const int openingEpoch = documentOpeningEpoch;
    documentCanvasRecoverInFlight = YES;
    __weak DocumentViewController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        DocumentViewController *retrySelf = weakSelf;
        if (retrySelf == nil || retrySelf->isClosing
            || retrySelf->documentOpeningEpoch != openingEpoch) {
            return;
        }
        retrySelf->documentCanvasRecoverInFlight = NO;
        [retrySelf scheduleDocumentCanvasRecover];
    });
}

- (void)evaluateDocumentCanvasRecoverOnce
{
    if (isClosing || self.webView == nil) {
        return;
    }
    [self sendToolbarJavaScript:[self documentCanvasRecoverJavaScript]];
}

- (void)scheduleDocumentCanvasRecover
{
    if (isClosing || self.webView == nil || documentCanvasRecoverSucceeded
        || documentCanvasRecoverInFlight) {
        return;
    }
    // The previous document's canvas is still in the web view until the new
    // load finishes. Keep the indicator up without treating that as success.
    if ([self isDocumentOpeningStateVisible] && !documentOpeningCanvasMayHide) {
        [self retryDocumentCanvasRecover];
        return;
    }
    CGSize boundsSize = self.webView.bounds.size;
    const BOOL boundsReady = boundsSize.width >= 1.0 && boundsSize.height >= 1.0;
    if (!boundsReady && ![self isDocumentOpeningStateVisible]) {
        return;
    }
    if (documentCanvasRecoverAttempts >= 24) {
        LOG_ERR("document canvas recover gave up after 24 attempts");
        [self hideDocumentOpeningState];
        return;
    }
    if (!boundsReady) {
        documentCanvasRecoverAttempts += 1;
        [self retryDocumentCanvasRecover];
        return;
    }
    documentCanvasRecoverAttempts += 1;
    documentCanvasRecoverInFlight = YES;
    const int openingEpoch = documentOpeningEpoch;
    __weak DocumentViewController *weakSelf = self;
    [self.webView evaluateJavaScript:[self documentCanvasRecoverJavaScript]
                   completionHandler:^(id result, NSError *error) {
        DocumentViewController *strongSelf = weakSelf;
        if (strongSelf == nil || strongSelf->isClosing
            || strongSelf->documentOpeningEpoch != openingEpoch) {
            return;
        }
        strongSelf->documentCanvasRecoverInFlight = NO;
        if (error) {
            LOG_ERR("document canvas recover JS failed: "
                    << [[error localizedDescription] UTF8String]);
        }
        NSString *status = [result isKindOfClass:[NSString class]] ? (NSString *)result : @"err";
        if ([status isEqualToString:@"visible"]) {
            if ([strongSelf isDocumentOpeningStateVisible]
                && !strongSelf->documentOpeningCanvasMayHide) {
                [strongSelf retryDocumentCanvasRecover];
                return;
            }
            strongSelf->documentCanvasRecoverSucceeded = YES;
            [strongSelf hideDocumentOpeningState];
            return;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            DocumentViewController *retrySelf = weakSelf;
            if (retrySelf == nil || retrySelf->isClosing
                || retrySelf->documentOpeningEpoch != openingEpoch) {
                return;
            }
            [retrySelf scheduleDocumentCanvasRecover];
        });
    }];
}

- (void)sendToolbarJavaScript:(NSString *)script
{
    [self.webView evaluateJavaScript:script
                   completionHandler:^(id _Nullable obj, NSError * _Nullable error) {
        if (error) {
            LOG_ERR("Toolbar JavaScript failed: " << [[error localizedDescription] UTF8String]);
        }
    }];
}

- (void)syncIosNativeEditingFlag
{
    if (self.webView == nil) {
        return;
    }
    NSString *flag = nativeEditMode ? @"true" : @"false";
    NSString *script = [NSString stringWithFormat:
        @"if(window.__coolSetIosNativeEditing){window.__coolSetIosNativeEditing(%@);}",
        flag];
    [self.webView evaluateJavaScript:script completionHandler:nil];
}

- (void)applyNativeEditMode:(BOOL)editMode
{
    nativeEditMode = editMode;
    if (!editMode && [CommentInfoOverlay isVisibleInHostViewController:self]) {
        [self hideWriterCommentInfoClearingWebState];
    }
    [self dismissWriterOverlayUi];
    [topToolbarController setDocumentType:nativeDocumentType];
    [topToolbarController setEditMode:editMode];
    [bottomToolbarController setEditMode:editMode];
    [bottomToolbarController setCompact:NO];
    [self syncIosNativeEditingFlag];
}

- (void)dismissWriterOverlayUi
{
    if ([self.presentedViewController isKindOfClass:[PreviewFunctionSheetController class]]) {
        [self dismissViewControllerAnimated:YES completion:nil];
    }
    [self sendToolbarJavaScript:
     @"(function(){"
      "function c(o){if(o&&typeof o.close==='function'){o.close();}}"
      "c(window.__coolWriterEditorPanel);"
      "c(window.__coolImpressEditorPanel);"
      "c(window.__coolCalcEditorPanel);"
      "c(window.__coolWriterCharPanel);"
      "c(window.__coolWriterParaPanel);"
      "if(window.__coolWriterFindReplace&&window.__coolWriterFindReplace.close){window.__coolWriterFindReplace.close();}"
      "if(window.WriterWordCountSheet&&WriterWordCountSheet.closeActive){WriterWordCountSheet.closeActive();}"
      "if(window.WriterSpellingSheet&&WriterSpellingSheet.closeActive){WriterSpellingSheet.closeActive();}"
      "c(window.__coolWriterAiPanel);"
      "})();"];
}

- (void)applyNativeUndoRedoState:(NSString *)message
{
    BOOL undoEnabled = NO;
    BOOL redoEnabled = NO;
    for (NSString *part in [message componentsSeparatedByString:@" "]) {
        if ([part hasPrefix:@"undo="]) {
            undoEnabled = [[part substringFromIndex:5] boolValue];
        } else if ([part hasPrefix:@"redo="]) {
            redoEnabled = [[part substringFromIndex:5] boolValue];
        }
    }
    topToolbarController.undoEnabled = undoEnabled;
    topToolbarController.redoEnabled = redoEnabled;
}

- (void)recordNativeUndoableEdit:(NSString *)message
{
    NSString *reason = @"native_edit";
    for (NSString *part in [message componentsSeparatedByString:@" "]) {
        if ([part hasPrefix:@"reason="]) {
            reason = [part substringFromIndex:7];
            break;
        }
    }
    [topToolbarController recordUndoableNativeEdit:reason];
}

- (void)applyNativeCommentCount:(NSString *)message
{
    NSInteger count = 0;
    for (NSString *part in [message componentsSeparatedByString:@" "]) {
        if ([part hasPrefix:@"n="]) {
            count = [[part substringFromIndex:2] integerValue];
            break;
        }
    }
    topToolbarController.commentCount = count;
}

- (void)saveAfterReadOnlyTransition
{
    if (self.document->fakeClientFd < 0) {
        return;
    }
    const char *saveMessage = "save dontTerminateEdit=1 dontSaveIfUnmodified=0";
    fakeSocketWriteQueue(self.document->fakeClientFd, saveMessage, strlen(saveMessage));
}

- (void)dismissDocumentKeyboard
{
    [self.view endEditing:YES];
    [self.webView endEditing:YES];
    [self sendToolbarJavaScript:
     @"(function(){"
      "function c(o){if(o&&typeof o.close==='function'){o.close();}}"
      "c(window.__coolWriterAiPanel);"
      "var ae=document.activeElement;"
      "if(ae&&ae!==document.body&&typeof ae.blur==='function'){ae.blur();}"
      "try{"
      "var ta=window.app&&app.map&&app.map._textInput&&app.map._textInput._textArea;"
      "if(ta&&typeof ta.blur==='function'){ta.blur();}"
      "}catch(e){}"
      "})();"];
}

- (void)finishNativeEditing
{
    [self dismissDocumentKeyboard];
    [self dismissWriterOverlayUi];
    NSString *script = @"(function(){"
                        "if(window.app&&app.map){"
                        "if(typeof app.map.setPermission==='function'){"
                        "app.map.setPermission('readonly');"
                        "}else if(typeof app.map.fire==='function'){"
                        "app.map.fire('readonlymode');"
                        "}"
                        "}"
                        "})();";
    [self sendToolbarJavaScript:script];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self saveAfterReadOnlyTransition];
    });
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    [self attachKeyboardAccessoryToWebContentView];
    if (self.webView == nil) {
        return;
    }
    CGSize currentSize = self.webView.bounds.size;
    const BOOL firstValidLayout =
        lastWebViewLayoutSize.width < 1.0 || lastWebViewLayoutSize.height < 1.0;
    if (currentSize.width < 1.0 || currentSize.height < 1.0) {
        return;
    }
    const BOOL sizeChanged =
        fabs(currentSize.width - lastWebViewLayoutSize.width) > 1.0
        || fabs(currentSize.height - lastWebViewLayoutSize.height) > 1.0;
    if (!firstValidLayout && !sizeChanged) {
        return;
    }
    lastWebViewLayoutSize = currentSize;
    if (!firstValidLayout) {
        documentCanvasRecoverAttempts = 0;
        documentCanvasRecoverSucceeded = NO;
    }
    [self scheduleDocumentCanvasRecover];
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    [(AppDelegate *)UIApplication.sharedApplication.delegate setOrientationPolicy:(aiDrawer.open ? MobileOrientationPolicyHome : MobileOrientationPolicyDocument) forWindow:self.view.window];
    [self updateSlideshowOrientation:NO];
    [self.webView evaluateJavaScript:@"window.__iosSyncSlideshowOrientation && window.__iosSyncSlideshowOrientation(true)" completionHandler:nil];
    documentPageDidAppear = YES;
    [self refreshOpenDocumentCount];
    [self scheduleDocumentCanvasRecover];
    [self maybeAutoGenerateAiContentAfterLoad];
}

- (void)refreshOpenDocumentCount
{
    RecentDocumentsStore *store = [[RecentDocumentsStore alloc] init];
    [topToolbarController setOpenDocumentCount:(NSInteger)store.openDocumentCount];
}

- (void)switchToDocumentAtURL:(NSURL *)url
{
    [self replaceDocumentInPlaceAtURL:url];
}

- (void)showToolbarPlaceholder:(NSString *)message
{
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"提示"
                                                                     message:message
                                                              preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定"
                                               style:UIAlertActionStyleDefault
                                             handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)topToolbarDidPressBack
{
    if (nativeEditMode) {
        [self finishNativeEditing];
    } else {
        [self dismissDocumentViewController];
    }
}

- (void)topToolbarDidPressDone
{
    [self finishNativeEditing];
}

- (void)topToolbarDidPressUndo
{
    [self sendToolbarJavaScript:@"if(window.app&&app.socket){app.socket.sendMessage('uno .uno:Undo');}"];
}

- (void)topToolbarDidPressRedo
{
    [self sendToolbarJavaScript:@"if(window.app&&app.socket){app.socket.sendMessage('uno .uno:Redo');}"];
}

- (void)topToolbarDidPressSearch
{
    // The preview top bar is find-only; replacement is enabled in native edit mode.
    // Preview「功能 → 审阅 → 查找」uses previewFunctionSheetDidRequestFindReplace (find-only).
    NSString *replaceEnabled = nativeEditMode ? @"true" : @"false";
    NSString *script = [NSString stringWithFormat:
        @"if(window.__coolWriterFindReplace&&window.__coolWriterFindReplace.open){window.__coolWriterFindReplace.open({replaceEnabled:%@});}",
        replaceEnabled];
    [self sendToolbarJavaScript:script];
}

- (void)topToolbarDidPressShare
{
    NSURL *fileURL = self.document->copyFileURL;
    if (!fileURL) {
        return;
    }
    UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[fileURL]
                                                                            applicationActivities:nil];
    UIPopoverPresentationController *popover = activity.popoverPresentationController;
    popover.sourceView = self.view;
    popover.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), 56.0, 1.0, 1.0);
    [self presentViewController:activity animated:YES completion:nil];
}

- (void)topToolbarDidPressDocuments
{
    [self refreshOpenDocumentCount];
    RecentDocumentsStore *store = [[RecentDocumentsStore alloc] init];
    [DocumentTabsSheetController presentFrom:self
                                       store:store
                                  currentURL:self.document.fileURL
                                    delegate:self];
}

- (void)topToolbarDidPressClose
{
    [self dismissDocumentViewController];
}

- (void)topToolbarDidPressComment
{
    NSString *script = @"(function(){"
                        "if(typeof window.__coolFetchWriterComments==='function'){"
                        "return window.__coolFetchWriterComments();"
                        "}"
                        "return '{\"comments\":[]}';"
                        "})();";
    [self.webView evaluateJavaScript:script
                   completionHandler:^(id _Nullable result, NSError * _Nullable error) {
        if (error != nil) {
            LOG_ERR("Fetch writer comments failed: " << [[error localizedDescription] UTF8String]);
            [self presentWriterCommentList:@[]];
            return;
        }
        NSString *json = [result isKindOfClass:[NSString class]] ? (NSString *)result : @"{\"comments\":[]}";
        [self presentWriterCommentListFromJson:json];
    }];
}

- (void)showWriterCommentInfoFromJSON:(NSString *)json
{
    if (!documentReady || isClosing || self.document == nil ||
        ![nativeDocumentType isEqualToString:@"text"] || json.length == 0) {
        return;
    }
    NSData *data = [json dataUsingEncoding:NSUTF8StringEncoding];
    id parsed = data != nil ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![parsed isKindOfClass:[NSDictionary class]]) return;
    NSDictionary *payload = (NSDictionary *)parsed;
    NSString *kind = [payload[@"kind"] isKindOfClass:[NSString class]] ? payload[@"kind"] : @"comment";
    if (![kind isEqualToString:@"comment"] && ![kind isEqualToString:@"revision"]) return;
    NSString *commentId = [payload[@"id"] isKindOfClass:[NSString class]] ? payload[@"id"] : @"";
    if (commentId.length == 0 || [commentId isEqualToString:@"new"]) return;

    NSArray *comments = [payload[@"comments"] isKindOfClass:[NSArray class]] ? payload[@"comments"] : @[payload];
    NSMutableArray *validComments = [NSMutableArray array];
    for (id entry in comments) {
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *item = (NSDictionary *)entry;
        NSString *itemId = [item[@"id"] isKindOfClass:[NSString class]] ? item[@"id"] : @"";
        if (itemId.length == 0 || [itemId isEqualToString:@"new"]) continue;
        NSMutableDictionary *normalized = [item mutableCopy];
        normalized[@"kind"] = kind;
        normalized[@"isPresentation"] = @([nativeDocumentType isEqualToString:@"presentation"]);
        [validComments addObject:normalized];
    }
    if (validComments.count == 0) return;
    NSMutableDictionary *safePayload = [payload mutableCopy];
    safePayload[@"kind"] = kind;
    safePayload[@"comments"] = validComments;

    writerCommentInfoDocumentId = self.document->appDocId;
    writerCommentInfoGeneration++;
    writerCommentInfoActiveId = commentId;
    writerCommentInfoActionInFlight = NO;
    NSURL *support = [[[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory
                                                              inDomains:NSUserDomainMask] lastObject];
    NSURL *avatarURL = [support URLByAppendingPathComponent:@"ai_profile_avatar.jpg"];
    UIImage *avatar = [UIImage imageWithContentsOfFile:avatarURL.path] ?: [AppIcons iconNamed:@"avatar"];
    NSString *ownAuthorName = [self currentIOSUserNameForWeb] ?: @"";
    __weak DocumentViewController *weakSelf = self;
    [CommentInfoOverlay showInHostViewController:self
                                         comment:safePayload
                                  ownAuthorName:ownAuthorName
                                         avatar:avatar
                                        canEdit:nativeEditMode
                                         onClose:^{
        [weakSelf hideWriterCommentInfoClearingWebState];
    }
                                          onEdit:^(NSString *itemId, NSString *text) {
        [weakSelf runWriterCommentInfoAction:@"__coolEditWriterCommentInfo" commentId:itemId text:text];
    }
                                        onDelete:^(NSString *itemId, NSString *text) {
        [weakSelf runWriterCommentInfoAction:@"__coolDeleteWriterCommentInfo" commentId:itemId text:text];
    }];
    // First-tap priority: release only the document WebView's text input so
    // the info card stays read-only and the late caret hook cannot reopen IME.
    [self.webView endEditing:YES];
}

- (void)hideWriterCommentInfoClearingWebState
{
    writerCommentInfoGeneration++;
    writerCommentInfoDocumentId = 0;
    writerCommentInfoActiveId = nil;
    writerCommentInfoActionInFlight = NO;
    [CommentInfoOverlay hideFromHostViewController:self];
    if (self.webView != nil) {
        [self.webView evaluateJavaScript:
         @"if(typeof window.__coolClearWriterCommentInfo==='function'){window.__coolClearWriterCommentInfo();}"
                       completionHandler:nil];
    }
}

- (void)runWriterCommentInfoAction:(NSString *)functionName commentId:(NSString *)commentId text:(NSString *)text
{
    if (isClosing || !documentReady || self.document == nil || self.webView == nil ||
        writerCommentInfoDocumentId != self.document->appDocId ||
        ![nativeDocumentType isEqualToString:@"text"] || !nativeEditMode || commentId.length == 0 ||
        (![functionName isEqualToString:@"__coolEditWriterCommentInfo"] &&
         ![functionName isEqualToString:@"__coolDeleteWriterCommentInfo"])) {
        [self hideWriterCommentInfoClearingWebState];
        return;
    }
    if (writerCommentInfoActionInFlight) return;
    NSArray *arguments = [functionName isEqualToString:@"__coolEditWriterCommentInfo"]
        ? @[commentId, text ?: @""] : @[commentId];
    NSData *argumentData = [NSJSONSerialization dataWithJSONObject:arguments options:0 error:nil];
    NSString *argumentJSON = argumentData != nil
        ? [[NSString alloc] initWithData:argumentData encoding:NSUTF8StringEncoding] : nil;
    if (argumentJSON == nil) {
        return;
    }
    NSString *script = [NSString stringWithFormat:
        @"(function(a){if(typeof window.%@==='function'){return window.%@.apply(window,a);}return false;})(%@);",
        functionName, functionName, argumentJSON];
    WKWebView *actionWebView = self.webView;
    int actionDocumentId = self.document->appDocId;
    NSUInteger actionGeneration = writerCommentInfoGeneration;
    NSString *activeCommentId = [writerCommentInfoActiveId copy];
    writerCommentInfoActionInFlight = YES;
    __weak DocumentViewController *weakSelf = self;
    [actionWebView evaluateJavaScript:script completionHandler:^(id result, NSError *error) {
        DocumentViewController *owner = weakSelf;
        if (owner == nil || owner->isClosing || !owner->documentReady ||
            owner.webView != actionWebView || owner.document == nil ||
            owner.document->appDocId != actionDocumentId ||
            owner->writerCommentInfoGeneration != actionGeneration ||
            ![owner->writerCommentInfoActiveId isEqualToString:activeCommentId]) {
            return;
        }
        owner->writerCommentInfoActionInFlight = NO;
        if (error != nil || ![result isKindOfClass:[NSNumber class]] || ![result boolValue]) {
            LOG_ERR("Writer comment info action was rejected or failed: "
                    << (error != nil ? [[error localizedDescription] UTF8String] : "callback returned false"));
            return;
        }
        // The successful web callback already cleared its active id. Hide only
        // this generation locally; an extra JS clear could erase a newer card.
        owner->writerCommentInfoGeneration++;
        owner->writerCommentInfoDocumentId = 0;
        owner->writerCommentInfoActiveId = nil;
        [CommentInfoOverlay hideFromHostViewController:owner];
    }];
}

- (void)presentWriterCommentListFromJson:(NSString *)json
{
    NSData *data = [json dataUsingEncoding:NSUTF8StringEncoding];
    if (data == nil) {
        [self presentWriterCommentList:@[]];
        return;
    }
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![parsed isKindOfClass:[NSDictionary class]]) {
        [self presentWriterCommentList:@[]];
        return;
    }
    NSArray *rawComments = ((NSDictionary *)parsed)[@"comments"];
    if (![rawComments isKindOfClass:[NSArray class]]) {
        [self presentWriterCommentList:@[]];
        return;
    }
    NSMutableArray<WriterCommentListItem *> *items = [NSMutableArray array];
    for (id entry in rawComments) {
        if (![entry isKindOfClass:[NSDictionary class]]) {
            continue;
        }
        NSDictionary *dict = (NSDictionary *)entry;
        WriterCommentListItem *item = [[WriterCommentListItem alloc] init];
        item.canEdit = nativeEditMode && [dict[@"canEdit"] isEqual:@YES];
        item.isPresentation = [nativeDocumentType isEqualToString:@"presentation"];
        item.documentId = self.document ? self.document->appDocId : 0;
        item.commentId = [dict[@"id"] isKindOfClass:[NSString class]] ? dict[@"id"] : @"";
        item.author = [dict[@"author"] isKindOfClass:[NSString class]] ? dict[@"author"] : @"";
        item.text = [dict[@"text"] isKindOfClass:[NSString class]] ? dict[@"text"] : @"";
        item.dateTime = [dict[@"dateTime"] isKindOfClass:[NSString class]] ? dict[@"dateTime"] : @"";
        if (item.commentId.length > 0) {
            [items addObject:item];
        }
    }
    [self presentWriterCommentList:items];
}

- (void)presentWriterCommentList:(NSArray<WriterCommentListItem *> *)comments
{
    [CommentListSheetController presentFrom:self comments:comments delegate:self];
}

- (void)commentListSheetDidRequestAction:(WriterCommentListItem *)item remove:(BOOL)remove
{
    if (!item.canEdit || !nativeEditMode || !documentReady || isClosing ||
        !self.document || self.document->appDocId != item.documentId) return;
    NSData *data = [NSJSONSerialization dataWithJSONObject:@[item.commentId, item.text, @(remove)]
                                                   options:0 error:nil];
    if (!data) return;
    NSString *args = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    [self sendToolbarJavaScript:[NSString stringWithFormat:
        @"window.__coolCommentListAction?.apply(null, %@)", args]];
}

- (void)commentListSheetDidSelectCommentId:(NSString *)commentId
{
    if (commentId.length == 0) {
        return;
    }
    NSString *escaped = commentId;
    escaped = [escaped stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    escaped = [escaped stringByReplacingOccurrencesOfString:@"'" withString:@"\\'"];
    NSString *script = [NSString stringWithFormat:
        @"(function(){if(typeof window.__coolNavigateWriterComment==='function')"
         "{return window.__coolNavigateWriterComment('%@');}return false;})();", escaped];
    [self sendToolbarJavaScript:script];
}

- (void)scheduleMobilePhonePreviewRelayout
{
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (isClosing) {
            return;
        }
        [self sendToolbarJavaScript:
         @"if(window.MobilePhonePreview){window.MobilePhonePreview.relayout();}"];
    });
}

- (void)presentMobilePhonePreviewAfterChromeSettled
{
    [self sendToolbarJavaScript:
     @"if(window.MobilePhonePreview){window.MobilePhonePreview.show();}"];
    [self scheduleMobilePhonePreviewRelayout];
    [self evaluateDocumentCanvasRecoverOnce];
}

- (void)bottomToolbarDidPressMobilePreview
{
    [self dismissDocumentKeyboard];
    __weak DocumentViewController *weakSelf = self;
    // Keyboard dismiss needs a beat. Viewing mode can open the preview immediately,
    // otherwise the sheet stays at the editing zoom and then jumps.
    const NSTimeInterval settleDelay = nativeEditMode ? 0.28 : 0;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(settleDelay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        DocumentViewController *strongSelf = weakSelf;
        if (strongSelf == nil || strongSelf->isClosing) {
            return;
        }
        NSString *toggleScript =
            @"(function(){"
             "if(!window.MobilePhonePreview){return 'missing';}"
             "if(document.body.classList.contains('mobile-phone-preview-active')){"
             "window.MobilePhonePreview.hide();return 'hidden';}"
             "return 'show';})();";
        [strongSelf.webView evaluateJavaScript:toggleScript
                               completionHandler:^(id result, NSError *error) {
            DocumentViewController *selfRef = weakSelf;
            if (selfRef == nil || selfRef->isClosing) {
                return;
            }
            if (error) {
                LOG_ERR("Mobile phone preview toggle failed: "
                        << [[error localizedDescription] UTF8String]);
                return;
            }
            NSString *action = @"show";
            if ([result isKindOfClass:[NSString class]]) {
                action = (NSString *)result;
            }
            if ([action isEqualToString:@"hidden"] || [action isEqualToString:@"missing"]) {
                return;
            }
            BOOL leavingEdit = selfRef->nativeEditMode;
            if (leavingEdit) {
                [selfRef finishNativeEditing];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    DocumentViewController *settledSelf = weakSelf;
                    if (settledSelf == nil || settledSelf->isClosing) {
                        return;
                    }
                    [settledSelf presentMobilePhonePreviewAfterChromeSettled];
                });
            } else {
                [selfRef presentMobilePhonePreviewAfterChromeSettled];
            }
        }];
    });
}

- (NSString *)editModeFunctionPanelJavaScript
{
    // Prefer COOL map doc type; fall back to native type from file extension.
    NSString *fallback = nativeDocumentType ?: @"text";
    return [NSString stringWithFormat:
            @"(function(){"
             "var t=null;"
             "try{var m=window.app&&app.map;if(m&&typeof m.getDocType==='function'){t=m.getDocType();}}catch(e){}"
             "if(!t){t='%@';}"
             "if(t==='presentation'&&window.__coolImpressEditorPanel){window.__coolImpressEditorPanel.open();return;}"
             "if(t==='spreadsheet'&&window.__coolCalcEditorPanel){window.__coolCalcEditorPanel.open();return;}"
             "if(t==='text'&&window.__coolWriterEditorPanel){window.__coolWriterEditorPanel.open();return;}"
             "})();",
            fallback];
}

- (void)bottomToolbarDidPressFunction
{
    if (nativeEditMode) {
        [self sendToolbarJavaScript:[self editModeFunctionPanelJavaScript]];
        return;
    }
    [PreviewFunctionSheetController presentFrom:self
                                      delegate:self
                                 showWordCount:[nativeDocumentType isEqualToString:@"text"]];
}

- (void)bottomToolbarDidPressAIAssistant
{
    [self.webView evaluateJavaScript:
     @"if(window.__coolWriterAiPanel){window.__coolWriterAiPanel.openAssistant();}"
                   completionHandler:^(id _Nullable obj, NSError * _Nullable error) {
        if (error) {
            LOG_ERR("Toolbar JavaScript failed: " << [[error localizedDescription] UTF8String]);
            return;
        }
    }];
}

- (void)bottomToolbarDidPressAIFeatures
{
    [self sendToolbarJavaScript:@"if(window.__coolWriterAiPanel){window.__coolWriterAiPanel.openOperationSheet();}"];
}

- (void)bottomToolbarDidPressCharacter
{
    // Android BottomToolbarController CHARACTER quick-action row (all edit doc types).
    // Toggle: a second tap on 字符 must close the panel it opened.
    [self sendToolbarJavaScript:
     @"if(window.__coolWriterCharPanel){"
      "if(window.__coolWriterCharPanel.toggle){window.__coolWriterCharPanel.toggle();}"
      "else{window.__coolWriterCharPanel.open();}}"];
}

- (void)bottomToolbarDidPressParagraph
{
    [self sendToolbarJavaScript:
     @"if(window.__coolWriterParaPanel){window.__coolWriterParaPanel.open();}"];
}

- (void)bottomToolbarDidPressFillCell
{
    [self sendToolbarJavaScript:
     @"if(window.__coolMobileToolbarColorPicker){window.__coolMobileToolbarColorPicker.open('background');}"];
}

- (void)replyCalcTextFormat:(NSDictionary *)payload success:(BOOL)success
                   changed:(NSInteger)changed message:(NSString *)message
{
    NSLog(@"calc_text_format result request=%@ operation=%@ format=%@ success=%d changed=%ld message=%@",
          payload[@"requestId"], payload[@"operation"], self.document.fileURL.pathExtension.lowercaseString,
          success, (long)changed, message ?: @"");
    if (isClosing || !self.webView) return;
    NSDictionary *result = @{
        @"requestId": [payload[@"requestId"] isKindOfClass:NSString.class] ? payload[@"requestId"] : @"",
        @"documentSessionId": [payload[@"documentSessionId"] isKindOfClass:NSString.class] ? payload[@"documentSessionId"] : @"",
        @"success": @(success), @"changed": @(changed), @"message": message ?: @""
    };
    NSData *data = [NSJSONSerialization dataWithJSONObject:result options:0 error:nil];
    NSString *json = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
    if (json) [self.webView evaluateJavaScript:[NSString stringWithFormat:
        @"if(window.CalcTextFormatBridge){window.CalcTextFormatBridge.onResult(%@);}", json]
        completionHandler:nil];
}

- (void)applyImpressMasterBackgroundMessage:(NSString *)message
{
    if (isClosing || !nativeEditMode || ![nativeDocumentType isEqualToString:@"presentation"]) return;
    NSString *prefix = @"IMPRESS_MASTER_BACKGROUND ";
    NSData *data = [[message substringFromIndex:prefix.length] dataUsingEncoding:NSUTF8StringEncoding];
    id decoded = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![decoded isKindOfClass:NSDictionary.class]) return;
    NSDictionary *payload = decoded;
    NSString *requestId = [payload[@"requestId"] isKindOfClass:NSString.class] ? payload[@"requestId"] : nil;
    NSString *session = [payload[@"documentSessionId"] isKindOfClass:NSString.class] ? payload[@"documentSessionId"] : nil;
    if (requestId.length == 0 || requestId.length > 160 || session.length == 0
        || ![payload[@"visible"] isKindOfClass:NSNumber.class]) return;
    for (NSString *key in @[@"viewId", @"part"]) {
        id value = payload[key];
        if (![value isKindOfClass:NSNumber.class] || [value doubleValue] < 0 || [value doubleValue] > INT_MAX
            || [value doubleValue] != (double)[value intValue]) return;
    }
    lok::Document *expectedDocument = [self loKitDocumentOrNull];
    int generation = documentOpenGeneration;
    if (!expectedDocument) return;
    __weak DocumentViewController *weakSelf = self;
    [self.webView evaluateJavaScript:@"window.NativeBridge ? window.NativeBridge.getDocumentSessionId() : null"
        completionHandler:^(id currentSession, NSError *error) {
        DocumentViewController *owner = weakSelf;
        if (!owner || owner->isClosing || !owner->nativeEditMode || owner->documentOpenGeneration != generation
            || expectedDocument != [owner loKitDocumentOrNull] || error || ![session isEqual:currentSession]) return;
        bool changed = false;
        bool success = setIOSImpressMasterBackground(expectedDocument, [payload[@"viewId"] intValue],
            [payload[@"part"] intValue], [payload[@"visible"] boolValue], &changed);
        if (success && changed) [owner->topToolbarController recordUndoableNativeEdit:@"impress_background"];
#if ENABLE_DEBUG == 1
        NSLog(@"[ImpressBackground] request=%@ masterVisible=%d success=%d changed=%d",
            requestId, [payload[@"visible"] boolValue], success, changed);
#else
        (void)changed;
#endif
        NSDictionary *reply = @{@"requestId":requestId, @"success":@(success),
            @"documentSessionId":session, @"viewId":payload[@"viewId"], @"part":payload[@"part"]};
        NSData *replyData = [NSJSONSerialization dataWithJSONObject:reply options:0 error:nil];
        NSString *json = replyData ? [[NSString alloc] initWithData:replyData encoding:NSUTF8StringEncoding] : nil;
        if (json) [owner sendToolbarJavaScript:[NSString stringWithFormat:
            @"if(window.ImpressBackgroundBridge){ImpressBackgroundBridge.onNativeBackgroundResult(%@);}", json]];
    }];
}

- (void)readImpressShapeFormatStatesMessage:(NSString *)message
{
    if (isClosing || ![nativeDocumentType isEqualToString:@"presentation"]) return;
    NSData *data = [[message substringFromIndex:[@"IMPRESS_SHAPE_FORMAT_STATE " length]] dataUsingEncoding:NSUTF8StringEncoding];
    id decoded = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![decoded isKindOfClass:NSDictionary.class]) return;
    NSDictionary *payload = decoded;
    NSString *requestId = [payload[@"requestId"] isKindOfClass:NSString.class] ? payload[@"requestId"] : nil;
    NSString *session = [payload[@"documentSessionId"] isKindOfClass:NSString.class] ? payload[@"documentSessionId"] : nil;
    NSString *selectionId = [payload[@"selectionId"] isKindOfClass:NSString.class] ? payload[@"selectionId"] : nil;
    if (requestId.length == 0 || requestId.length > 160 || session.length == 0 || selectionId.length == 0
        || selectionId.length > 20 || (![selectionId isEqualToString:@"text"] && [selectionId rangeOfCharacterFromSet:
            [[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet]].location != NSNotFound)) return;
    for (NSString *key in @[@"viewId", @"part"]) {
        id number = payload[key];
        if (![number isKindOfClass:NSNumber.class] || [number doubleValue] < 0 || [number doubleValue] > INT_MAX
            || [number doubleValue] != (double)[number intValue]) return;
    }
    lok::Document *expectedDocument = [self loKitDocumentOrNull];
    const int generation = documentOpenGeneration;
    if (!expectedDocument) return;
    __weak DocumentViewController *weakSelf = self;
    [self.webView evaluateJavaScript:@"window.NativeBridge ? NativeBridge.getDocumentSessionId() : null"
        completionHandler:^(id currentSession, NSError *error) {
        DocumentViewController *owner = weakSelf;
        if (!owner || owner->isClosing || owner->documentOpenGeneration != generation || error
            || expectedDocument != [owner loKitDocumentOrNull] || ![session isEqual:currentSession]) return;
        const auto state = getIOSImpressShapeFormatStates(expectedDocument, [payload[@"viewId"] intValue],
            [payload[@"part"] intValue], selectionId.UTF8String);
#if ENABLE_DEBUG == 1
        NSLog(@"[ImpressShapeFormatState] request=%@ selection=%@ success=%d color=%d bold=%d italic=%d underline=%d strikeout=%d",
            requestId, selectionId, state.success, state.color, state.bold, state.italic, state.underline, state.strikeout);
#endif
        const auto value = [](int flag) -> NSString * { return flag < 0 ? @"mixed" : flag ? @"true" : @"false"; };
        NSDictionary *reply = @{@"requestId":requestId, @"documentSessionId":session, @"selectionId":selectionId,
            @"viewId":payload[@"viewId"], @"part":payload[@"part"], @"success":@(state.success),
            @"states":@{@".uno:Bold":value(state.bold), @".uno:Italic":value(state.italic),
                @".uno:Underline":value(state.underline), @".uno:Strikeout":value(state.strikeout),
                @".uno:Shadowed":value(state.shadow), @".uno:CharBackColor":value(state.highlight),
                @".uno:SuperScript":value(state.superscript), @".uno:SubScript":value(state.subscript),
                @".uno:Color":state.color < -1 ? @"mixed" : [NSString stringWithFormat:@"%d", state.color]}};
        NSData *replyData = [NSJSONSerialization dataWithJSONObject:reply options:0 error:nil];
        NSString *json = replyData ? [[NSString alloc] initWithData:replyData encoding:NSUTF8StringEncoding] : nil;
        if (json) [owner sendToolbarJavaScript:[NSString stringWithFormat:
            @"if(window.ImpressCharacterStateBridge){ImpressCharacterStateBridge.onResult(%@);}", json]];
    }];
}

- (void)applyImpressShapeFormatMessage:(NSString *)message
{
    if (isClosing || !nativeEditMode || ![nativeDocumentType isEqualToString:@"presentation"]) return;
    NSString *prefix = @"IMPRESS_SHAPE_FORMAT ";
    NSData *data = [[message substringFromIndex:prefix.length] dataUsingEncoding:NSUTF8StringEncoding];
    id decoded = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![decoded isKindOfClass:NSDictionary.class]) return;
    NSDictionary *payload = decoded;
    NSString *command = [payload[@"command"] isKindOfClass:NSString.class] ? payload[@"command"] : nil;
    NSString *session = [payload[@"documentSessionId"] isKindOfClass:NSString.class] ? payload[@"documentSessionId"] : nil;
    if (session.length == 0 ||
        ![@[@".uno:Bold", @".uno:Italic", @".uno:Underline", @".uno:Strikeout", @".uno:Color"] containsObject:command ?: @""]) return;
    if ([command isEqualToString:@".uno:Color"]) {
        id color = payload[@"color"];
        if (![color isKindOfClass:NSNumber.class] || [color doubleValue] != [color intValue]
            || [color intValue] < 0 || [color intValue] > 0xffffff) return;
    }
    NSString *selectionId = [payload[@"selectionId"] isKindOfClass:NSString.class] ? payload[@"selectionId"] : @"";
    if (selectionId.length > 20 || [selectionId rangeOfCharacterFromSet:
        [[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet]].location != NSNotFound) return;
    for (NSString *key in @[@"viewId", @"part"]) {
        id value = payload[key];
        if (![value isKindOfClass:NSNumber.class] || [value doubleValue] < 0 || [value doubleValue] > INT_MAX
            || [value doubleValue] != (double)[value intValue]) return;
    }
    lok::Document *expectedDocument = [self loKitDocumentOrNull];
    int generation = documentOpenGeneration;
    if (!expectedDocument) return;
    __weak DocumentViewController *weakSelf = self;
    [self.webView evaluateJavaScript:@"window.NativeBridge ? window.NativeBridge.getDocumentSessionId() : null"
        completionHandler:^(id currentSession, NSError *error) {
        DocumentViewController *owner = weakSelf;
        if (!owner || owner->isClosing || !owner->nativeEditMode || owner->documentOpenGeneration != generation
            || expectedDocument != [owner loKitDocumentOrNull] || error || ![session isEqual:currentSession]) return;
        IOSImpressShapeFormatResult result = toggleIOSImpressShapeFormat(expectedDocument,
            [payload[@"viewId"] intValue], [payload[@"part"] intValue], command.UTF8String, selectionId.UTF8String,
            [command isEqualToString:@".uno:Color"] ? [payload[@"color"] intValue] : -1);
        NSLog(@"[ImpressShapeFormat] command=%@ success=%d enabled=%d changed=%d message=%s",
            command, result.success, result.enabled, result.changed, result.message);
        if (result.changed > 0) [owner->topToolbarController recordUndoableNativeEdit:@"impress_shape_format"];
        NSDictionary *reply = @{@"command":command, @"success":@(result.success), @"enabled":@(result.enabled),
            @"color":[command isEqualToString:@".uno:Color"] ? payload[@"color"] : NSNull.null,
            @"selectionId":selectionId,
            @"viewId":payload[@"viewId"], @"part":payload[@"part"], @"documentSessionId":session,
            @"message":[NSString stringWithUTF8String:result.message]};
        NSData *replyData = [NSJSONSerialization dataWithJSONObject:reply options:0 error:nil];
        NSString *json = replyData ? [[NSString alloc] initWithData:replyData encoding:NSUTF8StringEncoding] : nil;
        if (json) [owner sendToolbarJavaScript:[NSString stringWithFormat:
            @"(function(r){var m=window.app&&app.map;"
             "if(!m||!window.NativeBridge||NativeBridge.getDocumentSessionId()!==r.documentSessionId||"
             "m._docLayer._viewId!==r.viewId||m._docLayer._selectedPart!==r.part)return;"
             "if(window.ImpressCharacterStateBridge){var accepted=ImpressCharacterStateBridge.onFormatResult(r);"
             "if(r.selectionId&&accepted===false)return;}"
             "if(r.success)m.fire('commandstatechanged',{commandName:r.command,state:String(r.color ?? r.enabled)});"
             "else if(r.message)m.uiManager.showSnackbar(r.message);})(%@);", json]];
    }];
}

- (void)applyCalcTextFormatMessage:(NSString *)message
{
    NSData *data = [[message substringFromIndex:[@"CALC_TEXT_FORMAT " length]] dataUsingEncoding:NSUTF8StringEncoding];
    id decoded = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![decoded isKindOfClass:NSDictionary.class]) return;
    NSDictionary *payload = decoded;
    NSString *requestId = [payload[@"requestId"] isKindOfClass:NSString.class] ? payload[@"requestId"] : nil;
    NSString *session = [payload[@"documentSessionId"] isKindOfClass:NSString.class] ? payload[@"documentSessionId"] : nil;
    NSString *operation = [payload[@"operation"] isKindOfClass:NSString.class] ? payload[@"operation"] : nil;
    NSDictionary *range = [payload[@"range"] isKindOfClass:NSDictionary.class] ? payload[@"range"] : nil;
    BOOL valid = requestId.length > 0 && requestId.length <= 160 && session.length > 0
        && [@[@"highlight", @"superscript", @"subscript"] containsObject:operation ?: @""];
    NSArray<NSString *> *rangeKeys = @[@"sheet", @"col1", @"row1", @"col2", @"row2"];
    for (NSString *key in rangeKeys) {
        id number = range[key];
        valid = valid && [number isKindOfClass:NSNumber.class]
            && [number doubleValue] >= 0 && [number doubleValue] <= INT_MAX
            && [number doubleValue] == (double)[number intValue];
    }
    id rawViewId = payload[@"viewId"];
    id rawPart = payload[@"part"];
    id rawValue = payload[@"value"];
    valid = valid && [rawViewId isKindOfClass:NSNumber.class] && [rawViewId doubleValue] >= 0
        && [rawViewId doubleValue] <= INT_MAX && [rawViewId doubleValue] == (double)[rawViewId intValue]
        && [rawPart isKindOfClass:NSNumber.class] && [rawPart doubleValue] == (double)[rawPart intValue]
        && [rawPart intValue] == [range[@"sheet"] intValue]
        && [rawValue isKindOfClass:NSNumber.class]
        && [rawValue doubleValue] >= -1 && [rawValue doubleValue] <= 0xffffff
        && [rawValue doubleValue] == (double)[rawValue intValue]
        && [range[@"col2"] intValue] >= [range[@"col1"] intValue]
        && [range[@"row2"] intValue] >= [range[@"row1"] intValue];
    int value = [rawValue isKindOfClass:NSNumber.class] ? [rawValue intValue] : 0;
    valid = valid && ([operation isEqualToString:@"highlight"] ? value >= -1 && value <= 0xffffff : value == 0 || value == 1);
    NSLog(@"calc_text_format request=%@ operation=%@ format=%@ valid=%d edit=%d closing=%d ios=%@ appVersion=%@ build=%@",
          requestId, operation, self.document.fileURL.pathExtension.lowercaseString, valid, nativeEditMode, isClosing,
          UIDevice.currentDevice.systemVersion,
          [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"],
          [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"]);
    if (!valid || isClosing || !nativeEditMode || ![nativeDocumentType isEqualToString:@"spreadsheet"]) {
        [self replyCalcTextFormat:payload success:NO changed:0 message:@"请在编辑模式选择连续的文字单元格"];
        return;
    }
    if (!calcTextFormatRequests) calcTextFormatRequests = [NSMutableSet set];
    if ([calcTextFormatRequests containsObject:requestId]) return;
    [calcTextFormatRequests addObject:requestId];
    if (calcTextFormatRequests.count > 128) {
        [calcTextFormatRequests removeAllObjects];
        [calcTextFormatRequests addObject:requestId];
    }
    lok::Document *expectedDocument = [self loKitDocumentOrNull];
    if (!expectedDocument) {
        [self replyCalcTextFormat:payload success:NO changed:0 message:@"文档尚未准备好"];
        return;
    }
    // The browser session changes whenever the document WebView is replaced.
    // Verify it before entering the model; then the helper verifies the actual
    // live view and selected range again under SolarMutex.
    __weak DocumentViewController *weakSelf = self;
    [self.webView evaluateJavaScript:@"window.NativeBridge ? window.NativeBridge.getDocumentSessionId() : null"
        completionHandler:^(id currentSession, NSError *error) {
        DocumentViewController *owner = weakSelf;
        if (!owner || owner->isClosing) return;
        if (error || ![currentSession isKindOfClass:NSString.class] || ![session isEqualToString:currentSession]
            || !owner->nativeEditMode || expectedDocument != [owner loKitDocumentOrNull]) {
            [owner replyCalcTextFormat:payload success:NO changed:0 message:@"文档或选区已变化，请重试"];
            return;
        }
        IOSCalcTextRange expected = {
            [range[@"sheet"] intValue], [range[@"col1"] intValue], [range[@"row1"] intValue],
            [range[@"col2"] intValue], [range[@"row2"] intValue]
        };
        IOSCalcTextFormatResult result = applyIOSCalcTextFormat(expectedDocument, [rawViewId intValue], expected,
            operation.UTF8String, value, ![operation isEqualToString:@"highlight"] && [payload[@"toggle"] isEqual:@YES]);
        if (result.changed > 0)
            [owner->topToolbarController recordUndoableNativeEdit:@"calc_text_format"];
        [owner replyCalcTextFormat:payload success:result.success changed:result.changed
            message:[NSString stringWithUTF8String:result.message]];
    }];
}

- (void)replyCalcFormatState:(NSDictionary *)payload success:(BOOL)success
                       states:(NSDictionary *)states error:(NSString *)errorMessage
{
    if (isClosing || !self.webView) return;
    NSString *requestId = [payload[@"requestId"] isKindOfClass:NSString.class] ? payload[@"requestId"] : nil;
    NSString *session = [payload[@"documentSessionId"] isKindOfClass:NSString.class]
        ? payload[@"documentSessionId"] : nil;
    NSDictionary *range = [payload[@"range"] isKindOfClass:NSDictionary.class] ? payload[@"range"] : nil;
    id viewId = payload[@"viewId"];
    id part = payload[@"part"];
    if (!requestId.length || !session.length || !range
        || ![viewId isKindOfClass:NSNumber.class] || ![part isKindOfClass:NSNumber.class]) return;
    NSDictionary *result = @{
        @"requestId": requestId, @"documentSessionId": session,
        @"success": @(success), @"states": states ?: @{}, @"error": errorMessage ?: @"",
        @"viewId": viewId, @"part": part, @"range": range
    };
    NSData *resultData = [NSJSONSerialization dataWithJSONObject:result options:0 error:nil];
    NSString *json = resultData ? [[NSString alloc] initWithData:resultData encoding:NSUTF8StringEncoding] : nil;
    if (json) [self.webView evaluateJavaScript:[NSString stringWithFormat:
        @"if(window.CalcFormatStateBridge){window.CalcFormatStateBridge.onResult(%@);}", json]
        completionHandler:nil];
}

- (void)readCalcFormatStateMessage:(NSString *)message
{
    NSData *data = [[message substringFromIndex:[@"CALC_FORMAT_STATE " length]] dataUsingEncoding:NSUTF8StringEncoding];
    id decoded = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![decoded isKindOfClass:NSDictionary.class]) return;
    NSDictionary *payload = decoded;
    NSString *requestId = [payload[@"requestId"] isKindOfClass:NSString.class] ? payload[@"requestId"] : nil;
    NSString *session = [payload[@"documentSessionId"] isKindOfClass:NSString.class] ? payload[@"documentSessionId"] : nil;
    NSDictionary *range = [payload[@"range"] isKindOfClass:NSDictionary.class] ? payload[@"range"] : nil;
    NSArray<NSString *> *rangeKeys = @[@"sheet", @"col1", @"row1", @"col2", @"row2"];
    BOOL valid = requestId.length > 0 && requestId.length <= 160 && session.length > 0;
    for (NSString *key in rangeKeys) {
        id number = range[key];
        valid = valid && [number isKindOfClass:NSNumber.class]
            && [number doubleValue] >= 0 && [number doubleValue] <= INT_MAX
            && [number doubleValue] == (double)[number intValue];
    }
    id rawViewId = payload[@"viewId"];
    id rawPart = payload[@"part"];
    valid = valid && [rawViewId isKindOfClass:NSNumber.class] && [rawViewId doubleValue] >= 0
        && [rawViewId doubleValue] <= INT_MAX && [rawViewId doubleValue] == (double)[rawViewId intValue]
        && [rawPart isKindOfClass:NSNumber.class] && [rawPart doubleValue] == (double)[rawPart intValue]
        && [rawPart intValue] == [range[@"sheet"] intValue]
        && [range[@"col2"] intValue] >= [range[@"col1"] intValue]
        && [range[@"row2"] intValue] >= [range[@"row1"] intValue];
    if (!valid || isClosing || !nativeEditMode || ![nativeDocumentType isEqualToString:@"spreadsheet"]) {
        [self replyCalcFormatState:payload success:NO states:@{} error:@"invalid-request-or-editor-state"];
        return;
    }
    lok::Document *expectedDocument = [self loKitDocumentOrNull];
    if (!expectedDocument) {
        [self replyCalcFormatState:payload success:NO states:@{} error:@"document-unavailable"];
        return;
    }
    __weak DocumentViewController *weakSelf = self;
    [self.webView evaluateJavaScript:@"window.NativeBridge ? window.NativeBridge.getDocumentSessionId() : null"
        completionHandler:^(id currentSession, NSError *error) {
        DocumentViewController *owner = weakSelf;
        if (!owner || owner->isClosing) return;
        if (error || ![currentSession isKindOfClass:NSString.class] || ![session isEqualToString:currentSession]
            || !owner->nativeEditMode || expectedDocument != [owner loKitDocumentOrNull]) {
            [owner replyCalcFormatState:payload success:NO states:@{} error:@"document-session-changed"];
            return;
        }
        IOSCalcTextRange expected = {
            [range[@"sheet"] intValue], [range[@"col1"] intValue], [range[@"row1"] intValue],
            [range[@"col2"] intValue], [range[@"row2"] intValue]
        };
        id borderColor = payload[@"borderColor"];
        if (borderColor && (![borderColor isKindOfClass:NSNumber.class] ||
            [borderColor doubleValue] != (double)[borderColor intValue] ||
            !updateIOSCalcBorderColor(expectedDocument, [rawViewId intValue], expected, [borderColor intValue]))) {
            [owner replyCalcFormatState:payload success:NO states:@{} error:@"border-color-failed"];
            return;
        }
        if (borderColor) [owner->topToolbarController recordUndoableNativeEdit:@"calc_border_color"];
        int mergeSameCount = -1;
        if ([payload[@"mergeSame"] isEqual:@YES]) {
            mergeSameCount = mergeIOSCalcIdenticalCells(expectedDocument, [rawViewId intValue], expected);
            if (mergeSameCount < 0) {
                [owner replyCalcFormatState:payload success:NO states:@{} error:@"merge-same-failed"];
                return;
            }
            if (mergeSameCount > 0) [owner->topToolbarController recordUndoableNativeEdit:@"calc_merge_same"];
        }
        IOSCalcFormatStates states = getIOSCalcFormatStates(expectedDocument, [rawViewId intValue], expected);
        NSData *stateData = [NSData dataWithBytes:states.statesJSON.data() length:states.statesJSON.size()];
        NSDictionary *extra = stateData.length ? [NSJSONSerialization JSONObjectWithData:stateData options:0 error:nil] : nil;
        NSMutableDictionary *values = [extra isKindOfClass:NSDictionary.class] ? [extra mutableCopy] : [NSMutableDictionary dictionary];
        if (mergeSameCount >= 0) values[@"merge.same.count"] = @(mergeSameCount);
        if (states.hasNumberFormat) values[@".uno:NumberFormat"] = [NSString stringWithUTF8String:states.numberFormat.c_str()];
        if (states.hasRotation) values[@".uno:AlignmentRotation"] = @(states.rotation);
        if (states.hasStacked) values[@".uno:AlignmentStacked"] = @(states.stacked);
        [owner replyCalcFormatState:payload success:states.success states:values
            error:states.success ? @"" : @"selection-or-state-query-failed"];
    }];
}

- (void)presentSheetTabPopupFromMessage:(NSString *)message
{
    static NSString *const showPrefix = @"SHEET_TAB_POPUP show ";
    if (![message hasPrefix:showPrefix]) {
        return;
    }
    NSString *json = [message substringFromIndex:showPrefix.length];
    NSData *data = [json dataUsingEncoding:NSUTF8StringEncoding];
    if (data == nil) {
        return;
    }
    NSError *error = nil;
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
    if (![parsed isKindOfClass:[NSDictionary class]]) {
        LOG_ERR("SHEET_TAB_POPUP json failed");
        return;
    }
    NSDictionary *payload = (NSDictionary *)parsed;
    NSInteger tabIndex = [payload[@"tabIndex"] integerValue];
    NSString *sheetName = [payload[@"sheetName"] isKindOfClass:[NSString class]] ? payload[@"sheetName"] : @"";
    BOOL isProtected = [payload[@"isProtected"] boolValue];
    BOOL canDelete = [payload[@"canDelete"] boolValue];
    CGFloat anchorX = [payload[@"anchorX"] doubleValue];
    CGFloat anchorY = [payload[@"anchorY"] doubleValue];
    if (tabIndex < 0) {
        return;
    }

    if (![payload[@"longPress"] boolValue]) {
        if (isClosing || self.presentedViewController) return;
        __weak DocumentViewController *weakSelf = self;
        CalcSheetTabMenuController *menu = [[CalcSheetTabMenuController alloc]
            initWithTabIndex:tabIndex sheetName:sheetName isProtected:isProtected canDelete:canDelete
            anchorRect:CGRectMake(anchorX, anchorY, 1, MAX(1, [payload[@"anchorBottom"] doubleValue] - anchorY))
            onRename:^(NSInteger index, NSString *name) {
                [weakSelf promptRenameSheet:index currentName:name];
            } onCopy:^(NSInteger index) {
                DocumentViewController *owner = weakSelf;
                if (!owner || owner->isClosing) return;
                NSString *body = [NSString stringWithFormat:
                    @"if(window.app&&app.socket){app.socket.sendMessage('uno .uno:Move?Copy:bool=true&UseCurrentDocument:bool=true&FromContextMenu:bool=true&ContextMenuIndex=%ld&Index=%ld');}",
                    (long)index, (long)(index + 2)];
                [owner runSheetActionAfterEdit:body];
            } onDelete:nil];
        [menu presentFromViewController:self sourceView:self.webView animated:YES];
        return;
    }

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:sheetName
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    if (!isProtected) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"重命名"
                                                   style:UIAlertActionStyleDefault
                                                 handler:^(UIAlertAction *action) {
            [self dismissViewControllerAnimated:YES completion:^{
                [self promptRenameSheet:tabIndex currentName:sheetName];
            }];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"复制"
                                               style:UIAlertActionStyleDefault
                                             handler:^(UIAlertAction *action) {
        NSString *body = [NSString stringWithFormat:
            @"if(window.app&&app.socket){app.socket.sendMessage('uno .uno:Move?Copy:bool=true&UseCurrentDocument:bool=true&FromContextMenu:bool=true&ContextMenuIndex=%ld&Index=%ld');}",
            (long)tabIndex, (long)(tabIndex + 2)];
        [self runSheetActionAfterEdit:body];
    }]];
    if (!isProtected) {
        UIAlertActionStyle style = canDelete ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault;
        [sheet addAction:[UIAlertAction actionWithTitle:@"删除"
                                                   style:style
                                                 handler:^(UIAlertAction *action) {
            if (!canDelete) {
                [self presentSheetNotice:@"至少需要保留一个工作表"];
                return;
            }
            [self confirmDeleteSheet:tabIndex name:sheetName];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    UIPopoverPresentationController *popover = sheet.popoverPresentationController;
    if (popover != nil) {
        popover.sourceView = self.webView;
        popover.sourceRect = CGRectMake(anchorX, anchorY, 1, 1);
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)presentSheetNotice:(NSString *)message
{
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:nil
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)promptRenameSheet:(NSInteger)tabIndex currentName:(NSString *)currentName
{
    if (isClosing || self.presentedViewController || ![nativeDocumentType isEqualToString:@"spreadsheet"]) return;
    CODocument *expectedDocument = self.document;
    int generation = documentOpenGeneration;
    __weak DocumentViewController *weakSelf = self;
    [self.webView evaluateJavaScript:@"(function(){var map=window.app&&window.app.map;return map&&map._docLayer&&map._docLayer._partNames;})()"
        completionHandler:^(id result, NSError *error) {
        DocumentViewController *owner = weakSelf;
        if (!owner || owner->isClosing || owner.document != expectedDocument || owner->documentOpenGeneration != generation || owner.presentedViewController) return;
        if (error || ![result isKindOfClass:NSArray.class] || tabIndex < 0 || tabIndex >= [(NSArray *)result count]
            || ![result[(NSUInteger)tabIndex] isEqual:currentName]) {
            [owner presentSheetNotice:@"工作表已变化，请重新选择"];
            return;
        }
        NSArray<NSString *> *names = result;
        CalcSheetRenameController *rename = [[CalcSheetRenameController alloc]
            initWithCurrentName:currentName existingNames:names onConfirm:^(NSString *newName) {
            DocumentViewController *controller = weakSelf;
            if (!controller || controller->isClosing || controller.document != expectedDocument || controller->documentOpenGeneration != generation) return;
            NSData *data = [NSJSONSerialization dataWithJSONObject:@[currentName, newName] options:0 error:nil];
            NSString *json = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
            if (!json) return;
            NSString *body = [NSString stringWithFormat:
                @"var names=%@,parts=map._docLayer&&map._docLayer._partNames;"
                 "if(parts&&parts[%ld]===names[0]&&typeof map.renamePage==='function'){map.renamePage(names[1],%ld);}",
                json, (long)tabIndex, (long)tabIndex];
            [controller runSheetActionAfterEdit:body];
        }];
        [owner presentViewController:rename animated:YES completion:nil];
    }];
}

- (void)confirmDeleteSheet:(NSInteger)tabIndex name:(NSString *)name
{
    NSString *message = [NSString stringWithFormat:@"确定要删除工作表「%@」吗？", name ?: @""];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"删除工作表"
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"删除"
                                               style:UIAlertActionStyleDestructive
                                             handler:^(UIAlertAction *action) {
        NSString *body = [NSString stringWithFormat:
            @"if(typeof map.deletePage==='function'){map.deletePage(%ld);}",
            (long)tabIndex];
        [self runSheetActionAfterEdit:body];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)runSheetActionAfterEdit:(NSString *)jsBody
{
    if (jsBody.length == 0) {
        return;
    }
    NSString *script = [NSString stringWithFormat:
        @"(function(){"
         "var map=window.app&&window.app.map;"
         "if(!map)return;"
         "function go(){%@}"
         "function ready(){return !(map.isReadOnlyMode&&map.isReadOnlyMode());}"
         "if(ready()){go();return;}"
         "if(typeof map._switchToEditMode==='function'){map._switchToEditMode();}"
         "var n=0;var t=setInterval(function(){n++;if(ready()||n>20){clearInterval(t);if(ready())go();}},150);"
         "})();",
        jsBody];
    [self sendToolbarJavaScript:script];
}

- (void)bottomToolbarDidPressMergeCell
{
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"合并单元格"
                                                                   message:@"部分单元格不为空时可选择合并方式。"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray<NSArray<NSString *> *> *options = @[
        @[ @"合并内容", @".uno:MergeCells?MoveContents:bool=true" ],
        @[ @"合并单元格", @".uno:MergeCells?MoveContents:bool=false" ],
        @[ @"合并相同单元格", @".uno:MergeCells?MoveContents:bool=false" ],
    ];
    for (NSArray<NSString *> *opt in options) {
        [sheet addAction:[UIAlertAction actionWithTitle:opt[0]
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *action) {
            NSString *js = [NSString stringWithFormat:
                @"if(window.app&&app.socket){app.socket.sendMessage('uno %@');}", opt[1]];
            [self sendToolbarJavaScript:js];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    UIPopoverPresentationController *popover = sheet.popoverPresentationController;
    if (popover != nil) {
        popover.sourceView = bottomToolbarController.view;
        popover.sourceRect = bottomToolbarController.view.bounds;
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)previewFunctionSheetDidRequestSave
{
    [self saveAfterReadOnlyTransition];
}

- (void)previewFunctionSheetDidRequestExportAs:(NSString *)format
{
    if (format.length == 0) {
        return;
    }
    NSString *js = [NSString stringWithFormat:
        @"window.webkit.messageHandlers.lok.postMessage('downloadas name=export.%@ format=%@');",
        format, format];
    [self sendToolbarJavaScript:js];
}

- (void)previewFunctionSheetDidRequestPrint
{
    [self sendToolbarJavaScript:@"window.webkit.messageHandlers.lok.postMessage('PRINT');"];
}

- (void)previewFunctionSheetDidRequestFindReplace
{
    [self sendToolbarJavaScript:
     @"if(window.__coolWriterFindReplace&&window.__coolWriterFindReplace.open){window.__coolWriterFindReplace.open({replaceEnabled:false});}"];
}

- (void)previewFunctionSheetDidRequestWordCount
{
    [self sendToolbarJavaScript:@"if(window.app&&app.socket){app.socket.sendMessage('uno .uno:WordCountDialog');}"];
}

#pragma mark - DocumentTabsSheetControllerDelegate

- (NSURL *)currentDocumentURLForDocumentTabsSheet
{
    return self.document.fileURL;
}

- (void)documentTabsSheetDidSelectURL:(NSURL *)url
{
    [self switchToDocumentAtURL:url];
}

- (void)documentTabsSheetDidRequestOpenDocument
{
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[ UTTypeItem ] asCopy:NO];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    picker.shouldShowFileExtensions = YES;
    documentPickerOpeningDocument = YES;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentTabsSheetDidRequestCloseCurrent
{
    [self topToolbarDidPressClose];
}

- (void)documentTabsSheetDidChangeDocumentList
{
    [self refreshOpenDocumentCount];
}

- (void)documentTabsSheetDidDismiss
{
    [self refreshOpenDocumentCount];
}

- (void)bottomToolbarDidPressSlideshow
{
    [self sendToolbarJavaScript:
     @"(function(){try{"
      "if(!(window.app&&app.map)){console.error('start_slide_show map_missing');return;}"
      "var eventName=window.canvasSlideshowEnabled?'newfullscreen':'fullscreen';"
      "app.map.fire(eventName);"
      "console.log('start_slide_show event='+eventName);"
      "}catch(e){console.error('slideshow_error',e);}})();"];
}

- (void)bottomToolbarDidPressInsertImage
{
    impressBackgroundPickerToken = nil;
    imagePickerDocumentId = self.document ? self.document->appDocId : -1;
    PHPickerConfiguration *config = [[PHPickerConfiguration alloc] init];
    config.filter = [PHPickerFilter imagesFilter];
    config.selectionLimit = 1;
    PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:config];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)openWriterCamera
{
    cameraPickerDocumentId = self.document ? self.document->appDocId : -1;
    const int expectedDocumentId = cameraPickerDocumentId;
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypeCamera]) {
        UIAlertController *notice = [UIAlertController alertControllerWithTitle:@"无法使用相机"
            message:@"此设备当前没有可用的相机。您可以从相册选择图片。"
            preferredStyle:UIAlertControllerStyleAlert];
        [notice addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:notice animated:YES completion:nil];
        return;
    }
    AVAuthorizationStatus status = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo];
    if (status == AVAuthorizationStatusDenied || status == AVAuthorizationStatusRestricted) {
        [self showWriterCameraPermissionNotice];
        return;
    }
    void (^presentCamera)(void) = ^{
        if (!self.document || self.document->appDocId != expectedDocumentId || self->isClosing) return;
        UIImagePickerController *picker = [[UIImagePickerController alloc] init];
        picker.sourceType = UIImagePickerControllerSourceTypeCamera;
        picker.mediaTypes = @[ UTTypeImage.identifier ];
        picker.delegate = self;
        picker.allowsEditing = NO;
        [self presentViewController:picker animated:YES completion:nil];
    };
    if (status == AVAuthorizationStatusNotDetermined) {
        [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:^(BOOL granted) {
            if (granted) dispatch_async(dispatch_get_main_queue(), presentCamera);
            else dispatch_async(dispatch_get_main_queue(), ^{
                if (self.document && self.document->appDocId == expectedDocumentId && !self->isClosing)
                    [self showWriterCameraPermissionNotice];
            });
        }];
    } else {
        presentCamera();
    }
}

- (void)showWriterCameraPermissionNotice
{
    UIAlertController *notice = [UIAlertController alertControllerWithTitle:@"需要相机权限"
        message:@"请在系统设置中允许 Collabora 使用相机，或从相册选择图片。"
        preferredStyle:UIAlertControllerStyleAlert];
    [notice addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [notice addAction:[UIAlertAction actionWithTitle:@"打开设置" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSURL *settingsURL = [NSURL URLWithString:UIApplicationOpenSettingsURLString];
        [[UIApplication sharedApplication] openURL:settingsURL options:@{} completionHandler:nil];
    }]];
    [self presentViewController:notice animated:YES completion:nil];
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey,id> *)info
{
    UIImage *image = info[UIImagePickerControllerOriginalImage];
    [picker dismissViewControllerAnimated:YES completion:nil];
    if (!image || !self.document || self.document->appDocId != cameraPickerDocumentId || isClosing) return;
    // Drawing through UIKit applies the camera's EXIF orientation before the
    // bytes cross into the document, so the inserted image has stable bounds.
    NSData *data = nil;
    if (image.imageOrientation == UIImageOrientationUp) {
        data = UIImagePNGRepresentation(image);
    } else {
        UIGraphicsImageRendererFormat *format = [[UIGraphicsImageRendererFormat alloc] init];
        format.scale = 1.0;
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:image.size format:format];
        UIImage *upright = [renderer imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull context) {
            [image drawInRect:(CGRect){CGPointZero, image.size}];
        }];
        data = UIImagePNGRepresentation(upright);
    }
    if (!data) return;
    NSString *base64 = [data base64EncodedStringWithOptions:0];
    NSString *name = [NSString stringWithFormat:@"camera_%ld.png", (long)[[NSDate date] timeIntervalSince1970]];
    NSString *js = [NSString stringWithFormat:@"if(window.postMobileMessage){window.postMobileMessage('insertfile name=%@ type=graphic data=%@');}", name, base64];
    [self sendToolbarJavaScript:js];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker
{
    [picker dismissViewControllerAnimated:YES completion:nil];
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results
{
    [picker dismissViewControllerAnimated:YES completion:nil];
    const int expectedDocumentId = imagePickerDocumentId;
    NSString *backgroundToken = impressBackgroundPickerToken;
    impressBackgroundPickerToken = nil;
    PHPickerResult *result = results.firstObject;
    if (!result) {
        return;
    }
    [result.itemProvider loadDataRepresentationForTypeIdentifier:UTTypeImage.identifier
                                              completionHandler:^(NSData *data, NSError *error) {
        UIImage *image = data ? [UIImage imageWithData:data] : nil;
        if (!image) {
            return;
        }
        NSData *normalizedData = nil;
        if (image.imageOrientation == UIImageOrientationUp) {
            normalizedData = UIImagePNGRepresentation(image);
        } else {
            UIGraphicsImageRendererFormat *format = [[UIGraphicsImageRendererFormat alloc] init];
            format.scale = 1.0;
            UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:image.size format:format];
            UIImage *upright = [renderer imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull context) {
                [image drawInRect:(CGRect){CGPointZero, image.size}];
            }];
            normalizedData = UIImagePNGRepresentation(upright);
        }
        if (!normalizedData) return;
        NSString *base64 = [normalizedData base64EncodedStringWithOptions:0];
        NSString *name = [NSString stringWithFormat:@"image_%ld.png", (long)[[NSDate date] timeIntervalSince1970]];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self.document || self.document->appDocId != expectedDocumentId || self->isClosing) return;
            if (backgroundToken) {
                NSData *jsonData = [NSJSONSerialization dataWithJSONObject:@[backgroundToken, base64] options:0 error:nil];
                NSString *args = [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding];
                [self sendToolbarJavaScript:[NSString stringWithFormat:
                    @"if(window.ImpressBackgroundBridge){ImpressBackgroundBridge.completeImagePicker.apply(ImpressBackgroundBridge,%@);}", args]];
                return;
            }
            NSString *js = [NSString stringWithFormat:@"if(window.postMobileMessage){window.postMobileMessage('insertfile name=%@ type=graphic data=%@');}", name, base64];
            [self sendToolbarJavaScript:js];
        });
    }];
}

- (void)bye {
    if (isClosing) {
        // requestCloseWithCompletion owns the close sequence when the native
        // navigation control started it. BYE is only an acknowledgement in
        // that case; tearing down here would race the forwarding-thread wait.
        return;
    }
    isClosing = YES;
    [(AppDelegate *)UIApplication.sharedApplication.delegate setOrientationPolicy:MobileOrientationPolicyHome forWindow:(self.viewIfLoaded.window ?: orientationWindow)];
    [impressOutlineOverlay dismiss];
    [impressTypesetOverlay dismiss];

    [self tearDownKitConnectionIfNeeded];
    [self removeDocumentCopyIfNeeded];

    dispatch_async(dispatch_get_main_queue(), ^{
        [self finishDocumentUiCloseWithCompletion:nil];
    });
}

- (void)exportFileURL:(NSURL *)fileURL {
    if (!fileURL || ![fileURL isFileURL])
        return;

    // Verify that a file was successfully exported
    BOOL bIsDir;
    if (![[NSFileManager defaultManager] fileExistsAtPath:[fileURL path] isDirectory:&bIsDir] || bIsDir) {
        LOG_ERR("Could apparently not export '" << [[fileURL path] UTF8String] << "'");
        return;
    }

    downloadAsTmpURL = fileURL;

    // Use a UIDocumentPickerViewController to ask the user where to store
    // the exported document and, when the picker is dismissed, have the
    // picker delete the original file.
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForExportingURLs:[NSArray arrayWithObject:fileURL] asCopy:YES];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

@end

// vim:set shiftwidth=4 softtabstop=4 expandtab:
