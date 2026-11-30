import AppKit
import SwiftUI

/// Keep the workspace's view state while its native views are off the window.
/// An opacity-hidden workspace can still take part in scroll hit-testing and layout.
struct DesktopRetainedWorkspaceView: NSViewRepresentable {
    let isVisible: Bool
    let content: AnyView

    func makeNSView(context: Context) -> Container { Container() }

    func updateNSView(_ container: Container, context: Context) {
        if isVisible {
            container.show(AnyView(content.environment(\.self, context.environment)))
        } else {
            container.hide()
        }
    }

    final class Container: NSView {
        private var workspace: NSHostingView<AnyView>?

        func show(_ content: AnyView) {
            let host: NSHostingView<AnyView>
            if let workspace {
                host = workspace
                host.rootView = content
            } else {
                host = NSHostingView(rootView: content)
                host.sizingOptions = []
                host.safeAreaRegions = []
                host.autoresizingMask = [.width, .height]
                workspace = host
            }
            if host.superview == nil {
                host.frame = bounds
                addSubview(host)
            }
        }

        func hide() {
            workspace?.removeFromSuperview()
        }
    }
}
