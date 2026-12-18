/*
    MTIdentity.m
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

#import "MTIdentity.h"
#import "Constants.h"
#import <os/log.h>

@implementation MTIdentity

+ (int)gidFromGroupName:(NSString*)groupName
{
    int posixID = -1;
    
    if ([groupName length] > 0) {
        
        CSIdentityQueryRef groupQuery = CSIdentityQueryCreateForName(NULL, (__bridge CFStringRef)groupName, kCSIdentityQueryStringEquals, kCSIdentityClassGroup, CSGetLocalIdentityAuthority());
        
        // run the query
        CSIdentityQueryExecute(groupQuery, kCSIdentityQueryIncludeHiddenIdentities, NULL);
        CFArrayRef groupQueryResults = CSIdentityQueryCopyResults(groupQuery);
        
        if (groupQueryResults) {
            long resultsCount = CFArrayGetCount(groupQueryResults);
            
            if (resultsCount == 1) {
                CSIdentityRef groupIdentity = (CSIdentityRef)CFArrayGetValueAtIndex(groupQueryResults, 0);
                posixID = (int)CSIdentityGetPosixID(groupIdentity);
                
            }
            
            CFRelease(groupQueryResults);
        }
    }
    
    return posixID;
}

+ (BOOL)groupMembershipForUser:(NSString*)userName groupID:(gid_t)groupID error:(NSError**)error
{
    BOOL isMember = NO;
    NSString *errorMsg;
    
    if ([userName length] > 0) {
        
        // get the identity for the current user
        CBIdentity *userIdentity = [CBIdentity identityWithName:userName authority:[CBIdentityAuthority defaultIdentityAuthority]];
        
        if (userIdentity != nil) {
            
            // get the identity of the admin group
            CBGroupIdentity *groupIdentity = [CBGroupIdentity groupIdentityWithPosixGID:groupID authority:[CBIdentityAuthority localIdentityAuthority]];
            
            if (groupIdentity != nil) {
                
                // check if the user is currently a member of the admin group
                isMember = [userIdentity isMemberOfGroup:groupIdentity];
                
            } else { errorMsg = [NSString stringWithFormat:@"Unable to get group identity for group with id %d", groupID]; }
            
        } else { errorMsg = [NSString stringWithFormat:@"Unable to get user identity for user %@", userName]; }
        
    } else { errorMsg = @"Group membership cannot be determined because no username was provided"; }
    
    if (errorMsg != nil && error != nil) {
        NSDictionary *errorDetail = [NSDictionary dictionaryWithObjectsAndKeys:errorMsg, NSLocalizedDescriptionKey, nil];
        *error = [NSError errorWithDomain:kMTErrorDomain code:100 userInfo:errorDetail];
    }
    
    return isMember;
}

+ (BOOL)groupMembershipForUser:(NSString*)userName groupName:(NSString*)groupName error:(NSError**)error
{
    BOOL isMember = NO;
    NSString *errorMsg;
    
    gid_t groupID = [self gidFromGroupName:groupName];
    
    if (groupID == -1) {
        
        errorMsg = [NSString stringWithFormat:@"Unable to get id of group %@", groupName];
        
    } else {
        
        isMember = [self groupMembershipForUser:userName
                                           groupID:[self gidFromGroupName:groupName]
                                             error:error
        ];
    }
    
    if (errorMsg != nil && error != nil) {
        NSDictionary *errorDetail = [NSDictionary dictionaryWithObjectsAndKeys:errorMsg, NSLocalizedDescriptionKey, nil];
        *error = [NSError errorWithDomain:kMTErrorDomain code:100 userInfo:errorDetail];
    }
    
    return isMember;
}

+ (void)authenticateUserWithReason:(NSString*)authReason
                 requireBiometrics:(BOOL)biometrics
            biometricsFallbackType:(MTBiometricsFallbackType)fallbackType
                 completionHandler:(void (^) (BOOL success, NSError *error))completionHandler
{
    NSError *error = nil;
    
    if (authReason) {
        
        LAContext *myContext = [[LAContext alloc] init];
        LAPolicy policy = kLAPolicyDeviceOwnerAuthentication;
        
        if (biometrics) {
            
            BOOL biometricsSupported = ([myContext canEvaluatePolicy:policy error:nil] && [myContext biometryType] != LABiometryTypeNone);
            
            if (biometricsSupported) {
                
                if ([myContext canEvaluatePolicy:kLAPolicyDeviceOwnerAuthenticationWithBiometrics error:nil]) {
                    
                    policy = kLAPolicyDeviceOwnerAuthenticationWithBiometrics;
                    [myContext setLocalizedFallbackTitle:@""];
                    
                // if biometric authentication is not configured and the fallback type
                // is not set to "default", we just return an error.
                } else if (completionHandler && fallbackType != MTBiometricsFallbackTypeDefault) {
                    
                    NSDictionary *errorDetail = [NSDictionary dictionaryWithObjectsAndKeys:@"Biometric authentication not configured", NSLocalizedDescriptionKey, nil];
                    error = [NSError errorWithDomain:kMTErrorDomain code:130 userInfo:errorDetail];
                }
                
            // if biometric authentication is not supported and the fallback type is
            // set to "none", we just return with an error.
            } else if (completionHandler && fallbackType == MTBiometricsFallbackTypeNone) {
                
                NSDictionary *errorDetail = [NSDictionary dictionaryWithObjectsAndKeys:@"Biometric authentication unavailable", NSLocalizedDescriptionKey, nil];
                error = [NSError errorWithDomain:kMTErrorDomain code:140 userInfo:errorDetail];
            }
        }
        
        if (error) {
            
            if (completionHandler) { completionHandler(NO, error); }
            
        } else {
            
            if ([myContext canEvaluatePolicy:policy error:&error]) {
                
                [myContext evaluatePolicy:policy
                          localizedReason:authReason
                                    reply:^(BOOL success, NSError *error) {
                    
                    if (completionHandler) { completionHandler(success, error); }
                }];
                
            } else {
                
                if (completionHandler) { completionHandler(NO, error); }
            }
        }
    
    } else {
        
        NSDictionary *errorDetail = [NSDictionary dictionaryWithObjectsAndKeys:@"No authentication reason provided", NSLocalizedDescriptionKey, nil];
        error = [NSError errorWithDomain:kMTErrorDomain code:150 userInfo:errorDetail];
        
        if (completionHandler) { completionHandler(NO, error); }
    }
}

+ (void)authenticatePIVUserWithReason:(NSString*)authReason completionHandler:(void (^) (BOOL success, NSError *error))completionHandler
{
    // Since Local Authentication does not currently support smartcard/PIV
    // tokens, we have to use Authorization Services instead.
    
    if (authReason) {
        
        // create an empty right
        AuthorizationRef authRef;
        OSStatus status = AuthorizationCreate(NULL, NULL, 0, &authRef);
        
        if (status == noErr) {
            
            // check if the right already exists or create it
            status = AuthorizationRightGet(kMTAuthRightName, NULL);
            
            if (status == errAuthorizationDenied) {
                
                status = AuthorizationRightSet(
                                               authRef,
                                               kMTAuthRightName,
                                               CFSTR(kAuthorizationRuleAuthenticateAsSessionUser),
                                               NULL,
                                               NULL,
                                               NULL
                                               );
                
                if (status != noErr) {
                    os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_FAULT, "SAPCorp: Failed to ceate default right: (%d)", (int)status);
                }
            }
            
            if (status == noErr) {
                        
                AuthorizationItem authItem = {kMTAuthRightName, 0, NULL, 0};
                AuthorizationRights authRights = {1, &authItem};
                AuthorizationFlags authFlags = (kAuthorizationFlagExtendRights | kAuthorizationFlagInteractionAllowed);
                
                AuthorizationItem dialogItem = {kAuthorizationEnvironmentPrompt, strlen([authReason UTF8String]), (char *)[authReason UTF8String], 0};
                AuthorizationEnvironment authEnvironment = {1, &dialogItem };
                
                status = AuthorizationCopyRights(
                                                 authRef,
                                                 &authRights,
                                                 &authEnvironment,
                                                 authFlags,
                                                 NULL
                                                 );
                
                if (status == errAuthorizationSuccess) {
                    
                    if (completionHandler) { completionHandler(YES, nil); }
                    AuthorizationFree(authRef, kAuthorizationFlagDestroyRights);
                    
                } else {
                    
                    if (completionHandler) {
                        
                        NSError *error = [NSError errorWithDomain:kMTErrorDomain code:status userInfo:nil];
                        completionHandler(NO, error);
                    }
                }
                
            } else {
                
                NSError *error = [NSError errorWithDomain:kMTErrorDomain code:status userInfo:nil];
                if (completionHandler) { completionHandler(NO, error); }
            }
        }
        
    } else {
        
        if (completionHandler) { completionHandler(NO, nil); }
    }
}

+ (BOOL)verifyPassword:(NSString*)userPassword forUser:(NSString*)userName error:(NSError**)error
{
    BOOL success = NO;
    
    if ([userName length] == 0) {
        
        if (error) {
            
            NSDictionary *errorDetail = [NSDictionary dictionaryWithObjectsAndKeys:@"No user name was provided for password verification", NSLocalizedDescriptionKey, nil];
            *error = [NSError errorWithDomain:kMTErrorDomain code:200 userInfo:errorDetail];
        }
    
    } else if ([userPassword length] == 0) {
        
        if (error) {
            
            NSDictionary *errorDetail = [NSDictionary dictionaryWithObjectsAndKeys:@"No password was provided for verification", NSLocalizedDescriptionKey, nil];
            *error = [NSError errorWithDomain:kMTErrorDomain code:201 userInfo:errorDetail];
        }
        
    } else {
        
        NSError *lookupError = nil;
        
        ODNode *searchNode = [ODNode nodeWithSession:[ODSession defaultSession]
                                                type:kODNodeTypeAuthentication
                                               error:&lookupError
        ];
        
        if (searchNode) {
            
            ODRecord *userRecord = [searchNode recordWithRecordType:kODRecordTypeUsers
                                                               name:userName
                                                         attributes:nil
                                                              error:&lookupError
            ];
            
            if (userRecord) {
                
                success = [userRecord verifyPassword:userPassword
                                               error:&lookupError
                ];
                
                if (!success && error) {
                    
                    if (lookupError) {
                        
                        *error = lookupError;
                        
                    } else {
                        
                        NSDictionary *errorDetail = [NSDictionary dictionaryWithObjectsAndKeys:@"Password verification or authentication-policy evaluation failed without further details", NSLocalizedDescriptionKey, nil];
                        *error = [NSError errorWithDomain:kMTErrorDomain code:204 userInfo:errorDetail];
                    }
                }
            
            } else {
                
                if (error) {
                    
                    if (lookupError) {
                        
                        *error = lookupError;
                        
                    } else {
                        
                        NSDictionary *errorDetail = [NSDictionary dictionaryWithObjectsAndKeys:@"Unable to locate the user for password verification", NSLocalizedDescriptionKey, nil];
                        *error = [NSError errorWithDomain:kMTErrorDomain code:203 userInfo:errorDetail];
                    }
                }
            }
            
        } else {
            
            if (error) {
                
                if (lookupError) {
                    
                    *error = lookupError;
                    
                } else {
                    
                    NSDictionary *errorDetail = [NSDictionary dictionaryWithObjectsAndKeys:@"Unable to open the authentication search node", NSLocalizedDescriptionKey, nil];
                    *error = [NSError errorWithDomain:kMTErrorDomain code:202 userInfo:errorDetail];
                }
            }
        }
    }

    return success;
}

@end

