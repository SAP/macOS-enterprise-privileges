/*
    PrivilegesTile.m
    Copyright 2016-2026 SAP SE
     
    Licensed under the Apache License, Version 2.0 (the "License");
    you may not use this file except in compliance with the License.
    You may obtain a copy of the License at
     
    http://www.apache.org/licenses/LICENSE-2.0
     
    Unless required by applicable law or agreed to in writing, software
    distributed under the License is distributed on an "AS IS" BASIS,
    WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
    See the License for the specific language governing permissions and
    limitations under the License.
*/

#import "PrivilegesTile.h"
#import "MTPrivileges.h"
#import "Constants.h"
#import <AudioToolbox/AudioServices.h>
#import <os/log.h>

@interface PrivilegesTile ()
@property (retain) id privilegesObserver;
@property (retain) id timeLeftObserver;
@property (retain) id configurationObserver;
@property (nonatomic, strong, readwrite) MTPrivileges *privilegesApp;
@property (nonatomic, strong, readwrite) NSBundle *pluginBundle;
@property (nonatomic, strong, readwrite) NSURL *appURL;
@property (nonatomic, strong, readwrite) NSString *cliPath;
@property (nonatomic, strong, readwrite) NSMenu *dockTileMenu;
@property (assign) BOOL showsBadgeLabel;
@end

@implementation PrivilegesTile

- (void)setDockTile:(NSDockTile *)dockTile
{
    NSNotificationCenter *notificationCenter = [NSDistributedNotificationCenter defaultCenter];
    
    if (dockTile) {
        
        _privilegesApp = [[MTPrivileges alloc] init];
        
        if (_privilegesApp) {
            
            _pluginBundle = [NSBundle bundleForClass:[self class]];
            
            // get the path to our command line tool
            _appURL = [[[[_pluginBundle bundleURL] URLByDeletingLastPathComponent] URLByDeletingLastPathComponent] URLByDeletingLastPathComponent];
            NSBundle *mainBundle = [NSBundle bundleWithURL:_appURL];
            _cliPath = [mainBundle pathForAuxiliaryExecutable:@"PrivilegesCLI"];
            
            // add observers to get notified if something important happens
            _privilegesObserver = [notificationCenter addObserverForName:kMTNotificationNamePrivilegesDidChange
                                                                  object:nil
                                                                   queue:nil
                                                              usingBlock:^(NSNotification *notification) {
                
                [self updateDockTileIcon:dockTile];
                if (![[self->_privilegesApp currentUser] hasAdminPrivileges]) { [self setBadgeOfDockTile:dockTile toMinutesLeft:0]; }
            }];
            
            _timeLeftObserver = [notificationCenter addObserverForName:kMTNotificationNameExpirationTimeLeft
                                                                object:nil
                                                                 queue:nil
                                                            usingBlock:^(NSNotification *notification) {
                
                NSDictionary *userInfo = [notification userInfo];
                
                if (userInfo) {
                    
                    NSInteger minutesLeft = [[userInfo valueForKey:kMTNotificationKeyTimeLeft] integerValue];
                    [self setBadgeOfDockTile:dockTile toMinutesLeft:minutesLeft];
                }
            }];
            
            _configurationObserver = [notificationCenter addObserverForName:kMTNotificationNameConfigDidChange
                                                                     object:nil
                                                                      queue:nil
                                                                 usingBlock:^(NSNotification *notification) {
                
                NSDictionary *userInfo = [notification userInfo];
                
                if (userInfo) {
                    
                    NSString *changedKey = [userInfo objectForKey:kMTNotificationKeyPreferencesChanged];
                    NSArray *keysToObserve = [[NSArray alloc] initWithObjects:
                                              kMTDefaultsEnforcePrivilegesKey,
                                              kMTDefaultsLimitToUserKey,
                                              kMTDefaultsLimitToGroupKey,
                                              kMTDefaultsIconAppearanceThemeKey,
                                              kMTDefaultsIconAppearanceTintColorKey,
                                              kMTDefaultsAdminBudgetExpiredKey,
                                              nil
                    ];
                    
                    if (changedKey) {
                        
                        if ([changedKey isEqualToString:kMTDefaultsIconAppearanceThemeKey] ||
                            [changedKey isEqualToString:kMTDefaultsIconAppearanceTintColorKey]) {
                            
                            [self updateDockTileIcon:dockTile];
                            
                        } else if ([keysToObserve containsObject:changedKey]) {
                            
                            dispatch_async(dispatch_get_main_queue(), ^{
                                
                                [self updateDockTileIcon:dockTile];
                            });
                        }
                    }
                }
            }];
            
            // make sure the Dock tile has the correct icon on load
            [self updateDockTileIcon:dockTile];
        }
        
    } else {
        
        // remove our observers
        [notificationCenter removeObserver:_privilegesObserver];
        [notificationCenter removeObserver:_timeLeftObserver];
        [notificationCenter removeObserver:_configurationObserver];
        _privilegesObserver = nil;
        _timeLeftObserver = nil;
        _configurationObserver = nil;
    }
}

- (NSMenu*)dockMenu
 {
     // initialize our menu if needed
     if (!_dockTileMenu) {
         
         _dockTileMenu = [[NSMenu alloc] init];
         [_dockTileMenu setAutoenablesItems:NO];
         
     } else {
         
         [_dockTileMenu removeAllItems];
     }
     
     if (!_privilegesApp) {
         
         os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_FAULT, "SAPCorp: Fatal error! Unable to create Dock Tile menu");
         
     } else {
         
#pragma mark - add the action item
         
         if (_cliPath && [[NSFileManager defaultManager] isExecutableFileAtPath:_cliPath]) {
             
             NSMenuItem *privilegesItem = [[NSMenuItem alloc] init];
             BOOL hasAdminPrivileges = [[_privilegesApp currentUser] hasAdminPrivileges];
             
             if (hasAdminPrivileges) {
                 
                 [privilegesItem setTitle:NSLocalizedStringFromTableInBundle(@"revertMenuItem", @"LocalizableMenu", _pluginBundle, nil)];
                 [privilegesItem setAction:@selector(revertPrivileges)];
                 
                 // disable the item if required
                 [privilegesItem setEnabled:![[_privilegesApp currentUser] useIsRestricted]];
                 
             } else {
                 
                 [privilegesItem setTitle:NSLocalizedStringFromTableInBundle(@"requestMenuItem", @"LocalizableMenu", _pluginBundle, nil)];
                 [privilegesItem setAction:@selector(requestPrivileges)];
                 
                 // disable the item if required
                 [privilegesItem setEnabled:!(
                                              [[_privilegesApp currentUser] useIsRestricted] ||
                                              [[_privilegesApp currentUser] hasExpiredAdminBudget] ||
                                              ![[_privilegesApp currentUser] requiredProcessIsRunning]
                                              )
                 ];
                 
             }
             
             [privilegesItem setTarget:self];
             
             [_dockTileMenu addItem:privilegesItem];
             
             // we allow renewals from the Dock item if the user has admin rights AND privilege renewal
             // is enabled AND (either "authentication is not required" OR "authentication is required but
             // not for renewals" OR "authentication is required for renewals AND biometric authentication
             // has been enabled for the command line tool".
             if ([privilegesItem isEnabled] &&
                 hasAdminPrivileges &&
                 [_privilegesApp privilegeRenewalAllowed] &&
                 [_privilegesApp expirationInterval] > 0 &&
                 _showsBadgeLabel &&
                 ![[_privilegesApp currentUser] hasExpiredAdminBudget] &&
                 [[_privilegesApp currentUser] requiredProcessIsRunning] &&
                 (![_privilegesApp authenticationRequired] ||
                  ([_privilegesApp authenticationRequired] && ![_privilegesApp renewalFollowsAuthSetting]) ||
                  ([_privilegesApp authenticationRequired] && [_privilegesApp renewalFollowsAuthSetting] && [_privilegesApp allowCLIBiometricAuthentication]))) {
                 
                 NSMenuItem *renewalItem = [[NSMenuItem alloc] init];
                 [renewalItem setTitle:NSLocalizedStringFromTableInBundle(@"renewMenuItem", @"LocalizableMenu", _pluginBundle, nil)];
                 [renewalItem setAction:@selector(requestPrivileges)];
                 [renewalItem setTarget:self];
                 [renewalItem setAlternate:YES];
                 [renewalItem setKeyEquivalentModifierMask:NSEventModifierFlagOption];
                 [_dockTileMenu addItem:renewalItem];
             }
         }
         
#pragma mark - add the settings item
         
         if (_appURL && ![_privilegesApp hideSettingsFromDockMenu]) {
             
             NSNumber *isBundle = nil;
             
             if ([_appURL getResourceValue:&isBundle forKey:NSURLIsPackageKey error:nil] && [isBundle boolValue]) {
                 
                 NSMenuItem *settingsItem = [[NSMenuItem alloc] init];
                 [settingsItem setTitle:NSLocalizedStringFromTableInBundle(@"settingsMenuItem", @"LocalizableMenu", _pluginBundle, nil)];
                 [settingsItem setAction:@selector(showSettings:)];
                 [settingsItem setRepresentedObject:_appURL];
                 [settingsItem setTarget:self];
                 
                 [_dockTileMenu addItem:[NSMenuItem separatorItem]];
                 [_dockTileMenu addItem:settingsItem];
             }
         }
     }
     
     return _dockTileMenu;
 }

