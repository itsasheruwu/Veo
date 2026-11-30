// FILE: MarkdownMessageView.swift
// Purpose: Renders assistant markdown with real line breaks and separated code blocks.
// Layer: Desktop app view
// Depends on: SwiftUI, AppKit

import AppKit
import SwiftUI

struct MarkdownMessageView: View {
    let source: String
    let fontSize: CGFloat
    let artifacts: [DesktopToolArtifact]
    let citations: [DesktopCitationEntry]
    let workspaceURL: URL?
    let onQuote: ((String) -> Void)?
    var isStreaming = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(DesktopAppearancePreferences.textStreamingModeKey) private var streamingModeRaw =
        DesktopTextStreamingMode.token.rawValue
    @State private var blockedURLMessage: String?
    @State private var displayedCharacterCount = 0
    @State private var targetCharacterCount = 0
    @State private var previousSource = ""
    @State private var completedParagraphSource = ""
    @State private var revealTask: Task<Void, Never>?

    init(
        source: String,
        fontSize: CGFloat = 14,
        artifacts: [DesktopToolArtifact] = [],
        citations: [DesktopCitationEntry] = [],
        workspaceURL: URL? = nil,
        isStreaming: Bool = false,
        onQuote: ((String) -> Void)? = nil
    ) {
        self.source = source
        self.fontSize = fontSize
        self.artifacts = artifacts
        self.citations = citations
        self.workspaceURL = workspaceURL
        self.isStreaming = isStreaming
        self.onQuote = onQuote
    }

