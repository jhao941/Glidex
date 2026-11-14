#import "CGlidexShim.h"
#import "IndigoMessageBuilder.h"
#import "IndigoWireFormat.h"

#import <Foundation/Foundation.h>
#import <objc/message.h>

typedef id NS_RETURNS_RETAINED (*STInitObjectUnsignedLongLongFunc)(
    id NS_RELEASES_ARGUMENT receiver,
    SEL selector,
    id arg1,
    unsigned long long arg2
);
typedef id NS_RETURNS_RETAINED (*STInitObjectObjectErrorObjectFunc)(
    id NS_RELEASES_ARGUMENT receiver,
    SEL selector,
    id arg1,
    id arg2,
    NSError *__autoreleasing *errorOut,
    id arg4
);
typedef id NS_RETURNS_RETAINED (*STInitObjectErrorFunc)(
    id NS_RELEASES_ARGUMENT receiver,
    SEL selector,
    id arg1,
    NSError *__autoreleasing *errorOut
);

static STObjCObject st_bridge_retained_object(id object) {
    return object == nil ? NULL : (STObjCObject)CFBridgingRetain(object);
}

static void st_copy_error_description(NSError *error, const char **errorOut) {
    if (errorOut != NULL && error != nil) {
        *errorOut = strdup(error.localizedDescription.UTF8String ?: "");
    }
}

static void st_copy_exception_reason(NSException *exception, const char **exceptionOut) {
    if (exceptionOut != NULL) {
        *exceptionOut = strdup(exception.reason.UTF8String ?: "");
    }
}

void *st_objc_msgSend(void) {
    return (void *)objc_msgSend;
}

const char *st_class_getName(Class cls) {
    return class_getName(cls);
}

Class st_object_getClass(STObjCObject object) {
    return object_getClass((__bridge id)object);
}

BOOL st_class_instancesRespondToSelector(Class cls, SEL selector) {
    return [cls instancesRespondToSelector:selector];
}

unsigned int st_copyMethodNames(Class cls, const char ***namesOut) {
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    if (count == 0 || methods == NULL) {
        *namesOut = NULL;
        return 0;
    }

    const char **buffer = calloc(count, sizeof(char *));
    for (unsigned int i = 0; i < count; i++) {
        SEL selector = method_getName(methods[i]);
        const char *name = sel_getName(selector);
        buffer[i] = name ? strdup(name) : strdup("");
    }
    free(methods);
    *namesOut = buffer;
    return count;
}

void st_freeMethodNames(const char **names, unsigned int count) {
    if (names == NULL) {
        return;
    }
    for (unsigned int i = 0; i < count; i++) {
        free((void *)names[i]);
    }
    free((void *)names);
}

const char *st_getObjCTypeDescription(STObjCObject obj) {
    if (obj == NULL) {
        return "nil";
    }
    return [[NSString stringWithFormat:@"%s", object_getClassName((__bridge id)obj)] UTF8String];
}

const char *st_copyMethodTypeEncoding(Class cls, const char *selectorName, BOOL isClassMethod) {
    if (cls == Nil || selectorName == NULL) {
        return NULL;
    }

    SEL selector = sel_registerName(selectorName);
    Method method = isClassMethod ? class_getClassMethod(cls, selector) : class_getInstanceMethod(cls, selector);
    if (method == NULL) {
        return NULL;
    }

    const char *encoding = method_getTypeEncoding(method);
    return encoding ? strdup(encoding) : NULL;
}

STObjCObject st_alloc_init_object_unsigned_long_long_catching(Class cls, SEL selector, STObjCObject arg1, unsigned long long arg2, const char **exceptionOut) {
    if (exceptionOut != NULL) {
        *exceptionOut = NULL;
    }
    // Keep our +1 outside @try so a caught initializer exception cannot skip ARC cleanup.
    id receiver = nil;
    @try {
        STInitObjectUnsignedLongLongFunc fn = (STInitObjectUnsignedLongLongFunc)objc_msgSend;
        receiver = [cls alloc];
        id object = fn(receiver, selector, (__bridge id)arg1, arg2);
        return st_bridge_retained_object(object);
    } @catch (NSException *exception) {
        receiver = nil;
        st_copy_exception_reason(exception, exceptionOut);
        return NULL;
    }
}

