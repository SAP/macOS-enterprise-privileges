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
#import "MTReasonAccessoryController.h"
#import "MTLocalNotification.h"
#import "MTUpdateChecker.h"
#import "Constants.h"
#import <objc/runtime.h>

BOOL mt_canBecomeKeyView(id self, SEL _cmd) {
    return YES;
}

BOOL mt_acceptsFirstResponder(id self, SEL _cmd) {
    return YES;
}

@interface AppDelegate ()
@property (nonatomic, strong, readwrite) NSWindowController *settingsWindowController;
@property (nonatomic, strong, readwrite) MTPrivileges *privilegesApp;
@property (nonatomic, strong, readwrite) MTReasonAccessoryController *accessoryController;
@property (nonatomic, strong, readwrite) NSOperationQueue *operationQueue;
@property (nonatomic, strong, readwrite) NSAlert *alert;
@property (nonatomic, strong, readwrite) id eventMonitor;
@property (nonatomic, strong, readwrite) NSUUID *mainWindowRequestIdentifier;
@property (retain) id configurationObserver;
@property (retain) id privilegesObserver;
@property (retain) id processObserver;
@property (assign) NSUInteger minReasonLength;
@property (assign) NSUInteger maxReasonLength;
@property (assign) BOOL enableRequestButton;
@property (assign) BOOL authSuccess;
@property (assign) BOOL rebuildMainWindowAfterSheetCloses;
@property (assign) BOOL settingsWindowIsOpen;
@end

extern void CoreDockSendNotification(CFStringRef, void*);

@implementation AppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)aNotification 
{
    // load the settings controller to make sure all interface
    // elements are updated (especially those elements that belong
    // to a daemon connection) when the user accesses the settings
    // for the first time
    if (!_settingsWindowController) {
        
        NSStoryboard *storyboard = [NSStoryboard storyboardWithName:@"Main" bundle:nil];
        _settingsWindowController = [storyboard instantiateControllerWithIdentifier:@"corp.sap.Privileges.SettingsController"];
    }
            
    if ([[[NSProcessInfo processInfo] arguments] containsObject:@"--showSettings"]) {
        
        [self showSettingsWindow];
        
    } else {
        
        _privilegesApp = [[MTPrivileges alloc] init];
        
        if (!_privilegesApp) {
            
            _alert = [[NSAlert alloc] init];
            [_alert setMessageText:NSLocalizedString(@"fatalErrorDialogTitle", nil)];
            [_alert addButtonWithTitle:NSLocalizedString(@"okButton", nil)];
            [_alert setAlertStyle:NSAlertStyleCritical];
            [_alert runModal];
            [NSApp terminate:self];
            
        } else {
            
            _operationQueue = [[NSOperationQueue alloc] init];
            
            _minReasonLength = [_privilegesApp reasonMinLength];
            _maxReasonLength = [_privilegesApp reasonMaxLength];
            
            _configurationObserver = [[NSDistributedNotificationCenter defaultCenter] addObserverForName:kMTNotificationNameConfigDidChange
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
                                              kMTDefaultsAdminBudgetKey,
                                              kMTDefaultsRequiredProcessPathsKey,
                                              kMTDefaultsHideSettingsButtonKey,
                                              kMTDefaultsHideHelpButtonKey,
                                              nil
                    ];
                    
                    if (changedKey && [keysToObserve containsObject:changedKey]) {
                                
                        dispatch_async(dispatch_get_main_queue(), ^{
                            
                            if (!self->_settingsWindowIsOpen &&
                                !self->_rebuildMainWindowAfterSheetCloses) {
                                    
                                if ([[self->_alert window] sheetParent]) {
                                    
                                    self->_rebuildMainWindowAfterSheetCloses = YES;
                                    [NSApp endSheet:[self->_alert window]];
                                    
                                } else {
                                    
                                    [self showMainWindow];
                                }
                            }
                        });
                    }
                }
            }];
            
            _privilegesObserver = [[NSDistributedNotificationCenter defaultCenter] addObserverForName:kMTNotificationNamePrivilegesDidChange
                                                                                               object:nil
                                                                                                queue:nil
                                                                                           usingBlock:^(NSNotification *notification) {
                
                dispatch_async(dispatch_get_main_queue(), ^{
                    
                    if (!self->_settingsWindowIsOpen &&
                        !self->_rebuildMainWindowAfterSheetCloses) {
                            
                        if ([[self->_alert window] sheetParent]) {
                            
                            self->_rebuildMainWindowAfterSheetCloses = YES;
                            [NSApp endSheet:[self->_alert window]];
                            
                        } else {
                            
                            [self showMainWindow];
                        }
                    }
                });
            }];
            
            _processObserver = [[NSDistributedNotificationCenter defaultCenter] addObserverForName:kMTNotificationNameProcessStateDidChange
                                                                                            object:nil
                                                                                             queue:nil
                                                                                        usingBlock:^(NSNotification *notification) {
                
                dispatch_async(dispatch_get_main_queue(), ^{
                    
                    if (!self->_settingsWindowIsOpen &&
                        !self->_rebuildMainWindowAfterSheetCloses) {
                            
                        if ([[self->_alert window] sheetParent]) {
                            
                            self->_rebuildMainWindowAfterSheetCloses = YES;
                            [NSApp endSheet:[self->_alert window]];
                            
                        } else {
                            
                            [self showMainWindow];
                        }
                    }
                });
            }];
            
            [self showMainWindow];
        }
    }
}

