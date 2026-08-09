#import "IndigoMessageBuilder.h"

#import <mach/mach_time.h>
#import <malloc/malloc.h>
#import <stddef.h>
#import <dlfcn.h>

static const unsigned int STButtonEventTypeDown = 0x1;
static const unsigned int STButtonEventTypeUp = 0x2;
static const unsigned int STTouchTarget = 0x32;
enum {
    // SimulatorKit's private message uses 0xA0-byte slots; this is not sizeof(IndigoPayload).
    STIndigoWirePayloadStride = 0xA0,
    STMaximumDirectTouchContacts = 10,
    STPrimaryTouchPayloadOffset = offsetof(IndigoMessage, payload.event.touch),
    STPrimaryFingerXOffset = offsetof(IndigoMessage, payload.event.touch.xRatio),
    STPrimaryFingerYOffset = offsetof(IndigoMessage, payload.event.touch.yRatio),
    STDigitizerTouchXOffset = STPrimaryFingerXOffset + STIndigoWirePayloadStride,
    STDigitizerTouchYOffset = STPrimaryFingerYOffset + STIndigoWirePayloadStride,
    STSecondaryFingerXOffset = STPrimaryFingerXOffset + (STIndigoWirePayloadStride * 2),
    STSecondaryFingerYOffset = STPrimaryFingerYOffset + (STIndigoWirePayloadStride * 2),
    STTouchTargetOffset = offsetof(IndigoMessage, payload.event.touch.field11),
    STSingleTouchSeedMinimumSize = STPrimaryTouchPayloadOffset + sizeof(IndigoTouch),
    STTwoFingerMessageMinimumSize = STSecondaryFingerYOffset + sizeof(double),
    STDirectTouchMessageMinimumSize = STTouchTargetOffset + sizeof(uint32_t),
    STSingleTouchMessageSize = offsetof(IndigoMessage, payload) + (STIndigoWirePayloadStride * 2),
};
static STIndigoMessageForMouseNSEventFunc STMouseFactory = NULL;
static STIndigoMessageForTrackpadEventFunc STTrackpadFactory = NULL;

_Static_assert(sizeof(double) == 8, "Indigo coordinate width changed");
_Static_assert(STPrimaryTouchPayloadOffset == 0x30, "primary touch payload offset changed");
_Static_assert(STPrimaryFingerXOffset == 0x3C, "primary finger X offset changed");
_Static_assert(STPrimaryFingerYOffset == 0x44, "primary finger Y offset changed");
_Static_assert(STTouchTargetOffset == 0x6C, "touch target offset changed");
_Static_assert(STDigitizerTouchXOffset == 0xDC, "digitizer X offset changed");
_Static_assert(STDigitizerTouchYOffset == 0xE4, "digitizer Y offset changed");
_Static_assert(STSecondaryFingerXOffset == 0x17C, "secondary finger X offset changed");
_Static_assert(STSecondaryFingerYOffset == 0x184, "secondary finger Y offset changed");
_Static_assert(STSingleTouchSeedMinimumSize == 0xA0, "single-touch seed minimum size changed");
_Static_assert(STTwoFingerMessageMinimumSize == 0x18C, "two-finger message minimum size changed");
_Static_assert(STDirectTouchMessageMinimumSize == 0x70, "Direct Touch message minimum size changed");
_Static_assert(STSingleTouchMessageSize == 0x160, "single-touch message size changed");

typedef const void *STIOHIDEventRef;
typedef STIOHIDEventRef (*STIOHIDEventCreateDigitizerEventFunc)(
    CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t,
    double, double, double, double, double, bool, bool, uint32_t
);
typedef STIOHIDEventRef (*STIOHIDEventCreateDigitizerFingerEventFunc)(
    CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t,
    double, double, double, double, double, bool, bool, uint32_t
);
typedef void (*STIOHIDEventAppendEventFunc)(STIOHIDEventRef, STIOHIDEventRef, uint32_t);

typedef struct {
    double primaryX;
    double primaryY;
    double digitizerX;
    double digitizerY;
    double secondaryX;
    double secondaryY;
} STTwoFingerCoordinates;

#pragma mark - IndigoMessageBuilder

static unsigned int st_eventTypeForDirection(int direction) {
    return direction == 2 ? STButtonEventTypeUp : STButtonEventTypeDown;
}

static CGPoint st_screenRatioFromPoint(CGPoint point, CGSize screenPointSize) {
    return CGPointMake(point.x / screenPointSize.width, point.y / screenPointSize.height);
}

static void st_reset_builder_outputs(size_t *messageSizeOut, const char **errorOut) {
    if (messageSizeOut != NULL) {
        *messageSizeOut = 0;
    }
    if (errorOut != NULL) {
        *errorOut = NULL;
    }
}

static bool st_range_fits(size_t bufferSize, size_t offset, size_t length) {
    return offset <= bufferSize && length <= bufferSize - offset;
}

static bool st_copy_message_bytes(const void *message, size_t messageSize, size_t offset, void *destination, size_t length) {
    if (message == NULL || destination == NULL || !st_range_fits(messageSize, offset, length)) {
        return false;
    }
    memcpy(destination, (const char *)message + offset, length);
    return true;
}

static bool st_write_message_bytes(void *message, size_t messageSize, size_t offset, const void *source, size_t length) {
    if (message == NULL || source == NULL || !st_range_fits(messageSize, offset, length)) {
        return false;
    }
    memcpy((char *)message + offset, source, length);
    return true;
}

static bool st_write_double(void *message, size_t messageSize, size_t offset, double value) {
    return st_write_message_bytes(message, messageSize, offset, &value, sizeof(value));
}

static bool st_read_double(const void *message, size_t messageSize, size_t offset, double *valueOut) {
    return st_copy_message_bytes(message, messageSize, offset, valueOut, sizeof(*valueOut));
}

static void st_set_error(const char **errorOut, const char *message) {
    if (errorOut != NULL) {
        *errorOut = strdup(message);
    }
}

static void st_set_undersized_factory_error(const char **errorOut, const char *factoryName, size_t actualSize, size_t requiredSize) {
    if (errorOut == NULL) {
        return;
    }
    NSString *message = [NSString stringWithFormat:
        @"%s returned undersized allocation: need at least 0x%zx bytes, got 0x%zx",
        factoryName,
        requiredSize,
        actualSize
    ];
    *errorOut = strdup(message.UTF8String);
}

static bool st_patch_two_finger_coordinates(void *message, size_t messageSize, CGPoint ratio1, CGPoint ratio2) {
    return st_write_double(message, messageSize, STPrimaryFingerXOffset, ratio1.x) &&
        st_write_double(message, messageSize, STPrimaryFingerYOffset, ratio1.y) &&
        st_write_double(message, messageSize, STDigitizerTouchXOffset, ratio1.x) &&
        st_write_double(message, messageSize, STDigitizerTouchYOffset, ratio1.y) &&
        st_write_double(message, messageSize, STSecondaryFingerXOffset, ratio2.x) &&
        st_write_double(message, messageSize, STSecondaryFingerYOffset, ratio2.y);
}

static bool st_read_two_finger_coordinates(const void *message, size_t messageSize, STTwoFingerCoordinates *coordinatesOut) {
    return st_read_double(message, messageSize, STPrimaryFingerXOffset, &coordinatesOut->primaryX) &&
        st_read_double(message, messageSize, STPrimaryFingerYOffset, &coordinatesOut->primaryY) &&
        st_read_double(message, messageSize, STDigitizerTouchXOffset, &coordinatesOut->digitizerX) &&
        st_read_double(message, messageSize, STDigitizerTouchYOffset, &coordinatesOut->digitizerY) &&
        st_read_double(message, messageSize, STSecondaryFingerXOffset, &coordinatesOut->secondaryX) &&
        st_read_double(message, messageSize, STSecondaryFingerYOffset, &coordinatesOut->secondaryY);
}

void st_set_indigo_mouse_factory(void *function) {
    STMouseFactory = (STIndigoMessageForMouseNSEventFunc)function;
}

void st_set_indigo_trackpad_factory(void *function) {
    STTrackpadFactory = (STIndigoMessageForTrackpadEventFunc)function;
}

static STIndigoMessageForMouseNSEventFunc st_lookup_mouse_factory(const char **errorOut) {
    if (STMouseFactory == NULL && errorOut != NULL) {
        *errorOut = strdup("IndigoHIDMessageForMouseNSEvent not configured by the selected SimulatorKit loader");
    }
    return STMouseFactory;
}

static IndigoMessage *st_touch_message_with_payload(const IndigoTouch *payload, size_t *messageSizeOut, const char **errorOut) {
    IndigoMessage *message = calloc(1, STSingleTouchMessageSize);
    if (message == NULL) {
        st_set_error(errorOut, "failed to allocate single-touch Indigo message");
        return NULL;
    }
    message->innerSize = (unsigned int)STIndigoWirePayloadStride;
    message->eventType = IndigoEventTypeTouch;
    message->payload.field1 = 0x0000000b;
    message->payload.timestamp = mach_absolute_time();

    memcpy(&(message->payload.event.touch), payload, sizeof(IndigoTouch));

    char *destination = (char *)&(message->payload);
    char *source = destination;
    destination += STIndigoWirePayloadStride;
    memcpy(destination, source, STIndigoWirePayloadStride);

    IndigoPayload *second = (IndigoPayload *)destination;
    second->event.touch.field1 = 0x00000001;
    second->event.touch.field2 = 0x00000002;

    if (messageSizeOut != NULL) {
        *messageSizeOut = STSingleTouchMessageSize;
    }
    return message;
}

void *st_create_indigo_touch_message(CGPoint point, CGSize screenPointSize, int direction, size_t *messageSizeOut, const char **errorOut) {
    st_reset_builder_outputs(messageSizeOut, errorOut);
    STIndigoMessageForMouseNSEventFunc factory = st_lookup_mouse_factory(errorOut);
    if (factory == NULL) {
        return NULL;
    }

    CGPoint ratio = st_screenRatioFromPoint(point, screenPointSize);
    IndigoMessage *seed = factory(&ratio, NULL, STTouchTarget, st_eventTypeForDirection(direction), screenPointSize, 0);
    if (seed == NULL) {
        if (errorOut != NULL) {
            *errorOut = strdup("mouse factory returned NULL for single touch seed");
        }
        return NULL;
    }

    const size_t seedSize = malloc_size(seed);
    if (!st_range_fits(seedSize, 0, STSingleTouchSeedMinimumSize)) {
        st_set_undersized_factory_error(errorOut, "single-touch mouse factory", seedSize, STSingleTouchSeedMinimumSize);
        free(seed);
        return NULL;
    }

    if (!st_write_double(seed, seedSize, STPrimaryFingerXOffset, ratio.x) ||
        !st_write_double(seed, seedSize, STPrimaryFingerYOffset, ratio.y)) {
        st_set_error(errorOut, "failed to patch single-touch seed coordinates");
        free(seed);
        return NULL;
    }

    IndigoTouch touch = {0};
    if (!st_copy_message_bytes(seed, seedSize, STPrimaryTouchPayloadOffset, &touch, sizeof(touch))) {
        st_set_error(errorOut, "failed to copy single-touch seed payload");
        free(seed);
        return NULL;
    }

    IndigoMessage *message = st_touch_message_with_payload(&touch, messageSizeOut, errorOut);
    free(seed);
    return message;
}

void *st_create_indigo_two_finger_touch_message(CGPoint finger1, CGPoint finger2, CGSize screenPointSize, int direction, size_t *messageSizeOut, const char **errorOut) {
    st_reset_builder_outputs(messageSizeOut, errorOut);
    STIndigoMessageForMouseNSEventFunc factory = st_lookup_mouse_factory(errorOut);
    if (factory == NULL) {
        return NULL;
    }

    CGPoint ratio1 = st_screenRatioFromPoint(finger1, screenPointSize);
    CGPoint ratio2 = st_screenRatioFromPoint(finger2, screenPointSize);
    IndigoMessage *message = factory(&ratio1, &ratio2, STTouchTarget, st_eventTypeForDirection(direction), screenPointSize, 0);
    if (message == NULL) {
        if (errorOut != NULL) {
            *errorOut = strdup("mouse factory returned NULL for two-finger touch seed");
        }
        return NULL;
    }

    const size_t messageSize = malloc_size(message);
    if (!st_range_fits(messageSize, 0, STTwoFingerMessageMinimumSize)) {
        st_set_undersized_factory_error(errorOut, "two-finger mouse factory", messageSize, STTwoFingerMessageMinimumSize);
        free(message);
        return NULL;
    }
    if (!st_patch_two_finger_coordinates(message, messageSize, ratio1, ratio2)) {
        st_set_error(errorOut, "failed to patch two-finger coordinates");
        free(message);
        return NULL;
    }

    if (messageSizeOut != NULL) {
        *messageSizeOut = messageSize;
    }
    return message;
}

void *st_create_indigo_direct_touch_message(const CGPoint *points, const uint32_t *identifiers, const uint8_t *phases, size_t contactCount, CGSize screenPointSize, size_t *messageSizeOut, const char **errorOut) {
    st_reset_builder_outputs(messageSizeOut, errorOut);
    if (contactCount < 1 || contactCount > STMaximumDirectTouchContacts || points == NULL || identifiers == NULL || phases == NULL) {
        if (errorOut != NULL) {
            *errorOut = strdup("direct touch requires between one and ten contacts");
        }
        return NULL;
    }
    if (STTrackpadFactory == NULL) {
        if (errorOut != NULL) {
            *errorOut = strdup("IndigoHIDMessageForTrackpadEventFromHIDEventRef not configured by the selected SimulatorKit loader");
        }
        return NULL;
    }

    STIOHIDEventCreateDigitizerEventFunc createDigitizer =
        (STIOHIDEventCreateDigitizerEventFunc)dlsym(RTLD_DEFAULT, "IOHIDEventCreateDigitizerEvent");
    STIOHIDEventCreateDigitizerFingerEventFunc createFinger =
        (STIOHIDEventCreateDigitizerFingerEventFunc)dlsym(RTLD_DEFAULT, "IOHIDEventCreateDigitizerFingerEvent");
    STIOHIDEventAppendEventFunc appendEvent =
        (STIOHIDEventAppendEventFunc)dlsym(RTLD_DEFAULT, "IOHIDEventAppendEvent");
    if (createDigitizer == NULL || createFinger == NULL || appendEvent == NULL) {
        if (errorOut != NULL) {
            *errorOut = strdup("required IOHID digitizer symbols are unavailable");
        }
        return NULL;
    }

    bool hasActiveContact = false;
    for (size_t index = 0; index < contactCount; index++) {
        if (phases[index] != 2) {
            hasActiveContact = true;
            break;
        }
    }
    const uint32_t parentMask = hasActiveContact ? 0x07 : 0x06;
    const CGPoint parentRatio = st_screenRatioFromPoint(points[0], screenPointSize);
    const uint64_t timestamp = mach_absolute_time();
    STIOHIDEventRef parent = createDigitizer(
        kCFAllocatorDefault, timestamp, 2, 0, identifiers[0], parentMask, 0,
        parentRatio.x, parentRatio.y, 0, 0, 0, hasActiveContact, hasActiveContact, 0
    );
    if (parent == NULL) {
        if (errorOut != NULL) {
            *errorOut = strdup("failed to create IOHID digitizer parent event");
        }
        return NULL;
    }

    for (size_t index = 0; index < contactCount; index++) {
        const bool active = phases[index] != 2;
        const uint32_t mask = active ? 0x07 : 0x06;
        const CGPoint ratio = st_screenRatioFromPoint(points[index], screenPointSize);
        STIOHIDEventRef finger = createFinger(
            kCFAllocatorDefault, timestamp, (uint32_t)index, identifiers[index], mask,
            ratio.x, ratio.y, 0, 0, 0, active, active, 0
        );
        if (finger == NULL) {
            CFRelease(parent);
            if (errorOut != NULL) {
                *errorOut = strdup("failed to create IOHID digitizer finger event");
            }
            return NULL;
        }
        appendEvent(parent, finger, 0);
        CFRelease(finger);
    }

    void *message = STTrackpadFactory(parent);
    CFRelease(parent);
    if (message == NULL) {
        if (errorOut != NULL) {
            *errorOut = strdup("trackpad factory rejected IOHID digitizer collection");
        }
        return NULL;
    }

    const size_t messageSize = malloc_size(message);
    if (!st_range_fits(messageSize, STTouchTargetOffset, sizeof(uint32_t))) {
        st_set_undersized_factory_error(errorOut, "trackpad factory", messageSize, STDirectTouchMessageMinimumSize);
        free(message);
        return NULL;
    }
    size_t targetOffset = STTouchTargetOffset;
    while (st_range_fits(messageSize, targetOffset, sizeof(uint32_t))) {
        const uint32_t target = STTouchTarget;
        if (!st_write_message_bytes(message, messageSize, targetOffset, &target, sizeof(target))) {
            break;
        }
        if (targetOffset > SIZE_MAX - STIndigoWirePayloadStride) {
            break;
        }
        targetOffset += STIndigoWirePayloadStride;
    }
    if (messageSizeOut != NULL) {
        *messageSizeOut = messageSize;
    }
    return message;
}