STObjCObject st_alloc_init_object_object_error_object_catching(Class cls, SEL selector, STObjCObject arg1, STObjCObject arg2, const char **errorOut, STObjCObject arg4, const char **exceptionOut) {
    if (errorOut != NULL) {
        *errorOut = NULL;
    }
    if (exceptionOut != NULL) {
        *exceptionOut = NULL;
    }
    id receiver = nil;
    NSError *error = nil;
    @try {
        STInitObjectObjectErrorObjectFunc fn = (STInitObjectObjectErrorObjectFunc)objc_msgSend;
        receiver = [cls alloc];
        id object = fn(
            receiver,
            selector,
            (__bridge id)arg1,
            (__bridge id)arg2,
            &error,
            (__bridge id)arg4
        );
        if (object == nil) {
            st_copy_error_description(error, errorOut);
        }
        return st_bridge_retained_object(object);
    } @catch (NSException *exception) {
        receiver = nil;
        st_copy_exception_reason(exception, exceptionOut);
        return NULL;
    }
}

STObjCObject st_alloc_init_object_error_catching(Class cls, SEL selector, STObjCObject arg1, const char **errorOut, const char **exceptionOut) {
    if (errorOut != NULL) {
        *errorOut = NULL;
    }
    if (exceptionOut != NULL) {
        *exceptionOut = NULL;
    }
    id receiver = nil;
    NSError *error = nil;
    @try {
        STInitObjectErrorFunc fn = (STInitObjectErrorFunc)objc_msgSend;
        receiver = [cls alloc];
        id object = fn(receiver, selector, (__bridge id)arg1, &error);
        if (object == nil) {
            st_copy_error_description(error, errorOut);
        }
        return st_bridge_retained_object(object);
    } @catch (NSException *exception) {
        receiver = nil;
        st_copy_exception_reason(exception, exceptionOut);
        return NULL;
    }
}

static const long STScreenTypeIntegrated = 0;

BOOL st_copy_integrated_screen_id(STObjCObject simDevice, uint32_t *screenIDOut) {
    if (simDevice == NULL || screenIDOut == NULL) {
        return NO;
    }
    SEL ioSelector = NSSelectorFromString(@"io");
    SEL portsSelector = NSSelectorFromString(@"ioPorts");
    SEL descriptorSelector = NSSelectorFromString(@"descriptor");
    SEL propertiesSelector = NSSelectorFromString(@"screenProperties");
    SEL screenTypeSelector = NSSelectorFromString(@"screenType");
    SEL screenIDSelector = NSSelectorFromString(@"screenID");
    typedef id (*ObjectGetter)(id, SEL);
    typedef long (*LongGetter)(id, SEL);
    typedef uint32_t (*UInt32Getter)(id, SEL);

    @try {
        id device = (__bridge id)simDevice;
        if (![device respondsToSelector:ioSelector]) {
            return NO;
        }
        id io = ((ObjectGetter)objc_msgSend)(device, ioSelector);
        if (![io respondsToSelector:portsSelector]) {
            return NO;
        }
        id ports = ((ObjectGetter)objc_msgSend)(io, portsSelector);
        if (![ports isKindOfClass:[NSArray class]]) {
            return NO;
        }
        for (id port in (NSArray *)ports) {
            if (![port respondsToSelector:descriptorSelector]) {
                continue;
            }
            id descriptor = ((ObjectGetter)objc_msgSend)(port, descriptorSelector);
            if (![descriptor respondsToSelector:propertiesSelector]) {
                continue;
            }
            id properties = ((ObjectGetter)objc_msgSend)(descriptor, propertiesSelector);
            if (![properties respondsToSelector:screenTypeSelector] ||
                ![properties respondsToSelector:screenIDSelector]) {
                continue;
            }
            if (((LongGetter)objc_msgSend)(properties, screenTypeSelector) != STScreenTypeIntegrated) {
                continue;
            }
            *screenIDOut = ((UInt32Getter)objc_msgSend)(properties, screenIDSelector);
            return YES;
        }
    } @catch (NSException *exception) {
        return NO;
    }
    return NO;
}
