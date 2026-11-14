import CGlidexShim
import CoreGraphics
import Darwin
import Testing

@Suite("Indigo message builder allocation safety", .serialized)
struct IndigoMessageBuilderAllocationTests {
    @Test("single-touch builder rejects an undersized factory seed")
    func singleTouchRejectsUndersizedSeed() {
        installMouseFactory(shortMouseFactory)
        defer { st_set_indigo_mouse_factory(nil) }

        var messageSize = Int.max
        var errorCString: UnsafePointer<CChar>?
        let message = st_create_indigo_touch_message(
            CGPoint(x: 100, y: 200),
            CGSize(width: 400, height: 800),
            1,
            testTouchTarget,
            &messageSize,
            &errorCString
        )
        defer {
            if let message { free(message) }
            freeCString(errorCString)
        }

        #expect(message == nil)
        #expect(messageSize == 0)
        #expect(errorCString.map(String.init(cString:))?.contains("single-touch mouse factory returned undersized allocation") == true)
    }

    @Test("single-touch builder preserves the private wire layout for a valid seed")
    func singleTouchLayout() throws {
        installMouseFactory(singleTouchMouseFactory)
        defer { st_set_indigo_mouse_factory(nil) }

        var messageSize = 0
        var errorCString: UnsafePointer<CChar>?
        let result = st_create_indigo_touch_message(
            CGPoint(x: 100, y: 200),
            CGSize(width: 400, height: 800),
            1,
            testTouchTarget,
            &messageSize,
            &errorCString
        )
        defer { freeCString(errorCString) }
        let message = try #require(result)
        defer { free(message) }

        #expect(errorCString == nil)
        #expect(messageSize >= singleTouchMessageSize)
        // Preserve opaque fields in both payloads and any framework extension bytes.
        #expect(message.load(fromByteOffset: 0xB0, as: UInt8.self) == 0xA5)
        #expect(message.load(fromByteOffset: 0x150, as: UInt8.self) == 0x5A)
        #expect(message.load(fromByteOffset: 0x170, as: UInt8.self) == 0xC3)
        #expect(readDouble(from: message, offset: 0x3C) == 0.25)
        #expect(readDouble(from: message, offset: 0x44) == 0.25)
        #expect(readDouble(from: message, offset: 0xDC) == 0.25)
        #expect(readDouble(from: message, offset: 0xE4) == 0.25)        // The caller's target reaches the framework factory unchanged.
        #expect(message.load(fromByteOffset: 0x6C, as: UInt32.self) == testTouchTarget)
    }

    @Test("two-finger builder rejects an undersized factory allocation")
    func twoFingerRejectsUndersizedAllocation() {
        installMouseFactory(shortMouseFactory)
        defer { st_set_indigo_mouse_factory(nil) }

        var messageSize = Int.max
        var errorCString: UnsafePointer<CChar>?
        let message = st_create_indigo_two_finger_touch_message(
            CGPoint(x: 100, y: 200),
            CGPoint(x: 300, y: 600),
            CGSize(width: 400, height: 800),
            1,
            testTouchTarget,
            &messageSize,
            &errorCString
        )
        defer {
            if let message { free(message) }
            freeCString(errorCString)
        }

        #expect(message == nil)
        #expect(messageSize == 0)
        #expect(errorCString.map(String.init(cString:))?.contains("two-finger mouse factory returned undersized allocation") == true)
    }

    @Test("description handles an undersized message without reading its layout")
    func descriptionHandlesUndersizedMessage() throws {
        let message = try #require(calloc(1, 1))
        defer { free(message) }

        let descriptionCString = try #require(st_copy_indigo_message_description(message))
        defer { free(UnsafeMutableRawPointer(mutating: descriptionCString)) }
        let description = String(cString: descriptionCString)

        #expect(description.contains("size=0x"))
        #expect(description.contains("layout=truncated"))
        #expect(!description.contains("multiTouch="))
    }

    @Test("two-finger builder preserves the private wire offsets and description coordinates")
    func twoFingerLayoutAndDescription() throws {
        installMouseFactory(twoFingerMouseFactory)
        defer { st_set_indigo_mouse_factory(nil) }

        var messageSize = 0
        var errorCString: UnsafePointer<CChar>?
        let result = st_create_indigo_two_finger_touch_message(
            CGPoint(x: 100, y: 200),
            CGPoint(x: 300, y: 600),
            CGSize(width: 400, height: 800),
            1,
            testTouchTarget,
            &messageSize,
            &errorCString
        )
        defer { freeCString(errorCString) }
        let message = try #require(result)
        defer { free(message) }

        #expect(errorCString == nil)
        #expect(messageSize >= twoFingerMessageMinimumSize)
        #expect(readDouble(from: message, offset: 0x3C) == 0.25)
        #expect(readDouble(from: message, offset: 0x44) == 0.25)
        #expect(readDouble(from: message, offset: 0xDC) == 0.25)
        #expect(readDouble(from: message, offset: 0xE4) == 0.25)
        #expect(readDouble(from: message, offset: 0x17C) == 0.75)
        #expect(readDouble(from: message, offset: 0x184) == 0.75)

        let descriptionCString = try #require(st_copy_indigo_message_description(message))
        defer { free(UnsafeMutableRawPointer(mutating: descriptionCString)) }
        let description = String(cString: descriptionCString)
        #expect(description.contains(
            "multiTouch={finger1=(0.250000,0.250000) digitizer=(0.250000,0.250000) finger2=(0.750000,0.750000)}"
        ))
    }
}

private typealias MouseFactory = @convention(c) (
    UnsafeMutablePointer<CGPoint>?,
    UnsafeMutablePointer<CGPoint>?,
    UInt32,
    UInt32,
    CGSize,
    UInt32
) -> UnsafeMutableRawPointer?

private let shortMouseFactory: MouseFactory = { _, _, _, _, _, _ in
    calloc(1, 1)
}

private let testTouchTarget: UInt32 = 0x4000_0001
private let singleTouchMessageSize = 0x160
private let twoFingerMessageMinimumSize = 0x18C

private let singleTouchMouseFactory: MouseFactory = { _, _, target, _, _, _ in
    guard let message = calloc(1, 0x180) else { return nil }
    message.storeBytes(of: UInt32(target), toByteOffset: 0x6C, as: UInt32.self)
    message.storeBytes(of: UInt8(0xA5), toByteOffset: 0xB0, as: UInt8.self)
    message.storeBytes(of: UInt8(0x5A), toByteOffset: 0x150, as: UInt8.self)
    message.storeBytes(of: UInt8(0xC3), toByteOffset: 0x170, as: UInt8.self)
    return message
}

private let twoFingerMouseFactory: MouseFactory = { _, _, _, _, _, _ in
    calloc(1, twoFingerMessageMinimumSize)
}

private func installMouseFactory(_ factory: MouseFactory) {
    st_set_indigo_mouse_factory(unsafeBitCast(factory, to: UnsafeMutableRawPointer.self))
}

private func freeCString(_ string: UnsafePointer<CChar>?) {
    if let string {
        free(UnsafeMutableRawPointer(mutating: string))
    }
}

private func readDouble(from message: UnsafeRawPointer, offset: Int) -> Double {
    var value = 0.0
    withUnsafeMutableBytes(of: &value) { destination in
        destination.copyBytes(from: UnsafeRawBufferPointer(
            start: message.advanced(by: offset),
            count: MemoryLayout<Double>.size
        ))
    }
    return value
}
