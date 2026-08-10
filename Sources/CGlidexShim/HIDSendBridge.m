#import "CGlidexShim.h"

#import <dispatch/dispatch.h>
#import <Foundation/Foundation.h>
#import <math.h>
#import <objc/message.h>
#import <stdint.h>

typedef void (^STHIDCompletionBlock)(NSError *);
typedef void (*STHIDSendFunc)(id, SEL, void *, BOOL, dispatch_queue_t, STHIDCompletionBlock);

@interface STHIDMessageLease : NSObject

@property(nonatomic, readonly) void *message;

- (instancetype)initWithMessage:(void *)message;
- (void)finish;
- (void)quarantineAfterSubmissionException;

@end

@implementation STHIDMessageLease
{
    BOOL _quarantinesOnDealloc;
}

- (instancetype)initWithMessage:(void *)message {
    self = [super init];
    if (self != nil) {
        _message = message;
    }
    return self;
}

- (void)dealloc {
    if (!_quarantinesOnDealloc) {
        free(_message);
    }
}

- (void)finish {
    void *message = NULL;
    @synchronized (self) {
        message = _message;
        _message = NULL;
    }
    free(message);
}

- (void)quarantineAfterSubmissionException {
    @synchronized (self) {
        _quarantinesOnDealloc = YES;
    }
}

@end

@interface STHIDSendWaitState : NSObject

@property(nonatomic, readonly) dispatch_semaphore_t semaphore;

- (void)finishWithError:(NSError *)error;
- (NSError *)callbackError;

@end

@implementation STHIDSendWaitState {
    BOOL _finished;
    NSError *_callbackError;
}

- (instancetype)init {
    self = [super init];
    if (self != nil) {
        _semaphore = dispatch_semaphore_create(0);
    }
    return self;
}

- (void)finishWithError:(NSError *)error {
    @synchronized (self) {
        if (_finished) {
            return;
        }
        _finished = YES;
        _callbackError = error;
    }
    dispatch_semaphore_signal(_semaphore);
}

- (NSError *)callbackError {
    @synchronized (self) {
        return _callbackError;
    }
}

@end

@interface STHIDSendCallbackState : NSObject

- (instancetype)initWithContext:(void *)context
                      completion:(STHIDSendCompletionFunc)completion
                  releaseContext:(STHIDSendContextReleaseFunc)releaseContext;
- (void)finishWithStatus:(STHIDSendStatus)status detail:(NSString *)detail;

@end

@implementation STHIDSendCallbackState {
    void *_context;
    STHIDSendCompletionFunc _completion;
    STHIDSendContextReleaseFunc _releaseContext;
    BOOL _finished;
}

- (instancetype)initWithContext:(void *)context
                      completion:(STHIDSendCompletionFunc)completion
                  releaseContext:(STHIDSendContextReleaseFunc)releaseContext {
    self = [super init];
    if (self != nil) {
        _context = context;
        _completion = completion;
        _releaseContext = releaseContext;
    }
    return self;
}

- (void)finishWithStatus:(STHIDSendStatus)status detail:(NSString *)detail {
    void *context = NULL;
    STHIDSendCompletionFunc completion = NULL;
    STHIDSendContextReleaseFunc releaseContext = NULL;
    @synchronized (self) {
        if (_finished) {
            return;
        }
        _finished = YES;
        context = _context;
        completion = _completion;
        releaseContext = _releaseContext;
        _context = NULL;
        _completion = NULL;
        _releaseContext = NULL;
    }

    if (completion != NULL) {
        completion(context, status, detail.UTF8String);
    } else if (releaseContext != NULL) {
        releaseContext(context);
    }
}

- (void)dealloc {
    if (!_finished && _releaseContext != NULL) {
        _releaseContext(_context);
    }
}

@end

