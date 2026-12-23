// -*- Mode: ObjC; tab-width: 4; indent-tabs-mode: nil; c-basic-offset: 4; fill-column: 100 -*-
/*
 * Copyright the Collabora Online contributors.
 *
 * SPDX-License-Identifier: MPL-2.0
 */

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface WriterCommentListItem : NSObject
@property (nonatomic, copy) NSString *commentId;
@property (nonatomic, copy) NSString *author;
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSString *dateTime;
@property (nonatomic) BOOL canEdit;
@property (nonatomic) BOOL isPresentation;
@property (nonatomic) int documentId;
@end

@protocol CommentListSheetControllerDelegate <NSObject>
- (void)commentListSheetDidRequestAction:(WriterCommentListItem *)item remove:(BOOL)remove;
- (void)commentListSheetDidSelectCommentId:(NSString *)commentId;
@end

/// Writer 批注列表 sheet（Figma 3141:58043 语义）。
@interface CommentListSheetController : UIViewController

@property (nonatomic, weak, nullable) id<CommentListSheetControllerDelegate> actionDelegate;

+ (instancetype)presentFrom:(UIViewController *)host
                   comments:(NSArray<WriterCommentListItem *> *)comments
                   delegate:(id<CommentListSheetControllerDelegate>)delegate;

@end

typedef void (^CommentInfoOverlayAction)(NSString *commentId, NSString *commentText);

/// Nonmodal Writer comment card. Its full-size container only intercepts touches
/// inside the card, allowing document taps on the uncovered canvas to pass through.
@interface CommentInfoOverlay : UIView

+ (void)showInHostViewController:(UIViewController *)host
                         comment:(NSDictionary<NSString *, id> *)comment
                  ownAuthorName:(NSString *)ownAuthorName
                         avatar:(nullable UIImage *)avatar
                         canEdit:(BOOL)canEdit
                          onClose:(dispatch_block_t)onClose
                           onEdit:(CommentInfoOverlayAction)onEdit
                         onDelete:(CommentInfoOverlayAction)onDelete;
+ (void)hideFromHostViewController:(UIViewController *)host;
+ (BOOL)isVisibleInHostViewController:(UIViewController *)host;

@end

NS_ASSUME_NONNULL_END

// vim:set shiftwidth=4 softtabstop=4 expandtab:
