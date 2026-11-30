import Foundation

struct DesktopSimulatorDevice: Identifiable, Equatable, Sendable {
    let id: UUID
    let name: String
    let runtime: String
    let state: String
    let systemImage: String

    var isBooted: Bool { state == "Booted" }
    var isBooting: Bool { state == "Booting" }
}

struct DesktopSimulatorBackgroundService: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable {
        case enabled
        case disabled
        case mixed
    }

    let id: String
    let name: String
    let detail: String
    let state: State
}

enum DesktopSimulatorService {
    private static let xcrun = URL(fileURLWithPath: "/usr/bin/xcrun")
    private static let opener = URL(fileURLWithPath: "/usr/bin/open")
    private static let mutations = SimulatorMutations()

    static func devices() async throws -> [DesktopSimulatorDevice] {
        let data = try await simctl(["list", "devices", "available", "--json"])
        let inventory = try decode(DeviceList.self, from: data, tool: "Xcode")
        let runtimePrefix = "com.apple.CoreSimulator.SimRuntime.iOS-"

        var devices: [DesktopSimulatorDevice] = []
        for (identifier, records) in inventory.devices where identifier.hasPrefix(runtimePrefix) {
            let version = identifier.dropFirst(runtimePrefix.count).split(separator: "-").prefix {
                $0.allSatisfy(\.isNumber)
            }.joined(separator: ".")
            for record in records where record.isAvailable != false {
                let isPad = (record.deviceTypeIdentifier ?? record.name).localizedCaseInsensitiveContains("iPad")
                devices.append(DesktopSimulatorDevice(
                    id: record.udid,
                    name: record.name,
                    runtime: "\(isPad ? "iPadOS" : "iOS") \(version)",
                    state: record.state,
                    systemImage: isPad ? "ipad" : "iphone"
                ))
            }
        }
        return devices.sorted { left, right in
            if left.isBooted != right.isBooted { return left.isBooted }
            let byName = left.name.localizedStandardCompare(right.name)
            if byName != .orderedSame { return byName == .orderedAscending }
            let byRuntime = left.runtime.localizedStandardCompare(right.runtime)
            if byRuntime != .orderedSame { return byRuntime == .orderedDescending }
            return left.id.uuidString < right.id.uuidString
        }
    }

    static func boot(_ device: DesktopSimulatorDevice) async throws {
        try await mutations.perform(on: device.id) {
            _ = try await simctl(["bootstatus", device.id.uuidString, "-b"], timeout: 240)
        }
    }

    static func shutdown(_ device: DesktopSimulatorDevice) async throws {
        try await mutations.perform(on: device.id) {
            _ = try await simctl(["shutdown", device.id.uuidString])
        }
    }