- (void)showMainWindow
{
    if (![NSThread isMainThread]) {
        
        dispatch_async(dispatch_get_main_queue(), ^{ [self showMainWindow]; });
        return;
    }
    
    if ([[_settingsWindowController window] isVisible] || _settingsWindowIsOpen) { return; }
    
    NSUUID *requestIdentifier = [NSUUID UUID];
    _mainWindowRequestIdentifier = requestIdentifier;
    
    NSInteger expirationInterval = [_privilegesApp expirationInterval];
    
    BOOL needsBudgetRequest = ([_privilegesApp adminBudget] > 0);
    BOOL needsProcessRequest = ([[_privilegesApp requiredProcessPaths] count] > 0);
    
    if (needsBudgetRequest || needsProcessRequest) {
        
        __block NSInteger remainingBudget = 0;
        __block BOOL requiredProcessRunning = !needsProcessRequest;
        
        __block BOOL budgetReplyReceived = NO;
        __block BOOL processReplyReceived = NO;
        
        __block BOOL budgetReplySuccess = NO;
        __block BOOL processReplySuccess = NO;
        
        dispatch_group_t requestGroup = dispatch_group_create();
        
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            
            if ([self->_mainWindowRequestIdentifier isEqual:requestIdentifier]) {
            
                self->_mainWindowRequestIdentifier = nil;
                
                // we treat a remaining budget of -1 as an error
                [self buildAlertWithExpirationInterval:-1
                                  remainingAdminBudget:-1
                                requiredProcessRunning:NO
                ];
            }
        });
        
        if (needsBudgetRequest) { dispatch_group_enter(requestGroup); }
        if (needsProcessRequest) { dispatch_group_enter(requestGroup); }
        
        dispatch_group_notify(requestGroup, dispatch_get_main_queue(), ^{

            if ([self->_mainWindowRequestIdentifier isEqual:requestIdentifier]) {
                
                self->_mainWindowRequestIdentifier = nil;
                
                if (
                    (needsBudgetRequest && !budgetReplySuccess) ||
                    (needsProcessRequest && !processReplySuccess)
                    ) {
                    
                    [self buildAlertWithExpirationInterval:-1
                                      remainingAdminBudget:-1
                                    requiredProcessRunning:NO
                     ];
    
                } else {
                    
                    [self buildAlertWithExpirationInterval:(needsBudgetRequest && remainingBudget < expirationInterval) ? remainingBudget : expirationInterval
                                      remainingAdminBudget:remainingBudget
                                    requiredProcessRunning:requiredProcessRunning
                    ];
                }
            }
        });
        
        if (needsBudgetRequest) {
                        
            [[_privilegesApp currentUser] remainingAdminBudgetWithReply:^(NSInteger budget, BOOL success) {
                
                dispatch_async(dispatch_get_main_queue(), ^{
                    
                    if (!budgetReplyReceived) {
                        
                        budgetReplyReceived = YES;
                        budgetReplySuccess = success;
                        remainingBudget = budget;
                        
                        dispatch_group_leave(requestGroup);
                    }
                });
            }];
        }
        
        if (needsProcessRequest) {
                        
            [[_privilegesApp currentUser] requiredProcessIsRunningWithReply:^(BOOL isRunning, BOOL success) {
               
                dispatch_async(dispatch_get_main_queue(), ^{
                    
                    if (!processReplyReceived) {
                        
                        processReplyReceived = YES;
                        processReplySuccess = success;
                        requiredProcessRunning = isRunning;
                        
                        dispatch_group_leave(requestGroup);
                    }
                });
            }];
        }
        
    } else {
        
        _mainWindowRequestIdentifier = nil;
        
        [self buildAlertWithExpirationInterval:expirationInterval
                          remainingAdminBudget:0
                        requiredProcessRunning:YES
        ];
    }
}

- (void)buildAlertWithExpirationInterval:(NSInteger)expirationInterval
                    remainingAdminBudget:(NSInteger)remainingAdminBudget
                  requiredProcessRunning:(BOOL)requiredProcessRunning
{
    // hide all other windows (only if VoiceOver is disabled)
    if ([_privilegesApp hideOtherWindows] &&
        ![[NSWorkspace sharedWorkspace] isVoiceOverEnabled] &&
        ![[NSUserDefaults standardUserDefaults] boolForKey:kMTDefaultsUnhideOtherWindowsKey]) {
        
        [[NSUserDefaults standardUserDefaults] setBool:YES forKey:kMTDefaultsUnhideOtherWindowsKey];
        CoreDockSendNotification(CFSTR("com.apple.showdesktop.awake"), NULL);
    }
    
#pragma mark - Build dialog
    
    BOOL hasAdminRights = [[_privilegesApp currentUser] hasAdminPrivileges];
    BOOL reasonRequired = [_privilegesApp reasonRequired];
    __block BOOL renewAdminPrivileges = NO;
    
    if (_eventMonitor) {

        [NSEvent removeMonitor:_eventMonitor];
        _eventMonitor = nil;
    }
    
    _alert = [[NSAlert alloc] init];
    _accessoryController = nil;
    
    // don't run this as root
    if (getuid() == 0) {
        
        [_alert setMessageText:NSLocalizedString(@"rootDialogTitle", nil)];
        [_alert addButtonWithTitle:NSLocalizedString(@"okButton", nil)];
        [_alert setAlertStyle:NSAlertStyleCritical];
        
    }  else if ([[_privilegesApp currentUser] useIsRestricted]) {
        
        NSString *enforcedPrivileges = [_privilegesApp enforcedPrivilegeType];
        
        [_alert setMessageText:NSLocalizedString(@"restrictedDialogTitle", nil)];
        
        if ([enforcedPrivileges isEqualToString:kMTEnforcedPrivilegeTypeAdmin] ||
            [enforcedPrivileges isEqualToString:kMTEnforcedPrivilegeTypeUser]) {
            
            [_alert setInformativeText:([enforcedPrivileges isEqualToString:kMTEnforcedPrivilegeTypeAdmin]) ?
             NSLocalizedString(@"restrictedDialogMessageAdmin", nil) :
                 NSLocalizedString(@"restrictedDialogMessageUser", nil)
            ];
            
        } else {
            
            [_alert setInformativeText:NSLocalizedString(@"restrictedDialogMessage", nil)];
        }
        
        [_alert addButtonWithTitle:NSLocalizedString(@"okButton", nil)];
        [_alert setAlertStyle:NSAlertStyleCritical];
        
    } else if (remainingAdminBudget == -1) {
        
        [_alert setMessageText:NSLocalizedString(@"agentErrorDialogTitle", nil)];
        [_alert addButtonWithTitle:NSLocalizedString(@"okButton", nil)];
        [_alert setAlertStyle:NSAlertStyleCritical];
    
    }  else if ([[_privilegesApp currentUser] hasExpiredAdminBudget] && !hasAdminRights) {
                
        NSString *budgetTimeString = [MTPrivileges stringForDuration:[_privilegesApp adminBudget]
                                                           localized:YES
                                                        naturalScale:NO
        ];
        [_alert setMessageText:NSLocalizedString(@"budgetExpiredDialogTitle", nil)];
        [_alert setInformativeText:[NSString localizedStringWithFormat:NSLocalizedString(@"budgetExpiredDialogMessage", nil), budgetTimeString]];
        [_alert addButtonWithTitle:NSLocalizedString(@"okButton", nil)];
        [_alert setAlertStyle:NSAlertStyleCritical];
        
    }  else if (!requiredProcessRunning && !hasAdminRights) {
                
        [_alert setMessageText:NSLocalizedString(@"requiredProcessDialogTitle", nil)];
        [_alert setInformativeText:NSLocalizedString(@"requiredProcessDialogMessage", nil)];
        [_alert addButtonWithTitle:NSLocalizedString(@"okButton", nil)];
        [_alert setAlertStyle:NSAlertStyleCritical];
        
    } else {
                
        if (hasAdminRights) {
            
            [_alert setMessageText:NSLocalizedString(@"privilegesDialogRemoveTitle", nil)];
            [_alert setInformativeText:NSLocalizedString(@"privilegesDialogRemoveMessage", nil)];
            NSButton *removeButton = [_alert addButtonWithTitle:NSLocalizedString(@"removeButton", nil)];
            
            if ([_privilegesApp privilegeRenewalAllowed] && expirationInterval > 0 && ![[_privilegesApp currentUser] hasUnexpectedPrivilegeState] && requiredProcessRunning) {
                
                _eventMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskFlagsChanged
                                                                      handler:^NSEvent *(NSEvent *event) {
                    
                    if ([event modifierFlags] & NSEventModifierFlagOption) {
                        
                        [self->_alert setMessageText:NSLocalizedString(@"privilegesDialogRenewTitle", nil)];
                        [self->_alert setInformativeText:[NSString localizedStringWithFormat:NSLocalizedString(@"privilegesDialogRenewMessage", nil), [MTPrivileges stringForDuration:expirationInterval
                                                                                                                                                                            localized:YES
                                                                                                                                                                         naturalScale:NO
                                                                                                                                                      ]
                                                         ]
                        ];
                        [removeButton setTitle:NSLocalizedString(@"renewButton", nil)];
                        renewAdminPrivileges = YES;
                        
                    } else {
                        
                        [self->_alert setMessageText:NSLocalizedString(@"privilegesDialogRemoveTitle", nil)];
                        [self->_alert setInformativeText:NSLocalizedString(@"privilegesDialogRemoveMessage", nil)];
                        [removeButton setTitle:NSLocalizedString(@"removeButton", nil)];
                        renewAdminPrivileges = NO;
                    }
                    
                    [self->_alert layout];
                    
                    return event;
                }];
            }
            
        } else {
            
            // check for policy
            if (![[_privilegesApp currentUser] policyAccepted]) {
                
                NSStoryboard *storyboard = [NSStoryboard storyboardWithName:@"Main" bundle:nil];
                NSWindowController *policyWindowController = [storyboard instantiateControllerWithIdentifier:@"corp.sap.Privileges.PolicyController"];
                NSModalResponse response = [NSApp runModalForWindow:[policyWindowController window]];
                [[policyWindowController window] close];
                
                if (response != NSModalResponseContinue) { [NSApp terminate:self]; }
            }
            
            NSMutableString *autoRemoveText = [[NSMutableString alloc] init];
            
            if (expirationInterval > 0) {
                
                [autoRemoveText appendString:@" "];
                [autoRemoveText appendString:[NSString localizedStringWithFormat:NSLocalizedString(@"privilegesDialogRequestTimeoutMessage", nil), [MTPrivileges stringForDuration:expirationInterval
                                                                                                                                                                         localized:YES
                                                                                                                                                                      naturalScale:NO
                                                                                                                                       ]
                                             ]
                ];
                
                if (remainingAdminBudget > 0) {
                    
                    [autoRemoveText appendString:@"\n\n"];
                    [autoRemoveText appendString:[NSString localizedStringWithFormat:NSLocalizedString(@"privilegesDialogRemainingBudgetMessage", nil), [MTPrivileges stringForDuration:remainingAdminBudget
                                                                                                                                                                              localized:YES
                                                                                                                                                                           naturalScale:NO
                                                                                                                                           ]
                                                 ]
                    ];
                }
            }
            
            [_alert setMessageText:NSLocalizedString(@"privilegesDialogRequestTitle", nil)];
            NSButton *requestButton = [_alert addButtonWithTitle:NSLocalizedString(@"requestButton", nil)];
            [requestButton bind:NSEnabledBinding toObject:self withKeyPath:@"self.enableRequestButton" options:nil];
            [requestButton setHasDestructiveAction:YES];
            
            // allow Tab to land on this button even while it is disabled
            Class originalClass = object_getClass(requestButton);
            NSString *subclassName = [NSString stringWithFormat:@"%@_MT_%p", NSStringFromClass(originalClass), requestButton];
            Class subclass = NSClassFromString(subclassName);
            
            if (!subclass) {
                
                subclass = objc_allocateClassPair(
                                                  originalClass,
                                                  [subclassName UTF8String],
                                                  0
                                                  );
                
                if (subclass) {
                    
                    class_addMethod(
                                    subclass,
                                    @selector(canBecomeKeyView),
                                    (IMP)mt_canBecomeKeyView,
                                    "c@:"
                                    );
                    
                    class_addMethod(
                                    subclass,
                                    @selector(acceptsFirstResponder),
                                    (IMP)mt_acceptsFirstResponder,
                                    "c@:"
                                    );
                    
                    objc_registerClassPair(subclass);
                }
            }
            
            if (subclass) { object_setClass(requestButton, subclass); }
            
            if (reasonRequired) {
                
                // load the nib file
                _accessoryController = [[MTReasonAccessoryController alloc] initWithNibName:@"MTReasonAccessory" bundle:nil];
                
                NSView *accessoryView = [_accessoryController view];
                [[_accessoryController reasonTextField] setDelegate:self];
                [[[_accessoryController predefinedReasonsButton] menu] setDelegate:self];
                [accessoryView setFrameSize:NSMakeSize(
                                                       NSWidth([[_alert window] frame]),
                                                       NSHeight([accessoryView frame])
                                                       )
                ];
                [_alert setAccessoryView:accessoryView];
                
                if ([[_accessoryController predefinedReasonsButton] isHidden]) {
                    
                    [_alert setInformativeText:[NSLocalizedString(@"privilegesDialogRequestMessageReason", nil) stringByAppendingString:autoRemoveText]];
                    
                    self.enableRequestButton = ([[[_accessoryController reasonTextField] stringValue] length] >= _minReasonLength);
                    
                } else {
                    
                    [_alert setInformativeText:[NSLocalizedString(@"privilegesDialogRequestMessageReasonPre", nil) stringByAppendingString:autoRemoveText]];
                    
                    if ([[_accessoryController predefinedReasonsButton] selectedTag] == 1000) {
                        
                        self.enableRequestButton = ([[[_accessoryController reasonTextField] stringValue] length] >= _minReasonLength);
                        
                    } else {
                        
                        self.enableRequestButton = YES;
                    }
                }
                
            } else {
                
                [_alert setInformativeText:[NSLocalizedString(@"privilegesDialogRequestMessage", nil) stringByAppendingString:autoRemoveText]];
                self.enableRequestButton = YES;
            }
        }
        
        if (![_privilegesApp hideSettingsButton]) { [_alert addButtonWithTitle:NSLocalizedString(@"settingsButton", nil)]; }
        [_alert addButtonWithTitle:NSLocalizedString(@"cancelButton", nil)];
        [_alert setAlertStyle:NSAlertStyleInformational];
        if (![[NSWorkspace sharedWorkspace] isVoiceOverEnabled] && ![_privilegesApp hideHelpButton]) { [_alert setShowsHelp:YES]; }
        [_alert setDelegate:self];
        
        // VoiceOver
        [[_alert window] setAccessibilityLabel:kMTAppName];
        [[_alert window] setAccessibilityEnabled:YES];
        
        if ([_alert accessoryView]) {
            
            [_alert layout];
            NSRect accRectInWindow = [[_alert accessoryView] convertRect:[[_alert accessoryView] frame] toView:nil];
            [[_alert accessoryView] setFrameSize:NSMakeSize(
                                                            NSWidth([[_alert window] frame]) - NSMinX(accRectInWindow) - 20,
                                                            NSHeight([[_alert accessoryView] frame])
                                                            )
            ];
        }
    }

    // workaround for FB15426079 (https://github.com/SAP/macOS-enterprise-privileges/issues/128)
    // this was fixed by Apple in macOS 27 beta.
    [_alert layout];
    NSWindow *transparentDummyWindow = [[NSWindow alloc] initWithContentRect:[[_alert window] frame]
                                                                   styleMask:NSWindowStyleMaskBorderless
                                                                     backing:NSBackingStoreBuffered
                                                                       defer:NO
    ];
    
    // for debug builds we make sure the alpha value of the transparent
    // window is not set to zero. this allows taking screenshots.