const char *st_copy_indigo_message_description(void *message) {
    if (message == NULL) {
        return strdup("message=NULL");
    }

    const size_t size = malloc_size(message);
    NSMutableString *description = [NSMutableString stringWithFormat:@"size=0x%zx", size];
    if (!st_range_fits(size, 0, sizeof(IndigoMessage))) {
        [description appendString:@" layout=truncated"];
        return strdup(description.UTF8String);
    }

    IndigoMessage snapshot = {0};
    if (!st_copy_message_bytes(message, size, 0, &snapshot, sizeof(snapshot))) {
        [description appendString:@" layout=unreadable"];
        return strdup(description.UTF8String);
    }

    [description appendFormat:
        @" innerSize=0x%x eventType=0x%02x payload.field1=0x%x xRatio=%.6f yRatio=%.6f touch={field1=0x%x field2=0x%x field3=0x%x field9=0x%x field10=0x%x field11=0x%x field12=0x%x field13=0x%x}",
        snapshot.innerSize,
        snapshot.eventType,
        snapshot.payload.field1,
        snapshot.payload.event.touch.xRatio,
        snapshot.payload.event.touch.yRatio,
        snapshot.payload.event.touch.field1,
        snapshot.payload.event.touch.field2,
        snapshot.payload.event.touch.field3,
        snapshot.payload.event.touch.field9,
        snapshot.payload.event.touch.field10,
        snapshot.payload.event.touch.field11,
        snapshot.payload.event.touch.field12,
        snapshot.payload.event.touch.field13
    ];

    STTwoFingerCoordinates coordinates = {0};
    if (st_range_fits(size, 0, STTwoFingerMessageMinimumSize) &&
        st_read_two_finger_coordinates(message, size, &coordinates)) {
        [description appendFormat:@" multiTouch={finger1=(%.6f,%.6f) digitizer=(%.6f,%.6f) finger2=(%.6f,%.6f)}",
         coordinates.primaryX,
         coordinates.primaryY,
         coordinates.digitizerX,
         coordinates.digitizerY,
         coordinates.secondaryX,
         coordinates.secondaryY];
    }

    return strdup(description.UTF8String);
}
