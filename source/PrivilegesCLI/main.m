/*
    main.m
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

#import <Foundation/Foundation.h>
#import "MTPrivileges.h"
#import "MTProcessInfo.h"
#import "MTSystemExtension.h"
#import "MTHelperConnection.h"
#import "Constants.h"
#import <OSLog/OSLog.h>
#import <errno.h>
#import <stdlib.h>
#import <string.h>

@interface Main : NSObject
@property (nonatomic, strong, readwrite) MTSystemExtension *systemExtension;
@property (nonatomic, strong, readwrite) MTHelperConnection *helperConnection;
@property (atomic, assign) BOOL shouldTerminate;
@end

#define ANSI_RESET      "\033[0m"
#define ANSI_BOLD       "\033[1m"
#define ANSI_UNDERLINE  "\033[4m"

@implementation Main

- (int)run
{
    __block int exitCode = 0;
    _shouldTerminate = YES;
    
    MTProcessInfo *appArguments = [[MTProcessInfo alloc] init];
    BOOL rootAllowed = ([appArguments systemExtension] || [appArguments showVersion]);
    
    // don't run this as root
    if (getuid() != 0 || rootAllowed) {
        
#pragma mark - Argument "--extension"
                
        if ([appArguments systemExtension]) {
            
            if (@available(macOS 13.0, *)) {
                
                NSUserDefaults *userDefaults = [[NSUserDefaults alloc] initWithSuiteName:kMTAppBundleIdentifier];
                MTExtensionRequestType requestType = [appArguments extensionRequestType];
                
                if (requestType != MTExtensionRequestTypeInvalid) {
                    
                    BOOL skipExecution = NO;
                    BOOL extensionIsManaged = [userDefaults objectIsForcedForKey:kMTDefaultsEnableSystemExtensionKey];
                    BOOL enableExtension = ([userDefaults objectIsForcedForKey:kMTDefaultsEnableSystemExtensionKey] && [userDefaults boolForKey:kMTDefaultsEnableSystemExtensionKey]);
                    
                    // if we were called with the "managed" argument, we check
                    // if the setting is managed and adjust the type accordingly
                    if (requestType == MTExtensionRequestTypeManaged) {
                        
                        if (extensionIsManaged) {
                            
                            requestType = (enableExtension) ? MTExtensionRequestTypeEnable : MTExtensionRequestTypeDisable;
                            
                        } else {
                            
                            [self writeConsole:@"System extension is not managed"];
                            skipExecution = YES;
                        }
                        
                    } else if (extensionIsManaged) {
                        
                        if ((requestType == MTExtensionRequestTypeEnable && !enableExtension) ||
                            (requestType == MTExtensionRequestTypeDisable && enableExtension)) {
                            
                            [self writeConsole:[NSString stringWithFormat:@"System extension is managed and cannot be %@", (requestType == MTExtensionRequestTypeEnable) ? kMTExtensionStatusEnabled : kMTExtensionStatusDisabled]];
                            
                            exitCode = 7;
                            skipExecution = YES;
                        }
                    }
                    
                    if (!skipExecution) {
                        
                        _shouldTerminate = NO;
                        
                        // get the current status of the extension
                        _systemExtension = [[MTSystemExtension alloc] init];
                        [_systemExtension statusWithReply:^(NSString *extensionStatus) {
                                
                            if (requestType == MTExtensionRequestTypeStatus) {
                                
                                NSString *statusText = [NSString stringWithFormat:@"System extension is %@", extensionStatus];
                                
                                if (extensionIsManaged) {
                                    
                                    if ((enableExtension && [extensionStatus isEqualToString:kMTExtensionStatusEnabled]) ||
                                        (!enableExtension && [extensionStatus isEqualToString:kMTExtensionStatusDisabled])) {
                                        
                                        statusText = [statusText stringByAppendingString:@" (managed)"];
                                        
                                    } else {
                                        
                                        statusText = [statusText stringByAppendingFormat:@" (managed, expected: %@)", (enableExtension) ? kMTExtensionStatusEnabled : kMTExtensionStatusDisabled];
                                    }
                                }
                                
                                [self writeConsole:statusText];
                                dispatch_async(dispatch_get_main_queue(), ^{ self->_shouldTerminate = YES; });
                                
                            } else if ((requestType == MTExtensionRequestTypeEnable && [extensionStatus isEqualToString:kMTExtensionStatusEnabled]) ||
                                       (requestType == MTExtensionRequestTypeDisable && [extensionStatus isEqualToString:kMTExtensionStatusDisabled])) {
                                
                                [self writeConsole:[NSString stringWithFormat:@"System extension is already %@", extensionStatus]];
                                dispatch_async(dispatch_get_main_queue(), ^{ self->_shouldTerminate = YES; });
                                
                            } else {
                                
                                switch (requestType) {
                                        
                                    case MTExtensionRequestTypeEnable: {
                                                                                
                                        [self->_systemExtension enableWithCompletionHandler:^(BOOL success, NSError *error) {
                                            
                                            if (success) {
                                                
                                                [self writeConsole:@"System extension enabled"];
                                                                                                        
                                                [self->_systemExtension statusWithReply:^(NSString *status) {
                                                    
                                                    if ([status rangeOfString:@"waiting"].location != NSNotFound) {
                                                        [self writeConsole:@"\nPlease grant the Privileges system extension\nfull disk access, otherwise it will not work."];
                                                    }
                                                    
                                                    dispatch_async(dispatch_get_main_queue(), ^{ self->_shouldTerminate = YES; });
                                                }];
                                                
                                            } else {
                                                
                                                [self writeConsole:[NSString stringWithFormat:@"Failed to enable system extension: %@", error]];
                                                exitCode = 6;
                                                
                                                dispatch_async(dispatch_get_main_queue(), ^{ self->_shouldTerminate = YES; });
                                            }
                                        }];
                                        
                                        break;
                                    }
                                        
                                    case MTExtensionRequestTypeDisable: {
                                                                                    
                                        [self->_systemExtension disableWithCompletionHandler:^(BOOL success, NSError *error) {
                                            
                                            if (success) {
                                                
                                                [self writeConsole:@"System extension disabled"];
                                                
                                            } else {
                                                
                                                [self writeConsole:[NSString stringWithFormat:@"Failed to disable system extension: %@", error]];
                                                exitCode = 6;
                                            }
                                            
                                            dispatch_async(dispatch_get_main_queue(), ^{ self->_shouldTerminate = YES; });
                                        }];
                                        
                                        break;
                                    }
                                        
                                    case MTExtensionRequestTypeSuspend: {
                                                                                    
                                        [self->_systemExtension suspendWithCompletionHandler:^(BOOL success, NSError *error) {
                                            
                                            if (!success) {
                                                
                                                [self writeConsole:@"Invalid argument!"];
                                                exitCode = 5;
                                            }
                                            
                                            dispatch_async(dispatch_get_main_queue(), ^{ self->_shouldTerminate = YES; });
                                        }];
                                        
                                        break;
                                    }
                                        
                                    default:
                                                                                    
                                        [self writeConsole:@"Invalid argument!"];
                                        exitCode = 5;
                                        
                                        dispatch_async(dispatch_get_main_queue(), ^{ self->_shouldTerminate = YES; });
                                }
                            }
                        }];
                    }
                    
                } else {
                    
                    [self writeConsole:@"Invalid argument!"];
                    exitCode = 5;
                }
                
            } else {
                
                [self printUsage];
            }
            
#pragma mark - Argument "--status"
            
        } else if ([appArguments showStatus]) {
            
            MTPrivileges *privilegesApp = [[MTPrivileges alloc] init];

            if (!privilegesApp) {
                        
                [self writeConsole:@"Failed to get current console user. Unable to continue"];
                exitCode = 5;
                                    
            } else {
                
                if ([[privilegesApp currentUser] hasAdminPrivileges]) {
                    
                    [self writeConsole:[NSString stringWithFormat:@"User %@ has administrator privileges", [[privilegesApp currentUser] userName]]];
                    
                    if ([privilegesApp expirationInterval] > 0) {
                        
                        dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
                        
                        [[privilegesApp currentUser] privilegesExpirationWithReply:^(NSDate *expire, NSUInteger remaining) {
                            
                            if (remaining > 0) {
                                
                                [self writeConsole:[NSString stringWithFormat:@"Administrator privileges expire in %@", [MTPrivileges stringForDuration:remaining
                                                                                                                                              localized:NO
                                                                                                                                           naturalScale:NO
                                                                                                                        ]
                                                   ]
                                ];
                            }
                            
                            dispatch_semaphore_signal(semaphore);
                        }];
                        
                        dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);
                    }
                    
                } else {
                    
                    [self writeConsole:[NSString stringWithFormat:@"User %@ has standard user privileges", [[privilegesApp currentUser] userName]]];
                }
                
                NSUInteger adminBudget = [privilegesApp adminBudget];
                
                if (adminBudget > 0) {

                    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
                    
                    [[privilegesApp currentUser] remainingAdminBudgetWithReply:^(NSInteger remainingBudget, BOOL success) {
                        
                        NSString *budgetTimeString = [MTPrivileges stringForDuration:adminBudget
                                                                           localized:NO
                                                                        naturalScale:NO
                        ];
                        
                        if (remainingBudget > 0) {
                            
                            NSString *remainingTimeString = [MTPrivileges stringForDuration:remainingBudget
                                                                                  localized:NO
                                                                               naturalScale:NO
                            ];
                            
                            [self writeConsole:[NSString stringWithFormat:@"The user's daily admin budget is %@, with %@ remaining", budgetTimeString, remainingTimeString]];
                            
                        } else {
                            
                            [self writeConsole:[NSString stringWithFormat:@"The user's daily admin budget of %@ has been used up", budgetTimeString]];
                        }
                        
                        dispatch_semaphore_signal(semaphore);
                    }];
                    
                    dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);
                }
            }

#pragma mark - Argument "--version"
        
        } else if ([appArguments showVersion]) {
            
            NSString *versionString = @"unknown version";
            NSURL *launchURL = [appArguments launchURL];
            
            if (launchURL) {
                
                NSDictionary *infoDict = CFBridgingRelease(CFBundleCopyInfoDictionaryForURL((CFURLRef)launchURL));
                NSString *appVersion = [infoDict objectForKey:@"CFBundleShortVersionString"];
                NSString *appBuild = [infoDict objectForKey:@"CFBundleVersion"];
                
                if (appVersion && appBuild) {
                    
                    versionString = [NSString stringWithFormat:@"%@ (%@)", appVersion, appBuild];
                }
            }
            
            [self writeConsole:[NSString stringWithFormat:@"PrivilegesCLI %@", versionString]];

#pragma mark - Argument "--history"
        
        } else if ([appArguments showHistory]) {
            
            _helperConnection = [[MTHelperConnection alloc] init];
            _shouldTerminate = NO;
            
            [_helperConnection connectToHelperAndExecuteCommandBlock:^{
                
                [[[self->_helperConnection connection] remoteObjectProxyWithErrorHandler:^(NSError *error) {
                    
                    os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_FAULT, "SAPCorp: Failed to connect to helper: %{public}@", error);
                    [self writeConsole:[NSString stringWithFormat:@"Failed to access log entries: %@", error]];
                    exitCode = 8;
                    self->_shouldTerminate = YES;
                    
                }] logEntriesWithStartDate:[appArguments historyStartDate]
                                   endDate:[appArguments historyEndDate]
                                     reply:^(NSArray<OSLogEntry*> *entries) {
                    
                    BOOL jsonOutput = [appArguments historyFormatJSON];
                    NSArray *relevantEntries = nil;
                    
                    if ([appArguments historyOnlyShowsPrivilegeChanges]) {
                        
                        if (jsonOutput) {
                            
                            NSPredicate *predicate = [NSPredicate predicateWithFormat:@"composedMessage CONTAINS %@", @"\"event_type\":\"ADMIN_"];
                            relevantEntries = [entries filteredArrayUsingPredicate:predicate];
                            
                        } else {
                            
                            NSPredicate *predicate = [NSPredicate predicateWithFormat:@"process == %@", @"PrivilegesDaemon"];
                            relevantEntries = [entries filteredArrayUsingPredicate:predicate];
                        }
                        
                    } else {
                        
                        relevantEntries = [entries copy];
                    }
                
                    for (OSLogEntry *entry in relevantEntries) {
                        
                        // make sure we ignore signpost entries
                        if ([entry isKindOfClass:[OSLogEntryLog class]]) {
                            
                            OSLogEntryLog *logEntry = (OSLogEntryLog*)entry;
                            NSString *composedMessage = [logEntry composedMessage];
                            BOOL isTextLine = [composedMessage hasPrefix:@"SAPCorp:"];
                            
                            if (jsonOutput) {
                                
                                if (!isTextLine) {
                                    
                                    // check for valid json
                                    id json = [NSJSONSerialization JSONObjectWithData:[composedMessage dataUsingEncoding:NSUTF8StringEncoding]
                                                                              options:0
                                                                                error:nil
                                    ];
                                    
                                    if (json) { [self writeConsole:composedMessage]; }
                                }
                                
                            } else if (isTextLine) {
                                                                
                                // timestamp
                                NSDateFormatter *dateFormatter = [[NSDateFormatter alloc] init];
                                [dateFormatter setLocale:[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]];
                                [dateFormatter setDateFormat:@"yyyy-MM-dd'T'HH:mm:ssZZZZZ"];
                                [dateFormatter setTimeZone:[NSTimeZone timeZoneForSecondsFromGMT:0]];
                                    
                                NSString *historyString = [NSString stringWithFormat:@"%@   %@   %@",
                                                           [dateFormatter stringFromDate:[logEntry date]],
                                                           [logEntry process],
                                                           composedMessage
                                ];
                                [self writeConsole:historyString];
                            }
                        }
                    }
                    
                    dispatch_async(dispatch_get_main_queue(), ^{ self->_shouldTerminate = YES; });
                }];
            }];
                        
#pragma mark - Argument "--add" or "--remove"
    
        } else if ([appArguments requestPrivileges] || [appArguments revertPrivileges]) {
            
            MTPrivileges *privilegesApp = [[MTPrivileges alloc] init];

            if (!privilegesApp) {
                
                [self writeConsole:@"Failed to get current console user. Unable to continue."];
                exitCode = 5;
                            
            } else {
            
                if ([[privilegesApp currentUser] useIsRestricted]) {
                    
                    [self writeConsole:@"You cannot use this application to change your privileges because your administrator has restricted the use of this application."];
                    
                    if ([[privilegesApp enforcedPrivilegeType] isEqualToString:kMTEnforcedPrivilegeTypeAdmin]) {
                        [self writeConsole:[NSString stringWithFormat:@"Administrator privileges have been assigned by your administrator."]];
                    } else if ([[privilegesApp enforcedPrivilegeType] isEqualToString:kMTEnforcedPrivilegeTypeUser]) {
                        [self writeConsole:[NSString stringWithFormat:@"Standard user privileges have been assigned by your administrator."]];
                    }
                    
                } else if ([appArguments requestPrivileges] && [[privilegesApp currentUser] hasExpiredAdminBudget]) {
                    
                    [self writeConsole:@"Administrator privileges cannot be granted because your admin budget has been used up. Please try again tomorrow."];
                    
                } else if ([appArguments requestPrivileges] && ![[privilegesApp currentUser] requiredProcessIsRunning]) {
                    
                    NSArray *processPaths = [privilegesApp requiredProcessPaths];
                    
                    if ([processPaths count] == 1) {
                        [self writeConsole:[NSString stringWithFormat:@"Administrator privileges cannot be granted because your administrator requires the following\nprocess to be running:\n\n%@\n", [[privilegesApp requiredProcessPaths] componentsJoinedByString:@"\n"]]];
                    } else {
                        [self writeConsole:[NSString stringWithFormat:@"Administrator privileges cannot be granted because your administrator requires at least one of the\nfollowing processes to be running:\n\n%@\n", [[privilegesApp requiredProcessPaths] componentsJoinedByString:@"\n"]]];
                    }
                    
                } else {
                    
                    BOOL hasAdminPrivileges = [[privilegesApp currentUser] hasAdminPrivileges];
                    BOOL requestAdminPrivileges = [appArguments requestPrivileges];
                    BOOL renewAdminPrivileges = (requestAdminPrivileges && hasAdminPrivileges && [privilegesApp privilegeRenewalAllowed] && [privilegesApp expirationInterval] > 0);
                    
                    if (requestAdminPrivileges == hasAdminPrivileges && !renewAdminPrivileges) {
                        
                        [self writeConsole:[NSString stringWithFormat:@"User %@ already has the requested privileges. Nothing to do.", [[privilegesApp currentUser] userName]]];
                        
                    } else {
                        
                        dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
                        
                        if (requestAdminPrivileges) {
                            
                            if (![[privilegesApp currentUser] policyAccepted]) {
                                
                                [self writeConsole:@"Before using this application to request administrator privileges,\nyour administrator requires you to accept the usage policy. To do so,\nplease run the Privileges application and accept the policy.\n"];
                                return 8;
                            }
                            
#pragma mark - Reason
                            NSString *privilegesReason = nil;
                            
                            if ([privilegesApp reasonRequired] && !renewAdminPrivileges) {
                                
                                NSInteger minReasonLength = [privilegesApp reasonMinLength];
                                NSInteger maxReasonLength = [privilegesApp reasonMaxLength];
                                NSArray *predefinedReasons = [privilegesApp predefinedReasons];
                                BOOL predefinedOnly = [privilegesApp useStrictPredefinedReasons];
                                NSString *reasonText = [appArguments requestReason];
                                
                                NSMutableArray *finalReasons = [[NSMutableArray alloc] init];
                                NSString *languageCode = [[NSLocale currentLocale] languageCode];
                                                                                                            
                                for (id reasonObject in predefinedReasons) {
                                    
                                    if ([reasonObject isKindOfClass:[NSDictionary class]]) {
                                        
                                        NSDictionary *aReason = (NSDictionary*)reasonObject;
                                        id localizedReasonObject = [aReason objectForKey:languageCode];
                                        
                                        if (!localizedReasonObject) { localizedReasonObject = [aReason objectForKey:@"default"]; }
                                        if (!localizedReasonObject) { localizedReasonObject = [aReason objectForKey:@"en"]; }
                                        
                                        if ([localizedReasonObject isKindOfClass:[NSString class]] &&
                                            [(NSString*)localizedReasonObject length] > 0) {
                                            
                                            [finalReasons addObject:(NSString*)localizedReasonObject];
                                        }
                                    }
                                }
                                
                                if (predefinedOnly && [finalReasons count] == 0) {
                                        
                                    os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_ERROR, "SAPCorp: No valid predefined reasons are configured");
                                }
                                
                                BOOL shouldSelectPredefinedReason = ([finalReasons count] > 0 && (predefinedOnly || [reasonText length] == 0));
                                        
                                if (shouldSelectPredefinedReason) {
                                    
                                    printf("\n");
                                    
                                    for (NSUInteger i = 0; i < [finalReasons count]; i++) {
                                        
                                        NSString *localizedReasonString = finalReasons[i];
                                        printf("%lu: %s\n", (unsigned long)(i + 1), [localizedReasonString UTF8String]);
                                    }
                                    
                                    NSUInteger otherSelection = 0;
                                    
                                    if (!predefinedOnly) {
                                        
                                        otherSelection = [finalReasons count] + 1;
                                        printf("%lu: Other…\n", (unsigned long)otherSelection);
                                    }
                                    
                                    char input[32];
                                    NSInteger selectedReasonIndex = NSNotFound;
                                    BOOL selectedOtherReason = NO;
                                    
                                    while (selectedReasonIndex == NSNotFound && !selectedOtherReason) {
                                        
                                        printf("\nPlease select the reason you need to be elevated to administer this computer: ");
                                        
                                        if (fgets(input, sizeof(input), stdin) != NULL) {
                                            
                                            char *newline = strchr(input, '\n');
                                            
                                            if (newline == NULL && !feof(stdin)) {
                                                
                                                int character = 0;
                                                
                                                while ((character = getchar()) != '\n' && character != EOF) {}
                                                
                                                [self writeConsole:@"Invalid selection!"];
                                                continue;
                                            }
                                            
                                            if (newline) { *newline = '\0'; }
                                            
                                            char *endptr = NULL;
                                            errno = 0;
                                            long selection = strtol(input, &endptr, 10);
                                            NSUInteger maximumSelection = [finalReasons count] + ((predefinedOnly) ? 0 : 1);
                                            
                                            if (errno == ERANGE ||
                                                endptr == input ||
                                                *endptr != '\0' ||
                                                selection < 1 ||
                                                selection > (long)maximumSelection) {
                                                
                                                [self writeConsole:@"Invalid selection!"];
                                                continue;
                                            }
                                            
                                            if (!predefinedOnly && selection == (long)otherSelection) {
                                                
                                                selectedOtherReason = YES;
                                                
                                            } else {
                                                
                                                selectedReasonIndex = selection - 1;
                                            }
                                            
                                        } else {
                                            
                                            [self writeConsole:@"No reason selection was provided."];
                                            exitCode = 4;
                                            break;
                                        }
                                    }
                                    
                                    if (exitCode == 0 && selectedReasonIndex != NSNotFound) {
                                        
                                        privilegesReason = [finalReasons objectAtIndex:selectedReasonIndex];
                                        printf("\n");
                                    }
                                }
                                
                                if (exitCode == 0 && !privilegesReason && [reasonText length] > 0) {
                                        
                                    reasonText = [privilegesApp cleanedReasonStringWithString:reasonText];
                                    
                                    if ([reasonText length] > maxReasonLength) {
                                        
                                        reasonText = [reasonText substringToIndex:maxReasonLength];
                                        [self writeConsole:@"The provided reason exceeds the maximum allowed length and will be truncated."];
                                    }
                                    
                                    if ([privilegesApp checkReasonString:reasonText]) {
                                        
                                        privilegesReason = reasonText;
                                        
                                    } else {
                                        
                                        [self writeConsole:@"The provided reason does not match the requirements!"];
                                        exitCode = 4;
                                    }
                                }
                                    
                                if (exitCode == 0 && !privilegesReason) {
                                    
                                    while (!privilegesReason) {
                                        
                                        NSMutableData *inputData = [[NSMutableData alloc] init];
                                        char buffer[1024];
                                        
                                        printf("Please enter the reason you need administrator privileges (%ld-%ld characters): ", (long)minReasonLength, (long)maxReasonLength);
                                        
                                        while (fgets(buffer, sizeof(buffer), stdin) != NULL) {
                                                
                                            [inputData appendBytes:buffer length:strlen(buffer)];
                                            if (strchr(buffer, '\n') != NULL) { break; }
                                        }
                                        
                                        if ([inputData length] == 0) {
                                            
                                            [self writeConsole:@"The provided reason does not match the requirements!"];
                                            exitCode = 4;
                                            break;
                                        }
                                        
                                        NSString *inputReason = [[NSString alloc] initWithData:inputData
                                                                                      encoding:NSUTF8StringEncoding
                                        ];
                                        
                                        if (!inputReason) {
                                            
                                            [self writeConsole:@"The provided reason does not match the requirements!"];
                                            continue;
                                        }
                                        
                                        inputReason = [inputReason stringByTrimmingCharactersInSet:[NSCharacterSet newlineCharacterSet]];
                                        reasonText = [privilegesApp cleanedReasonStringWithString:inputReason];
                                        
                                        if ([reasonText length] > maxReasonLength) {
                                            
                                            reasonText = [reasonText substringToIndex:maxReasonLength];
                                            [self writeConsole:@"The provided reason exceeds the maximum allowed length and will be truncated."];
                                        }
                                        
                                        if (reasonText != nil && [privilegesApp checkReasonString:reasonText]) {
                                            
                                            privilegesReason = reasonText;
                                            printf("\n");
                                            
                                        } else {
                                            
                                            [self writeConsole:@"The provided reason does not match the requirements!"];
                                        }
                                    }
                                }
                            }
                            
#pragma mark - Authentication
                            
                            if (([privilegesApp authenticationRequired] && !renewAdminPrivileges) ||
                                ([privilegesApp authenticationRequired] && renewAdminPrivileges && [privilegesApp renewalFollowsAuthSetting])) {
                                
                                __block BOOL authSuccess = NO;
                                __block BOOL biometricsRequired = NO;
                                
                                if ([privilegesApp biometricAuthenticationRequired] && ![privilegesApp allowCLIBiometricAuthentication]) {
                                    
                                    [self writeConsole:@"Biometric authentication is required but has not been enabled for PrivilegesCLI."];
                                    exitCode = 1;
                                    
                                } else {
                                    
                                    int i = 3;
                                    
                                    while (i > 0 && !authSuccess && !biometricsRequired) {
                                        
                                        if ([privilegesApp allowCLIBiometricAuthentication]) {
                                            
                                            [[privilegesApp currentUser] authenticateWithCompletionHandler:^(BOOL success, NSError *error) {
                                                
                                                authSuccess = success;
                                                biometricsRequired = (error && ([error code] == 130 || [error code] == 140));
                                                dispatch_semaphore_signal(semaphore);
                                            }];
                                            
                                            dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);
                                        }
                                        
                                        if (!authSuccess) {
                                            
                                            i--;
                                            
                                            if (![privilegesApp biometricAuthenticationRequired]) {
                                                
                                                char *password = getpass("Please enter your account password: ");
                                                NSString *userPassword = [NSString stringWithUTF8String:password];
                                                
                                                if ([userPassword length] > 0 && [MTIdentity verifyPassword:userPassword
                                                                                                    forUser:[[privilegesApp currentUser] userName]
                                                                                                      error:nil]) {
                                                    
                                                    authSuccess = YES;
                                                    
                                                } else if (i > 0) {
                                                    
                                                    [self writeConsole:@"Sorry, try again"];
                                                }
                                            }
                                        }
                                    }
                                    
                                    if (!authSuccess) {
                                        
                                        if (biometricsRequired) {
                                            [self writeConsole:@"Biometric authentication required!"];
                                        } else {
                                            [self writeConsole:@"3 incorrect password attempts"];
                                        }
                                        
                                        exitCode = 1;
                                    }
                                }
                            }
                            
                            if (exitCode == 0) {
                                
                                if (renewAdminPrivileges) {
                                    
                                    [[privilegesApp currentUser] renewAdminPrivilegesWithCompletionHandler:^(BOOL success) {
                                        
                                        if (success) {
                                            
                                            [self writeConsole:[NSString stringWithFormat:@"Administrator privileges have been renewed and will expire in %@.", [MTPrivileges stringForDuration:[privilegesApp expirationInterval]
                                                                                                                                                                                     localized:NO
                                                                                                                                                                                  naturalScale:NO
                                                                                                                                                               ]
                                                               ]
                                            ];
                                            
                                        } else {
                                            
                                            [self writeConsole:[NSString stringWithFormat:@"Failed to renew privileges for user %@", [[privilegesApp currentUser] userName]]];
                                            exitCode = 2;
                                        }
                                        
                                        dispatch_semaphore_signal(semaphore);
                                    }];
                                    
                                } else {
                                    
                                    [[privilegesApp currentUser] requestAdminPrivilegesWithReason:privilegesReason
                                                                                completionHandler:^(BOOL success) {
                                        
                                        if (success) {
                                            
                                            [self writeConsole:[NSString stringWithFormat:@"User %@ now has administrator privileges", [[privilegesApp currentUser] userName]]];
                                            
                                            if ([privilegesApp expirationInterval] > 0) {
                                                
                                                [self writeConsole:[NSString stringWithFormat:@"Administrator privileges expire in %@", [MTPrivileges stringForDuration:[privilegesApp expirationInterval]
                                                                                                                                                              localized:NO
                                                                                                                                                           naturalScale:NO
                                                                                                                                        ]
                                                                   ]
                                                ];
                                            }
                                            
                                        } else {
                                            
                                            [self writeConsole:[NSString stringWithFormat:@"Failed to change privileges for user %@", [[privilegesApp currentUser] userName]]];
                                            exitCode = 2;
                                        }
                                        
                                        dispatch_semaphore_signal(semaphore);
                                    }];
                                }
                                
                                dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);
                            }
                            
                        } else {
                            
                            [[privilegesApp currentUser] revokeAdminPrivilegesWithCompletionHandler:^(BOOL success) {
                                
                                if (success) {
                                    [self writeConsole:[NSString stringWithFormat:@"User %@ now has standard user privileges", [[privilegesApp currentUser] userName]]];
                                } else {
                                    [self writeConsole:[NSString stringWithFormat:@"Failed to change privileges for user %@", [[privilegesApp currentUser] userName]]];
                                    exitCode = 2;
                                }
                                
                                dispatch_semaphore_signal(semaphore);
                            }];
                            
                            dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);
                        }
                    }
                }
            }
            
#pragma mark - Other or no argument
            
        } else {
            
            // display usage info and exit
            [self printUsage];
        }
        
    } else {
        
        [self writeConsole:@"You cannot run this application as root!"];
        exitCode = 3;
    }
        
    // run until _shouldTerminate is true
    while (!_shouldTerminate && [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate distantFuture]]);
    
    return exitCode;
}

- (void)writeConsole:(NSString*)consoleMessage
{
    fprintf(stderr, "%s\n", [consoleMessage UTF8String]);
}

- (void)printUsage
{
    fprintf(stderr, "\nUsage: PrivilegesCLI <arg>\n\n");
    fprintf(stderr, "  " ANSI_BOLD "-a, --add" ANSI_RESET " [" ANSI_BOLD "-n, --reason" ANSI_RESET " " ANSI_UNDERLINE "text" ANSI_RESET "]\n\n");
    fprintf(stderr, "           Adds the current user to the admin group.\n\n");
    fprintf(stderr, "           " ANSI_BOLD "-n, --reason" ANSI_RESET " " ANSI_UNDERLINE "text" ANSI_RESET "\n");
    fprintf(stderr, "                            The reason for requesting administrator privileges. If\n");
    fprintf(stderr, "                            a reason is required but not specified, the tool will\n");
    fprintf(stderr, "                            prompt for a reason.\n\n");
    fprintf(stderr, "  " ANSI_BOLD "-r" ANSI_RESET ", " ANSI_BOLD "--remove" ANSI_RESET "\n\n");
    fprintf(stderr, "           Removes the current user from the admin group.\n\n");
    fprintf(stderr, "  " ANSI_BOLD "-s, --status" ANSI_RESET "\n\n");
    fprintf(stderr, "           Shows the current user's privileges.\n\n");
    
    if (@available(macOS 13.0, *)) {
        
        fprintf(stderr, "  " ANSI_BOLD "-e, --extension" ANSI_RESET " " ANSI_UNDERLINE "on" ANSI_RESET " | " ANSI_UNDERLINE "off" ANSI_RESET " | " ANSI_UNDERLINE "status" ANSI_RESET "\n\n");
        fprintf(stderr, "           Manages the Privileges system extension. Once enabled,\n");
        fprintf(stderr, "           it prevents Privileges from being renamed, copied, or\n");
        fprintf(stderr, "           or deleted. It also prevents the unloading of the\n");
        fprintf(stderr, "           Privileges launchd plists.\n\n");
        fprintf(stderr, "           " ANSI_UNDERLINE "on" ANSI_RESET " | " ANSI_UNDERLINE "off" ANSI_RESET "         Enables or disables the system extension.\n\n");
        fprintf(stderr, "           " ANSI_UNDERLINE "status" ANSI_RESET "           Shows the current status of the system extension.\n\n");
    }
    
    fprintf(stderr, "  " ANSI_BOLD "-h, --history" ANSI_RESET " [" ANSI_BOLD "-l, --last" ANSI_RESET " " ANSI_UNDERLINE "num" ANSI_RESET "[m|h|d]] [" ANSI_BOLD "-T, --today" ANSI_RESET "] [" ANSI_BOLD "-Y, --yesterday" ANSI_RESET "]\n");
    fprintf(stderr, "                [" ANSI_BOLD "-p, --privilege-changes-only" ANSI_RESET "] [" ANSI_BOLD "-j, --json" ANSI_RESET "]\n\n");
    fprintf(stderr, "           Displays audit-relevant events. If no time is specified, all available\n");
    fprintf(stderr, "           log entries are displayed.\n\n");
    fprintf(stderr, "           " ANSI_BOLD "-l, --last" ANSI_RESET " " ANSI_UNDERLINE "num" ANSI_RESET "[m|h|d]\n");
    fprintf(stderr, "                            Shows events that have occurred between the specified\n");
    fprintf(stderr, "                            time and the present. Time may be specified in minutes,\n");
    fprintf(stderr, "                            hours, or days. Unless specified, time is assumed to be\n");
    fprintf(stderr, "                            in minutes. For example, '--last 15m' or '--last 3h'.\n\n");
    fprintf(stderr, "           " ANSI_BOLD "-T, --today" ANSI_RESET "      Shows events since the start of the day.\n\n");
    fprintf(stderr, "           " ANSI_BOLD "-Y, --yesterday" ANSI_RESET "  Shows events for the full day prior.\n\n");
    fprintf(stderr, "           " ANSI_BOLD "-p, --privilege-changes-only" ANSI_RESET "\n");
    fprintf(stderr, "                            Shows only events from the Privileges daemon related to\n");
    fprintf(stderr, "                            privilege changes. Use this option if you only want to\n");
    fprintf(stderr, "                            see when users were granted or had their administrator\n");
    fprintf(stderr, "                            privileges revoked.\n\n");
    fprintf(stderr, "           " ANSI_BOLD "-j, --json" ANSI_RESET "       Sets the output format to JSON, which provides more\n");
    fprintf(stderr, "                            detailed information. This is intended for automated\n");
    fprintf(stderr, "                            analysis in scripts or other systems. The Privileges\n");
    fprintf(stderr, "                            system extension needs to be enabled for this to work.\n\n");
    fprintf(stderr, "  " ANSI_BOLD "-v, --version" ANSI_RESET "\n\n");
    fprintf(stderr, "           Shows version information.\n\n");
}

@end

int main(int argc, const char * argv[])
{
#pragma unused(argc)
#pragma unused(argv)
    
    int exitCode = 0;
        
    @autoreleasepool {
            
        Main *m = [[Main alloc] init];
        exitCode = [m run];
    }
    
    return exitCode;
}