#ifdef DEBUG
    [transparentDummyWindow setAlphaValue:.01];
#else
    [transparentDummyWindow setAlphaValue:0];
#endif
    [transparentDummyWindow setAccessibilityElement:NO];
    [transparentDummyWindow setReleasedWhenClosed:NO];
    [transparentDummyWindow center];
    
    // needed for macOS 26. Otherwise AppKit doesn't show the icon. this is because our workaround
    // creates a transparent parent window and displays our alert as a sheet.
    [_alert setIcon:[NSApp applicationIconImage]];
    
    NSAlert *alert = _alert;
    MTReasonAccessoryController *accessoryController = _accessoryController;
    
    [alert beginSheetModalForWindow:transparentDummyWindow
                  completionHandler:^(NSModalResponse returnCode) {

        // remove the event monitor
        if (self->_eventMonitor) {
            
            [NSEvent removeMonitor:self->_eventMonitor];
            self->_eventMonitor = nil;
        }
        
        [transparentDummyWindow close];
        
        // programatically closed
        if (returnCode == NSModalResponseStop || returnCode == NSModalResponseAbort) {
            
            if (self->_rebuildMainWindowAfterSheetCloses) {
                
                self->_rebuildMainWindowAfterSheetCloses = NO;
                [self showMainWindow];
            }
            
        } else {
            
            if ([alert alertStyle] == NSAlertStyleInformational) {
                
                if (returnCode == NSAlertFirstButtonReturn) {
                    
                    // remove our observers
                    [[NSDistributedNotificationCenter defaultCenter] removeObserver:self->_configurationObserver];
                    self->_configurationObserver = nil;

                    [[NSDistributedNotificationCenter defaultCenter] removeObserver:self->_privilegesObserver];
                    self->_privilegesObserver = nil;

                    [[NSDistributedNotificationCenter defaultCenter] removeObserver:self->_processObserver];
                    self->_processObserver = nil;
                    
#pragma mark - Remove admin rights
                    
                    // remove privileges if the user is admin…
                    if (hasAdminRights && !renewAdminPrivileges) {
                        
                        [[self->_privilegesApp currentUser] revokeAdminPrivilegesWithCompletionHandler:^(BOOL success) {
                            
                            dispatch_async(dispatch_get_main_queue(), ^{
                                [NSApp terminate:self];
                            });
                        }];
                        
                        // …otherwise, check if we can grant admin privileges
                    } else {
                        
#pragma mark - Authentication
                        
                        NSBlockOperation *authOperation = [[NSBlockOperation alloc] init];
                        [authOperation addExecutionBlock:^{
                            
                            if (([self->_privilegesApp authenticationRequired] && !renewAdminPrivileges) ||
                                ([self->_privilegesApp authenticationRequired] && renewAdminPrivileges && [self->_privilegesApp renewalFollowsAuthSetting])) {
                                
                                dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
                                self->_authSuccess = NO;
                                
                                dispatch_async(dispatch_get_main_queue(), ^{
                                    
                                    [[self->_privilegesApp currentUser] authenticateWithCompletionHandler:^(BOOL success, NSError *error) {
                                        
                                        self->_authSuccess = success;
                                        dispatch_semaphore_signal(semaphore);
                                    }];
                                });
                                
                                dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);
                                
                            } else {
                                
                                self->_authSuccess = YES;
                            }
                        }];
                        
#pragma mark - Grant admin rights
                        
                        NSBlockOperation *adminOperation = [[NSBlockOperation alloc] init];
                        [adminOperation addExecutionBlock:^{
                            
                            if (self->_authSuccess) {
                                
                                dispatch_async(dispatch_get_main_queue(), ^{
                                    
                                    if (renewAdminPrivileges) {
                                        
                                        [[self->_privilegesApp currentUser] renewAdminPrivilegesWithCompletionHandler:^(BOOL success) {
                                            
                                            dispatch_async(dispatch_get_main_queue(), ^{
                                                [NSApp terminate:self];
                                            });
                                        }];
                                        
                                    } else {
                                        
                                        NSString *reason = nil;
                                        
                                        if (reasonRequired) {
                                            
                                            reason = ([[accessoryController reasonTextField] isEnabled]) ?
                                            [[accessoryController reasonTextField] stringValue] :
                                            [[[accessoryController predefinedReasonsButton] selectedItem] title];
                                        }
                                        
                                        [[self->_privilegesApp currentUser] requestAdminPrivilegesWithReason:reason
                                                                                           completionHandler:^(BOOL success) {
                                            
                                            dispatch_async(dispatch_get_main_queue(), ^{
                                                [NSApp terminate:self];
                                            });
                                        }];
                                    }
                                });
                                
                            } else {
                                
                                dispatch_async(dispatch_get_main_queue(), ^{
                                    [NSApp terminate:self];
                                });
                            }
                        }];
                        
                        [adminOperation addDependency:authOperation];
                        [self->_operationQueue addOperations:[NSArray arrayWithObjects:authOperation, adminOperation, nil]
                                           waitUntilFinished:NO
                        ];
                    }
                    
                } else if (returnCode == NSAlertSecondButtonReturn &&
                           ![self->_privilegesApp hideSettingsButton]) {
                    
                    [self showSettingsWindow];
                    
                } else {
                    
                    [NSApp terminate:self];
                }
                
            } else {
                
                [NSApp terminate:self];
            }
        }
    }];
    
    // make sure the text field or popup button is selected for environments
    // where a reason is required. Otherwise make sure nothing is selected.
    if ([alert accessoryView]) {
        
        if (![[accessoryController reasonTextField] isHidden]) {
            
            dispatch_async(dispatch_get_main_queue(), ^{
                [[alert window] makeFirstResponder:[accessoryController reasonTextField]];
            });
            
        } else if (![[accessoryController predefinedReasonsButton] isHidden]) {
            
            dispatch_async(dispatch_get_main_queue(), ^{
                [[alert window] makeFirstResponder:[accessoryController predefinedReasonsButton]];
            });
        }
        
    } else {
        
        dispatch_async(dispatch_get_main_queue(), ^{
            [[alert window] makeFirstResponder:nil];
        });
    }
}