- (void)updateDockTileIcon:(NSDockTile*)dockTile
{
    if (dockTile) {
        
        NSString *soundPath = nil;
        NSString *iconName = nil;
        
        if ([[_privilegesApp currentUser] hasAdminPrivileges]) {
            
            iconName = @"unlocked";
            soundPath = @"/System/Library/Frameworks/SecurityInterface.framework/Versions/A/Resources/lockOpening.aif";
            
        } else {
            
            iconName = @"locked";
            soundPath = @"/System/Library/Frameworks/SecurityInterface.framework/Versions/A/Resources/lockClosing.aif";
        }
        
        if ([[_privilegesApp currentUser] useIsRestricted] ||
            [[_privilegesApp currentUser] hasExpiredAdminBudget]) {
            
            iconName = [iconName stringByAppendingString:@"_managed"];
        }
        
        // play a lock/unlock sound if VoiceOver is enbled
        if ([[NSWorkspace sharedWorkspace] isVoiceOverEnabled]) {
    
            NSURL *soundURL = [NSURL fileURLWithPath:soundPath];
    
            if (soundURL && [[NSFileManager defaultManager] fileExistsAtPath:soundPath]) {
    
                SystemSoundID soundID;
                OSStatus error = AudioServicesCreateSystemSoundID((__bridge CFURLRef)soundURL, &soundID);
                if (error == kAudioServicesNoError) { AudioServicesPlayAlertSoundWithCompletion(soundID, nil); }
            }
        }
        
        NSImage *dockIcon = nil;
        
        if (@available(macOS 26.0, *)) {
            
            NSString *iconPath = [_pluginBundle pathForResource:iconName ofType:@"app"];
            
            if (iconPath) {

                NSImage *appIcon = [[NSWorkspace sharedWorkspace] iconForFile:iconPath];
                dockIcon = [NSImage imageWithSize:NSMakeSize(1024, 1024)
                                          flipped:NO
                                   drawingHandler:^BOOL(NSRect dstRect) {
                    
                    [appIcon drawInRect:NSMakeRect(0, 0, 1024, 1024)];
                    
                    return YES;
                }];
            }
        }
        
        if (!dockIcon) { dockIcon = [_pluginBundle imageForResource:iconName]; }
        
        if (dockIcon) {

            NSImageView *imageView = [NSImageView imageViewWithImage:dockIcon];
            [dockTile setContentView:imageView];
            [dockTile display];
        }
    }
}

- (void)setBadgeOfDockTile:(NSDockTile*)dockTile toMinutesLeft:(NSUInteger)minutesLeft
{
    if (dockTile) {
                
        if (minutesLeft > 0) {

            // make VoiceOver say "x minutes" instead of "x new elements"
            if ([[NSWorkspace sharedWorkspace] isVoiceOverEnabled]) {
                
                NSMeasurement *durationMeasurement = [[NSMeasurement alloc] initWithDoubleValue:minutesLeft
                                                                                           unit:[NSUnitDuration minutes]];
                
                NSMeasurementFormatter *durationFormatter = [[NSMeasurementFormatter alloc] init];
                [[durationFormatter numberFormatter] setMaximumFractionDigits:0];
                [durationFormatter setUnitStyle:NSFormattingUnitStyleMedium];
                [durationFormatter setUnitOptions:NSMeasurementFormatterUnitOptionsProvidedUnit];
                
                [dockTile setBadgeLabel:[durationFormatter stringFromMeasurement:durationMeasurement]];
                
            } else {
                
                [dockTile setBadgeLabel:[NSString stringWithFormat:@"%lu", (unsigned long)minutesLeft]];
            }
            
        } else {
            
            [dockTile setBadgeLabel:nil];
        }
        
        _showsBadgeLabel = ([[dockTile badgeLabel] length] > 0);
    }
}

#pragma mark - Menu actions

- (void)requestPrivileges
{
    // in some cases we cannot request admin privileges from the Dock Tile.
    // in these cases we just open the Privileges app instead to allow the
    // user to request admin privileges there.
    if (([_privilegesApp authenticationRequired] && ![_privilegesApp allowCLIBiometricAuthentication]) ||
        [_privilegesApp reasonRequired] ||
        ![[_privilegesApp currentUser] policyAccepted]) {
        
        [MTPrivileges openMainApplication];
        
    } else {
        
        [NSTask launchedTaskWithLaunchPath:_cliPath
                                 arguments:[NSArray arrayWithObject:@"--add"]
        ];
    }
}

- (void)revertPrivileges
{
    [NSTask launchedTaskWithLaunchPath:_cliPath
                             arguments:[NSArray arrayWithObject:@"--remove"]
    ];
}

- (void)showSettings:(id)sender
{
    NSURL *executableURL = [sender representedObject];

    if (executableURL) {

        NSWorkspaceOpenConfiguration *openConfiguration = [NSWorkspaceOpenConfiguration configuration];
        [openConfiguration setArguments:[NSArray arrayWithObject:@"--showSettings"]];
        
        [[NSWorkspace sharedWorkspace] openApplicationAtURL:executableURL
                                              configuration:openConfiguration
                                          completionHandler:nil
        ];
    }
}

@end
