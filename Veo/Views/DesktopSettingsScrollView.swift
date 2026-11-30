import AppKit
import SwiftUI

/// Hosts a bounded settings form as one document. AppKit scrolls the clip view
/// without feeding the scroll position back into the workspace's SwiftUI layout.
struct DesktopSettingsScrollView<Content: View>: NSViewRepresentable {
    let content: Content
    let anchor: DesktopSettingsAnchor?
    let animatesAnchor: Bool
    let onReveal: (DesktopSettingsAnchor) -> Void

    func makeNSView(context: Context) -> ScrollView {
        let scrollView = ScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.horizontalScrollElasticity = .none
        return scrollView
    }

    func updateNSView(_ scrollView: ScrollView, context: Context) {
        scrollView.host.rootView = AnyView(
            content
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { [weak scrollView] height in
                    DispatchQueue.main.async { scrollView?.setDocumentHeight(height) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .environment(\.self, context.environment)
        )
        scrollView.reveal = anchor.map { .init(anchor: $0, animated: animatesAnchor, onReveal: onReveal) }
        scrollView.scheduleReveal()
    }

    final class ScrollView: NSScrollView {
        struct Reveal {
            let anchor: DesktopSettingsAnchor
            let animated: Bool
            let onReveal: (DesktopSettingsAnchor) -> Void
        }

        let host = NSHostingView(rootView: AnyView(EmptyView()))
        var reveal: Reveal?
        private var documentHeight: CGFloat = 0
        private var revealScheduled = false

        init() {
            super.init(frame: .zero)
            host.sizingOptions = []
            host.safeAreaRegions = []
            documentView = host
        }

        required init?(coder: NSCoder) { nil }

        override var acceptsFirstResponder: Bool { true }

        override func keyDown(with event: NSEvent) {
            guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
                super.keyDown(with: event)
                return
            }

            var bounds = contentView.bounds
            let page = max(verticalLineScroll, bounds.height - verticalPageScroll)
            switch event.specialKey {
            case .upArrow: bounds.origin.y -= verticalLineScroll
            case .downArrow: bounds.origin.y += verticalLineScroll
            case .pageUp: bounds.origin.y -= page
            case .pageDown: bounds.origin.y += page
            case .home: bounds.origin.y = 0
            case .end: bounds.origin.y = documentHeight
            default:
                super.keyDown(with: event)
                return
            }
            contentView.scroll(to: contentView.constrainBoundsRect(bounds).origin)
            reflectScrolledClipView(contentView)
        }

        override func layout() {
            super.layout()
            resizeDocument()
            scheduleReveal()
        }

        func setDocumentHeight(_ height: CGFloat) {
            guard height.isFinite, height > 0, documentHeight != height else { return }
            documentHeight = height
            resizeDocument()
            scheduleReveal()
        }

        private func resizeDocument() {
            let viewport = contentView.bounds.size
            let size = CGSize(width: viewport.width, height: max(viewport.height, documentHeight))
            if host.frame.size != size { host.setFrameSize(size) }
        }

        func scheduleReveal() {
            guard window != nil, documentHeight > 0, reveal != nil, !revealScheduled else { return }
            revealScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                revealScheduled = false
                guard window != nil, let reveal else { return }
                host.layoutSubtreeIfNeeded()
                guard let marker = DesktopSettingsScrollMarker.find(reveal.anchor, in: host) else { return }
                self.reveal = nil
                let target = marker.convert(marker.bounds, to: host)
                var bounds = contentView.bounds
                bounds.origin.y = target.midY - bounds.height / 2
                let origin = contentView.constrainBoundsRect(bounds).origin
                if reveal.animated {
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0.42
                        self.contentView.animator().setBoundsOrigin(origin)
                    }
                } else {
                    contentView.scroll(to: origin)
                    reflectScrolledClipView(contentView)
                }
                reveal.onReveal(reveal.anchor)
            }
        }
    }
}

struct DesktopSettingsScrollMarker: NSViewRepresentable {
    let anchor: DesktopSettingsAnchor

    func makeNSView(context: Context) -> Marker { Marker(anchor: anchor) }
    func updateNSView(_ marker: Marker, context: Context) { marker.anchor = anchor }

    static func find(_ anchor: DesktopSettingsAnchor, in root: NSView) -> NSView? {
        if let marker = root as? Marker, marker.anchor == anchor { return marker }
        return root.subviews.lazy.compactMap { find(anchor, in: $0) }.first
    }

    final class Marker: NSView {
        var anchor: DesktopSettingsAnchor

        init(anchor: DesktopSettingsAnchor) {
            self.anchor = anchor
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