- (BOOL)alertShowHelp:(NSAlert *)alert
{
    NSURL *helpButtonURL = [_privilegesApp helpButtonURL];
    
    if (helpButtonURL) {
        
        [[NSWorkspace sharedWorkspace] openURL:helpButtonURL];
        
    } else {
        
        [self openGitHub:nil];
    }
    
    return YES;
}

- (IBAction)openGitHub:(id)sender
{
    [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:kMTGitHubURL]];
}

- (IBAction)checkForUpdates:(id)sender
{
    MTUpdateChecker *updateChecker = [[MTUpdateChecker alloc] initWithBundleIdentifier:kMTUpdateCheckerBundleIdentifier];
    [updateChecker launch];
}

- (IBAction)terminateApp:(id)sender
{
    if ([[_alert window] sheetParent]) { [NSApp endSheet:[_alert window]]; }
    [NSApp terminate:self];
}

- (void)showSettingsWindow
{
    _mainWindowRequestIdentifier = nil;
    _settingsWindowIsOpen = YES;
    
    if (![[[NSProcessInfo processInfo] arguments] containsObject:@"--showSettings"] &&
        [[NSUserDefaults standardUserDefaults] boolForKey:kMTDefaultsUnhideOtherWindowsKey]) {
        CoreDockSendNotification(CFSTR("com.apple.expose.front.awake"), NULL);
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:kMTDefaultsUnhideOtherWindowsKey];
    }
    
    //  just for sure ;-)
    if ([[_alert window] sheetParent]) { [NSApp endSheet:[_alert window]]; }
    
    [_settingsWindowController showWindow:nil];
    [[_settingsWindowController window] makeKeyAndOrderFront:nil];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(settingsWindowWillClose:)
                                                 name:NSWindowWillCloseNotification
                                               object:[_settingsWindowController window]
    ];
}

