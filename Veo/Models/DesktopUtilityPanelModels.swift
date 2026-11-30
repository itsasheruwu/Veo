// FILE: DesktopUtilityPanelModels.swift
// Purpose: Shared state and preferences for Veo's right utility panel.
// Layer: Desktop app model

import Foundation

enum DesktopUtilityPanelTab: String, CaseIterable, Identifiable {
    case plan
    case review
    case browser
    case simulator
    case files
    case subagents
    case sideChat

    var id: Self { self }

    var title: String { self == .sideChat ? "Side chat" : rawValue.capitalized }

    var systemImage: String {
        switch self {
        case .plan: return "list.bullet.clipboard"
        case .review: return "arrow.left.arrow.right"
        case .browser: return "globe"
        case .simulator: return "iphone"
        case .files: return "folder"
        case .subagents: return "person.2.wave.2"
        case .sideChat: return "bubble.left.and.bubble.right"
        }
    }
}

struct DesktopUtilityPanelItem: Identifiable, Hashable {
    enum Content: Hashable {
        case plan(DesktopPlanReference)
        case review
        case browser(UUID)
        case simulator
        case files
        case subagents
        case sideChat

        var kind: DesktopUtilityPanelTab {
            switch self {
            case .plan: return .plan
            case .review: return .review
            case .browser: return .browser
            case .simulator: return .simulator
            case .files: return .files
            case .subagents: return .subagents
            case .sideChat: return .sideChat
            }
        }
    }

    let id: UUID
    let content: Content

    init(id: UUID = UUID(), content: Content) {
        self.id = id
        self.content = content
    }
}

enum DesktopReviewLayout: String, CaseIterable, Identifiable {
    case unified
    case split

    var id: Self { self }
    var title: String { rawValue.capitalized }
}

enum DesktopUtilityPreferences {
    static let selectedTabKey = "VeoDesktop.utilityPanel.selectedTab"
    static let reviewLayoutKey = "VeoDesktop.utilityPanel.reviewLayout"
    static let hideWhitespaceKey = "VeoDesktop.utilityPanel.hideWhitespace"
    static let restoreBrowserTabsKey = "VeoDesktop.browser.restoreTabs"
    static let planSelectionKey = "VeoDesktop.utilityPanel.planSelection"
}

@MainActor
final class DesktopUtilityPanelModel: ObservableObject {
    @Published private(set) var tabs: [DesktopUtilityPanelItem] = []
    @Published private(set) var selectedTabID: UUID?
    @Published var presentsAIReview = false
    @Published var turnDiff: DesktopTurnDiff?
    @Published private(set) var subagentsAvailable = false
    @Published var selectedSubagentID: String?

    let files: DesktopFilesModel
    let browser: DesktopBrowserModel
    let simulator: DesktopSimulatorModel

    private let defaults: UserDefaults
    private var workspaceKey = ""
    private var tabsByWorkspace: [String: [DesktopUtilityPanelItem]] = [:]
    private var selectionByWorkspace: [String: UUID] = [:]
    private var preferredKind: DesktopUtilityPanelTab
    private var planByThread: [String: DesktopPlanReference]
    private var currentThreadID: String?

    var selectedTab: DesktopUtilityPanelItem? {
        tabs.first(where: { $0.id == selectedTabID }) ?? tabs.first
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        files = DesktopFilesModel()
        browser = DesktopBrowserModel()
        simulator = DesktopSimulatorModel(defaults: defaults)
        preferredKind = defaults.string(forKey: DesktopUtilityPreferences.selectedTabKey)
            .flatMap(DesktopUtilityPanelTab.init(rawValue:)) ?? .review
        planByThread = defaults.data(forKey: DesktopUtilityPreferences.planSelectionKey)
            .flatMap { try? JSONDecoder().decode([String: DesktopPlanReference].self, from: $0) }
            ?? [:]

        browser.tabAdded = { [weak self] browserTabID in
            self?.insertBrowserTab(browserTabID)
        }
        browser.tabRemoved = { [weak self] browserTabID in
            self?.removeBrowserTab(browserTabID)
        }
    }

    var didCloseLastTab: (() -> Void)?

    func show(_ tab: DesktopUtilityPanelTab, aiReview: Bool = false) {
        if let item = tabs.first(where: { $0.content.kind == tab }) {
            selectTab(item.id)
        } else {
            addTab(tab)
        }
        presentsAIReview = aiReview
        if tab == .review { turnDiff = nil }
    }

    func showTurnDiff(_ diff: DesktopTurnDiff) {
        show(.review)
        turnDiff = diff
    }

    func addTab(_ kind: DesktopUtilityPanelTab) {
        switch kind {
        case .plan:
            return
        case .review:
            let item = DesktopUtilityPanelItem(content: .review)
            tabs.append(item)
            selectTab(item.id)
        case .browser:
            _ = browser.addTab()
        case .simulator:
            if let existing = tabs.first(where: { $0.content.kind == .simulator }) {
                selectTab(existing.id)
            } else {
                let item = DesktopUtilityPanelItem(content: .simulator)
                tabs.append(item)
                selectTab(item.id)
            }
        case .files:
            let item = DesktopUtilityPanelItem(content: .files)
            tabs.append(item)
            selectTab(item.id)
        case .sideChat:
            let item = DesktopUtilityPanelItem(content: .sideChat)
            tabs.append(item)
            selectTab(item.id)
        case .subagents:
            guard subagentsAvailable else { return }
            let item = DesktopUtilityPanelItem(content: .subagents)
            tabs.append(item)
            selectTab(item.id)
        }
        cacheCurrentWorkspace()
    }

    func showSubagent(_ id: String?) {
        setSubagentsAvailable(true)
        show(.subagents)
        selectedSubagentID = id
    }

    func showPlan(_ reference: DesktopPlanReference) {
        if let index = tabs.firstIndex(where: { $0.content.kind == .plan }) {
            let existing = tabs[index]
            tabs[index] = DesktopUtilityPanelItem(id: existing.id, content: .plan(reference))
            selectTab(existing.id)
        } else {
            let item = DesktopUtilityPanelItem(content: .plan(reference))
            tabs.insert(item, at: 0)
            selectTab(item.id)
        }
        if currentThreadID == reference.threadID {
            planByThread[reference.threadID] = reference
            persistPlanSelections()
        }
        cacheCurrentWorkspace()
    }

    func setSubagentsAvailable(_ available: Bool) {
        guard subagentsAvailable != available else { return }
        subagentsAvailable = available
        if available {
            guard !tabs.contains(where: { $0.content.kind == .subagents }) else { return }
            let item = DesktopUtilityPanelItem(content: .subagents)
            if let filesIndex = tabs.firstIndex(where: { $0.content.kind == .files }) {
                tabs.insert(item, at: filesIndex)
            } else {
                tabs.append(item)
            }
            cacheCurrentWorkspace()
        } else {
            selectedSubagentID = nil
            let ids = tabs.filter { $0.content.kind == .subagents }.map(\.id)
            for id in ids { removeUtilityTab(id) }
        }
    }

    func ensureOpenTab() {
        guard tabs.isEmpty else { return }
        if preferredKind == .plan {
            let item = DesktopUtilityPanelItem(content: .review)
            tabs.append(item)
            selectedTabID = item.id
            cacheCurrentWorkspace()
        } else {
            addTab(preferredKind)
        }
    }

    func selectTab(_ id: UUID) {
        activateTab(id, updatingPreferredKind: true)
    }

    private func activateTab(_ id: UUID, updatingPreferredKind: Bool) {
        guard let item = tabs.first(where: { $0.id == id }) else { return }
        selectedTabID = id
        if updatingPreferredKind {
            preferredKind = item.content.kind
            defaults.set(preferredKind.rawValue, forKey: DesktopUtilityPreferences.selectedTabKey)
        }
        if case .browser(let browserTabID) = item.content {
            browser.selectTab(browserTabID)
        }
        cacheCurrentWorkspace()
    }

    func closeTab(_ id: UUID) {
        guard let item = tabs.first(where: { $0.id == id }) else { return }
        if case .browser(let browserTabID) = item.content {
            browser.closeTab(browserTabID)
        } else {
            removeUtilityTab(id)
        }
    }

    func moveTab(_ id: UUID, to destination: Int) {
        guard let source = tabs.firstIndex(where: { $0.id == id }) else { return }
        let item = tabs.remove(at: source)
        tabs.insert(item, at: min(max(destination, 0), tabs.count))
        browser.reorderTabs(tabs.compactMap { item in
            guard case .browser(let id) = item.content else { return nil }
            return id
        })
        cacheCurrentWorkspace()
    }

