#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, STHIDTestInitializerOutcome) {
    STHIDTestInitializerOutcomeReturnSelf = 0,
    STHIDTestInitializerOutcomeReturnNil = 1,
    STHIDTestInitializerOutcomeThrowException = 2,
    STHIDTestInitializerOutcomeReturnReplacement = 3,
};

typedef NS_ENUM(NSInteger, STHIDTestSendBehavior) {
    STHIDTestSendBehaviorCompletionThenThrow = 0,
    STHIDTestSendBehaviorQueuedCompletionThenThrow = 1,
};

void st_hid_test_reset(void);
void st_hid_test_configure(
    STHIDTestInitializerOutcome screenOutcome,
    STHIDTestInitializerOutcome sessionOutcome,
    STHIDTestInitializerOutcome legacyOutcome
);

Class st_hid_test_client_class(void);
NSUInteger st_hid_test_allocation_count(void);
NSUInteger st_hid_test_deallocation_count(void);
NSUInteger st_hid_test_replacement_allocation_count(void);
NSUInteger st_hid_test_replacement_deallocation_count(void);
NSUInteger st_hid_test_call_count(void);
const char * _Nullable st_hid_test_selector_at(NSUInteger index);
NSUInteger st_hid_test_receiver_id_at(NSUInteger index);
NSUInteger st_hid_test_allocation_id(id object);
BOOL st_hid_test_is_replacement(id object);
NSObject *st_hid_test_send_client(STHIDTestSendBehavior behavior);

NS_ASSUME_NONNULL_END