    var body: some View {
        let renderedSource = self.renderedSource
        let animatesTextStream = isStreaming
            && streamingMode != .none
            && !reduceMotion
            && !renderedSource.isEmpty
        let blocks = DesktopMarkdownRenderCache.blocks(for: renderedSource)
        VStack(alignment: .leading, spacing: 10) {
            if isStreaming, blocks.isEmpty {
                Text("Writing…")
                    .font(.system(size: fontSize))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Generating response")
            }

            ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                switch block.kind {
                case .prose:
                    let attributed = Self.inlineAttributed(block.text)
                    if animatesTextStream, index == blocks.count - 1 {
                        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: false)) { context in
                            proseText(
                                attributed,
                                cursorOpacity: Self.cursorOpacity(at: context.date)
                            )
                        }
                    } else if let onQuote, !isStreaming {
                        DesktopQuotableText(attributed, size: fontSize, quote: onQuote)
                    } else {
                        proseText(attributed)
                    }
                case .code:
                    if block.language?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "mermaid",
                       let diagram = SafeMermaidDiagram.parse(block.text) {
                        SafeMermaidPreviewView(diagram: diagram, source: block.text)
                    } else {
                        CodeBlockView(code: block.text, language: block.language, onQuote: isStreaming ? nil : onQuote)
                    }
                }
            }

            if animatesTextStream, blocks.last?.kind == .code {
                DesktopStreamingTextCursor()
            }

            if !isStreaming || streamingMode != .none {
                SafeToolArtifactListView(
                    artifacts: artifacts,
                    workspaceURL: workspaceURL,
                    blockedURL: { blockedURLMessage = $0 }
                )
                SafeCitationListView(citations: citations, workspaceURL: workspaceURL)
            }

            if let blockedURLMessage {
                Label(blockedURLMessage, systemImage: "hand.raised.fill")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Blocked unsafe link")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.openURL, OpenURLAction { url in
            if SafeExternalURLPolicy.openFromUserAction(url) {
                blockedURLMessage = nil
            } else {
                blockedURLMessage = "Blocked link. Veo opens only HTTPS links after a user click."
            }
            return .handled
        })
        .onAppear { if isStreaming { prepareInitialReveal() } }
        .onChange(of: source) { _, updatedSource in
            if isStreaming { receiveStreamUpdate(updatedSource) }
        }
        .onChange(of: isStreaming) { _, streaming in
            if streaming {
                prepareInitialReveal()
            } else {
                revealTask?.cancel()
                revealTask = nil
            }
        }
        .onChange(of: reduceMotion) { _, _ in
            if isStreaming { updateStreamingState() }
        }
        .onChange(of: streamingModeRaw) { _, _ in
            if isStreaming { prepareInitialReveal() }
        }
        .onDisappear {
            revealTask?.cancel()
            revealTask = nil
        }
    }

    private var streamingMode: DesktopTextStreamingMode {
        DesktopTextStreamingMode(rawValue: streamingModeRaw) ?? .token
    }

    private var usesTokenReveal: Bool {
        isStreaming && streamingMode == .token && !reduceMotion
    }

    private var renderedSource: String {
        guard isStreaming else { return source }
        switch streamingMode {
        case .none: return ""
        case .paragraph: return completedParagraphSource
        case .token:
            return reduceMotion ? source : String(source.prefix(displayedCharacterCount))
        }
    }

    private func proseText(_ source: AttributedString, cursorOpacity: Double? = nil) -> some View {
        Text(attributedProse(source, cursorOpacity: cursorOpacity))
            .font(.system(size: fontSize))
            .lineSpacing(3)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func attributedProse(_ source: AttributedString, cursorOpacity: Double?) -> AttributedString {
        var attributed = source
        if let cursorOpacity {
            var cursor = AttributedString(" ▍")
            cursor.foregroundColor = Color.primary.opacity(cursorOpacity)
            attributed += cursor
        }
        return attributed
    }

    private func prepareInitialReveal() {
        revealTask?.cancel()
        revealTask = nil
        updateParagraphPresentation(source)
        previousSource = source
        targetCharacterCount = source.count
        guard usesTokenReveal else {
            displayedCharacterCount = source.count
            return
        }

        // A row restored mid-turn should remain readable; only fresh, short opening
        // chunks animate in from zero.
        displayedCharacterCount = source.count > 160 ? source.count : 0
        startRevealLoopIfNeeded()
    }

    private func receiveStreamUpdate(_ updatedSource: String) {
        let canResumeParagraph = isStreaming && streamingMode == .paragraph && !completedParagraphSource.isEmpty
            && updatedSource.utf8.starts(with: previousSource.utf8)
        updateParagraphPresentation(updatedSource, resume: canResumeParagraph)
        let isAppend = usesTokenReveal && updatedSource.hasPrefix(previousSource)
        previousSource = updatedSource
        let count = updatedSource.count
        targetCharacterCount = count

        guard usesTokenReveal else {
            displayedCharacterCount = count
            return
        }

        if !isAppend {
            // A reconciliation can replace text rather than append it. Show the
            // corrected content immediately instead of replaying stale characters.
            displayedCharacterCount = count
            return
        }

        displayedCharacterCount = min(displayedCharacterCount, count)
        startRevealLoopIfNeeded()
    }

    private func updateStreamingState() {
        updateParagraphPresentation(source)
        targetCharacterCount = source.count
        previousSource = source
        guard usesTokenReveal else {
            revealTask?.cancel()
            revealTask = nil
            displayedCharacterCount = source.count
            return
        }
        displayedCharacterCount = min(displayedCharacterCount, source.count)
        startRevealLoopIfNeeded()
    }

    private func updateParagraphPresentation(_ source: String, resume: Bool = false) {
        guard isStreaming, streamingMode == .paragraph else {
            completedParagraphSource = ""
            return
        }
        completedParagraphSource = DesktopParagraphStreaming.completedPrefix(in: source, appendingAfter: resume ? completedParagraphSource : "")
    }

    private func startRevealLoopIfNeeded() {
        guard revealTask == nil,
              usesTokenReveal,
              displayedCharacterCount < targetCharacterCount else { return }

        revealTask = Task { @MainActor in
            while !Task.isCancelled,
                  usesTokenReveal,
                  displayedCharacterCount < targetCharacterCount {
                let remaining = targetCharacterCount - displayedCharacterCount
                displayedCharacterCount += min(max(1, remaining / 6), 10)
                try? await Task.sleep(for: .milliseconds(18))
            }
            if !Task.isCancelled {
                revealTask = nil
                if usesTokenReveal, displayedCharacterCount < targetCharacterCount {
                    startRevealLoopIfNeeded()
                }
            }
        }
    }

    private static func cursorOpacity(at date: Date) -> Double {
        let period = 0.9
        let phase = date.timeIntervalSinceReferenceDate
            .truncatingRemainder(dividingBy: period) / period
        return 0.32 + (0.68 * (0.5 + 0.5 * sin(phase * .pi * 2)))
    }

    /// `AttributedString(markdown:)` defaults to full block parsing, which throws away
    /// paragraph breaks when flattened into a single run. Inline-only keeps the whitespace.
    static func inlineAttributed(_ source: String) -> AttributedString {
        DesktopMarkdownRenderCache.inlineAttributed(source)
    }
}