static dispatch_queue_t st_hid_sync_completion_queue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = dispatch_queue_create("io.glidex.hid-sync-completion", DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

static void st_copy_detail(NSString *detail, const char **detailOut) {
    if (detailOut != NULL && detail != nil) {
        *detailOut = strdup(detail.UTF8String ?: "");
    }
}

static NSString *st_missing_selector_detail(void) {
    return @"target does not respond to sendWithMessage:freeWhenDone:completionQueue:completion:";
}

static BOOL st_timeout_is_valid(double timeoutSeconds) {
    const double maximumSeconds = floor((double)INT64_MAX / (double)NSEC_PER_SEC);
    return isfinite(timeoutSeconds) && timeoutSeconds >= 0 && timeoutSeconds <= maximumSeconds;
}

STHIDSendStatus st_submit_owned_hid_message_and_wait(
    STObjCObject target,
    void *message,
    double timeoutSeconds,
    const char **detailOut
) {
    if (detailOut != NULL) {
        *detailOut = NULL;
    }
    STHIDMessageLease *lease = [[STHIDMessageLease alloc] initWithMessage:message];
    if (message == NULL) {
        st_copy_detail(@"HID message is null", detailOut);
        return STHIDSendStatusInvalidArgument;
    }
    if (!st_timeout_is_valid(timeoutSeconds)) {
        st_copy_detail(@"HID send timeout must be finite, nonnegative, and representable", detailOut);
        return STHIDSendStatusInvalidArgument;
    }

    id object = (__bridge id)target;
    SEL selector = NSSelectorFromString(@"sendWithMessage:freeWhenDone:completionQueue:completion:");
    if (![object respondsToSelector:selector]) {
        st_copy_detail(st_missing_selector_detail(), detailOut);
        return STHIDSendStatusSelectorUnavailable;
    }

    STHIDSendWaitState *waitState = [[STHIDSendWaitState alloc] init];
    STHIDCompletionBlock completion = ^(NSError *error) {
        [waitState finishWithError:error];
        [lease finish];
    };

    @try {
        STHIDSendFunc send = (STHIDSendFunc)objc_msgSend;
        send(object, selector, lease.message, NO, st_hid_sync_completion_queue(), completion);
    } @catch (NSException *exception) {
        [lease quarantineAfterSubmissionException];
        st_copy_detail(exception.reason ?: @"", detailOut);
        return STHIDSendStatusSubmissionException;
    }

    int64_t timeoutNanoseconds = (int64_t)(timeoutSeconds * (double)NSEC_PER_SEC);
    dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, timeoutNanoseconds);
    if (dispatch_semaphore_wait(waitState.semaphore, deadline) != 0) {
        st_copy_detail(@"timed out waiting for HID send completion; delivery outcome is unknown", detailOut);
        return STHIDSendStatusTimedOut;
    }

    NSError *callbackError = waitState.callbackError;
    if (callbackError != nil) {
        st_copy_detail(callbackError.localizedDescription ?: @"", detailOut);
        return STHIDSendStatusCompletionError;
    }
    return STHIDSendStatusSuccess;
}

void st_submit_owned_hid_message_async(
    STObjCObject target,
    void *message,
    void *context,
    STHIDSendCompletionFunc completion,
    STHIDSendContextReleaseFunc releaseContext
) {
    STHIDSendCallbackState *state = [[STHIDSendCallbackState alloc]
        initWithContext:context
        completion:completion
        releaseContext:releaseContext
    ];
    STHIDMessageLease *lease = [[STHIDMessageLease alloc] initWithMessage:message];
    if (message == NULL) {
        [state finishWithStatus:STHIDSendStatusInvalidArgument detail:@"HID message is null"];
        return;
    }

    id object = (__bridge id)target;
    SEL selector = NSSelectorFromString(@"sendWithMessage:freeWhenDone:completionQueue:completion:");
    if (![object respondsToSelector:selector]) {
        [state finishWithStatus:STHIDSendStatusSelectorUnavailable detail:st_missing_selector_detail()];
        return;
    }

    STHIDCompletionBlock completionBlock = ^(NSError *error) {
        if (error == nil) {
            [state finishWithStatus:STHIDSendStatusSuccess detail:nil];
        } else {
            [state finishWithStatus:STHIDSendStatusCompletionError detail:error.localizedDescription ?: @""];
        }
        [lease finish];
    };

    @try {
        STHIDSendFunc send = (STHIDSendFunc)objc_msgSend;
        send(object, selector, lease.message, NO, dispatch_get_main_queue(), completionBlock);
    } @catch (NSException *exception) {
        [lease quarantineAfterSubmissionException];
        [state finishWithStatus:STHIDSendStatusSubmissionException detail:exception.reason ?: @""];
    }
}
