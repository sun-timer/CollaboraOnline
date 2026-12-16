#pragma once
#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, ImpressDropdownStyle) {
    ImpressDropdownStyleCheck = 0,
    ImpressDropdownStyleGradient = 1,
    ImpressDropdownStyleTemplateCheck = 2,
    ImpressDropdownStyleCreationPage,
    ImpressDropdownStyleCreationAudience,
    ImpressDropdownStyleCreationType,
};

@interface ImpressDropdownPopup : UIView <UIGestureRecognizerDelegate>
+ (instancetype)showInView:(UIView *)host
               belowAnchor:(UIView *)anchor
                     items:(NSArray<NSString *> *)items
                  selected:(NSInteger)selected
                     style:(ImpressDropdownStyle)style
                  onSelect:(void (^)(NSInteger index))onSelect;
+ (void)dismissCurrent;
- (void)close;
+ (NSArray<NSString *> *)pageOptions;
+ (NSArray<NSString *> *)audienceOptions;
+ (NSArray<NSString *> *)styleOptions;
+ (NSArray<NSString *> *)modeLabels;
@end
