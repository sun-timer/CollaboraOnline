// -*- Mode: ObjC; tab-width: 4; indent-tabs-mode: nil; c-basic-offset: 4; fill-column: 100 -*-
/*
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */

#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, MobileOrientationPolicy) {
    MobileOrientationPolicyHome,
    MobileOrientationPolicyDocument,
    MobileOrientationPolicySlideshow
};

@interface AppDelegate : UIResponder <UIApplicationDelegate>

@property (strong, nonatomic) UIWindow *window;

// Window-specific so a document cannot change another scene's orientation.
- (MobileOrientationPolicy)orientationPolicyForWindow:(UIWindow *)window;
- (void)setOrientationPolicy:(MobileOrientationPolicy)policy forWindow:(UIWindow *)window;
- (void)setSlideshowActive:(BOOL)active forWindow:(UIWindow *)window;

@end

extern NSString *app_locale;
extern NSString *app_text_direction;

// vim:set shiftwidth=4 softtabstop=4 expandtab:

