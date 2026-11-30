import SwiftUI

@MainActor
final class DesktopSimulatorModel: ObservableObject {
    enum Action: Equatable {
        case boot
        case shutDown
        case open

        var progress: String {
            switch self {
            case .boot: "Starting…"
            case .shutDown: "Shutting down…"
            case .open: "Opening Simulator…"
            }
        }
    }

    @Published private(set) var devices: [DesktopSimulatorDevice] = []
    @Published private(set) var hasLoaded = false
    @Published private(set) var discoveryError: String?
    @Published private(set) var actionError: String?
    @Published private(set) var action: Action?
    @Published private var preferredDeviceID: UUID?

    private let defaults: UserDefaults
    private let selectionKey = "VeoDesktop.simulator.selectedDevice"
    private var refreshing = false
    private var revision = 0
    let settings = DesktopSimulatorSettingsModel()

    var selectedDevice: DesktopSimulatorDevice? {
        devices.first { $0.id == preferredDeviceID } ?? devices.first(where: \.isBooted) ?? devices.first
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        preferredDeviceID = defaults.string(forKey: selectionKey).flatMap(UUID.init(uuidString:))
    }

    func select(_ device: DesktopSimulatorDevice) {
        preferredDeviceID = device.id
        defaults.set(device.id.uuidString, forKey: selectionKey)
        actionError = nil
    }

    func monitorDevices() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(5))
        }
    }

    func refresh() async {
        guard !refreshing, action == nil else { return }
        refreshing = true
        defer { refreshing = false }
        let currentRevision = revision
        await loadDevices(revision: currentRevision)
    }

    func perform(_ nextAction: Action, on device: DesktopSimulatorDevice) async {
        guard action == nil, selectedDevice?.id == device.id else { return }
        revision += 1
        action = nextAction
        actionError = nil
        defer { action = nil }

        do {
            switch nextAction {
            case .boot: try await DesktopSimulatorService.boot(device)
            case .shutDown: try await DesktopSimulatorService.shutdown(device)
            case .open: try await DesktopSimulatorService.open(device)
            }
        } catch is CancellationError {
            return
        } catch {
            actionError = error.localizedDescription
        }
        await loadDevices(revision: revision)
    }

    private func loadDevices(revision expectedRevision: Int) async {
        do {
            let discoveredDevices = try await DesktopSimulatorService.devices()
            guard revision == expectedRevision, !Task.isCancelled else { return }
            if devices != discoveredDevices { devices = discoveredDevices }
            if discoveryError != nil { discoveryError = nil }
        } catch {
            guard revision == expectedRevision, !Task.isCancelled else { return }
            let message = error.localizedDescription
            if discoveryError != message { discoveryError = message }
        }
        if !hasLoaded { hasLoaded = true }
    }
}

@MainActor
final class DesktopSimulatorSettingsModel: ObservableObject {
    @Published private(set) var deviceID: UUID?
    @Published private(set) var contrast: Bool?
    @Published private(set) var standardStatusBar: Bool?
    @Published private(set) var services: [DesktopSimulatorBackgroundService] = []
    @Published private(set) var simSlimInstalled = false
    @Published private(set) var isLoading = true
    @Published private(set) var isChanging = false
    @Published private(set) var error: String?
    @Published private(set) var servicesError: String?

    func load(for device: DesktopSimulatorDevice) async {
        while isChanging, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(150))
        }
        guard !Task.isCancelled else { return }
        if deviceID != device.id {
            deviceID = device.id
            contrast = nil
            standardStatusBar = nil
            services = []
        }
        isLoading = true
        error = nil
        await readSettings(for: device)
    }

    func setContrast(_ enabled: Bool, on device: DesktopSimulatorDevice) async {
        await change(device) { try await DesktopSimulatorService.setIncreaseContrast(enabled, on: device) }
    }

    func setStatusBar(_ enabled: Bool, on device: DesktopSimulatorDevice) async {
        await change(device) { try await DesktopSimulatorService.setStandardizedStatusBar(enabled, on: device) }
    }

    func setService(_ service: DesktopSimulatorBackgroundService, enabled: Bool, on device: DesktopSimulatorDevice) async {
        await change(device) {
            try await DesktopSimulatorService.setBackgroundService(service, enabled: enabled, on: device)
        }
    }

    private func change(_ device: DesktopSimulatorDevice, operation: () async throws -> Void) async {
        guard deviceID == device.id, !isLoading, !isChanging else { return }
        isChanging = true
        defer { isChanging = false }
        error = nil
        do {
            try await operation()
        } catch {
            self.error = error.localizedDescription
        }
        await readSettings(for: device)
    }

    private func readSettings(for device: DesktopSimulatorDevice) async {
        let installed = DesktopSimulatorService.simSlimInstalled
        guard device.isBooted else {
            simSlimInstalled = installed
            contrast = nil
            standardStatusBar = nil
            services = []
            servicesError = nil
            isLoading = false
            return
        }

        async let contrast = try? DesktopSimulatorService.increaseContrast(for: device)
        async let statusBar = try? DesktopSimulatorService.standardizedStatusBar(for: device)
        async let services = loadServices(for: device, installed: installed)
        let result = await (contrast, statusBar, services)
        guard deviceID == device.id, !Task.isCancelled else { return }
        simSlimInstalled = installed
        self.contrast = result.0
        standardStatusBar = result.1
        self.services = result.2.rows
        servicesError = result.2.error
        isLoading = false
    }

    private func loadServices(
        for device: DesktopSimulatorDevice, installed: Bool
    ) async -> (rows: [DesktopSimulatorBackgroundService], error: String?) {
        guard installed else { return ([], nil) }
        do {
            return (try await DesktopSimulatorService.backgroundServices(for: device), nil)
        } catch {
            return ([], error.localizedDescription)
        }
    }
}
