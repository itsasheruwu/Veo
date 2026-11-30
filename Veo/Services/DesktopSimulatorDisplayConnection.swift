import AppKit
import IOSurface
import ObjectiveC

/// Optional bridge to the active Xcode. The sidebar can still preview the
/// device through simctl when a compatible framebuffer connection is unavailable.
final class DesktopSimulatorDisplayConnection: @unchecked Sendable {
    struct Frame {
        let surface: IOSurface
        let orientation: CGImagePropertyOrientation
    }

    private let io: NSObject
    private let screen: NSObject
    private let callbackID = NSUUID()
    private let input: Input?
    private let unregisterDamage: Selector?

    private init(io: NSObject, screen: NSObject, input: Input?) {
        self.io = io
        self.screen = screen
        self.input = input

        let register = NSSelectorFromString("registerCallbackWithUUID:damageRectanglesCallback:")
        let unregister = NSSelectorFromString("unregisterDamageRectanglesCallbackWithUUID:")
        if screen.responds(to: register), screen.responds(to: unregister) {
            let callback: @convention(block) (NSArray) -> Void = { _ in }
            screen.perform(register, with: callbackID, with: callback)
            unregisterDamage = unregister
        } else {
            unregisterDamage = nil
        }
    }

    deinit {
        if let unregisterDamage {
            screen.perform(unregisterDamage, with: callbackID)
        }
    }

    var acceptsTouch: Bool { input != nil }
    var acceptsKeyboard: Bool { input?.keyboard != nil }

    func frame() -> Frame? {
        guard let surface = (Self.object(screen, "framebufferSurface") ?? Self.object(screen, "ioSurface")) as? IOSurface else {
            return nil
        }
        let properties = Self.object(screen, "screenProperties") as? NSObject
        let orientationSelector = NSSelectorFromString("uiOrientation")
        let orientation: CGImagePropertyOrientation
        if let properties, properties.responds(to: orientationSelector) {
            typealias Getter = @convention(c) (NSObject, Selector) -> UInt32
            let getter = unsafeBitCast(properties.method(for: orientationSelector), to: Getter.self)
            switch getter(properties, orientationSelector) {
            case 2: orientation = .down
            case 3: orientation = .right
            case 4: orientation = .left
            default: orientation = .up
            }
        } else {
            orientation = .up
        }
        return Frame(surface: surface, orientation: orientation)
    }

    func touch(at position: CGPoint, down: Bool) {
        input?.touch(at: position, down: down)
    }

    func key(_ event: NSEvent) {
        input?.key(event)
    }

    static func connect(deviceID: String) -> DesktopSimulatorDisplayConnection? {
        guard let uuid = UUID(uuidString: deviceID),
              let developerDirectory = selectedDeveloperDirectory(),
              let device = lookupDevice(id: uuid, developerDirectory: developerDirectory),
              let io = object(device, "io") as? NSObject,
              let ports = (object(io, "deviceIOPorts") ?? object(io, "ioPorts")) as? [NSObject]
        else { return nil }

        let screens = ports.compactMap { port -> NSObject? in
            guard object(port, "portIdentifier") as? String == "com.apple.framebuffer.display" else { return nil }
            return object(port, "descriptor") as? NSObject
        }
        let primary = screens.first { screen in
            let properties = object(screen, "screenProperties") as? NSObject
            return object(properties, "deviceName") as? String == "primary"
        } ?? screens.first { screen in
            object(screen, "framebufferSurface") != nil || object(screen, "ioSurface") != nil
        }
        guard let primary else { return nil }

        return DesktopSimulatorDisplayConnection(
            io: io,
            screen: primary,
            input: Input(device: device, developerDirectory: developerDirectory)
        )
    }

    private static func object(_ target: NSObject?, _ name: String) -> AnyObject? {
        let selector = NSSelectorFromString(name)
        guard let target, target.responds(to: selector) else { return nil }
        return target.perform(selector)?.takeUnretainedValue()
    }

    private static func lookupDevice(id: UUID, developerDirectory: String) -> NSObject? {
        let framework = "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/CoreSimulator"
        guard Libraries.load(framework, flags: RTLD_NOW | RTLD_GLOBAL) != nil else { return nil }

        let contextSelector = NSSelectorFromString("sharedServiceContextForDeveloperDir:error:")
        typealias MakeContext = @convention(c) (AnyClass, Selector, NSString, UnsafeMutablePointer<Unmanaged<NSError>?>?) -> Unmanaged<NSObject>?
        guard let contextClass: AnyClass = NSClassFromString("SimServiceContext"),
              let contextMethod = class_getClassMethod(contextClass, contextSelector)
        else { return nil }
        let makeContext = unsafeBitCast(method_getImplementation(contextMethod), to: MakeContext.self)
        guard let context = makeContext(contextClass, contextSelector, developerDirectory as NSString, nil)?.takeUnretainedValue()
        else { return nil }

        let setSelector = NSSelectorFromString("defaultDeviceSetWithError:")
        typealias GetDeviceSet = @convention(c) (NSObject, Selector, UnsafeMutablePointer<Unmanaged<NSError>?>?) -> Unmanaged<NSObject>?
        guard context.responds(to: setSelector) else { return nil }
        let getDeviceSet = unsafeBitCast(context.method(for: setSelector), to: GetDeviceSet.self)
        let set = getDeviceSet(context, setSelector, nil)?.takeUnretainedValue()
        guard let devices = object(set, "devices") as? [NSObject] else { return nil }
        return devices.first { object($0, "UDID") as? UUID == id }
    }

