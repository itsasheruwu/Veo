import SwiftUI

struct DesktopSimulatorSettingsView: View {
    let device: DesktopSimulatorDevice
    @ObservedObject var model: DesktopSimulatorSettingsModel
    let shutDown: () -> Void

    private var isLoading: Bool { model.isLoading || model.deviceID != device.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if device.isBooted {
                if isLoading {
                    ProgressView("Loading settings…")
                        .controlSize(.small)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    displaySettings
                    Divider()
                    serviceSettings
                    if model.isChanging {
                        ProgressView("Applying changes…")
                            .controlSize(.small)
                    }
                    if let error = model.error {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Divider()
                Button(action: shutDown) {
                    Label("Shut Down Simulator", systemImage: "power")
                }
                .buttonStyle(.borderless)
                .disabled(model.isChanging)
            } else {
                Text("Start the simulator to change its display and background services.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(width: 300, alignment: .leading)
        .task(id: device.state) { await model.load(for: device) }
    }

    private var displaySettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Display").font(.headline)
            Toggle("Increase Contrast", isOn: Binding(
                get: { model.contrast ?? false },
                set: { value in Task { await model.setContrast(value, on: device) } }
            ))
            .disabled(model.contrast == nil || model.isChanging)

            Toggle("Standardize Status Bar", isOn: Binding(
                get: { model.standardStatusBar ?? false },
                set: { value in Task { await model.setStatusBar(value, on: device) } }
            ))
            .help("Show 9:41, full signal, and a full battery for screenshots")
            .disabled(model.standardStatusBar == nil || model.isChanging)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
    }

    private var serviceSettings: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Background Services").font(.headline)
            if !model.simSlimInstalled {
                Text("Install SimSlim to manage services like Siri and Spotlight on this simulator.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Link("Get SimSlim", destination: URL(string: "https://github.com/MobAI-App/simslim#install")!)
                    .font(.callout)
            } else if let error = model.servicesError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Reload Services") {
                    Task { await model.load(for: device) }
                }
                .buttonStyle(.borderless)
            } else if model.services.isEmpty {
                Text("No background services available for this device.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Changes apply to this simulator.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(model.services) { service in
                            serviceRow(service)
                        }
                    }
                }
                .frame(height: min(CGFloat(model.services.count) * 40, 192))
                .disabled(model.isChanging)
            }
        }
    }

    private func serviceRow(_ service: DesktopSimulatorBackgroundService) -> some View {
        let label = VStack(alignment: .leading, spacing: 2) {
            Text(service.name)
            Text(service.detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }

        return HStack {
            if service.state == .mixed {
                label
                Spacer(minLength: 8)
                Menu("Mixed") {
                    Button("Enable All") { setService(service, enabled: true) }
                    Button("Disable All") { setService(service, enabled: false) }
                }
                .accessibilityLabel(service.name)
                .accessibilityValue("Mixed")
                .accessibilityHint(service.detail)
            } else {
                Toggle(isOn: Binding(
                    get: { service.state == .enabled },
                    set: { setService(service, enabled: $0) }
                )) {
                    label
                }
                .toggleStyle(.switch)
                .accessibilityLabel(service.name)
                .accessibilityHint(service.detail)
            }
        }
        .controlSize(.small)
        .frame(height: 40)
        .padding(.trailing, 8)
    }

    private func setService(_ service: DesktopSimulatorBackgroundService, enabled: Bool) {
        Task { await model.setService(service, enabled: enabled, on: device) }
    }
}
