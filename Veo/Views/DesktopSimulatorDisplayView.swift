import CoreImage
import MetalKit
import SwiftUI

struct DesktopSimulatorDisplayView: View {
    let deviceID: String
    let onOpen: () -> Void

    @State private var connection: DesktopSimulatorDisplayConnection?
    @State private var frame: DesktopSimulatorDisplayConnection.Frame?
    @State private var preview: NSImage?
    @State private var previewFailed = false
    @State private var isReturningHome = false
    @State private var homeFailed = false

    var body: some View {
        VStack(spacing: 10) {
            GeometryReader { geometry in
                ZStack {
                    if let connection, let frame {
                        let orientation = frame.orientation
                        let portrait = orientation == .up || orientation == .down
                        screen(DesktopSimulatorMetalSurface(connection: connection, frame: frame),
                               size: CGSize(width: portrait ? frame.surface.width : frame.surface.height,
                                            height: portrait ? frame.surface.height : frame.surface.width),
                               available: geometry.size)
                    } else if let preview {
                        screen(
                            Image(nsImage: preview)
                                .resizable()
                                .accessibilityLabel("Simulator screen preview"),
                            size: preview.size,
                            available: geometry.size
                        )
                    } else if previewFailed {
                        VStack(spacing: 8) {
                            Image(systemName: "iphone.slash")
                                .font(.system(size: 21))
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            Text("Simulator screen unavailable")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Button("Open in Xcode", action: onOpen)
                        }
                        .multilineTextAlignment(.center)
                    } else {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel("Connecting to Simulator")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if frame != nil || preview != nil {
                HStack(spacing: 8) {
                    Button {
                        Task { await returnHome() }
                    } label: {
                        Image(systemName: "house")
                            .font(.system(size: 12, weight: .medium))
                            .frame(width: 26, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .disabled(isReturningHome)
                    .help("Go to Home Screen")
                    .accessibilityLabel("Go to Simulator Home Screen")

                    if frame == nil || connection?.acceptsTouch != true {
                        Button("Open in Xcode for input", action: onOpen)
                            .buttonStyle(.link)
                            .font(.caption)
                    }
                }
            }
            if homeFailed {
                Text("Couldn’t return to the Home Screen")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: deviceID) {
            await displayDevice()
        }
    }

    @MainActor
    private func returnHome() async {
        guard !isReturningHome else { return }
        isReturningHome = true
        defer { isReturningHome = false }
        do {
            _ = try await DesktopSimulatorService.simctl(
                ["launch", deviceID, "com.apple.springboard"], timeout: 5
            )
            homeFailed = false
        } catch {
            homeFailed = true
        }
    }

    private func screen<Content: View>(_ content: Content, size: CGSize, available: CGSize) -> some View {
        let scale = min(available.width / max(1, size.width), available.height / max(1, size.height))
        return content
            .frame(width: size.width * scale, height: size.height * scale)
            .clipShape(.rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(.primary.opacity(0.1), lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }

    @MainActor
    private func displayDevice() async {
        connection = nil
        frame = nil
        preview = nil
        previewFailed = false
        let currentDevice = deviceID
        while !Task.isCancelled {
            if MTLCreateSystemDefaultDevice() != nil {
                let native = await Task.detached(priority: .userInitiated) {
                    DesktopSimulatorDisplayConnection.connect(deviceID: currentDevice)
                }.value
                if let native, !Task.isCancelled {
                    await stream(native)
                }
            }
            guard !Task.isCancelled else { return }
            await loadPreview(deviceID: currentDevice)
        }
    }

    @MainActor
    private func stream(_ native: DesktopSimulatorDisplayConnection) async {
        var missingFrames = 0
        connection = native
        defer {
            connection = nil
            frame = nil
        }
        while !Task.isCancelled, missingFrames < 8 {
            let current = await Task.detached(priority: .userInitiated) { native.frame() }.value
            guard !Task.isCancelled else { return }
            if let current {
                if frame.map({ IOSurfaceGetID($0.surface) }) != IOSurfaceGetID(current.surface)
                    || frame?.orientation != current.orientation {
                    frame = current
                }
                missingFrames = 0
            } else {
                missingFrames += 1
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    @MainActor
    private func loadPreview(deviceID: String) async {
        // Retry the native connection periodically while a simulator is starting
        // or after its display becomes available again.
        for _ in 0..<8 {
            guard !Task.isCancelled else { return }
            let data = try? await DesktopSimulatorService.simctl(
                ["io", deviceID, "screenshot", "--type=jpeg", "-"], timeout: 3
            )
            guard !Task.isCancelled else { return }
            if let data, let screenshot = NSImage(data: data) {
                preview = screenshot
                previewFailed = false
            } else if preview == nil {
                previewFailed = true
            }
            try? await Task.sleep(for: .milliseconds(600))
        }
    }
}

private struct DesktopSimulatorMetalSurface: NSViewRepresentable {
    let connection: DesktopSimulatorDisplayConnection
    let frame: DesktopSimulatorDisplayConnection.Frame

    func makeNSView(context: Context) -> DesktopSimulatorMetalView {
        let view = DesktopSimulatorMetalView()
        view.update(connection, frame: frame)
        return view
    }

    func updateNSView(_ view: DesktopSimulatorMetalView, context: Context) {
        view.update(connection, frame: frame)
    }
}

private final class DesktopSimulatorMetalView: MTKView, MTKViewDelegate {
    private var connection: DesktopSimulatorDisplayConnection?
    private var simulatorFrame: DesktopSimulatorDisplayConnection.Frame?
    private var renderedSurface: IOSurface?
    private var renderedSeed: UInt32?
    private var renderContext: CIContext?
    private var commandQueue: MTLCommandQueue?
    private var contact: CGPoint?
    private var pressedKeys: [UInt16: NSEvent] = [:]
    private let displayColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    init() {
        let metalDevice = MTLCreateSystemDefaultDevice()
        super.init(frame: .zero, device: metalDevice)
        if let metalDevice {
            renderContext = CIContext(mtlDevice: metalDevice, options: [.cacheIntermediates: false])
            commandQueue = metalDevice.makeCommandQueue()
        }

        framebufferOnly = false
        preferredFramesPerSecond = 30
        delegate = self
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Simulator screen")
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }

    func update(_ connection: DesktopSimulatorDisplayConnection, frame: DesktopSimulatorDisplayConnection.Frame) {
        if self.connection !== connection {
            finishInput()
            setAccessibilityHelp(connection.acceptsKeyboard ? "Click to focus keyboard input." : nil)
        }
        if simulatorFrame?.orientation != frame.orientation {
            finishInput()
            renderedSeed = nil
        }
        self.connection = connection
        simulatorFrame = frame
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        renderedSeed = nil
    }

    func draw(in view: MTKView) {
        guard let frame = simulatorFrame, let renderContext, let commandQueue else { return }
        let surface = frame.surface
        let seed = IOSurfaceGetSeed(surface)
        guard renderedSurface !== surface || renderedSeed != seed,
              let drawable = currentDrawable,
              let command = commandQueue.makeCommandBuffer()
        else { return }

        let source = CIImage(ioSurface: surface).oriented(frame.orientation)
        guard source.extent.width > 0, source.extent.height > 0 else { return }
        let pixels = CGSize(width: drawable.texture.width, height: drawable.texture.height)
        let destination = CGRect(origin: .zero, size: pixels)
        let image = source.transformed(by: CGAffineTransform(
            scaleX: destination.width / source.extent.width,
            y: destination.height / source.extent.height
        ))
        renderContext.render(image, to: drawable.texture, commandBuffer: command, bounds: destination, colorSpace: displayColorSpace)
        command.present(drawable)
        command.commit()
        renderedSurface = surface
        renderedSeed = seed
    }

    override var acceptsFirstResponder: Bool { connection?.acceptsTouch == true }

    override func mouseDown(with event: NSEvent) {
        guard connection?.acceptsTouch == true else { return }
        window?.makeFirstResponder(self)
        let location = position(for: event)
        contact = location
        connection?.touch(at: location, down: true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard contact != nil else { return }
        let location = position(for: event)
        contact = location
        connection?.touch(at: location, down: true)
    }

    override func mouseUp(with event: NSEvent) {
        guard contact != nil else { return }
        connection?.touch(at: position(for: event), down: false)
        contact = nil
    }

    override func keyDown(with event: NSEvent) {
        guard connection?.acceptsKeyboard == true else {
            super.keyDown(with: event)
            return
        }
        if event.keyCode == 48 {
            if event.modifierFlags.contains(.shift) {
                window?.selectPreviousKeyView(self)
            } else {
                window?.selectNextKeyView(self)
            }
            return
        }
        pressedKeys[event.keyCode] = event
        connection?.key(event)
    }

    override func keyUp(with event: NSEvent) {
        if pressedKeys.removeValue(forKey: event.keyCode) != nil {
            connection?.key(event)
        } else {
            super.keyUp(with: event)
        }
    }

    override func flagsChanged(with event: NSEvent) {
        guard connection?.acceptsKeyboard == true else {
            super.flagsChanged(with: event)
            return
        }
        connection?.key(event)
    }

    override func resignFirstResponder() -> Bool {
        finishInput()
        return super.resignFirstResponder()
    }

    override func viewWillMove(toWindow window: NSWindow?) {
        if window == nil {
            finishInput()
        }
        super.viewWillMove(toWindow: window)
    }

    private func finishInput() {
        if let contact {
            connection?.touch(at: contact, down: false)
        }
        contact = nil
        for event in pressedKeys.values {
            if let released = NSEvent.keyEvent(
                with: .keyUp, location: event.locationInWindow, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: event.windowNumber,
                context: nil, characters: event.characters ?? "", charactersIgnoringModifiers: event.charactersIgnoringModifiers ?? "",
                isARepeat: false, keyCode: event.keyCode
            ) {
                connection?.key(released)
            }
        }
        pressedKeys.removeAll()
    }

    private func position(for event: NSEvent) -> CGPoint {
        let location = convert(event.locationInWindow, from: nil)
        let x = min(1, max(0, location.x / max(1, bounds.width)))
        let y = min(1, max(0, (bounds.height - location.y) / max(1, bounds.height)))
        switch simulatorFrame?.orientation {
        case .down: return CGPoint(x: 1 - x, y: 1 - y)
        case .right: return CGPoint(x: y, y: 1 - x)
        case .left: return CGPoint(x: 1 - y, y: x)
        default: return CGPoint(x: x, y: y)
        }
    }
}
