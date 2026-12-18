/*
    AppDelegate.m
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

#import "AppDelegate.h"
#import "MTPrivileges.h"
#import "MTCodeSigning.h"
#import "MTDaemonConnection.h"
#import "MTSystemExtension.h"
#import "MTSystemInfo.h"
#import "Constants.h"
#import "MTIdentity.h"
#import "PrivilegesAgentProtocol.h"
#import "MTSyslog.h"
#import "MTWebhook.h"
#import "MTStatusItemMenu.h"
#import "MTRemoteLoggingManager.h"
#import "MTChecksum.h"
#import "MTProcessDetails.h"
#import "MTAdminBudget.h"
#import "MTPreferenceDebounce.h"
#import <os/log.h>

@interface AppDelegate ()
@property (nonatomic, strong, readwrite) MTPrivileges *privilegesApp;
@property (nonatomic, strong, readwrite) NSArray *keysToObserve;
@property (nonatomic, strong, readwrite) NSArray *appGroupToObserve;
@property (nonatomic, strong, readwrite) NSTimer *expirationTimer;
@property (nonatomic, strong, readwrite) NSTimer *statusItemTimer;
@property (nonatomic, strong, readwrite) NSTimer *animationTimer;
@property (nonatomic, strong, readwrite) NSTimer *processCheckTimer;
@property (nonatomic, strong, readwrite) NSDate *timerExpirationDate;
@property (nonatomic, strong, readwrite) NSUserDefaults *userDefaults;
@property (nonatomic, strong, readwrite) NSUserDefaults *appGroupDefaults;
@property (nonatomic, strong, readwrite) MTLocalNotification *userNotification;
@property (nonatomic, strong, readwrite) MTDaemonConnection *daemonConnection;
@property (nonatomic, strong, readwrite) MTSystemExtension *systemExtension;
@property (nonatomic, strong, readwrite) NSStatusItem *statusItem;
@property (nonatomic, strong, readwrite) MTStatusItemMenu *statusMenu;
@property (nonatomic, strong, readwrite) MTRemoteLoggingManager *logManager;
@property (nonatomic, strong, readwrite) NSString *userName;
@property (nonatomic, strong, readwrite) MTPreferenceDebounce *preferenceDebounce;
@property (atomic, strong, readwrite) NSXPCListener *listener;
@property (retain) id adminGroupObserver;
@property (retain) id lockScreenObserver;
@property (assign) BOOL observingStatusItem;
@property (assign) BOOL adminRightsExpected;
@property (assign) BOOL ignoreAdminGroupChanges;
@property (nonatomic, assign) BOOL budgetRevocationInProgress;
@property (nonatomic, assign) BOOL processRevocationInProgress;
@property (nonatomic, assign) BOOL lastRequiredProcessRunningState;
@end

@interface ExtendedNSXPCConnection : NSXPCConnection
@property audit_token_t auditToken;
@end

OSStatus SecTaskValidateForRequirement(SecTaskRef task, CFStringRef requirement);

@implementation AppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)aNotification 
{
    _privilegesApp = [[MTPrivileges alloc] init];
    _userName = [[_privilegesApp currentUser] userName];
    
    if (!_privilegesApp) {
        
        os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_FAULT, "SAPCorp: Fatal error! Unable to continue");
        
    } else {
        
        os_log(OS_LOG_DEFAULT, "SAPCorp: Launched for user %{public}@", _userName);
        
        _listener = [[NSXPCListener alloc] initWithMachServiceName:kMTAgentMachServiceName];
        [_listener setDelegate:self];
        [_listener resume];
        
        _daemonConnection = [[MTDaemonConnection alloc] init];
        _systemExtension = [[MTSystemExtension alloc] init];
        _userDefaults = [NSUserDefaults standardUserDefaults];
        _appGroupDefaults = [[NSUserDefaults alloc] initWithSuiteName:kMTAppGroupIdentifier];
        
        _userNotification = [[MTLocalNotification alloc] init];
        [_userNotification setDelegate:self];
        [_userNotification requestAuthorizationWithCompletionHandler:nil];
        [_userNotification setCategoryIdentifier:kMTNotificationCategoryIdentifier];
        [_userNotification setActions:[NSArray arrayWithObject:
                                           [UNNotificationAction actionWithIdentifier:kMTNotificationActionIdentifierRenew
                                                                                title:NSLocalizedString(@"renewButton", nil)
                                                                              options:0
                                           ]
                                      ]
        ];
        
        // make sure we reset the user's admin budget if needed
        [self resetBudget];
        
        BOOL removeSavedTimer = YES;
        _adminRightsExpected = [self userHasAdminPrivileges];
        
        // enforce fixed privileges
        if ([[_privilegesApp currentUser] useIsRestricted]) {
            
            [self enforceFixedPrivileges];
            
        } else if (_adminRightsExpected) {
            
            // revoke administrator privileges if needed
            if ([_privilegesApp revokePrivilegesAtLogin] &&
                [[NSDate date] timeIntervalSinceDate:[MTSystemInfo sessionStartDate]] < kMTRevokeAtLoginThreshold) {
                
                [self revokeAdminRightsWithReason:@"revoked at login"
                                completionHandler:^(BOOL success) {
                    
                    if (success) { self->_adminRightsExpected = NO; }
                }];
                
            // check for a running timer
            } else {
                
                NSDate *previousDate = [_userDefaults objectForKey:kMTDefaultsAgentTimerExpirationKey];
                
                if (previousDate) {
                    
                    // is the timer still valid?
                    if ([[NSDate date] compare:previousDate] == NSOrderedAscending) {
                        
                        removeSavedTimer = NO;
                        NSUInteger remainingTime = ceil([previousDate timeIntervalSinceNow]/60.0);
                        if (remainingTime > [_privilegesApp expirationInterval]) { remainingTime = [_privilegesApp expirationInterval]; }
                        [self scheduleExpirationTimerWithInterval:remainingTime isSavedTimer:YES isAutoRenew:NO];
                        
                    } else {
                        
                        [self revokeAdminRightsWithReason:@"privileges expired"
                                        completionHandler:^(BOOL success) {
                            
                            if (success) { self->_adminRightsExpected = NO; }
                        }];
                    }
                }
            }
        }
        
        // monitor required processes (if configured)
        [self startProcessCheckTimer];
        
        // remove invalid (expired) timers
        if (removeSavedTimer) { [_userDefaults removeObjectForKey:kMTDefaultsAgentTimerExpirationKey]; }
        
        // capture the owner weakly to avoid a retain cycle
        __weak AppDelegate *weakSelf = self;
        
        // initialize our preference debouncer
        _preferenceDebounce = [[MTPreferenceDebounce alloc] initWithInterval:5.0
                                                                       block:^(NSSet<NSString*> *keys) {
            
            AppDelegate *strongSelf = weakSelf;
            if (!strongSelf) { return; }
            
            BOOL fixedPrivilegesChanged = (
                                           [keys containsObject:kMTDefaultsEnforcePrivilegesKey] ||
                                           [keys containsObject:kMTDefaultsLimitToUserKey] ||
                                           [keys containsObject:kMTDefaultsLimitToGroupKey]
            );
            
            BOOL expirationChanged = (
                                      [keys containsObject:kMTDefaultsExpirationIntervalKey] ||
                                      [keys containsObject:kMTDefaultsExpirationIntervalMaxKey]
            );
            
            if ([keys containsObject:kMTDefaultsRemoteLoggingKey]) {
                         
                [strongSelf initializeLogManager];
            }
            
            if ([keys containsObject:kMTDefaultsEnableSystemExtensionKey]) {
                
                [strongSelf handleSystemExtensionConfigChange];
            }
                     
           if (fixedPrivilegesChanged) {
               
               [strongSelf enforceFixedPrivileges];
            }
            
            if ([keys containsObject:kMTDefaultsRequiredProcessPathsKey]) {
                
                [strongSelf startProcessCheckTimer];
            }
            
            if ([keys containsObject:kMTDefaultsAdminBudgetKey] || expirationChanged) {
                         
                [strongSelf enforceBudget];
            }
            
            if (expirationChanged) {
                         
                NSInteger expirationInterval = [strongSelf->_privilegesApp expirationInterval];
                
                 // invalidate or (re)schedule our timer if needed
                if (expirationInterval == 0) {
                    
                    [strongSelf invalidateExpirationTimer];
                     
                } else if (!fixedPrivilegesChanged &&
                           ![[strongSelf->_privilegesApp currentUser] useIsRestricted]) {
                    
                    NSUInteger timeLeft = [strongSelf privilegesTimeLeft];
                                        
                    if (timeLeft > expirationInterval ||
                        ([strongSelf userHasAdminPrivileges] && timeLeft == 0)) {
                        
                        [strongSelf scheduleExpirationTimerWithInterval:expirationInterval
                                                           isSavedTimer:NO
                                                            isAutoRenew:NO
                        ];
                    }
                }
            }
                     
            // update the status item if needed
            [strongSelf showStatusItem:[strongSelf->_privilegesApp showInMenuBar]];
            
            for (NSString *keyPath in keys) {
                
                [strongSelf postConfigurationChangeNotificationForKeyPath:keyPath];
            }
        }];
        
        // define the keys in our prefs we need to observe
        _keysToObserve = [[NSArray alloc] initWithObjects:
                              kMTDefaultsExpirationIntervalKey,
                              kMTDefaultsExpirationIntervalMaxKey,
                              kMTDefaultsAllowPrivilegeRenewalKey,
                              kMTDefaultsHideOtherWindowsKey,
                              kMTDefaultsRevokeAtLoginKey,
                              kMTDefaultsRevokeAtLoginExcludedUsersKey,
                              kMTDefaultsAutomaticRevocationExcludedUsersKey,
                              kMTDefaultsPostChangeExecutablePathKey,
                              kMTDefaultsPostChangeActionOnGrantOnlyKey,
                              kMTDefaultsEnforcePrivilegesKey,
                              kMTDefaultsLimitToUserKey,
                              kMTDefaultsLimitToGroupKey,
                              kMTDefaultsShowInMenuBarKey,
                              kMTDefaultsShowRemainingTimeInMenuBarKey,
                              kMTDefaultsRemoteLoggingKey,
                              kMTDefaultsEnableSystemExtensionKey,
                              kMTDefaultsAdminBudgetKey,
                              kMTDefaultsRequiredProcessPathsKey,
                              kMTDefaultsHideSettingsButtonKey,
                              kMTDefaultsHideHelpButtonKey,
                              nil
        ];
        
        // start observing our preferences to make sure we'll get notified as soon as
        // something changes (e.g. a configuration profile has been installed).
        for (NSString *aKey in _keysToObserve) {
            
            [[_privilegesApp userDefaults] addObserver:self
                                            forKeyPath:aKey
                                               options:NSKeyValueObservingOptionNew
                                               context:nil
            ];
        }
        
        // define the keys in our app group we need to observe
        _appGroupToObserve = [[NSArray alloc] initWithObjects:
                                  kMTDefaultsShowInMenuBarKey,
                                  kMTDefaultsShowRemainingTimeInMenuBarKey,
                                  kMTDefaultsIconAppearanceThemeKey,    // a hack to detect icon appearance changes in macOS 26
                                  kMTDefaultsIconAppearanceTintColorKey,
                                  nil
        ];
        
        for (NSString *aKey in _appGroupToObserve) {
            
            [_appGroupDefaults addObserver:self
                                forKeyPath:aKey
                                   options:NSKeyValueObservingOptionNew
                                   context:nil
            ];
        }
        
        // add an observer to detect wake from sleep
        [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self
                                                               selector:@selector(checkExpirationTimer)
                                                                   name:NSWorkspaceDidWakeNotification
                                                                 object:nil
        ];
        
        // add an observer to detect changes to the system time
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(systemTimeChanged:)
                                                     name:NSSystemClockDidChangeNotification
                                                   object:nil
        ];
        
        // add an observer to detect day changes
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(calendarDayChanged:)
                                                     name:NSCalendarDayChangedNotification
                                                   object:nil
        ];
        
        // add an observer to detect screen locks
        _lockScreenObserver = [[NSDistributedNotificationCenter defaultCenter] addObserverForName:kMTNotificationNameScreenIsLocked
                                                                                           object:nil
                                                                                            queue:nil
                                                                                       usingBlock:^(NSNotification *notification) {
            
            if ([self userHasAdminPrivileges] && [self->_privilegesApp revokePrivilegesOnScreenLock]) {
                
                // remove admin rights
                [self revokeAdminRightsWithReason:@"screen has been locked"
                                completionHandler:^(BOOL success) {
                    
                    if (success) {
                        os_log(OS_LOG_DEFAULT, "SAPCorp: Administrator privileges for user %{public}@ have been revoked because the screen has been locked", self->_userName);
                    } else {
                        os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_FAULT, "SAPCorp: Failed to revoke administrator privileges for user %{public}@ when the screen was locked", self->_userName);
                    }
                }];
            }
        }];
        
#pragma mark - check for unexpected permission changes
        
        _adminGroupObserver = [[NSDistributedNotificationCenter defaultCenter] addObserverForName:kMTNotificationNameAdminGroupDidChange
                                                                                           object:nil
                                                                                            queue:nil
                                                                                       usingBlock:^(NSNotification *notification) {
            
            if (!self->_ignoreAdminGroupChanges && [self userHasAdminPrivileges] != self->_adminRightsExpected) {
                
                os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_ERROR, "SAPCorp: Administrator privileges for user %{public}@ have been changed by another process", self->_userName);
                [[self->_privilegesApp currentUser] setUnexpectedPrivilegeState:YES];
                
                self->_adminRightsExpected = [self userHasAdminPrivileges];
                
                // remote logging
                if ([self->_privilegesApp remoteLoggingConfiguration]) {
                    [self remoteLoggingTaskWithReason:@"changed by another process"];
                }
                
                dispatch_async(dispatch_get_main_queue(), ^{
                    
                    [self invalidateExpirationTimer];
                    [self startProcessCheckTimer];
                    
                    // update the status item
                    [self showStatusItem:[self->_privilegesApp showInMenuBar]];
                });
                
                // post a notification to inform the Dock tile plugin
                [self postPrivilegesChangedNotification];
            }
        }];
        
        // show the status item (if enabled)
        [self showStatusItem:[_privilegesApp showInMenuBar]];
        
        // initialize the logging manager
        [self initializeLogManager];
        
        // force system extension state if configured
        [self handleSystemExtensionConfigChange];
    }
}

- (BOOL)listener:(NSXPCListener *)listener shouldAcceptNewConnection:(NSXPCConnection *)newConnection
{
    BOOL acceptConnection = NO;
    
    // see how we have been signed and make sure only processes with the same signing authority can connect.
    // additionally the calling application must have the same version number as this xpc service and must be
    // one of the components using a bundle identifier starting with "corp.sap.privileges"
    NSError *error = nil;
    NSString *signingAuth = [MTCodeSigning getSigningAuthorityWithError:&error];
    NSString *requiredVersion = [[NSBundle bundleForClass:[self class]] objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    
    if (signingAuth) {
        
        NSString *reqString = [MTCodeSigning codeSigningRequirementsWithCommonName:signingAuth
                                                                  bundleIdentifier:@"corp.sap.privileges*" 
                                                                     versionString:requiredVersion
        ];
        SecTaskRef taskRef = SecTaskCreateWithAuditToken(NULL, ((ExtendedNSXPCConnection*)newConnection).auditToken);
       
        if (taskRef) {
            
            OSStatus result = SecTaskValidateForRequirement(taskRef, (__bridge CFStringRef)(reqString));
            
            if (result == errSecSuccess) {

                acceptConnection = YES;
                   
                [newConnection setExportedInterface:[NSXPCInterface interfaceWithProtocol:@protocol(PrivilegesAgentProtocol)]];
                [newConnection setExportedObject:self];
                
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-retain-cycles"
                [newConnection setInvalidationHandler:^{
                              
                    [newConnection setInvalidationHandler:nil];
                    os_log(OS_LOG_DEFAULT, "SAPCorp: %{public}@ invalidated", newConnection);
                }];
#pragma clang diagnostic pop
                
                [newConnection resume];

                os_log(OS_LOG_DEFAULT, "SAPCorp: %{public}@ established", newConnection);
    
            } else {
                
                os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_ERROR, "SAPCorp: Code signature verification failed (error %d)", result);
            }
                
            CFRelease(taskRef);
        }
            
    } else {
        os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_ERROR, "SAPCorp: Failed to get code signature: %{public}@", error);
    }
        
    return acceptConnection;
}

- (void)scheduleExpirationTimerWithInterval:(NSUInteger)interval isSavedTimer:(BOOL)savedTimer isAutoRenew:(BOOL)autoRenew
{
    if (_expirationTimer) {
        
        if (!savedTimer) {
            
            os_log(OS_LOG_DEFAULT, "SAPCorp: Administrator privileges for user %{public}@ have been renewed (%{public}@)", self->_userName, [MTPrivileges stringForDuration:[_privilegesApp expirationInterval] localized:NO naturalScale:NO]);
            
            // remote logging
            if ([self->_privilegesApp remoteLoggingConfiguration]) { [self remoteLoggingTaskWithReason:(autoRenew) ? @"automatically renewed" : @"renewed by user"]; }
        }
        
        [self invalidateExpirationTimer];
    }
    
    // if AdminBudget has been enabled, we need to ensure that the expiration date
    // of the timer does not exceed the available budget.
    NSInteger remainingBudget = [MTAdminBudget remainingAdminBudget];

    if (remainingBudget > 0 && remainingBudget < interval) {
        
        interval = remainingBudget;
        
    } else if (remainingBudget == 0) {
        
        // make sure we enforce standard user privileges
        [self enforceBudget];
        return;
    }
    
    self->_timerExpirationDate = [NSDate dateWithTimeIntervalSinceNow:(interval * 60)];
    [self->_userDefaults setObject:self->_timerExpirationDate forKey:kMTDefaultsAgentTimerExpirationKey];

    // post a notification to update the Dock tile
    [self postAutoRevokeIntervalUpdateNotificationWithInterval:interval];
        
    dispatch_async(dispatch_get_main_queue(), ^{
        
        NSInteger renewalNotificationTime = [self->_privilegesApp renewalNotificationInterval];
        
        self->_expirationTimer = [NSTimer scheduledTimerWithTimeInterval:60
                                                                 repeats:YES
                                                                   block:^(NSTimer *timer) {
            
            NSInteger remainingBudget = [MTAdminBudget remainingAdminBudget];
            
            if (remainingBudget > 0) {
                
                [MTAdminBudget increaseUsedAdminBudget];
                remainingBudget = [MTAdminBudget remainingAdminBudget];
            }
            
            if (remainingBudget == 0) {
                
                // make sure we enforce standard user privileges
                [self enforceBudget];
                
            } else {
                
                NSInteger minutesLeft = [self privilegesTimeLeft];
                
                if (minutesLeft > 0) {
                    
                    // post a notification to update the Dock tile
                    [self postAutoRevokeIntervalUpdateNotificationWithInterval:minutesLeft];
                    
                    // update the status item's tooltip
                    if ([self->_privilegesApp showInMenuBar]) {
                        
                        dispatch_async(dispatch_get_main_queue(), ^{
                            [self showStatusItem:YES];
                        });
                    }
                    
                    // if the administrator privileges are about to expire, we check for privilege renewal.
                    // if an admin budget has been configured and the remaining budget is less or equal
                    // the renewalNotificationTime, we don't ask the user for renewal.
                    NSInteger remainingAdminBudget = [MTAdminBudget remainingAdminBudget];
                    
                    if (minutesLeft == renewalNotificationTime &&
                        [self->_privilegesApp expirationInterval] > renewalNotificationTime &&
                        (remainingAdminBudget == -1 || [MTAdminBudget remainingAdminBudget] > renewalNotificationTime)) {
                        
                        BOOL skipRenewal = NO;
                        
                        // if auto-renewal is enabled, we check the running processes and renew
                        // the privileges quietly if needed. If we renewed the admin privileges,
                        // we skip the normal renewal process.
                        NSArray *processPaths = [self->_privilegesApp autoRenewalProcessPaths];
                        
                        if ([processPaths count] > 0) {
                            
                            NSSet *pathSet = [NSSet setWithArray:processPaths];
                            
                            // get the running processes
                            NSArray *processList = [MTProcessDetails processListWithUserName:self->_userName];
                            
                            for (NSDictionary *process in processList) {
                                
                                if ([pathSet containsObject:process[@"path"]]) {
                                    
                                    os_log(OS_LOG_DEFAULT, "SAPCorp: Administrator privileges for user %{public}@ are being automatically renewed because the following process is running: %{public}@", self->_userName, process[@"path"]);
                                    
                                    skipRenewal = YES;
                                    [self autoRenewAdminRightsWithCompletionHandler:nil];
                                    
                                    break;
                                }
                            }
                        }

                        // if renewals are allowed and we did not renew them automatically, we post a
                        // notification and ask the user to renew the privileges. if a custom renewal
                        // workflow has been configured, we run the configured executable instead of
                        // posting the user notification.
                        if ([self->_privilegesApp privilegeRenewalAllowed] && !skipRenewal) {

                            NSDictionary *renewalCustomAction = [self->_privilegesApp renewalCustomAction];
                            NSString *actionPath = [renewalCustomAction objectForKey:kMTDefaultsRenewalCustomActionPathKey];
                            
                            if ([actionPath length] > 0) {
                                
                                [self launchExecutableAtPath:actionPath
                                                   arguments:[NSArray arrayWithObject:[NSString stringWithFormat:@"%ld", renewalNotificationTime]]
                                               usingChecksum:[self->_privilegesApp renewalExecutableChecksum]
                                ];
                                
                            } else {

                                [self displayNotificationOfType:MTLocalNotificationTypeRenew];
                            }
                        }
                    }
                    
                } else {
                    
                    dispatch_async(dispatch_get_main_queue(), ^{
                        
                        [self revokeAdminRightsWithReason:@"privileges expired"
                                        completionHandler:^(BOOL success) {
                            
                            if (success) {
                                os_log(OS_LOG_DEFAULT, "SAPCorp: Administrator privileges for user %{public}@ have expired", self->_userName);
                            } else {
                                os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_FAULT, "SAPCorp: Failed to revoke administrator privileges for user %{public}@ after expiration", self->_userName);
                            }
                        }];
                    });
                }
            }
        }];
        
    });
}

- (void)checkExpirationTimer
{
    if ([[NSDate date] compare:_timerExpirationDate] == NSOrderedDescending) {
                
        [_expirationTimer fire];
                
    } else {
                
        NSInteger minutesLeft = [self privilegesTimeLeft];
        [self postAutoRevokeIntervalUpdateNotificationWithInterval:minutesLeft];
    }
}

- (void)invalidateExpirationTimer
{
    if (_expirationTimer) {
        
        [_expirationTimer invalidate];
        _expirationTimer = nil;
        _timerExpirationDate = nil;
        
        [self postAutoRevokeIntervalUpdateNotificationWithInterval:0];
    }
    
    [self->_userDefaults removeObjectForKey:kMTDefaultsAgentTimerExpirationKey];
}

#pragma mark - Process monitoring

- (void)startProcessCheckTimer
{
    if (![NSThread isMainThread]) {

        dispatch_async(dispatch_get_main_queue(), ^{ [self startProcessCheckTimer]; });
        return;
    }

    NSArray *requiredProcessPaths = [_privilegesApp requiredProcessPaths];

    if ([requiredProcessPaths count] == 0 ||
        [[_privilegesApp currentUser] useIsRestricted]) {

        [self invalidateProcessCheckTimer];
        
    } else {
        
        BOOL isRunning = [[_privilegesApp currentUser] requiredProcessIsRunning];
        
        if ([_processCheckTimer isValid]) {
            
            [self updateRequiredProcessRunningState:isRunning];
            
        } else {
            
            _lastRequiredProcessRunningState = isRunning;
            
            __weak AppDelegate *weakSelf = self;
            
            _processCheckTimer = [NSTimer timerWithTimeInterval:5.0
                                                        repeats:YES
                                                          block:^(NSTimer *timer) {
                
                AppDelegate *strongSelf = weakSelf;
                
                if (strongSelf) {
                    
                    [strongSelf checkRequiredProcessState];
                    
                } else {
                    
                    [timer invalidate];
                }
            }];
            
            [[NSRunLoop mainRunLoop] addTimer:_processCheckTimer forMode:NSRunLoopCommonModes];
        }
    }
}

- (void)checkRequiredProcessState
{
    if (![NSThread isMainThread]) {

        dispatch_async(dispatch_get_main_queue(), ^{ [self checkRequiredProcessState]; });
        return;
    }

    NSArray *requiredProcessPaths = [_privilegesApp requiredProcessPaths];

    if ([requiredProcessPaths count] == 0 ||
        [[_privilegesApp currentUser] useIsRestricted]) {

        [self invalidateProcessCheckTimer];
        
    } else {
        
        BOOL isRunning = [[_privilegesApp currentUser] requiredProcessIsRunning];
        [self updateRequiredProcessRunningState:isRunning];
        
        if (!isRunning && !_processRevocationInProgress && [self userHasAdminPrivileges]) {
            
            _processRevocationInProgress = YES;
            
            [self revokeAdminRightsWithReason:@"none of the required processes is running"
                            completionHandler:^(BOOL success) {
                
                dispatch_async(dispatch_get_main_queue(), ^{
                    
                    self->_processRevocationInProgress = NO;
                    
                    if (success) {
                        
                        os_log(OS_LOG_DEFAULT, "SAPCorp: Administrator privileges for user %{public}@ have been revoked because none of the required processes were running anymore", self->_userName);
                        
                    } else {
                        
                        os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_FAULT, "SAPCorp: Failed to revoke administrator privileges for user %{public}@ when none of the required processes were running anymore", self->_userName);
                    }
                });
            }];
        }
    }
}

- (void)updateRequiredProcessRunningState:(BOOL)isRunning
{
    if (![NSThread isMainThread]) {
        
        dispatch_async(dispatch_get_main_queue(), ^{ [self updateRequiredProcessRunningState:isRunning]; });
        return;
    }
    
    BOOL previousState = _lastRequiredProcessRunningState;
    
    if (previousState != isRunning) {
        
        _lastRequiredProcessRunningState = isRunning;
    
        [self postRequiredProcessStateChangedNotification];
        [self showStatusItem:[_privilegesApp showInMenuBar]];
    }
}

- (void)invalidateProcessCheckTimer
{
    if (![NSThread isMainThread]) {

        dispatch_async(dispatch_get_main_queue(), ^{
            [self invalidateProcessCheckTimer];
        });

        return;
    }

    if (_processCheckTimer) {

        [_processCheckTimer invalidate];
        _processCheckTimer = nil;
    }
}

#pragma mark - Admin Budget

- (void)resetBudget
{
    if ([_privilegesApp adminBudget] > 0) {
        
        BOOL success = [MTAdminBudget resetUsedAdminBudget];
        
        if (success) {
            
            os_log(OS_LOG_DEFAULT, "SAPCorp: The admin budget for user %{public}@ has been reset", self->_userName);
        }
        
        [self postConfigurationChangeNotificationForKeyPath:kMTDefaultsAdminBudgetExpiredKey];
    }
}

- (void)enforceBudget
{
    if (![NSThread isMainThread]) {
        
        dispatch_async(dispatch_get_main_queue(), ^{
            
            [self enforceBudget];
        });
            
        return;
    }
    
    NSInteger remainingBudget = [MTAdminBudget remainingAdminBudget];
    
    // admin budget used up
    if (remainingBudget == 0) {
        
        // notify only when the expired state actually changes
        if (![[_privilegesApp currentUser] hasExpiredAdminBudget]) {
            
            [[self->_privilegesApp currentUser] setExpiredAdminBudget:YES];
            [self postConfigurationChangeNotificationForKeyPath:kMTDefaultsAdminBudgetExpiredKey];
        }
        
        // do not start another budget revocation while one is running
        if (!_budgetRevocationInProgress && [self userHasAdminPrivileges]) {
            
            _budgetRevocationInProgress = YES;
            
            [self revokeAdminRightsWithReason:@"admin budget has used up"
                            completionHandler:^(BOOL success) {
                
                dispatch_async(dispatch_get_main_queue(), ^{
                    
                    self->_budgetRevocationInProgress = NO;
                    
                    if (success) {
                        os_log(OS_LOG_DEFAULT, "SAPCorp: Administrator privileges for user %{public}@ have been revoked because the admin budget has been used up", self->_userName);
                    } else {
                        os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_FAULT, "SAPCorp: Failed to revoke administrator privileges for user %{public}@ when the admin budget was used up", self->_userName);
                    }
                });
            }];
        }
    
    // admin budget has been disabled (profile removed) or
    // admin budget was expired but is available again
    } else if ((remainingBudget == -1 || remainingBudget > 0) &&
               [[_privilegesApp currentUser] hasExpiredAdminBudget]) {
        
        [[_privilegesApp currentUser] setExpiredAdminBudget:NO];
        [self postConfigurationChangeNotificationForKeyPath:kMTDefaultsAdminBudgetExpiredKey];
    }
}

#pragma mark -

- (void)enforceFixedPrivileges
{
    if (![NSThread isMainThread]) {

        dispatch_async(dispatch_get_main_queue(), ^{ [self enforceFixedPrivileges]; });
        return;
    }
    
    NSString *enforcedPrivileges = [_privilegesApp enforcedPrivilegeType];
    BOOL userHasAdminPrivileges = [self userHasAdminPrivileges];
    
    if (enforcedPrivileges || [[_privilegesApp currentUser] useIsRestricted]) {
        
        [self invalidateExpirationTimer];
        
        if ([enforcedPrivileges isEqualToString:kMTEnforcedPrivilegeTypeAdmin] && !userHasAdminPrivileges) {
            
            [self requestAdminRightsWithReason:nil completionHandler:nil];
            
        } else if ([enforcedPrivileges isEqualToString:kMTEnforcedPrivilegeTypeUser] && userHasAdminPrivileges) {
            
            [self revokeAdminRightsWithReason:@"forced standard user"
                            completionHandler:^(BOOL success) { return; }];
        }
        
    } else {
        
        // if the user had admin privileges assigned, make sure the
        // expiration interval is applied after the profile is removed
        if (userHasAdminPrivileges && [_privilegesApp expirationInterval] > 0) {
        
            [self scheduleExpirationTimerWithInterval:[_privilegesApp expirationInterval] isSavedTimer:NO isAutoRenew:NO];
        }
    }
    
    [self startProcessCheckTimer];
}

- (void)launchExecutableAtPath:(NSString*)executablePath
                     arguments:(NSArray*)launchArguments
                 usingChecksum:(NSString*)checksumString
{
    if (executablePath) {
        
        BOOL checksumIsValid = ([checksumString length] > 0) ? ([[MTChecksum sha256ChecksumWithPath:executablePath] caseInsensitiveCompare:checksumString] == NSOrderedSame) : YES;
        
        if (checksumIsValid) {
            
            NSURL *executableURL = [NSURL fileURLWithPath:executablePath];
            
            if (executableURL) {
                
                // get the executable for a selected bundle…
                NSNumber *isBundle = nil;
                
                if ([executableURL getResourceValue:&isBundle forKey:NSURLIsPackageKey error:nil] && [isBundle boolValue]) {
                    
                    NSWorkspaceOpenConfiguration *openConfiguration = [NSWorkspaceOpenConfiguration configuration];
                    [openConfiguration setArguments:launchArguments];
                    
                    [[NSWorkspace sharedWorkspace] openApplicationAtURL:executableURL
                                                          configuration:openConfiguration
                                                      completionHandler:nil
                    ];
                    
                } else {
                    
                    NSError *error = nil;
                    
                    [NSTask launchedTaskWithExecutableURL:executableURL
                                                arguments:launchArguments
                                                    error:&error
                                       terminationHandler:nil
                    ];
                    
                    if (error) {
                        os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_ERROR, "SAPCorp: Failed to launch %{public}@: %{public}@", [executableURL path], error);
                    }
                }
                
            } else {
                
                os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_ERROR, "SAPCorp: Failed to launch executable: Invalid file url");
            }
            
        } else {
            
            os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_ERROR, "SAPCorp: Failed to launch executable: Checksum verification failed");
        }
    }
}

- (void)initializeLogManager
{
    if (_logManager) {
        
        [_logManager cancelRetries];
        _logManager = nil;
    }
        
    MTPrivilegesLoggingConfiguration *remoteLoggingConfiguration = [_privilegesApp remoteLoggingConfiguration];
    
    if (remoteLoggingConfiguration) {
        
        _logManager = [[MTRemoteLoggingManager alloc] initWithRetryIntervals:kMTRemoteLoggingRetryIntervals];
        [_logManager setQueueUnsentEvents:[remoteLoggingConfiguration queueUnsentEvents]];
        BOOL success = [_logManager start];
    
        if (success) {
            os_log(OS_LOG_DEFAULT, "SAPCorp: Successfully initialized remote logging manager");
        } else {
            os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_FAULT, "SAPCorp: Failed to initialize remote logging manager");
        }
    }
}

- (void)remoteLoggingTaskWithReason:(NSString*)reason
{
    if (!_logManager) { [self initializeLogManager]; }
    
    // check if remote logging is configured
    MTPrivilegesLoggingConfiguration *remoteLoggingConfiguration = [_privilegesApp remoteLoggingConfiguration];
    
    if (remoteLoggingConfiguration) {
        
        NSDictionary *eventToSend = nil;
                
        if ([[remoteLoggingConfiguration serverType] isEqualToString:kMTRemoteLoggingServerTypeSyslog]) {
            
            MTSyslogOptions *syslogOptions = [remoteLoggingConfiguration syslogOptions];
            
            // create the syslog message
            NSString *logMessage = nil;
            
            if ([self userHasAdminPrivileges]) {
                
                logMessage = [NSString stringWithFormat:@"SAPCorp: User %@ now has administrator privileges", self->_userName];
                if ([reason length] > 0) { logMessage = [logMessage stringByAppendingFormat:@" for the following reason: \"%@\"", reason]; }
                
            } else {
                
                logMessage = [NSString stringWithFormat:@"SAPCorp: User %@ now has standard user privileges", self->_userName];
                if ([reason length] > 0) { logMessage = [logMessage stringByAppendingFormat:@" (%@)", reason]; }
            }
            
            MTSyslogMessage *syslogMessage = [[MTSyslogMessage alloc] init];
            [syslogMessage setFormat:[syslogOptions messageFormat]];
            [syslogMessage setFacility:[syslogOptions logFacility]];
            [syslogMessage setSeverity:[syslogOptions logSeverity]];
            [syslogMessage setAppName:kMTAppName];
            [syslogMessage setMessageID:([self userHasAdminPrivileges]) ? @"PRIV_A" : @"PRIV_S"];
            [syslogMessage setMaxSize:[syslogOptions maxSize]];
            [syslogMessage setEventMessage:logMessage];
            
            MTSyslogMessageStructuredData *syslogSD = [[MTSyslogMessageStructuredData alloc] init];
            [syslogSD structuredDataWithDictionary:[syslogOptions structuredData]];
            [syslogMessage setStructuredData:syslogSD];
            
            NSData *syslogData = [[syslogMessage composedMessage] dataUsingEncoding:NSUTF8StringEncoding];
            
            if (syslogData) {
                
                eventToSend = [NSDictionary dictionaryWithObject:syslogData
                                                          forKey:kMTRemoteLoggingServerTypeSyslog
                ];
            }
            
        } else if ([[remoteLoggingConfiguration serverType] isEqualToString:kMTRemoteLoggingServerTypeWebhook]) {

            MTWebhook *webhookEvent = [[MTWebhook alloc] initWithURL:nil];
            [webhookEvent setPrivilegesUser:[self->_privilegesApp currentUser]];
            [webhookEvent setReason:reason];
            [webhookEvent setExpirationDate:self->_timerExpirationDate];
            [webhookEvent setCustomData:[remoteLoggingConfiguration webhookCustomData]];
            
            NSData *webhookData = [webhookEvent composedData];
            
            if (webhookData) {
                
                eventToSend = [NSDictionary dictionaryWithObject:webhookData
                                                          forKey:kMTRemoteLoggingServerTypeWebhook
                ];
            }
        }
        
        // send the event
        [_logManager sendEvent:eventToSend completionHandler:^(BOOL success, NSError *error) {
            
            if (!success) {
                os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_ERROR, "SAPCorp: Remote logging failed: %{public}@", error);
            }
        }];
    }
}

- (void)displayNotificationOfType:(MTLocalNotificationType)type
{
    NSString *notificationMessage = nil;
    BOOL hasAction = NO;
    
    switch (type) {
            
        case MTLocalNotificationTypeGrantSuccess: {
            
            notificationMessage = NSLocalizedString(@"notificationMessage_GrantSuccess", nil);
            
            if ([_privilegesApp adminBudget] > 0) {
                
                notificationMessage = [notificationMessage stringByAppendingString:[self remainingBudgetMessage]];
            }
            
            break;
        }
            
        case MTLocalNotificationTypeRevokeSuccess: {
            
            notificationMessage = NSLocalizedString(@"notificationMessage_RevokeSuccess", nil);
            
            if ([_privilegesApp adminBudget] > 0) {
                
                notificationMessage = [notificationMessage stringByAppendingString:[self remainingBudgetMessage]];
            }
            
            break;
        }
            
        case MTLocalNotificationTypeError:
            notificationMessage = NSLocalizedString(@"notificationMessage_Error", nil);
            break;
            
        case MTLocalNotificationTypeRenew:
            notificationMessage = NSLocalizedString(@"notificationMessage_Renew", nil);
            hasAction = YES;
            break;
            
        case MTLocalNotificationTypeRenewSuccess: {
            
            notificationMessage = NSLocalizedString(@"notificationMessage_RenewSuccess", nil);
            
            if ([_privilegesApp adminBudget] > 0) {
                
                notificationMessage = [notificationMessage stringByAppendingString:[self remainingBudgetMessage]];
            }
            
            break;
        }
            
        case MTLocalNotificationTypeAutoRenewSuccess:
            notificationMessage = NSLocalizedString(@"notificationMessage_AutoRenewSuccess", nil);
            break;
            
        case MTLocalNotificationTypeNoChange:
            break;
    }
    
    if (notificationMessage) {
        
        [_userNotification sendNotificationWithTitle:kMTAppName
                                             message:notificationMessage
                                            userInfo:nil
                                     replaceExisting:YES
                                           action:hasAction
                                   completionHandler:nil
        ];
    }
}

- (NSString*)remainingBudgetMessage
{
    NSMutableString *budgetMessage = [[NSMutableString alloc] init];
    NSInteger remainingBudget = [MTAdminBudget remainingAdminBudget];
    
    if (remainingBudget >= 0) {
                
        [budgetMessage appendString:@" "];
        
        if (remainingBudget > 0) {
            
            NSString *remainingTimeString = [MTPrivileges stringForDuration:remainingBudget
                                                                  localized:YES
                                                               naturalScale:NO
            ];
            
            [budgetMessage appendString:[NSString localizedStringWithFormat:NSLocalizedString(@"notificationMessage_BudgetLeft", nil), remainingTimeString]];
            
        } else if (remainingBudget == 0) {
            
            [budgetMessage appendString:NSLocalizedString(@"notificationMessage_NoBudgetLeft", nil)];
        }
    }
    
    return budgetMessage;
}

- (void)handleSystemExtensionConfigChange
{
    if (@available(macOS 13.0, *)) {

        if ([_privilegesApp systemExtensionIsForced]) {
            
            BOOL enableExtension = [_privilegesApp enableSystemExtension];
            [_systemExtension statusWithReply:^(NSString *status) {
                
                dispatch_async(dispatch_get_main_queue(), ^{
                    
                    if ([status isEqualToString:kMTExtensionStatusEnabled] && !enableExtension) {
                        
                        [self->_systemExtension disableWithCompletionHandler:^(BOOL success, NSError *error) {
                            
                            return;
                        }];
                        
                    } else if ([status isEqualToString:kMTExtensionStatusDisabled] && enableExtension) {
                        
                        [self->_systemExtension enableWithCompletionHandler:^(BOOL success, NSError *error) {
                            
                            [self->_systemExtension statusWithReply:^(NSString *status) {
                                
                                if ([status rangeOfString:@"waiting"].location != NSNotFound) {
                                    
                                    os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_ERROR, "SAPCorp: System extension is waiting for full disk access");
                                }
                            }];
                        }];
                    }
                });
            }];
        }
    }
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary<NSKeyValueChangeKey,id> *)change context:(void *)context
{
    if (object == [_privilegesApp userDefaults] && [_keysToObserve containsObject:keyPath]) {
        
        [_preferenceDebounce addPreferenceKey:keyPath];
        
    } else if ((object == _appGroupDefaults && [_appGroupToObserve containsObject:keyPath]) ||
               (object == _statusItem && [keyPath isEqualToString:@"visible"])) {
            
        if (object == _statusItem) { [_appGroupDefaults setBool:NO forKey:kMTDefaultsShowInMenuBarKey]; }
        [self showStatusItem:[self->_privilegesApp showInMenuBar]];
        
        if (object == _appGroupDefaults) { [self postConfigurationChangeNotificationForKeyPath:keyPath]; }
    }
}

- (void)dealloc
{
    [[NSDistributedNotificationCenter defaultCenter] removeObserver:_lockScreenObserver];
    [[NSDistributedNotificationCenter defaultCenter] removeObserver:_adminGroupObserver];
    _lockScreenObserver = nil;
    _adminGroupObserver = nil;
}

#pragma mark - AppleScriptDataProvider

- (NSUInteger)privilegesTimeLeft
{
    return (NSUInteger)(ceil([_timerExpirationDate timeIntervalSinceNow]/60.0));
}

- (BOOL)userHasAdminPrivileges
{
    return ([[_privilegesApp currentUser] hasAdminPrivileges]);
}

#pragma mark - NSStatusItem

- (void)showStatusItem:(BOOL)status
{
    if (status) {
        
        if (!_statusItem) {
            
            _statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];            
            [_statusItem button];
            
            _statusMenu = [[MTStatusItemMenu alloc] init];
            
            NSMenuItem *privilegesItem = [[NSMenuItem alloc] init];
            [privilegesItem setTitle:NSLocalizedStringFromTable(@"requestMenuItem", @"LocalizableMenu", nil)];
            [privilegesItem setAction:@selector(changePrivilegesFromStatusItem)];
            [privilegesItem setTarget:self];
            [privilegesItem setTag:1000];
            [_statusMenu addItem:privilegesItem];
            
            NSMenuItem *renewalItem = [[NSMenuItem alloc] init];
            [renewalItem setTitle:NSLocalizedStringFromTable(@"renewMenuItem", @"LocalizableMenu", nil)];
            [renewalItem setAction:@selector(renewPrivilegesFromStatusItem)];
            [renewalItem setTarget:self];
            [renewalItem setAlternate:YES];
            [renewalItem setKeyEquivalentModifierMask:NSEventModifierFlagOption];
            [renewalItem setTag:2000];
            [_statusMenu addItem:renewalItem];
            
            NSURL *executableURL = [[[[[NSBundle mainBundle] bundleURL] URLByDeletingLastPathComponent] URLByDeletingLastPathComponent] URLByDeletingLastPathComponent];
            
            if (executableURL && ![_privilegesApp hideSettingsFromStatusItem]) {
                
                NSNumber *isBundle = nil;
                
                if ([executableURL getResourceValue:&isBundle forKey:NSURLIsPackageKey error:nil] && [isBundle boolValue]) {
                    
                    NSMenuItem *settingsItem = [[NSMenuItem alloc] init];
                    [settingsItem setTitle:NSLocalizedStringFromTable(@"settingsMenuItem", @"LocalizableMenu", nil)];
                    [settingsItem setAction:@selector(showSettings:)];
                    [settingsItem setRepresentedObject:executableURL];
                    [settingsItem setTarget:self];
                    
                    [_statusMenu addItem:[NSMenuItem separatorItem]];
                    [_statusMenu addItem:settingsItem];
                }
            }
            
            [_statusItem setMenu:_statusMenu];
            
        } else if (_statusMenu) {
            
            [_statusMenu updateMenu];
        }
        
        // set the tooltip or the menu bar timer
        [self updateRemainingTimeForStatusItem];
        
        // set the behavior
        if (![_privilegesApp showInMenuBarIsForced]) {

            [_statusItem setBehavior:NSStatusItemBehaviorRemovalAllowed];

            if (!_observingStatusItem) {
                
                [_statusItem addObserver:self
                              forKeyPath:@"visible"
                                 options:NSKeyValueObservingOptionNew
                                 context:nil
                ];
                
                _observingStatusItem = YES;
            }
            
        } else {
            
            [_statusItem setBehavior:0];
            
            // remove our observer
            if (_observingStatusItem) {
                
                [_statusItem removeObserver:self forKeyPath:@"visible" context:nil];
                _observingStatusItem = NO;
            }
        }
                
        // set the image
        [self updateImageForStatusItem];
        
    } else {
        
        if (_statusItem) {

            // remove the status item
            [[NSStatusBar systemStatusBar] removeStatusItem:_statusItem];
            _statusMenu = nil;
            _statusItem = nil;
            _observingStatusItem = NO;
        }
    }
}

- (void)updateRemainingTimeForStatusItem
{
    if (_statusItemTimer) {
        [_statusItemTimer invalidate];
        _statusItemTimer = nil;
    }
    
    if ([_privilegesApp showRemainingTimeInMenuBar]) {
        
        [[_statusItem button] setToolTip:nil];
        
        if ([self privilegesTimeLeft] > 0) {
            
            [self updateStatusItemTimerWithAttributedString:[self timeStringForStatusItem]];
            
            _statusItemTimer = [NSTimer scheduledTimerWithTimeInterval:.5
                                                               repeats:YES
                                                                 block:^(NSTimer *timer) {
                
                    [self updateStatusItemTimerWithAttributedString:[self timeStringForStatusItem]];
            }];
            
            // make sure the timer is updating even if the status item's menu is open
            [[NSRunLoop currentRunLoop] addTimer:_statusItemTimer forMode:NSEventTrackingRunLoopMode];
            
        } else {
            
            [self updateStatusItemTimerWithAttributedString:nil];
        }
        
    } else {
        
        [self updateStatusItemTimerWithAttributedString:nil];
        [[_statusItem button] setToolTip:([self privilegesTimeLeft] > 0) ? [MTPrivileges stringForDuration:[self privilegesTimeLeft]
                                                                                                 localized:YES
                                                                                              naturalScale:NO
                                                                           ] : nil
        ];
    }
}

- (void)updateImageForStatusItem
{
    NSString *iconName = ([self userHasAdminPrivileges]) ? @"unlocked" : @"locked";
    if ([[_privilegesApp currentUser] useIsRestricted]) { iconName = [iconName stringByAppendingString:@"_managed"]; }
    [[_statusItem button] setImage:[NSImage imageNamed:iconName]];
}

- (NSAttributedString*)timeStringForStatusItem
{
    NSAttributedString *timeString = [[NSAttributedString alloc] initWithString:@""];
    
    if ([self privilegesTimeLeft] > 0) {
        
        NSTimeInterval interval = [_timerExpirationDate timeIntervalSinceNow];
        NSDateComponentsFormatter *formatter = [[NSDateComponentsFormatter alloc] init];
        [formatter setAllowedUnits:NSCalendarUnitMinute | NSCalendarUnitSecond];
        [formatter setUnitsStyle:NSDateComponentsFormatterUnitsStylePositional];
        [formatter setZeroFormattingBehavior:NSDateComponentsFormatterZeroFormattingBehaviorPad];

        NSDictionary *textAttributes = [NSDictionary dictionaryWithObject:[NSFont monospacedDigitSystemFontOfSize:[NSFont systemFontSize]
                                                                                                           weight:NSFontWeightRegular
                                                                          ]
                                                                   forKey:NSFontAttributeName
        ];
        
        timeString = [[NSAttributedString alloc] initWithString:[formatter stringFromTimeInterval:interval]
                                                     attributes:textAttributes
        ];
    }
    
    return timeString;
}

- (void)updateStatusItemTimerWithAttributedString:(NSAttributedString*)timerString
{
    if (_animationTimer) {
        [_animationTimer invalidate];
        _animationTimer = nil;
    }
    
    if (timerString) {
        
        NSAttributedString *currentString = [[_statusItem button] attributedTitle];
        NSInteger timerStringLength = [timerString length];
        NSInteger currentStringLength = [currentString length];
        BOOL showTimer = (timerStringLength > 0);
        
        BOOL canBeAnimated = (showTimer && currentStringLength == 0) || (!showTimer && currentStringLength > 0);
        
        if (canBeAnimated) {

            __block NSInteger i = (showTimer) ? 0 : timerStringLength;
            if (!showTimer) { i = currentStringLength; }
            
            _animationTimer = [NSTimer scheduledTimerWithTimeInterval:.03
                                                              repeats:YES
                                                                block:^(NSTimer *timer) {
                
                if (showTimer && i < timerStringLength) {
                    
                    [[self->_statusItem button] setAttributedTitle:[timerString attributedSubstringFromRange:NSMakeRange(0, ++i)]];
                    
                } else if (!showTimer && i > 0) {
                    
                    [[self->_statusItem button] setAttributedTitle:[currentString attributedSubstringFromRange:NSMakeRange(0, i--)]];
                    
                } else {
                    
                    if (!showTimer) { [[self->_statusItem button] setTitle:@""]; }
                    [timer invalidate];
                    timer = nil;
                }
            }];
                        
        } else {
            
            [[_statusItem button] setAttributedTitle:timerString];
        }
        
    } else {
        
        [[_statusItem button] setTitle:@""];
    }
}

- (void)changePrivilegesFromStatusItem
{
    if ([self userHasAdminPrivileges]) {
        
        // we provide dummy completion handlers here instead of nil,
        // to make sure the script or application runs after privileges
        // changed (if configured)
        [self revokeAdminRightsWithReason:@"requested by user"
                        completionHandler:^(BOOL success) { return; }];
        
    } else {
        
        // in some cases we cannot request admin privileges from the status item.
        // in these cases we just open the Privileges app instead to allow the
        // user to request admin privileges there.
        if ([_privilegesApp reasonRequired] || ![[_privilegesApp currentUser] policyAccepted]) {
            
            [MTPrivileges openMainApplication];
            
        } else if ([_privilegesApp authenticationRequired]) {
            
            [self authenticateUserWithCompletionHandler:^(BOOL success, NSError *error) {
                
                if (success) {
                    
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [self requestAdminRightsWithReason:nil completionHandler:^(BOOL success) { return; }];
                    });
                }
            }];
            
        } else {
            
            [self requestAdminRightsWithReason:nil completionHandler:^(BOOL success) { return; }];
        }
    }
}

- (void)renewPrivilegesFromStatusItem
{
    if ([_privilegesApp authenticationRequired] && [_privilegesApp renewalFollowsAuthSetting]) {
        
        [self authenticateUserWithCompletionHandler:^(BOOL success, NSError *error) {
            
            if (success) {
                
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self renewAdminRightsWithCompletionHandler:nil];
                });
            }
        }];
        
    } else {
        
        [self renewAdminRightsWithCompletionHandler:nil];
    }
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

#pragma mark - Notifications

- (void)postPrivilegesChangedNotification
{
    [[NSDistributedNotificationCenter defaultCenter] postNotificationName:kMTNotificationNamePrivilegesDidChange
                                                                   object:nil
                                                                 userInfo:nil
                                                                  options:NSNotificationDeliverImmediately
     ];
}

- (void)postAutoRevokeIntervalUpdateNotificationWithInterval:(NSUInteger)interval
{
    [[NSDistributedNotificationCenter defaultCenter] postNotificationName:kMTNotificationNameExpirationTimeLeft
                                                                   object:nil
                                                                 userInfo:[NSDictionary dictionaryWithObject:[NSNumber numberWithInteger:interval] forKey:kMTNotificationKeyTimeLeft]
                                                                  options:NSNotificationDeliverImmediately
     ];
}

- (void)postConfigurationChangeNotificationForKeyPath:(NSString*)keyPath
{
    [[NSDistributedNotificationCenter defaultCenter] postNotificationName:kMTNotificationNameConfigDidChange
                                                                   object:nil
                                                                 userInfo:[NSDictionary dictionaryWithObject:keyPath forKey:kMTNotificationKeyPreferencesChanged]
                                                                  options:NSNotificationDeliverImmediately
     ];
}

- (void)postRequiredProcessStateChangedNotification
{
    [[NSDistributedNotificationCenter defaultCenter] postNotificationName:kMTNotificationNameProcessStateDidChange
                                                                  object:nil
                                                                userInfo:nil
                                                                 options:NSNotificationDeliverImmediately
    ];
}

#pragma mark - System time changed

- (void)systemTimeChanged:(NSNotification*)notification
{
    if ([self userHasAdminPrivileges] &&
        [_privilegesApp revokePrivilegesAfterSystemTimeChange]) {
        
        // remove admin rights
        [self revokeAdminRightsWithReason:@"system time changed"
                        completionHandler:^(BOOL success) {
            
            if (success) {
                os_log(OS_LOG_DEFAULT, "SAPCorp: Administrator privileges for user %{public}@ have been revoked because system time changed", self->_userName);
            } else {
                os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_FAULT, "SAPCorp: Failed to revoke administrator privileges for user %{public}@ when system time changed", self->_userName);
            }
        }];
    }
}

#pragma mark - Calendar day changed

- (void)calendarDayChanged:(NSNotification*)notification
{
    [self resetBudget];
}

#pragma mark - Exported methods

- (void)connectWithEndpointReply:(void (^)(NSXPCListenerEndpoint *endpoint))reply
{
    if (reply) { reply([_listener endpoint]); }
}

- (void)requestAdminRightsWithReason:(NSString*)reason completionHandler:(void(^)(BOOL success))completionHandler
{
    BOOL isRestricted = [[_privilegesApp currentUser] useIsRestricted];
    BOOL adminEnforced = [[_privilegesApp enforcedPrivilegeType] isEqualToString:kMTEnforcedPrivilegeTypeAdmin];
    
    if (!isRestricted || adminEnforced) {
        
        _ignoreAdminGroupChanges = YES;
        
        [_daemonConnection connectToDaemonAndExecuteCommandBlock:^{
            
            [[[self->_daemonConnection connection] remoteObjectProxyWithErrorHandler:^(NSError *error) {
                
                os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_FAULT, "SAPCorp: Failed to connect to daemon: %{public}@", error);
                self->_ignoreAdminGroupChanges = NO;
                if (completionHandler) { completionHandler(NO); }
                
            }] grantAdminRightsToUser:self->_userName
                               reason:reason
                    completionHandler:^(BOOL success) {
                                
                self->_adminRightsExpected = success;
                
                if (!isRestricted && !adminEnforced) {
                    
                    [self displayNotificationOfType:(success) ? MTLocalNotificationTypeGrantSuccess : MTLocalNotificationTypeError];
                }
                
                if (success) {
                    
                    [[self->_privilegesApp currentUser] setUnexpectedPrivilegeState:NO];
                    
                    // post a notification to inform the Dock tile plugin
                    [self postPrivilegesChangedNotification];
                    
                    if (!isRestricted && !adminEnforced) { [self startProcessCheckTimer]; }
                    
                    // update the status item
                    dispatch_async(dispatch_get_main_queue(), ^{ [self showStatusItem:[self->_privilegesApp showInMenuBar]]; });
                    
                    if (!isRestricted && !adminEnforced) {
                        
                        NSUInteger removeAfterMinutes = [self->_privilegesApp expirationInterval];
                        
                        if (removeAfterMinutes > 0) {
                            
                            os_log(OS_LOG_DEFAULT, "SAPCorp: Administrator privileges are automatically revoked in %{public}@", [MTPrivileges stringForDuration:removeAfterMinutes localized:NO naturalScale:NO]);
                            [self scheduleExpirationTimerWithInterval:removeAfterMinutes isSavedTimer:NO isAutoRenew:NO];
                        }
                        
                        // remote logging
                        if ([self->_privilegesApp remoteLoggingConfiguration]) {
                            [self remoteLoggingTaskWithReason:reason];
                        }
                        
                        // run a script or application if configured
                        if (completionHandler && [self->_privilegesApp postChangeExecutablePath]) {
                            
                            NSMutableArray *launchArguments = [NSMutableArray arrayWithObjects:
                                                                   self->_userName,
                                                                   @"admin",
                                                                   nil
                            ];
                                
                            if ([self->_privilegesApp passReasonToExecutable] && [reason length] > 0) { [launchArguments addObject:reason]; }
                            
                            [self launchExecutableAtPath:[self->_privilegesApp postChangeExecutablePath]
                                               arguments:launchArguments
                                           usingChecksum:[self->_privilegesApp postChangeExecutableChecksum]
                            ];
                        }
                    }
                }
                
                self->_ignoreAdminGroupChanges = NO;
                
                if (completionHandler) { completionHandler(success); }
                
            }];
        }];
        
    } else {
        
        if (completionHandler) { completionHandler(NO); }
    }
}

- (void)revokeAdminRightsWithCompletionHandler:(void(^)(BOOL success))completionHandler
{
    [self revokeAdminRightsWithReason:@"requested by user"
                    completionHandler:completionHandler
    ];
}

- (void)renewAdminRightsWithCompletionHandler:(void(^)(BOOL success))completionHandler
{
    BOOL success = NO;
    
    if ([self userHasAdminPrivileges] && [_expirationTimer isValid]) {
            
        [self scheduleExpirationTimerWithInterval:[_privilegesApp expirationInterval] isSavedTimer:NO isAutoRenew:NO];
        success = YES;
    }
    
    [self displayNotificationOfType:(success) ? MTLocalNotificationTypeRenewSuccess : MTLocalNotificationTypeError];
    
    if (completionHandler) { completionHandler(success); }
    
}

- (void)authenticateUserWithCompletionHandler:(void(^)(BOOL success, NSError *error))completionHandler
{
    if (![[_privilegesApp currentUser] useIsRestricted]) {
                
        [NSApp activateIgnoringOtherApps:YES];
        
        if ([_privilegesApp smartCardSupportEnabled]) {
            
            NSString *reasonString = [NSString localizedStringWithFormat:NSLocalizedString(@"authenticationTextPIV", nil), kMTAppName,
                                      [NSString localizedStringWithFormat:NSLocalizedString(@"authenticationText", nil), _userName]
            ];
            
            [MTIdentity authenticatePIVUserWithReason:reasonString
                                    completionHandler:^(BOOL success, NSError *error) {
                
                if (completionHandler) { completionHandler(success, error); }
            }];
            
        } else {
            
            NSString *reasonString = [NSString localizedStringWithFormat:NSLocalizedString(@"authenticationText", nil), _userName];
            
            [MTIdentity authenticateUserWithReason:reasonString
                                 requireBiometrics:[_privilegesApp biometricAuthenticationRequired]
                            biometricsFallbackType:[_privilegesApp biometricsFallbackType]
                                 completionHandler:^(BOOL success, NSError *error) {
                
                if (error && ([error code] == 130 || [error code] == 140)) {
                                                    
                    dispatch_async(dispatch_get_main_queue(), ^{
                                                
                        NSAlert *alert = [[NSAlert alloc] init];
                        [alert setMessageText:NSLocalizedString(@"biometricsErrorDialogTitle", nil)];
                        [alert setInformativeText:NSLocalizedString(@"biometricsErrorDialogMessage", nil)];
                        [alert setAlertStyle:NSAlertStyleCritical];
                        [alert runModal];
                    });
                }
                
                if (completionHandler) { completionHandler(success, error); }
            }];
        }
        
    } else {
        
        if (completionHandler) { completionHandler(NO, nil); }
    }
}

- (void)expirationWithReply:(void(^)(NSDate *expire, NSUInteger remaining))reply;
{
    NSUInteger remainingTime = 0;
    
    if (_timerExpirationDate) { remainingTime = [self privilegesTimeLeft]; }
    if (reply) { reply(_timerExpirationDate, remainingTime); }
}

- (void)isExecutableFileAtURL:(NSURL*)url reply:(void(^)(BOOL isExecutable))reply
{
    if (reply) {
        
        BOOL executable = [MTSystemInfo isExecutableFileAtURL:url];
        reply(executable);
    }
}

- (void)remainingBudgetWithReply:(void(^)(NSInteger remainingBudget))reply
{
    if (reply) {
        
        NSInteger remainingBudget = [MTAdminBudget remainingAdminBudget];
        reply(remainingBudget);
    }
}

- (void)requiredProcessRunningWithReply:(void(^)(BOOL isRunning))reply
{
    if (reply) {
        
        BOOL isRunning = [[_privilegesApp currentUser] requiredProcessIsRunning];
        reply(isRunning);
    }
}

#pragma mark -

- (void)autoRenewAdminRightsWithCompletionHandler:(void(^)(BOOL success))completionHandler
{
    BOOL success = NO;
    
    if ([self userHasAdminPrivileges] && [_expirationTimer isValid]) {
            
        [self scheduleExpirationTimerWithInterval:[_privilegesApp expirationInterval] isSavedTimer:NO isAutoRenew:YES];
        success = YES;
    }
    
    [self displayNotificationOfType:(success) ? MTLocalNotificationTypeAutoRenewSuccess : MTLocalNotificationTypeError];
    
    if (completionHandler) { completionHandler(success); }
}

- (void)revokeAdminRightsWithReason:(NSString*)reason completionHandler:(void(^)(BOOL success))completionHandler
{
    BOOL isRestricted = [[_privilegesApp currentUser] useIsRestricted];
    BOOL userEnforced = [[_privilegesApp enforcedPrivilegeType] isEqualToString:kMTEnforcedPrivilegeTypeUser];
    
    if (!isRestricted || userEnforced) {
        
        [self invalidateExpirationTimer];
        _ignoreAdminGroupChanges = YES;
        
        [_daemonConnection connectToDaemonAndExecuteCommandBlock:^{
            
            [[[self->_daemonConnection connection] remoteObjectProxyWithErrorHandler:^(NSError *error) {
                
                os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_FAULT, "SAPCorp: Failed to connect to daemon: %{public}@", error);
                self->_ignoreAdminGroupChanges = NO;
                if (completionHandler) { completionHandler(NO); }
                
            }] removeAdminRightsFromUser:self->_userName
                                  reason:reason
                       completionHandler:^(BOOL success) {
                
                self->_adminRightsExpected = !success;
                
                if (!isRestricted && !userEnforced) {
                    
                    [self displayNotificationOfType:(success) ? MTLocalNotificationTypeRevokeSuccess : MTLocalNotificationTypeError];
                }
                
                if (success) {
                                        
                    [[self->_privilegesApp currentUser] setUnexpectedPrivilegeState:NO];
                    
                    if ([self->_privilegesApp policyBannerShowAlways]) { [[self->_privilegesApp currentUser] setPolicyAccepted:NO]; }
                    
                    // post a notification to inform the Dock tile plugin
                    [self postPrivilegesChangedNotification];
                    
                    // update the status item
                    dispatch_async(dispatch_get_main_queue(), ^{ [self showStatusItem:[self->_privilegesApp showInMenuBar]]; });
                    
                    if (!isRestricted && !userEnforced) {
                        
                        // remote logging
                        if ([self->_privilegesApp remoteLoggingConfiguration]) {
                            [self remoteLoggingTaskWithReason:reason];
                        }
                        
                        // run a script or application if configured
                        if (![self->_privilegesApp runActionAfterGrantOnly]) {
                            
                            if (completionHandler && [self->_privilegesApp postChangeExecutablePath]) {
                                
                                NSMutableArray *launchArguments = [NSMutableArray arrayWithObjects:
                                                                       self->_userName,
                                                                       @"user",
                                                                       nil
                                ];
                                    
                                if ([self->_privilegesApp passReasonToExecutable]) { [launchArguments addObject:reason]; }
                                
                                [self launchExecutableAtPath:[self->_privilegesApp postChangeExecutablePath]
                                                   arguments:launchArguments
                                               usingChecksum:[self->_privilegesApp postChangeExecutableChecksum]
                                ];
                            }
                        }
                    }
                }
                
                self->_ignoreAdminGroupChanges = NO;
                
                if (completionHandler) { completionHandler(success); }
                
            }];
        }];
        
    } else {
        
        if (completionHandler) { completionHandler(NO); }
    }
}

#pragma mark - UNUserNotificationCenterDelegate

- (void)userNotificationCenter:(UNUserNotificationCenter*)center willPresentNotification:(UNNotification *)notification withCompletionHandler:(void (^)(UNNotificationPresentationOptions options))completionHandler {
    completionHandler(UNNotificationPresentationOptionList | UNNotificationPresentationOptionBanner);
}

- (void)userNotificationCenter:(UNUserNotificationCenter *)center didReceiveNotificationResponse:(UNNotificationResponse *)response withCompletionHandler:(void (^)(void))completionHandler
{
    if ([[response actionIdentifier] isEqualToString:kMTNotificationActionIdentifierRenew]) {
        
        if ([_privilegesApp authenticationRequired] && [_privilegesApp renewalFollowsAuthSetting]) {
            
            [self authenticateUserWithCompletionHandler:^(BOOL success, NSError *error) {
                
                if (success) {
                    
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [self renewAdminRightsWithCompletionHandler:nil];
                    });
                }
            }];
            
        } else {
            
            [self renewAdminRightsWithCompletionHandler:nil];
        }
    }
    
    completionHandler();
}

@end
