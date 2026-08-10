#import "SimulatorHIDClientTestSupport.h"

#import <dispatch/dispatch.h>

static STHIDTestInitializerOutcome STScreenOutcome;
static STHIDTestInitializerOutcome STSessionOutcome;
static STHIDTestInitializerOutcome STLegacyOutcome;
static NSUInteger STNextAllocationID;
static NSUInteger STAllocationCount;
static NSUInteger STDeallocationCount;
static NSUInteger STReplacementAllocationCount;
static NSUInteger STReplacementDeallocationCount;
static NSMutableArray<NSString *> *STSelectors;
static NSMutableArray<NSNumber *> *STReceiverIDs;

@interface STHIDTestReplacement : NSObject
@end

@implementation STHIDTestReplacement

+ (instancetype)allocWithZone:(struct _NSZone *)zone {
    STReplacementAllocationCount += 1;
    return [super allocWithZone:zone];
}

- (void)dealloc {
    STReplacementDeallocationCount += 1;
}

@end

@interface STHIDTestClient : NSObject {
    NSUInteger _allocationID;
}

@property(nonatomic, readonly) NSUInteger allocationID;
@end

@interface STHIDTestSendClient : NSObject

- (instancetype)initWithBehavior:(STHIDTestSendBehavior)behavior;

@end

static void st_record_call(NSString *selector, NSUInteger receiverID) {
    [STSelectors addObject:selector];
    [STReceiverIDs addObject:@(receiverID)];
}

static NSError *st_initializer_error(NSString *description) {
    return [NSError errorWithDomain:@"SimulatorHIDClientTestSupport"
                               code:1
                           userInfo:@{NSLocalizedDescriptionKey: description}];
}

static NSException *st_initializer_exception(NSString *name) {
    return [NSException
        exceptionWithName:@"STHIDTestInitializerException"
        reason:[NSString stringWithFormat:@"%@ initializer exception", name]
        userInfo:nil];
}

static id st_finish_nonthrowing_initializer(
    STHIDTestClient *client,
    STHIDTestInitializerOutcome outcome,
    NSString *name,
    NSError *__autoreleasing _Nullable *errorOut
) {
    switch (outcome) {
        case STHIDTestInitializerOutcomeReturnSelf:
            return client;

        case STHIDTestInitializerOutcomeReturnNil:
            if (errorOut != NULL) {
                *errorOut = st_initializer_error([NSString stringWithFormat:@"%@ initializer returned nil", name]);
            }
            return nil;

        case STHIDTestInitializerOutcomeReturnReplacement:
            return [[STHIDTestReplacement alloc] init];

        case STHIDTestInitializerOutcomeThrowException:
            __builtin_trap();
    }
}

@implementation STHIDTestClient

@synthesize allocationID = _allocationID;

+ (instancetype)allocWithZone:(struct _NSZone *)zone {
    STHIDTestClient *client = [super allocWithZone:zone];
    client->_allocationID = ++STNextAllocationID;
    STAllocationCount += 1;
    return client;
}

- (instancetype)initWithDevice:(id)device screenID:(unsigned long long)screenID {
    self = [super init];
    if (self == nil) {
        return nil;
    }
    (void)device;
    (void)screenID;
    st_record_call(@"initWithDevice:screenID:", _allocationID);
    if (STScreenOutcome == STHIDTestInitializerOutcomeThrowException) {
        NSException *exception = st_initializer_exception(@"screen");
        self = nil;
        @throw exception;
    }
    return st_finish_nonthrowing_initializer(self, STScreenOutcome, @"screen", NULL);
}

- (instancetype)initWithDevice:(id)device
             sessionResetQueue:(id)queue
                         error:(NSError *__autoreleasing _Nullable *)errorOut
           sessionResetHandler:(id)handler {
    self = [super init];
    if (self == nil) {
        return nil;
    }
    (void)device;
    (void)queue;
    (void)handler;
    st_record_call(@"initWithDevice:sessionResetQueue:error:sessionResetHandler:", _allocationID);
    if (STSessionOutcome == STHIDTestInitializerOutcomeThrowException) {
        NSException *exception = st_initializer_exception(@"session");
        self = nil;
        @throw exception;
    }
    return st_finish_nonthrowing_initializer(self, STSessionOutcome, @"session", errorOut);
}