- (void)settingsWindowWillClose:(NSNotification*)notification
{
    [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:NSWindowWillCloseNotification
                                                  object:[_settingsWindowController window]
    ];
    
    dispatch_async(dispatch_get_main_queue(), ^{
        
        self->_settingsWindowIsOpen = NO;
        
        if ([[[NSProcessInfo processInfo] arguments] containsObject:@"--showSettings"]) {
            
            [NSApp terminate:self];
            
        } else {
            
            [self showMainWindow];
        }
    });
}

#pragma mark - NSTextFieldDelegate

- (void)controlTextDidChange:(NSNotification*)aNotification
{
    NSTextField *reasonTextField = [aNotification object];
    NSString *cleanedReasonString = [_privilegesApp cleanedReasonStringWithString:[reasonTextField stringValue]];

    if ([cleanedReasonString length] >= _minReasonLength) {
                
        // we limit the number of characters here
        if ([cleanedReasonString length] > _maxReasonLength) {

            cleanedReasonString = [cleanedReasonString substringWithRange:NSMakeRange(0, _maxReasonLength)];
            [reasonTextField setStringValue:cleanedReasonString];
        }
        
        self.enableRequestButton = [_privilegesApp checkReasonString:cleanedReasonString];
        
    } else {
        
        self.enableRequestButton = NO;
    }
}

