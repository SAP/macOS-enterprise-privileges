/*
    MTPreferenceDebounce.h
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

/*!
 @class         MTPreferenceDebounce
 @abstract      Collects changed preference keys and processes them after a period without further changes.
 @discussion    Repeated notifications for the same key are combined into one entry.
*/

@interface MTPreferenceDebounce : NSObject

/*!
 @method        init
 @discussion    The init method is not available. Please use initWithInterval:block: instead.
 */
- (instancetype)init NS_UNAVAILABLE;

/*!
 @method        initWithInterval:block:
 @abstract      Initializes a preference debouncer.
 @param         interval A positive, finite interval in seconds.
 @param         block The block called on the main thread with the collected preference keys.
 @discussion    Additional preference notifications postpone processing.
                The block is called once per batch, not once per key.
                Avoid strongly capturing the owner of the debouncer in this block.
*/
- (instancetype)initWithInterval:(NSTimeInterval)interval
                           block:(void (^)(NSSet<NSString*> *keys))block NS_DESIGNATED_INITIALIZER;

/*!
 @method        addPreferenceKey:
 @abstract      Adds a changed preference key and postpones processing.
 @discussion    May be called from any thread. Calls from outside the main thread
                are processed asynchronously on the main queue.
*/
- (void)addPreferenceKey:(NSString*)key;

/*!
 @method        cancel
 @abstract      Cancels the pending timer and discards collected preference keys.
 @discussion    Executes immediately on the main thread. Calls from other threads
                are processed asynchronously on the main queue.
                The debouncer can be reused after cancellation.
                This method does not prevent subsequently queued additions.
*/
- (void)cancel;

@end