    static func open(_ device: DesktopSimulatorDevice) async throws {
        let toolPath = outputText(try await run(xcrun, ["--find", "simctl"]))
        let developerDirectory = URL(fileURLWithPath: toolPath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let simulatorApp = developerDirectory.appendingPathComponent("Applications/Simulator.app")
        let deviceHubApp = developerDirectory.deletingLastPathComponent()
            .appendingPathComponent("Applications/DeviceHub.app")

        let arguments: [String]
        if FileManager.default.fileExists(atPath: simulatorApp.path) {
            arguments = ["-a", simulatorApp.path, "--args", "-CurrentDeviceUDID", device.id.uuidString]
        } else if FileManager.default.fileExists(atPath: deviceHubApp.path) {
            arguments = ["-a", deviceHubApp.path, "devices://device/open?id=\(device.id.uuidString)"]
        } else {
            throw Failure("The selected Xcode does not include Simulator or Device Hub.")
        }
        _ = try await run(opener, arguments)
    }

    static func increaseContrast(for device: DesktopSimulatorDevice) async throws -> Bool? {
        let data = try await simctl(["ui", device.id.uuidString, "increase_contrast"])
        switch outputText(data) {
        case "enabled": return true
        case "disabled": return false
        default: return nil
        }
    }

    static func setIncreaseContrast(_ enabled: Bool, on device: DesktopSimulatorDevice) async throws {
        try await mutations.perform(on: device.id) {
            _ = try await simctl([
                "ui", device.id.uuidString, "increase_contrast", enabled ? "enabled" : "disabled"
            ])
        }
    }

    static func standardizedStatusBar(for device: DesktopSimulatorDevice) async throws -> Bool? {
        let lines = try await statusBarOverrides(for: device)
        if lines.isEmpty { return false }
        guard let owned = UserDefaults.standard.stringArray(forKey: statusBarKey(for: device)) else { return nil }
        return owned == lines || (owned.isEmpty && matchesStatusBarPreset(lines)) ? true : nil
    }

    static func setStandardizedStatusBar(_ enabled: Bool, on device: DesktopSimulatorDevice) async throws {
        try await mutations.perform(on: device.id) {
            guard let current = try await standardizedStatusBar(for: device) else {
                throw Failure("The simulator already has custom status-bar overrides.")
            }
            guard current != enabled else { return }
            let arguments = ["status_bar", device.id.uuidString]
            let key = statusBarKey(for: device)

            if enabled {
                // Reserve ownership before changing the simulator. If confirmation is interrupted,
                // a subsequent read can recognize only the exact preset without adopting a custom override.
                UserDefaults.standard.set([String](), forKey: key)
                try await Task.detached {
                    do {
                        _ = try await simctl(arguments + [
                            "override", "--time", "9:41", "--dataNetwork", "wifi", "--wifiMode", "active",
                            "--wifiBars", "3", "--cellularMode", "active", "--cellularBars", "4",
                            "--batteryState", "charged", "--batteryLevel", "100"
                        ])
                        let overrides = try await statusBarOverrides(for: device)
                        guard !overrides.isEmpty else { throw Failure("Xcode did not apply the status-bar preset.") }
                        UserDefaults.standard.set(overrides, forKey: key)
                    } catch {
                        if let overrides = try? await statusBarOverrides(for: device), overrides.isEmpty {
                            UserDefaults.standard.removeObject(forKey: key)
                        }
                        throw error
                    }
                }.value
            } else {
                _ = try await simctl(arguments + ["clear"])
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }

    static var simSlimInstalled: Bool { simSlimExecutable != nil }

    static func backgroundServices(for device: DesktopSimulatorDevice) async throws -> [DesktopSimulatorBackgroundService] {
        guard let executable = simSlimExecutable else { throw simSlimMissing }
        async let profilesData = run(executable, ["profiles", "--json"])
        async let statusData = run(executable, ["status", "--dropped", "--json", device.id.uuidString])
        let (profiles, status) = try await (profilesData, statusData)
        let categories = try decode([SlimCategory].self, from: profiles, tool: "SimSlim")
        let dropped = try decode(SlimStatus.self, from: status, tool: "SimSlim")
        let disabledLabels = Set((dropped.dropped ?? []).flatMap(\.labels))

        return categories.filter { !$0.labels.isEmpty }.map { category in
            let disabledCount = disabledLabels.intersection(category.labels).count
            let state: DesktopSimulatorBackgroundService.State
            switch disabledCount {
            case 0: state = .enabled
            case category.labels.count: state = .disabled
            default: state = .mixed
            }
            return DesktopSimulatorBackgroundService(
                id: category.id, name: category.name, detail: category.downside, state: state
            )
        }
    }

    static func setBackgroundService(
        _ service: DesktopSimulatorBackgroundService,
        enabled: Bool,
        on device: DesktopSimulatorDevice
    ) async throws {
        guard let executable = simSlimExecutable else { throw simSlimMissing }
        try await mutations.perform(on: device.id) {
            _ = try await run(
                executable,
                [enabled ? "enable" : "disable", "--json", device.id.uuidString, service.id],
                timeout: 660
            )
        }
    }

    static func simctl(_ arguments: [String], timeout: TimeInterval = 25) async throws -> Data {
        try await run(xcrun, ["simctl"] + arguments, timeout: timeout)
    }

    private struct DeviceList: Decodable {
        struct Record: Decodable {
            let udid: UUID
            let name: String
            let state: String
            let isAvailable: Bool?
            let deviceTypeIdentifier: String?
        }

        let devices: [String: [Record]]
    }

    private struct SlimCategory: Decodable {
        let id: String
        let name: String
        let downside: String
        let labels: [String]
    }

    private struct SlimStatus: Decodable {
        struct DroppedCategory: Decodable {
            let labels: [String]
        }

        let dropped: [DroppedCategory]?
    }

    private struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private static var simSlimMissing: Failure {
        Failure("Install SimSlim to manage background services.")
    }

    private static var simSlimExecutable: URL? {
        let environment = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser
        var paths = [environment["SIMSLIM_EXECUTABLE"], environment["SIMSLIM_CLI"]].compactMap { $0 }
        paths += (environment["PATH"] ?? "").split(separator: ":").map { "\($0)/simslim" }
        paths += [
            "/opt/homebrew/bin/simslim",
            "/usr/local/bin/simslim",
            home.appendingPathComponent("go/bin/simslim").path,
            home.appendingPathComponent(".local/bin/simslim").path,
            "/Applications/SimSlim.app/Contents/Resources/simslim",
            home.appendingPathComponent("Applications/SimSlim.app/Contents/Resources/simslim").path
        ]
        return paths.first {
            $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0)
        }.map { URL(fileURLWithPath: $0) }
    }

    private static func statusBarKey(for device: DesktopSimulatorDevice) -> String {
        "simulatorStatusBar.\(device.id.uuidString)"
    }

    private static func statusBarOverrides(for device: DesktopSimulatorDevice) async throws -> [String] {
        let data = try await simctl(["status_bar", device.id.uuidString, "list"])
        let lines = outputText(data).split(whereSeparator: \.isNewline)
        guard lines.first == "Current Status Bar Overrides:" else {
            throw Failure("Xcode returned unreadable status-bar overrides.")
        }
        return lines.dropFirst().map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.allSatisfy { $0 == "=" } }
            .sorted()
    }

    private static func matchesStatusBarPreset(_ lines: [String]) -> Bool {
        let expected: Set<String> = [
            "Time: 9:41",
            "DataNetworkType: 11",
            "WiFi Mode: 3, WiFi Bars: 3",
            "Cell Mode: 3, Cell Bars: 4",
            "Battery State: 2, Battery Level: 100, Not Charging: 0"
        ]
        let actual = Set(lines)
        return actual == expected || actual == expected.union(["Operator Name: Carrier"])
    }

    private static func outputText(_ data: Data) -> String {
        String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decode<Value: Decodable>(_ type: Value.Type, from data: Data, tool: String) throws -> Value {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw Failure("\(tool) returned unreadable simulator information.")
        }
    }

    private static func run(
        _ executable: URL,
        _ arguments: [String],
        timeout: TimeInterval = 25
    ) async throws -> Data {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result {
                    try runCommand(executable, arguments, timeout: timeout)
                })
            }
        }
    }

    private static func runCommand(_ executable: URL, _ arguments: [String], timeout: TimeInterval) throws -> Data {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("veo-simulator-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        defer { try? FileManager.default.removeItem(at: directory) }
        let outputURL = directory.appendingPathComponent("stdout")
        let errorURL = directory.appendingPathComponent("stderr")
        try Data().write(to: outputURL)
        try Data().write(to: errorURL)

        let process = Process()
        let finished = DispatchSemaphore(value: 0)
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = try FileHandle(forWritingTo: outputURL)
        process.standardError = try FileHandle(forWritingTo: errorURL)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()

        if finished.wait(timeout: .now() + timeout) == .timedOut {
            if process.isRunning { process.terminate() }
            if finished.wait(timeout: .now() + 2) == .timedOut, process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
            throw Failure("The simulator command timed out. Refresh its state before trying again.")
        }
        let output = try Data(contentsOf: outputURL)
        guard process.terminationStatus == 0 else {
            let error = outputText(try Data(contentsOf: errorURL))
            if executable == xcrun, error.contains("unable to find utility") || error.contains("requires Xcode") {
                throw Failure("Install Xcode and select it in Xcode’s Locations settings.")
            }
            if executable == xcrun, error.contains("CoreSimulatorService connection became invalid") {
                throw Failure("Xcode’s simulator service is unavailable. Try opening Xcode and refreshing.")
            }
            let message = error.isEmpty ? outputText(output) : error
            throw Failure(message.isEmpty ? "The simulator command failed." : String(message.prefix(600)))
        }
        return output
    }
}

private actor SimulatorMutations {
    private var active: Set<UUID> = []

    func perform(on deviceID: UUID, operation: @Sendable () async throws -> Void) async throws {
        guard active.insert(deviceID).inserted else { throw Busy() }
        defer { active.remove(deviceID) }
        try await operation()
    }

    private struct Busy: LocalizedError {
        var errorDescription: String? { "A change is already in progress for this simulator." }
    }
}
