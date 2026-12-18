/*
    MTPreferenceDebounce.m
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

#import "MTPreferenceDebounce.h"
#import <dispatch/dispatch.h>

@interface MTPreferenceDebounce ()
@property (nonatomic) NSTimeInterval interval;
@property (nonatomic, copy) void (^block)(NSSet<NSString*> *keys);
@property (nonatomic, strong) NSMutableSet<NSString*> *pendingKeys;
@property (nonatomic, strong) NSTimer *timer;
@end

@implementation MTPreferenceDebounce

- (instancetype)initWithInterval:(NSTimeInterval)interval
                           block:(void (^)(NSSet<NSString*> *keys))block
{
    self = [super init];

    if (self) {
        
        _interval = (interval > 0) ? interval : 5.0;
        _block = [block copy];
        _pendingKeys = [[NSMutableSet alloc] init];
    }

    return self;
}

- (void)addPreferenceKey:(NSString*)key
{
    dispatch_async(dispatch_get_main_queue(), ^{

        [self->_pendingKeys addObject:key];

        if (self->_timer) {
            
            // postpone the existing timer
            [self->_timer setFireDate:[NSDate dateWithTimeIntervalSinceNow:self->_interval]];

        } else {
            
            __weak MTPreferenceDebounce *weakSelf = self;
            
            self->_timer = [NSTimer timerWithTimeInterval:self->_interval
                                                  repeats:NO
                                                    block:^(NSTimer *timer) {
                
                MTPreferenceDebounce *strongSelf = weakSelf;
                if (!strongSelf) { return; }
                
                NSSet<NSString*> *keys = [[strongSelf pendingKeys] copy];
                [[strongSelf pendingKeys] removeAllObjects];
                strongSelf.timer = nil;
                
                if (strongSelf.block) { strongSelf.block(keys); }
            }];
            
            [[NSRunLoop mainRunLoop] addTimer:self->_timer forMode:NSRunLoopCommonModes];
        }
    });
}

- (void)cancel
{
    dispatch_async(dispatch_get_main_queue(), ^{

        [self->_timer invalidate];
        self->_timer = nil;
        [self->_pendingKeys removeAllObjects];
    });
}

- (void)dealloc
{
    NSTimer *timer = _timer;
    
    if ([NSThread isMainThread]) {
        
        [timer invalidate];
        
    } else if (timer) {
        
        dispatch_async(dispatch_get_main_queue(), ^{
            
            [timer invalidate];
        });
    }
}

@end