    private static func selectedDeveloperDirectory() -> String? {
        if let directory = ProcessInfo.processInfo.environment["DEVELOPER_DIR"], !directory.isEmpty {
            let url = URL(fileURLWithPath: directory, isDirectory: true)
            return url.pathExtension == "app" ? url.appendingPathComponent("Contents/Developer").path : url.path
        }

        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        process.arguments = ["-p"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let directory = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !directory.isEmpty
        else { return nil }
        return directory
    }

    private enum Libraries {
        private static let lock = NSLock()
        private static var handles: [String: UnsafeMutableRawPointer] = [:]

        static func load(_ path: String, flags: Int32 = RTLD_NOW | RTLD_LOCAL) -> UnsafeMutableRawPointer? {
            lock.lock()
            defer { lock.unlock() }
            if let handle = handles[path] { return handle }

            // Objective-C classes and function pointers live for the process.
            // Keep one handle per library while allowing failed loads to retry.
            let handle = dlopen(path, flags)
            handles[path] = handle
            return handle
        }
    }

    private final class Input {
        fileprivate typealias KeyboardMessage = @convention(c) (NSEvent) -> UnsafeMutableRawPointer?
        private typealias SendMessage = @convention(c) (NSObject, Selector, UnsafeMutableRawPointer, Bool, DispatchQueue?, (@convention(block) (NSError?) -> Void)?) -> Void

        private let client: NSObject
        private let digitizer: Digitizer
        fileprivate let keyboard: KeyboardMessage?
        private let sendMessage: SendMessage
        private let sendSelector = NSSelectorFromString("sendWithMessage:freeWhenDone:completionQueue:completion:")

        init?(device: NSObject, developerDirectory: String) {
            let developer = URL(fileURLWithPath: developerDirectory, isDirectory: true)
            let path = "SimulatorKit.framework/SimulatorKit"
            let locations = [
                developer.deletingLastPathComponent().appendingPathComponent("SharedFrameworks/" + path),
                developer.appendingPathComponent("Library/PrivateFrameworks/" + path)
            ]
            guard let library = locations.lazy.compactMap({ Libraries.load($0.path) }).first,
                  let clientClass = NSClassFromString("SimulatorKit.SimDeviceLegacyHIDClient") as? NSObject.Type,
                  let digitizer = Digitizer(simulatorKit: library)
            else { return nil }

            let initSelector = NSSelectorFromString("initWithDevice:error:")
            guard let initMethod = class_getInstanceMethod(clientClass, initSelector),
                  let allocated = clientClass.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() as? NSObject
            else { return nil }
            typealias Initialize = @convention(c) (NSObject, Selector, NSObject, UnsafeMutablePointer<Unmanaged<NSError>?>?) -> Unmanaged<NSObject>?
            let initialize = unsafeBitCast(method_getImplementation(initMethod), to: Initialize.self)
            guard let client = initialize(allocated, initSelector, device, nil)?.takeRetainedValue(),
                  client.responds(to: sendSelector)
            else { return nil }

            self.client = client
            self.digitizer = digitizer
            keyboard = dlsym(library, "IndigoHIDMessageForKeyboardNSEvent").map { unsafeBitCast($0, to: KeyboardMessage.self) }
            sendMessage = unsafeBitCast(client.method(for: sendSelector), to: SendMessage.self)
        }

        func touch(at position: CGPoint, down: Bool) {
            send(digitizer.message(at: position, down: down))
        }

        func key(_ event: NSEvent) {
            send(keyboard?(event))
        }

        private func send(_ message: UnsafeMutableRawPointer?) {
            guard let message else { return }
            sendMessage(client, sendSelector, message, true, nil, nil)
        }
    }

    private struct Digitizer {
        private typealias CreateDigitizer = @convention(c) (OpaquePointer?, UInt64, UInt32, UInt32, UInt32, UInt32, UInt32, Double, Double, Double, Double, Double, UInt32, UInt32, UInt32) -> Unmanaged<CFTypeRef>?
        private typealias CreateFinger = @convention(c) (OpaquePointer?, UInt64, UInt32, UInt32, UInt32, Double, Double, Double, Double, Double, UInt32, UInt32, UInt32) -> Unmanaged<CFTypeRef>?
        private typealias AppendEvent = @convention(c) (CFTypeRef, CFTypeRef, UInt32) -> Void
        private typealias MakeMessage = @convention(c) (CFTypeRef) -> UnsafeMutableRawPointer?

        private let createDigitizer: CreateDigitizer
        private let createFinger: CreateFinger
        private let append: AppendEvent
        private let makeMessage: MakeMessage

        init?(simulatorKit: UnsafeMutableRawPointer) {
            guard let ioKit = Libraries.load("/System/Library/Frameworks/IOKit.framework/IOKit"),
                  let digitizer = dlsym(ioKit, "IOHIDEventCreateDigitizerEvent"),
                  let finger = dlsym(ioKit, "IOHIDEventCreateDigitizerFingerEvent"),
                  let appendEvent = dlsym(ioKit, "IOHIDEventAppendEvent"),
                  let message = dlsym(simulatorKit, "IndigoHIDMessageForTrackpadEventFromHIDEventRef")
            else { return nil }
            createDigitizer = unsafeBitCast(digitizer, to: CreateDigitizer.self)
            createFinger = unsafeBitCast(finger, to: CreateFinger.self)
            append = unsafeBitCast(appendEvent, to: AppendEvent.self)
            makeMessage = unsafeBitCast(message, to: MakeMessage.self)
        }

        func message(at point: CGPoint, down: Bool) -> UnsafeMutableRawPointer? {
            let timestamp = mach_absolute_time()
            let hand: UInt32 = 2
            let contact: UInt32 = down ? 1 : 0
            let touchAndPosition: UInt32 = 0x06
            let flags = touchAndPosition | contact
            guard let collection = createDigitizer(nil, timestamp, hand, 0, 1, flags, 0, point.x, point.y, 0, 0, 0, contact, contact, 0)?.takeRetainedValue(),
                  let finger = createFinger(nil, timestamp, 0, 1, flags, point.x, point.y, 0, 0, 0, contact, contact, 0)?.takeRetainedValue()
            else { return nil }
            append(collection, finger, 0)
            guard let message = makeMessage(collection) else { return nil }

            // Indigo's trackpad encoder builds an integrated digitizer report.
            // Retarget its collection and finger records to the simulated screen.
            let size = malloc_size(message)
            guard size >= 0x110 else {
                free(message)
                return nil
            }
            let screenDigitizer: UInt32 = 0x32
            message.storeBytes(of: screenDigitizer, toByteOffset: 0x6c, as: UInt32.self)
            message.storeBytes(of: screenDigitizer, toByteOffset: 0x10c, as: UInt32.self)
            return message
        }
    }
}