    func switchWorkspace(to url: URL?, threadID: String?) {
        cacheCurrentWorkspace()
        let canonical = url?.standardizedFileURL.resolvingSymlinksInPath()
        files.switchWorkspace(to: canonical)
        browser.switchWorkspace(to: canonical)
        workspaceKey = canonical?.path ?? "__no_workspace__"
        if currentThreadID != threadID { turnDiff = nil }
        currentThreadID = threadID

        let validBrowserIDs = Set(browser.tabs.map(\.id))
        if let savedTabs = tabsByWorkspace[workspaceKey] {
            tabs = savedTabs.filter { item in
                if item.content.kind == .subagents { return subagentsAvailable }
                if case .plan(let reference) = item.content {
                    return reference.threadID == threadID
                }
                guard case .browser(let id) = item.content else { return true }
                return validBrowserIDs.contains(id)
            }
            let representedBrowserIDs = Set(tabs.compactMap { item -> UUID? in
                guard case .browser(let id) = item.content else { return nil }
                return id
            })
            for browserTab in browser.tabs where !representedBrowserIDs.contains(browserTab.id) {
                insertBrowserTab(browserTab.id, selecting: false)
            }
        } else {
            tabs = []
            if let threadID, let reference = planByThread[threadID] {
                tabs.append(DesktopUtilityPanelItem(content: .plan(reference)))
            }
            tabs.append(DesktopUtilityPanelItem(content: .review))
            tabs.append(contentsOf: browser.tabs.map { DesktopUtilityPanelItem(content: .browser($0.id)) })
            tabs.append(DesktopUtilityPanelItem(content: .files))
            if preferredKind == .simulator {
                tabs.append(DesktopUtilityPanelItem(content: .simulator))
            }
        }

        if let threadID,
           let reference = planByThread[threadID],
           !tabs.contains(where: { $0.content.kind == .plan }) {
            tabs.insert(DesktopUtilityPanelItem(content: .plan(reference)), at: 0)
        }

        if let savedSelection = selectionByWorkspace[workspaceKey],
           tabs.contains(where: { $0.id == savedSelection }) {
            activateTab(savedSelection, updatingPreferredKind: false)
        } else if let preferred = tabs.first(where: { $0.content.kind == preferredKind }) {
            activateTab(preferred.id, updatingPreferredKind: false)
        } else if let first = tabs.first {
            // Workspace setup can briefly pass through an empty or transient
            // workspace before the selected task's cwd is available. Do not
            // let that fallback overwrite the user's persisted Plan selection.
            activateTab(first.id, updatingPreferredKind: false)
        }
    }

    func openWorkspaceFile(_ fileURL: URL, workspaceURL: URL) {
        browser.openWorkspaceFile(fileURL, workspaceURL: workspaceURL)
    }

    func openBrowser(url: URL, accountLogin: Bool = false) {
        browser.open(url, accountLogin: accountLogin)
        if let id = browser.selectedTabID {
            insertBrowserTab(id, selecting: true)
        }
    }

    func prepareForWorkspaceChange(then action: @escaping () -> Void) -> Bool {
        files.prepareForWorkspaceChange(then: action)
    }

    func cancelDeferredWorkspaceChange() {
        files.cancelDeferredWorkspaceChange()
    }

    private func insertBrowserTab(_ browserTabID: UUID, selecting: Bool = true) {
        guard !tabs.contains(where: { $0.content == .browser(browserTabID) }) else {
            if selecting,
               let item = tabs.first(where: { $0.content == .browser(browserTabID) }) {
                selectTab(item.id)
            }
            return
        }
        let item = DesktopUtilityPanelItem(content: .browser(browserTabID))
        let insertionIndex: Int
        if let selectedTabID,
           let selectedIndex = tabs.firstIndex(where: { $0.id == selectedTabID }) {
            insertionIndex = selectedIndex + 1
        } else if let filesIndex = tabs.firstIndex(where: { $0.content.kind == .files }) {
            insertionIndex = filesIndex
        } else {
            insertionIndex = tabs.endIndex
        }
        tabs.insert(item, at: min(insertionIndex, tabs.endIndex))
        browser.reorderTabs(tabs.compactMap { item in
            guard case .browser(let id) = item.content else { return nil }
            return id
        })
        if selecting { selectTab(item.id) }
        cacheCurrentWorkspace()
    }

    private func removeBrowserTab(_ browserTabID: UUID) {
        guard let item = tabs.first(where: { $0.content == .browser(browserTabID) }) else { return }
        removeUtilityTab(item.id)
    }

    private func removeUtilityTab(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs.remove(at: index)
        if tabs.isEmpty {
            selectedTabID = nil
            cacheCurrentWorkspace()
            didCloseLastTab?()
            return
        }
        if selectedTabID == id {
            selectTab(tabs[min(index, tabs.count - 1)].id)
        }
        cacheCurrentWorkspace()
    }

    private func cacheCurrentWorkspace() {
        guard !workspaceKey.isEmpty else { return }
        tabsByWorkspace[workspaceKey] = tabs
        if let selectedTabID { selectionByWorkspace[workspaceKey] = selectedTabID }
    }

    private func persistPlanSelections() {
        guard let data = try? JSONEncoder().encode(planByThread) else { return }
        defaults.set(data, forKey: DesktopUtilityPreferences.planSelectionKey)
    }
}