private struct DesktopStreamingTextCursor: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: false)) { context in
            RoundedRectangle(cornerRadius: 0.75, style: .continuous)
                .fill(Color.primary.opacity(Self.opacity(at: context.date)))
                .frame(width: 1.5, height: 14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityHidden(true)
        .opacity(reduceMotion ? 0 : 1)
    }

    private static func opacity(at date: Date) -> Double {
        let period = 0.9
        let phase = date.timeIntervalSinceReferenceDate
            .truncatingRemainder(dividingBy: period) / period
        return 0.32 + (0.68 * (0.5 + 0.5 * sin(phase * .pi * 2)))
    }
}

private struct CodeBlockView: View {
    let code: String
    let language: String?
    var onQuote: ((String) -> Void)? = nil
    @State private var didCopy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(language.flatMap { $0.isEmpty ? nil : $0 } ?? "code")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.tertiary)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    didCopy = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { didCopy = false }
                } label: {
                    Label(didCopy ? "Copied" : "Copy", systemImage: didCopy ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10, weight: .medium))
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Copy code")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            Divider().opacity(0.4)

            ScrollView(.horizontal, showsIndicators: false) {
                Group {
                    if let onQuote {
                        DesktopQuotableText(AttributedString(code), size: 12, code: true, quote: onQuote)
                            .fixedSize()
                    } else {
                        Text(code)
                            .font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
                .padding(10)
            }
        }
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

struct MarkdownBlock: Identifiable {
    enum Kind: String {
        case prose
        case code
    }

    /// A source-position identity keeps completed leading blocks mounted while a
    /// streamed tail changes. UUIDs caused every parsed block to be recreated.
    let id: String
    let kind: Kind
    let text: String
    let language: String?

    private static let otherLineEndings = CharacterSet.newlines.subtracting(CharacterSet(charactersIn: "\n"))

    static func parse(_ source: String) -> [MarkdownBlock] {
        if !source.utf8.contains(0x60) {
            let normalized = source.rangeOfCharacter(from: otherLineEndings) == nil
                ? source : source.components(separatedBy: .newlines).joined(separator: "\n")
            let text = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? [] : [MarkdownBlock(id: "prose:plain:0", kind: .prose, text: text, language: nil)]
        }
        var blocks: [MarkdownBlock] = []
        var buffer: [String] = []
        var bufferStartLine: Int?
        var isInFence = false
        var fenceLanguage: String?

        func flush(as kind: Kind, language: String?) {
            let text = buffer
                .joined(separator: "\n")
                .trimmingCharacters(in: kind == .code ? .newlines : .whitespacesAndNewlines)
            buffer.removeAll()
            defer { bufferStartLine = nil }
            guard !text.isEmpty else { return }
            let normalizedLanguage = language?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            let startLine = bufferStartLine ?? 0
            blocks.append(MarkdownBlock(
                id: "\(kind.rawValue):\(normalizedLanguage ?? "plain"):\(startLine)",
                kind: kind,
                text: text,
                language: language
            ))
        }

        for (lineNumber, line) in source.components(separatedBy: .newlines).enumerated() {
            let trimmed = line.utf8.contains(0x60) ? line.trimmingCharacters(in: .whitespaces) : ""
            if trimmed.hasPrefix("```") {
                if isInFence {
                    flush(as: .code, language: fenceLanguage)
                    fenceLanguage = nil
                    isInFence = false
                } else {
                    flush(as: .prose, language: nil)
                    fenceLanguage = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    isInFence = true
                }
                continue
            }
            if buffer.isEmpty {
                bufferStartLine = lineNumber
            }
            buffer.append(line)
        }

        // An unterminated fence still streams in as code.
        flush(as: isInFence ? .code : .prose, language: isInFence ? fenceLanguage : nil)
        return blocks
    }
}
