import AppKit
import SwiftUI

/// TextKit supplies both the exact passage and the screen rect of the glyph nearest the pointer.
struct DesktopQuotableText: NSViewRepresentable {
    let text: AttributedString
    let size: CGFloat
    var code = false
    let quote: (String) -> Void
    @Environment(\.openURL) private var openURL

    init(_ text: AttributedString, size: CGFloat, code: Bool = false, quote: @escaping (String) -> Void) {
        self.text = text
        self.size = size
        self.code = code
        self.quote = quote
    }

    func makeNSView(context: Context) -> QuoteTextView {
        let view = QuoteTextView()
        view.isEditable = false
        view.isSelectable = true
        view.isVerticallyResizable = false
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.heightTracksTextView = false
        view.delegate = view
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateNSView(_ view: QuoteTextView, context: Context) {
        view.quote = quote
        view.openLink = { _ = openURL($0) }
        guard view.source != text || view.pointSize != size || view.code != code else { return }
        view.source = text
        view.pointSize = size
        view.code = code
        view.dismissQuote()
        let rendered = NSMutableAttributedString()
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = code ? 0 : 3
        for run in text.runs {
            let intent = run.inlinePresentationIntent ?? []
            var font = code || intent.contains(.code) ? NSFont.monospacedSystemFont(ofSize: size, weight: .regular) : .systemFont(ofSize: size)
            if intent.contains(.stronglyEmphasized) { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
            if intent.contains(.emphasized) { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph]
            if let link = run.link { attrs[.link] = link }
            if intent.contains(.strikethrough) { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            rendered.append(NSAttributedString(string: String(text[run.range].characters), attributes: attrs))
        }
        view.updateRenderedText(rendered)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: QuoteTextView, context: Context) -> CGSize? {
        let width = proposal.width.flatMap { $0.isFinite ? max(1, $0) : nil } ?? 800
        return view.measureText(proposedWidth: width)
    }

    static func dismantleNSView(_ view: QuoteTextView, coordinator: ()) { view.dismissQuote() }
}

final class QuoteTextView: NSTextView, NSTextViewDelegate, NSPopoverDelegate {
    private var measuredSizes: [CGFloat: CGSize] = [:]
    private let measurementLayout = NSLayoutManager()
    private lazy var measurementContainer: NSTextContainer = {
        let container = NSTextContainer()
        container.lineFragmentPadding = 0
        textStorage?.addLayoutManager(measurementLayout)
        measurementLayout.addTextContainer(container)
        return container
    }()
    var source: AttributedString?
    var pointSize: CGFloat = 14
    var code = false
    var quote: ((String) -> Void)?
    var openLink: ((URL) -> Void)?
    private var quotePopover: NSPopover?
    private var monitor: Any?

    func updateRenderedText(_ text: NSAttributedString) {
        textStorage?.setAttributedString(text)
        measuredSizes.removeAll(keepingCapacity: true)
        invalidateIntrinsicContentSize()
    }

    func measureText(proposedWidth: CGFloat) -> CGSize {
        let width = code ? CGFloat.greatestFiniteMagnitude : proposedWidth
        if let size = measuredSizes[width] { return size }

        // SwiftUI can try several widths before placing the live text view.
        measurementContainer.containerSize = CGSize(width: width, height: .greatestFiniteMagnitude)
        measurementLayout.ensureLayout(for: measurementContainer)
        let used = measurementLayout.usedRect(for: measurementContainer)
        let size = CGSize(width: code ? ceil(used.width) : width, height: max(ceil(pointSize + 3), ceil(used.height)))
        if measuredSizes.count >= 4 { measuredSizes.removeAll(keepingCapacity: true) }
        measuredSizes[width] = size
        return size
    }

    // The representable fills the transcript column, even for a one-word line.
    // Let the surrounding view own the pointer outside the laid-out text.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let manager = layoutManager, let container = textContainer,
              let parent = superview else { return super.hitTest(point) }
        let local = convert(point, from: parent)
        guard bounds.contains(local) else { return nil }
        let location = NSPoint(x: local.x - textContainerOrigin.x, y: local.y - textContainerOrigin.y)
        let glyph = manager.glyphIndex(for: location, in: container)
        guard glyph < manager.numberOfGlyphs,
              manager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil).contains(location)
        else { return nil }
        return super.hitTest(point)
    }

    override func resetCursorRects() {
        guard let manager = layoutManager, let container = textContainer else { return }
        let visible = visibleRect
        guard !visible.isEmpty else { return }
        let origin = textContainerOrigin
        let visibleInContainer = visible.offsetBy(dx: -origin.x, dy: -origin.y)
        let visibleGlyphs = manager.glyphRange(forBoundingRect: visibleInContainer, in: container)
        guard visibleGlyphs.length > 0 else { return }
        manager.enumerateLineFragments(forGlyphRange: visibleGlyphs) { _, used, _, _, _ in
            let rect = used.offsetBy(dx: origin.x, dy: origin.y).intersection(visible)
            // Offscreen lines produce a null intersection that AppKit rejects.
            guard !rect.isEmpty, rect.minX.isFinite, rect.minY.isFinite,
                  rect.maxX.isFinite, rect.maxY.isFinite else { return }
            self.addCursorRect(rect, cursor: .iBeam)
        }
    }

    override func mouseDown(with event: NSEvent) {
        dismissQuote()
        super.mouseDown(with: event)
        if NSEvent.pressedMouseButtons == 0 { presentQuote(nearPointer: true) }
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        presentQuote(nearPointer: true)
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard selectedRange().length > 0 else {
            dismissQuote()
            return
        }
        if NSEvent.pressedMouseButtons == 0, window?.firstResponder === self {
            presentQuote(nearPointer: false)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { dismissQuote() }
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        if let url = link as? URL { openLink?(url) }
        return true
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        if selectedRange().length > 0 {
            let item = NSMenuItem(title: "Quote selection", action: #selector(insertSelection), keyEquivalent: "")
            item.target = self
            menu?.insertItem(item, at: 0)
        }
        return menu
    }

    @objc private func insertSelection() {
        let range = selectedRange()
        guard range.length > 0, NSMaxRange(range) <= (string as NSString).length else { return }
        let excerpt = (string as NSString).substring(with: range)
        dismissQuote()
        quote?(excerpt)
    }

    func dismissQuote() {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        quotePopover?.close()
        quotePopover = nil
    }

    func popoverDidClose(_ notification: Notification) {
        guard let closed = notification.object as? NSPopover, closed === quotePopover else { return }
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        quotePopover = nil
    }

    private func presentQuote(nearPointer: Bool) {
        dismissQuote()
        let range = selectedRange()
        guard let window, range.length > 0,
              NSMaxRange(range) <= (string as NSString).length else { return }
        let pointer = window.mouseLocationOutsideOfEventStream
        let index = nearPointer ? characterIndexForInsertion(at: convert(pointer, from: nil)) : NSMaxRange(range) - 1
        let location = max(range.location, min(index, NSMaxRange(range) - 1))
        let glyph = firstRect(forCharacterRange: NSRange(location: location, length: 1), actualRange: nil)
        guard !glyph.isEmpty else { return }
        let excerpt = (string as NSString).substring(with: range)
        let controller = NSHostingController(rootView: DesktopSelectionQuoteButton { [weak self] in
            self?.dismissQuote()
            self?.quote?(excerpt)
        })
        let popover = NSPopover()
        popover.delegate = self
        popover.behavior = .transient
        popover.animates = false
        popover.contentViewController = controller
        popover.contentSize = controller.view.fittingSize
        let anchor = convert(window.convertFromScreen(glyph), from: nil)
        quotePopover = popover
        popover.show(relativeTo: anchor, of: self, preferredEdge: isFlipped ? .minY : .maxY)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .keyDown]) { [weak self] event in
            if event.type == .scrollWheel || event.keyCode == 53 { self?.dismissQuote() }
            return event
        }
    }
}

private struct DesktopSelectionQuoteButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Quote", systemImage: "text.quote")
                .font(.system(size: 12, weight: .semibold))
                .fixedSize()
                .padding(.horizontal, 11)
                .frame(height: 28)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .background {
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                Capsule().fill(.clear).glassEffect(.regular.interactive(), in: Capsule())
            } else {
                Capsule().fill(.regularMaterial)
            }
            #else
            Capsule().fill(.regularMaterial)
            #endif
        }
        .accessibilityLabel("Quote selection")
        .padding(4)
        .fixedSize()
    }
}
