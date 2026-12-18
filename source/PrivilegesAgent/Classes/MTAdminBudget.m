/*
    MTAdminBudget.m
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

#import "MTAdminBudget.h"
#import "MTPrivileges.h"
#import "Constants.h"

@implementation MTAdminBudget

+ (NSURL*)stateFileURL
{
    NSError *error = nil;
    
    NSURL *applicationSupportURL = [[NSFileManager defaultManager] URLForDirectory:NSApplicationSupportDirectory
                                                                          inDomain:NSUserDomainMask
                                                                 appropriateForURL:nil
                                                                            create:YES
                                                                             error:&error];
    
    if (!applicationSupportURL) {
        
        os_log_fault(OS_LOG_DEFAULT, "SAPCorp: Failed to get Application Support directory: %{public}@", error);
        return nil;
    }
    
    NSURL *privilegesDirectoryURL = [applicationSupportURL URLByAppendingPathComponent:@"corp.sap.privileges"
                                                                          isDirectory:YES];
    
    BOOL directoryCreated = [[NSFileManager defaultManager] createDirectoryAtURL:privilegesDirectoryURL
                                                     withIntermediateDirectories:YES
                                                                      attributes:nil
                                                                           error:&error];
    
    if (!directoryCreated) {
        
        os_log_fault(OS_LOG_DEFAULT, "SAPCorp: Failed to create Privileges Application Support directory: %{public}@", error);
        return nil;
    }
    
    return [privilegesDirectoryURL URLByAppendingPathComponent:@"AdminBudget.state"
                                                   isDirectory:NO
    ];
}
+ (NSDictionary*)stateDictionary
{
    NSDictionary *stateDict = nil;
    NSURL *stateFileURL = [self stateFileURL];

    if (stateFileURL) {
        
        NSError *error = nil;
        NSData *containerData = [NSData dataWithContentsOfURL:stateFileURL
                                                      options:0
                                                        error:&error
        ];
        
        if (containerData && !error) {
            
            NSDictionary *container = [NSJSONSerialization JSONObjectWithData:containerData
                                                                      options:0
                                                                        error:&error
            ];
            
            if ([container isKindOfClass:[NSDictionary class]] && !error) {
                
                NSMutableDictionary *mutableStateDict = [[NSMutableDictionary alloc] initWithDictionary:container];
                
                id value = [mutableStateDict objectForKey:kMTDefaultsAdminBudgetDateKey];
                NSDate *budgetDate = nil;
                
                if ([value isKindOfClass:[NSString class]]) { budgetDate = [self dateFromString:value]; }
                if (!budgetDate) { budgetDate = [NSDate distantPast]; }
                [mutableStateDict setObject:budgetDate forKey:kMTDefaultsAdminBudgetDateKey];
                
                stateDict = [NSDictionary dictionaryWithDictionary:mutableStateDict];
            }
        }
    }
    
    if (!stateDict) {
        
        // make sure we at least return an dictionary with a distant past date
        stateDict = [[NSDictionary alloc] initWithObjectsAndKeys:
                        [[NSCalendar currentCalendar] startOfDayForDate:[NSDate distantPast]],
                        kMTDefaultsAdminBudgetDateKey,
                        nil
        ];
    }
    
    return stateDict;
}

+ (BOOL)writeStateDictionary:(NSDictionary*)stateDict
{
    BOOL success = NO;
    NSString *jsonString = nil;
    
    if (stateDict) {
        
        NSMutableDictionary *mutableStateDict = [[NSMutableDictionary alloc] initWithDictionary:stateDict];
        
        id value = [mutableStateDict objectForKey:kMTDefaultsAdminBudgetDateKey];
        if ([value isKindOfClass:[NSDate class]]) {
            
            NSString *budgetDateString = [self stringFromDate:value];
            [mutableStateDict setObject:budgetDateString forKey:kMTDefaultsAdminBudgetDateKey];
        }

        if ([NSJSONSerialization isValidJSONObject:mutableStateDict]) {
            
            NSData *data = [NSJSONSerialization dataWithJSONObject:mutableStateDict
                                                           options:0
                                                             error:nil
            ];
            
            if (data) {
                
                jsonString = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                
                NSURL *stateFileURL = [self stateFileURL];
                
                if (stateFileURL) {
                    
                    success = [jsonString writeToURL:stateFileURL
                                          atomically:YES
                                            encoding:NSUTF8StringEncoding
                                               error:nil
                    ];
                }
            }
        }
    }
    
    return success;
}

+ (NSInteger)remainingAdminBudget
{
    NSInteger remainingBudget = -1;
    
    NSDictionary *stateDict = [self stateDictionary];
    
    MTPrivileges *privilegesApp = [[MTPrivileges alloc] init];
    NSUInteger adminBudget = [privilegesApp adminBudget];
    
    if (adminBudget > kMTAdminBudgetDefault) {
        
        NSDate *budgetDate = [stateDict objectForKey:kMTDefaultsAdminBudgetDateKey];
        NSDate *today = [[NSCalendar currentCalendar] startOfDayForDate:[NSDate date]];
                
        switch ([budgetDate compare:today]) {
                
            case NSOrderedAscending: {
                
                // new budget day
                remainingBudget = adminBudget;
                break;
            }
                
            case NSOrderedSame: {
                
                NSUInteger usedBudget = [[stateDict valueForKey:kMTDefaultsUsedAdminBudgetKey] integerValue];
                remainingBudget = adminBudget - usedBudget;
                if (remainingBudget < kMTAdminBudgetDefault) { remainingBudget = kMTAdminBudgetDefault; }
                break;
            }
                
            case NSOrderedDescending: {
                
                // if the stored budget date is in the future, we just return 0
                remainingBudget = 0;
                break;
            }
        }
    }

    return remainingBudget;
}

+ (BOOL)increaseUsedAdminBudget
{
    BOOL success = NO;
    
    NSMutableDictionary *stateDict = [[NSMutableDictionary alloc] initWithDictionary:[self stateDictionary]];
    
    MTPrivileges *privilegesApp = [[MTPrivileges alloc] init];
    NSUInteger adminBudget = [privilegesApp adminBudget];
    NSUInteger usedBudget = [[stateDict valueForKey:kMTDefaultsUsedAdminBudgetKey] integerValue];
    
    NSDate *budgetDate = [stateDict objectForKey:kMTDefaultsAdminBudgetDateKey];
    NSDate *today = [[NSCalendar currentCalendar] startOfDayForDate:[NSDate date]];
            
    switch ([budgetDate compare:today]) {
            
        case NSOrderedAscending: {
            
            // a new budget day
            [self resetUsedAdminBudget];

            stateDict = [[NSMutableDictionary alloc] initWithDictionary:[self stateDictionary]];
            [stateDict setObject:[NSNumber numberWithInt:1] forKey:kMTDefaultsUsedAdminBudgetKey];

            success = [self writeStateDictionary:stateDict];
            
            break;
        }
            
        case NSOrderedSame: {
            
            if (usedBudget < adminBudget) {
                
                [stateDict setObject:[NSNumber numberWithUnsignedInteger:++usedBudget] forKey:kMTDefaultsUsedAdminBudgetKey];

                success = [self writeStateDictionary:stateDict];
                
            } else {
                
                [[privilegesApp currentUser] setExpiredAdminBudget:YES];
            }
            
            break;
        }
            
        case NSOrderedDescending: {
            
            // if the stored budget date is in the future, we just return NO
            [[privilegesApp currentUser] setExpiredAdminBudget:YES];
    
            break;
        }
    }
    
    return success;
}

+ (BOOL)resetUsedAdminBudget
{
    BOOL success = NO;

    NSMutableDictionary *stateDict = [[NSMutableDictionary alloc] initWithDictionary:[self stateDictionary]];
    
    // we only reset the budget if the current date is newer than the stored one
    NSDate *budgetDate = [stateDict objectForKey:kMTDefaultsAdminBudgetDateKey];
    NSDate *today = [[NSCalendar currentCalendar] startOfDayForDate:[NSDate date]];
    
    switch ([budgetDate compare:today]) {
            
        case NSOrderedAscending: {
                
            [stateDict setObject:today forKey:kMTDefaultsAdminBudgetDateKey];
            [stateDict removeObjectForKey:kMTDefaultsUsedAdminBudgetKey];
            
            success = [self writeStateDictionary:stateDict];
            
            MTPrivileges *privilegesApp = [[MTPrivileges alloc] init];
            [[privilegesApp currentUser] setExpiredAdminBudget:NO];
            
            break;
        }
            
        case NSOrderedSame: {
            
            // if there's still time left in the admin budget, we'll
            // unblock the app and dock tile. This is just in case
            // people change the date on their Mac back and forth.
            if ([self remainingAdminBudget] > 0) {
                
                MTPrivileges *privilegesApp = [[MTPrivileges alloc] init];
                [[privilegesApp currentUser] setExpiredAdminBudget:NO];
            }
        }
            
        case NSOrderedDescending:
            break;
    }
    
    return success;
}

+ (NSString*)stringFromDate:(NSDate*)date
{
    NSString *dateString = nil;
    
    if (date) {
        
        NSDateFormatter *dateFormatter = [[NSDateFormatter alloc] init];
        [dateFormatter setLocale:[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]];
        [dateFormatter setDateFormat:@"yyyy-MM-dd'T'HH:mm:ssZZZZZ"];
        [dateFormatter setTimeZone:[NSTimeZone timeZoneForSecondsFromGMT:0]];
        
        dateString = [dateFormatter stringFromDate:date];
    }
    
    return dateString;
}

+ (NSDate*)dateFromString:(NSString*)dateString
{
    NSDate *date = nil;
    
    if (dateString) {
        
        NSDateFormatter *dateFormatter = [[NSDateFormatter alloc] init];
        [dateFormatter setLocale:[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]];
        [dateFormatter setDateFormat:@"yyyy-MM-dd'T'HH:mm:ssZZZZZ"];
        [dateFormatter setTimeZone:[NSTimeZone timeZoneForSecondsFromGMT:0]];
        
        date = [dateFormatter dateFromString:dateString];
    }
    
    return date;
}

@end
