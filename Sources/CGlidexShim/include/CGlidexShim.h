#import <CoreGraphics/CoreGraphics.h>
#import <objc/runtime.h>

#import "IndigoWireFormat.h"

typedef void *STObjCObject;
typedef STObjCObject (*STObjCMsgSendObjectFunc)(STObjCObject, SEL);
typedef STObjCObject (*STObjCMsgSendObjectObjectFunc)(STObjCObject, SEL, STObjCObject);
typedef STObjCObject (*STObjCMsgSendObjectObjectObjectPointerObjectFunc)(STObjCObject, SEL, STObjCObject, STObjCObject, void *, STObjCObject);
typedef void (*STObjCMsgSendVoidObjectFunc)(STObjCObject, SEL, STObjCObject);
typedef STObjCObject (*STObjCMsgSendObjectPointerFunc)(STObjCObject, SEL, const void *);
typedef STObjCObject (*STObjCMsgSendObjectPointerPointerFunc)(STObjCObject, SEL, const void *, void *);
typedef STObjCObject (*STObjCMsgSendClassObjectPointerFunc)(Class, SEL, STObjCObject, void *);
typedef STObjCObject (*STObjCMsgSendObjectUnsignedLongLongFunc)(STObjCObject, SEL, unsigned long long);
typedef STObjCObject (*STObjCMsgSendObjectObjectUnsignedLongLongFunc)(STObjCObject, SEL, STObjCObject, unsigned long long);
typedef void (*STObjCMsgSendVoidPointerBoolPointerBlockFunc)(STObjCObject, SEL, const void *, BOOL, STObjCObject, STObjCObject);
typedef STObjCObject (*STObjCMsgSendObjectCGRectFunc)(STObjCObject, SEL, CGRect);
typedef BOOL (*STObjCMsgSendBoolFunc)(STObjCObject, SEL);
typedef BOOL (*STObjCMsgSendBoolObjectFunc)(STObjCObject, SEL, STObjCObject);
typedef const char *(*STObjCMsgSendUTF8StringFunc)(STObjCObject, SEL);
typedef CGSize (*STObjCMsgSendCGSizeFunc)(STObjCObject, SEL);
typedef float (*STObjCMsgSendFloatFunc)(STObjCObject, SEL);
typedef double (*STObjCMsgSendDoubleFunc)(STObjCObject, SEL);

typedef enum {
    STHIDSendStatusSuccess = 0,
    STHIDSendStatusInvalidArgument = 1,
    STHIDSendStatusSelectorUnavailable = 2,
    STHIDSendStatusSubmissionException = 3,
    STHIDSendStatusTimedOut = 4,
    STHIDSendStatusCompletionError = 5,
} STHIDSendStatus;

typedef void (*STHIDSendCompletionFunc)(void *context, STHIDSendStatus status, const char *detail);
typedef void (*STHIDSendContextReleaseFunc)(void *context);

void *st_objc_msgSend(void);
const char *st_class_getName(Class cls);
Class st_object_getClass(STObjCObject object);
BOOL st_class_instancesRespondToSelector(Class cls, SEL selector);
unsigned int st_copyMethodNames(Class cls, const char ***namesOut);
void st_freeMethodNames(const char **names, unsigned int count);
const char *st_getObjCTypeDescription(STObjCObject obj);
const char *st_copyMethodTypeEncoding(Class cls, const char *selectorName, BOOL isClassMethod);
/**
 Performs one allocation and one initializer invocation under Objective-C ARC.
 A non-null return value is retained; Swift callers must consume it with
 Unmanaged.takeRetainedValue(). The wrapper-owned receiver remains in the
 catch scope so ARC also releases it after an initializer exception. Error and
 exception strings are malloc-owned.
 */
STObjCObject st_alloc_init_object_unsigned_long_long_catching(Class cls, SEL selector, STObjCObject arg1, unsigned long long arg2, const char **exceptionOut);
STObjCObject st_alloc_init_object_object_error_object_catching(Class cls, SEL selector, STObjCObject arg1, STObjCObject arg2, const char **errorOut, STObjCObject arg4, const char **exceptionOut);
STObjCObject st_alloc_init_object_error_catching(Class cls, SEL selector, STObjCObject arg1, const char **errorOut, const char **exceptionOut);
void st_invokeVoidPointerBoolPointerBlockCatching(STObjCObject target, SEL selector, const void *arg1, BOOL arg2, STObjCObject arg3, STObjCObject arg4, const char **exceptionOut);
void st_set_indigo_mouse_factory(void *function);
void st_set_indigo_trackpad_factory(void *function);
void *st_create_indigo_touch_message(CGPoint point, CGSize screenPointSize, int direction, size_t *messageSizeOut, const char **errorOut);
void *st_create_indigo_two_finger_touch_message(CGPoint finger1, CGPoint finger2, CGSize screenPointSize, int direction, size_t *messageSizeOut, const char **errorOut);
void *st_create_indigo_direct_touch_message(const CGPoint *points, const uint32_t *identifiers, const uint8_t *phases, size_t contactCount, CGSize screenPointSize, size_t *messageSizeOut, const char **errorOut);
/**
 Both functions consume the malloc-owned message at entry. The caller must not
 access or free it afterward. The private client receives freeWhenDone=NO. A
 lease releases the message on a pre-submission failure or after completion;
 the completion block keeps that lease alive across a synchronous timeout. If
 submission throws, the transfer state is unknowable and the allocation is
 quarantined until a later completion, rather than risking a use-after-free. A
 timeout means submission began but the final delivery outcome is unknown.
 detailOut is malloc-owned.

 The asynchronous function also consumes context. completion consumes it on
 the first result; releaseContext is the fallback if no result is delivered.
 The completion detail string is borrowed for the callback duration.
 */
STHIDSendStatus st_submit_owned_hid_message_and_wait(STObjCObject target, void *message, double timeoutSeconds, const char **detailOut);
void st_submit_owned_hid_message_async(STObjCObject target, void *message, void *context, STHIDSendCompletionFunc completion, STHIDSendContextReleaseFunc releaseContext);
const char *st_copy_indigo_message_description(void *message);
void st_call_swift_digitizer_touch(void *function, STObjCObject digitizerView, const void *touchEvent, STObjCObject hidClient);
void st_call_swift_display_connect(void *function, STObjCObject displayView, STObjCObject screen, unsigned long inputs);
