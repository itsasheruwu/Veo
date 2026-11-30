import SwiftUI

struct DesktopSimulatorPanelView: View {
    @ObservedObject var model: DesktopSimulatorModel
    @State private var showsSettings = false

    var body: some View {
        VStack(spacing: 0) {
            if let device = model.selectedDevice {
                toolbar(for: device)
                Divider()
                if let error = model.actionError ?? model.discoveryError {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    Divider()
                }
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task { await model.monitorDevices() }
    }

    private func toolbar(for device: DesktopSimulatorDevice) -> some View {
        HStack(spacing: 4) {
            devicePicker(selection: device)
            Spacer(minLength: 8)
            if model.action == .open {
                ProgressView()
                    .controlSize(.mini)
                    .frame(width: 28, height: 28)
                    .accessibilityLabel("Opening Simulator")
            } else if device.isBooted {
                Button {
                    perform(.open, on: device)
                } label: {
                    toolbarIcon("arrow.up.right.square")
                }
                .help("Open in Xcode")
                .accessibilityLabel("Open in Xcode")
                .disabled(model.action != nil)
            }
            Button {
                showsSettings.toggle()
            } label: {
                toolbarIcon("gearshape")
            }
            .help("Simulator Settings")
            .accessibilityLabel("Simulator Settings")
            .disabled(model.action != nil)
            .popover(isPresented: $showsSettings, arrowEdge: .bottom) {
                DesktopSimulatorSettingsView(device: device, model: model.settings) {
                    showsSettings = false
                    perform(.shutDown, on: device)
                }
                .id(device.id)
            }
        }
        .buttonStyle(.borderless)
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .frame(height: 44)
    }

    private func toolbarIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
    }

    private func devicePicker(selection: DesktopSimulatorDevice) -> some View {
        Menu {
            ForEach(model.devices) { device in
                Button {
                    model.select(device)
                } label: {
                    Text("\(device.name) · \(device.runtime)")
                    if device.id == selection.id {
                        Image(systemName: "checkmark")
                    }
                }
            }
            Divider()
            Button("Refresh Devices") {
                Task { await model.refresh() }
            }
        } label: {
            Label("\(selection.name) · \(selection.runtime)", systemImage: selection.systemImage)
                .lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 244, alignment: .leading)
        .layoutPriority(1)
        .accessibilityLabel("Simulator Device")
        .accessibilityValue("\(selection.name), \(selection.runtime)")
        .disabled(model.action != nil)
    }

    @ViewBuilder
    private var content: some View {
        if let device = model.selectedDevice {
            if model.action == .boot || model.action == .shutDown {
                progress(model.action?.progress ?? "Updating Simulator…")
            } else if device.isBooted {
                DesktopSimulatorDisplayView(deviceID: device.id.uuidString) {
                    perform(.open, on: device)
                }
                .id(device.id)
                .padding(12)
            } else if device.isBooting {
                progress("Starting…")
            } else if device.state == "Shutting Down" {
                progress("Shutting down…")
            } else {
                ContentUnavailableView {
                    Label("Simulator is off", systemImage: device.systemImage)
                } description: {
                    Text("Start \(device.name) to use it here.")
                } actions: {
                    Button("Start Simulator") { perform(.boot, on: device) }
                        .buttonStyle(.borderedProminent)
                }
            }
        } else if !model.hasLoaded {
            progress("Looking for simulators…")
        } else if let error = model.discoveryError {
            ContentUnavailableView {
                Label("Simulator Unavailable", systemImage: "iphone.slash")
            } description: {
                Text(error)
            } actions: {
                refreshButton
            }
        } else {
            ContentUnavailableView {
                Label("No iOS Simulators", systemImage: "iphone")
            } description: {
                Text("Install an iOS runtime and add a simulator in Xcode.")
            } actions: {
                refreshButton
            }
        }
    }

    private var refreshButton: some View {
        Button("Refresh Devices") { Task { await model.refresh() } }
            .buttonStyle(.bordered)
    }

    private func progress(_ title: String) -> some View {
        VStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
                .accessibilityHidden(true)
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func perform(_ action: DesktopSimulatorModel.Action, on device: DesktopSimulatorDevice) {
        Task { await model.perform(action, on: device) }
    }
}
