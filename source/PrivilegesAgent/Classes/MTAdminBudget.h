/*
    MTAdminBudget.h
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

#import <Cocoa/Cocoa.h>

/*!
 @class         MTAdminBudget
 @abstract      This class defines methods for reading and setting the admin budget.
*/

@interface MTAdminBudget : NSObject

/*!
 @method        remainingAdminBudget
 @abstract      Get the number of minutes the user has left in their daily admin budget.
 @discussion    Returns the number of minutes remaining in the budget or -1, if admin budget has not been enabled.
*/
+ (NSInteger)remainingAdminBudget;

/*!
 @method        increaseUsedAdminBudget
 @abstract      Increase the user's used admin budget by 1 minutes.
 @discussion    Returns YES on success, otherwise returns NO.
 */
+ (BOOL)increaseUsedAdminBudget;

/*!
 @method        resetUsedAdminBudget
 @abstract      Reset the user's daily admin budget.
 @discussion    Returns YES on success, otherwise returns NO.
 */
+ (BOOL)resetUsedAdminBudget;

@end