#pragma mark - NSMenuDelegate

- (void)menuDidClose:(NSMenu *)menu
{
    if ([[_accessoryController predefinedReasonsButton] selectedTag] == 1000) {
        
        self.enableRequestButton = ([[[_accessoryController reasonTextField] stringValue] length] >= _minReasonLength);
        
    } else {
        
        self.enableRequestButton = YES;
    }
}

#pragma mark - NSMenuItemValidation

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem
{
    BOOL enable = YES;
    
    if ([menuItem tag] == 1000) {
        
        enable = !([[NSUserDefaults standardUserDefaults] objectIsForcedForKey:kMTDefaultsUpdateCheckDisabledKey] &&
                   [[NSUserDefaults standardUserDefaults] boolForKey:kMTDefaultsUpdateCheckDisabledKey]);
        
        // if update checking has not been disabled, we check if the Patcher app is installed
        if (enable) {
            
            MTUpdateChecker *updateChecker = [[MTUpdateChecker alloc] initWithBundleIdentifier:kMTUpdateCheckerBundleIdentifier];
            enable = [updateChecker isAvailable];
        }
        
        [menuItem setHidden:!enable];
    }
    
    return enable;
}

#pragma mark -

- (void)applicationWillResignActive:(NSNotification *)notification
{
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kMTDefaultsUnhideOtherWindowsKey];
}

- (void)applicationWillTerminate:(NSNotification *)aNotification
{
    if (_configurationObserver) {
        [[NSDistributedNotificationCenter defaultCenter] removeObserver:_configurationObserver];
        _configurationObserver = nil;
    }
    
    if (_privilegesObserver) {
        [[NSDistributedNotificationCenter defaultCenter] removeObserver:_privilegesObserver];
        _privilegesObserver = nil;
    }
    
    if (_processObserver) {
        [[NSDistributedNotificationCenter defaultCenter] removeObserver:_processObserver];
        _processObserver = nil;
    }
    
    // unhide the other applications if needed
    if ([[NSUserDefaults standardUserDefaults] boolForKey:kMTDefaultsUnhideOtherWindowsKey]) {
        CoreDockSendNotification(CFSTR("com.apple.expose.front.awake"), NULL);
    }
        
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kMTDefaultsUnhideOtherWindowsKey];
}

- (BOOL)applicationSupportsSecureRestorableState:(NSApplication *)app 
{
    return YES;
}

@end