- (instancetype)initWithDevice:(id)device
                         error:(NSError *__autoreleasing _Nullable *)errorOut {
    self = [super init];
    if (self == nil) {
        return nil;
    }
    (void)device;
    st_record_call(@"initWithDevice:error:", _allocationID);
    if (STLegacyOutcome == STHIDTestInitializerOutcomeThrowException) {
        NSException *exception = st_initializer_exception(@"legacy");
        self = nil;
        @throw exception;
    }
    return st_finish_nonthrowing_initializer(self, STLegacyOutcome, @"legacy", errorOut);
}

- (void)dealloc {
    STDeallocationCount += 1;
}

@end

@implementation STHIDTestSendClient {
    STHIDTestSendBehavior _behavior;
}

- (instancetype)initWithBehavior:(STHIDTestSendBehavior)behavior {
    self = [super init];
    if (self != nil) {
        _behavior = behavior;
    }
    return self;
}

- (void)sendWithMessage:(void *)message
           freeWhenDone:(BOOL)freeWhenDone
        completionQueue:(dispatch_queue_t)completionQueue
             completion:(void (^)(NSError *))completion {
    if (freeWhenDone) {
        free(message);
    }
    NSError *error = st_initializer_error(@"simulated HID failure");
    NSException *exception = [NSException
        exceptionWithName:@"STHIDTestSendException"
        reason:@"simulated HID submission exception"
        userInfo:nil
    ];
    switch (_behavior) {
        case STHIDTestSendBehaviorCompletionThenThrow:
            completion(error);
            @throw exception;

        case STHIDTestSendBehaviorQueuedCompletionThenThrow:
            dispatch_after(
                dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.01 * NSEC_PER_SEC)),
                completionQueue,
                ^{ completion(error); }
            );
            @throw exception;
    }
}

@end

void st_hid_test_reset(void) {
    STScreenOutcome = STHIDTestInitializerOutcomeReturnSelf;
    STSessionOutcome = STHIDTestInitializerOutcomeReturnSelf;
    STLegacyOutcome = STHIDTestInitializerOutcomeReturnSelf;
    STNextAllocationID = 0;
    STAllocationCount = 0;
    STDeallocationCount = 0;
    STReplacementAllocationCount = 0;
    STReplacementDeallocationCount = 0;
    STSelectors = [NSMutableArray array];
    STReceiverIDs = [NSMutableArray array];
}

void st_hid_test_configure(
    STHIDTestInitializerOutcome screenOutcome,
    STHIDTestInitializerOutcome sessionOutcome,
    STHIDTestInitializerOutcome legacyOutcome
) {
    STScreenOutcome = screenOutcome;
    STSessionOutcome = sessionOutcome;
    STLegacyOutcome = legacyOutcome;
}

Class st_hid_test_client_class(void) {
    return [STHIDTestClient class];
}

NSUInteger st_hid_test_allocation_count(void) {
    return STAllocationCount;
}

NSUInteger st_hid_test_deallocation_count(void) {
    return STDeallocationCount;
}

NSUInteger st_hid_test_replacement_allocation_count(void) {
    return STReplacementAllocationCount;
}

NSUInteger st_hid_test_replacement_deallocation_count(void) {
    return STReplacementDeallocationCount;
}

NSUInteger st_hid_test_call_count(void) {
    return STSelectors.count;
}

const char *st_hid_test_selector_at(NSUInteger index) {
    if (index >= STSelectors.count) {
        return NULL;
    }
    return STSelectors[index].UTF8String;
}

NSUInteger st_hid_test_receiver_id_at(NSUInteger index) {
    if (index >= STReceiverIDs.count) {
        return 0;
    }
    return STReceiverIDs[index].unsignedIntegerValue;
}

NSUInteger st_hid_test_allocation_id(id object) {
    if (![object isKindOfClass:[STHIDTestClient class]]) {
        return 0;
    }
    return ((STHIDTestClient *)object).allocationID;
}

BOOL st_hid_test_is_replacement(id object) {
    return [object isKindOfClass:[STHIDTestReplacement class]];
}

NSObject *st_hid_test_send_client(STHIDTestSendBehavior behavior) {
    return [[STHIDTestSendClient alloc] initWithBehavior:behavior];
}
