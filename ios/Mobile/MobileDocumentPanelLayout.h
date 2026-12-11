#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN
/// Keep the original portrait constraints; use a bounded right-hand panel in landscape.
void MobileTrackDocumentPanel(UIView *panel, UIView *host, NSArray<NSLayoutConstraint *> *portraitConstraints);
void MobileTrackCenteredDocumentPanel(UIView *panel, UIView *host, NSArray<NSLayoutConstraint *> *portraitConstraints);
/// Adaptive presentation for document-only sheets. Retains inputs and controller on rotation.
void MobilePresentDocumentPanel(UIViewController *panel, UIViewController *host);
NS_ASSUME_NONNULL_END
