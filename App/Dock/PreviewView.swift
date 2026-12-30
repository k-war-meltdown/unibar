import AppKit
import SwiftUI
import UniBarCore

/// Pictures of windows. They are taken only when a popover or the switcher needs them, and used again for 10 seconds.
@MainActor @Observable final class PreviewCache {
    static let shared = PreviewCache()
    private(set) var pictures: [CGWindowID: NSImage] = [:]
    @ObservationIgnored private var takenAt: [CGWindowID: Date] = [:]
    @ObservationIgnored private var loading: Set<CGWindowID> = []

    static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }

    @ObservationIgnored private var remembering: Task<Void, Never>?

    /// Stage Manager shrinks a window as soon as it goes to the side, so its picture is taken while it is in front.
    func remember(_ window: WindowInfo?) {
        remembering?.cancel()
        guard let window, MacSwitch.shared.stageManager, Self.isAllowed else { return }
        remembering = Task {
            try? await Task.sleep(for: .milliseconds(900))
            if !Task.isCancelled { await load(window) }
        }
    }

    /// A picture is used again for ten seconds. When macOS gives none, for example for a minimized window, the last one stays.
    func load(_ window: WindowInfo, patience: Int = 2) async {
        let id = window.id
        guard Self.isAllowed, !loading.contains(id), (takenAt[id] ?? .distantPast).timeIntervalSinceNow < -10 else { return }
        loading.insert(id)
        defer { loading.remove(id) }
        guard let image = await WindowPreview.image(of: window, patience: patience) else { return }
        withAnimation(.hover) { pictures[id] = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)) }
        takenAt[id] = .now
        while pictures.count > 16, let oldest = takenAt.min(by: { $0.value < $1.value })?.key {
            pictures[oldest] = nil
            takenAt[oldest] = nil
        }
    }
}

/// Opens a popover when the pointer rests on a button, and closes it when the pointer has left both.
@MainActor final class HoverPreviews {
    static let shared = HoverPreviews()
    private var opening: Task<Void, Never>?
    private weak var openingAnchor: Anchor?
    private var closing: Task<Void, Never>?
    private var shownID: String?

    private var isShown: Bool { shownID != nil && PopoverCenter.shared.openID == shownID }
    private var mayOpen: Bool {
        !BarLock.shared.menuOpen && !BarLock.shared.dragging && (PopoverCenter.shared.openID == nil || isShown)
    }

    func enter(_ id: String, _ anchor: Anchor, after delay: Double, content: @escaping @MainActor () -> AnyView) {
        cancelOpening()
        guard mayOpen else { return }
        let wait = isShown ? 0.05 : delay
        openingAnchor = anchor
        opening = Task { [weak self, weak anchor] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self else { return }
            openingAnchor = nil
            opening = nil
            guard mayOpen, let anchor, anchor.screen != nil, anchor.touchFrame.contains(NSEvent.mouseLocation) else { return }
            let target = PopoverCenter.hover + id
            PopoverCenter.shared.show(target, from: anchor) { content() }
            guard PopoverCenter.shared.openID == target else { return }
            shownID = target
            watch(anchor)
        }
    }

    /// Keep watching the current preview until its replacement really opens. A removed
    /// button may never receive mouseExited, and a delayed enter may be cancelled.
    private func watch(_ anchor: Anchor) {
        closing?.cancel()
        closing = Task { [weak self, weak anchor] in
            var outside = false
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let self, isShown else { return }
                guard let anchor, anchor.screen != nil else {
                    PopoverCenter.shared.close()
                    return
                }
                let pointer = NSEvent.mouseLocation
                let near = PopoverCenter.shared.frame.insetBy(dx: -8, dy: -12).contains(pointer)
                    || anchor.touchFrame.contains(pointer)
                // Allow one full interval to cross the gap between the button and its panel.
                if outside && !near {
                    PopoverCenter.shared.close()
                    return
                }
                outside = !near
            }
        }
    }

    func leave(_ anchor: Anchor) {
        if openingAnchor === anchor { cancelOpening() }
    }

    private func cancelOpening() {
        opening?.cancel()
        opening = nil
        openingAnchor = nil
    }

    /// The pointer is on something that has no windows to show.
    func close() {
        cancelOpening()
        closing?.cancel()
        closing = nil
        if isShown { PopoverCenter.shared.close() }
        shownID = nil
    }

    /// A click supersedes both the pending hover and any preview already on screen.
    func cancel() { close() }
}

/// A window as a picture with its title. The icon is shown only where windows of several apps stand together.
struct WindowCard: View {
    let window: WindowInfo
    var width: CGFloat = 200
    /// Return, or letting go of the keys, opens this one.
    var isChosen = false
    /// The window in front.
    var isActive = false
    var showsPicture = true
    var showsApp = true
    let select: () -> Void
    var close: (() -> Void)?
    var pointed: (() -> Void)?
    @State private var isHovered = false
    @State private var visiblePreview: (id: CGWindowID, image: NSImage)?

    /// Nothing is said twice: below the name of the app, a window without a title of its own needs none.
    private var title: String { showsApp || window.shownTitle != window.appName ? window.shownTitle : "" }

    var body: some View {
        Button(action: select) {
            VStack(spacing: 4) {
                picture.frame(width: width - 12, height: (width - 12) * 0.62)
                HStack(spacing: 5) {
                    if showsApp { IconView(window.appIcon, size: 16) }
                    Text(title.isEmpty ? " " : title).font(.callout).fontWeight(isChosen || isActive ? .semibold : .regular).lineLimit(1).truncationMode(.middle)
                }
                .padding(.horizontal, 4).frame(height: 18)
            }
            .padding(6)
            .frame(width: width)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background { RowShade(isChosen: isChosen) }
        .modifier(KeyTarget(isHovered: isHovered && !isChosen && pointed == nil, rest: isActive && !isChosen ? 0.06 : 0, action: select))
        .accessibilityLabel("\(window.shownTitle), \(window.appName)")
        .accessibilityValue(window.isMinimized ? "minimized" : "")
        .accessibilityAddTraits(isChosen || isActive ? .isSelected : [])
        .overlay(alignment: .topTrailing) {
            if let close {
                CloseButton(label: "Close \(window.shownTitle)", isOnPicture: true, action: close).padding(5)
                    .opacity(isHovered ? 1 : 0).animation(.hover, value: isHovered)
            }
        }
        .onHover { isHovered = $0 }
        .onContinuousHover { if case .active = $0 { pointed?() } }
        // With many windows their pictures come one after the other, so each one waits for its turn.
        .task(id: window.id) {
            guard showsPicture else { return }
            let cache = PreviewCache.shared
            if let image = cache.pictures[window.id] { visiblePreview = (window.id, image) }
            await cache.load(window, patience: 20)
            if !Task.isCancelled, let image = cache.pictures[window.id] { visiblePreview = (window.id, image) }
        }
        .onDisappear { visiblePreview = nil }
    }

    @ViewBuilder private var picture: some View {
        if showsPicture, let image = PreviewCache.shared.pictures[window.id] ?? (visiblePreview?.id == window.id ? visiblePreview?.image : nil) {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).clipShape(.rect(cornerRadius: 6, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                .transition(.opacity)
                .opacity(window.isMinimized ? 0.6 : 1)
        } else {
            VStack(spacing: 4) {
                IconView(window.appIcon, size: 48)
                if window.isMinimized { Text("Minimized").font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
}

/// A window on another desktop. It shows its icon, because a new picture of it would count as a recording.
struct FarCard: View {
    let window: OtherWindow
    let icon: NSImage
    let width: CGFloat
    let isChosen: Bool
    let select: () -> Void
    let pointed: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(spacing: 4) {
                VStack(spacing: 4) {
                    IconView(icon, size: 48)
                    Text(ContinueText.place(window)).font(.caption).foregroundStyle(.secondary)
                }
                .frame(width: width - 12, height: (width - 12) * 0.62)
                HStack(spacing: 5) {
                    IconView(icon, size: 16)
                    Text(window.title).font(.callout).fontWeight(isChosen ? .semibold : .regular).lineLimit(1).truncationMode(.middle)
                }
                .padding(.horizontal, 4).frame(height: 18)
            }
            .padding(6).frame(width: width).contentShape(.rect)
        }
        .buttonStyle(.plain).background { RowShade(isChosen: isChosen) }
        .accessibilityLabel(ContinueText.spoken(window)).accessibilityAddTraits(isChosen ? .isSelected : [])
        .onContinuousHover { if case .active = $0 { pointed() } }
    }
}

/// The windows of one app or one window button: a picture or a line for each, with a close button.
struct PreviewView: View {
    let app: AppState
    let title: String
    let ids: [CGWindowID]
    var owner: pid_t?
    var available: CGFloat = 1024
    /// Opened by the pointer alone. Then nothing asks for a permission.
    var isHover = false
    @AppStorage("askedForScreenRecording") private var hasAsked = false
    @State private var isAllowed = PreviewCache.isAllowed
    @State private var listMode = false
    /// Keep a manual choice when a background tab scan changes the available previews.
    @State private var prefersTabs: Bool?

    var body: some View {
        let list = app.windows.windows.filter { window in owner.map { window.pid == $0 } ?? ids.contains(window.id) }
        let tabCount = list.reduce(0) { $0 + app.windows.browserTabs.tabs(in: $1).count }
        let tabs = tabCount > 0 ? tabCount : nil
        let pickers = list.filter { app.windows.browserTabs.picker(in: $0) != nil }
        let showsCards = isAllowed && (isHover || app.settings.value.previews)
        // Keep the original panel width while windows open or close under the pointer.
        let width = min(Self.cardsWidth(ids.count), available - 2 * Metrics.popoverPadding - 16)
        let gallery = BrowserTabs.showGallery(count: tabCount, hover: isHover,
                                              hasPictures: showsCards && list.allSatisfy { app.windows.browserTabs.offersPictures($0) })
        let showingTabs = tabs != nil && (prefersTabs ?? gallery)
        let columns = min(4, max(1, Int((available - 48) / 176)), max(1, tabCount))
        let windowWidth = showsCards ? (tabs == nil && pickers.isEmpty ? width : max(width, Metrics.normal)) : Metrics.normal
        let pageWidth = gallery ? max(windowWidth, CGFloat(columns * 176 - 4)) : windowWidth
        PopoverPage(title: title, width: pageWidth) {
            if showingTabs, let tabs {
                if gallery {
                    TabGallery(app: app, windows: list, columns: columns)
                } else {
                    tabList(list, count: tabs)
                }
            } else {
                if showsCards && !listMode { cards(list) } else { rows(list) }
                if !isHover, app.settings.value.previews, !isAllowed { explanation }
            }
        } end: {
            if let tabs {
                if showingTabs { Text(BrowserTabs.label(tabs)).font(.callout.monospacedDigit()).foregroundStyle(.secondary) }
                Button {
                    prefersTabs = !showingTabs
                } label: {
                    Label(showingTabs ? "Windows" : BrowserTabs.label(tabs), systemImage: showingTabs ? "macwindow" : "square.on.square")
                        .font(.callout.monospacedDigit()).fixedSize()
                }
                .buttonStyle(.borderless)
            }
            if pickers.count == 1, let window = pickers.first {
                Button("All Tabs") { showPicker(window) }.buttonStyle(.borderless)
            } else if !pickers.isEmpty {
                Menu("All Tabs") {
                    ForEach(pickers) { window in Button(window.shownTitle) { showPicker(window) } }
                }.fixedSize()
            }
            if !showingTabs && (list.count > 1 || listMode) {
                Text(list.count, format: .number).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                if showsCards && !isHover {
                    Button { listMode.toggle() } label: {
                        Image(systemName: listMode ? "rectangle.grid.1x2" : "list.bullet").frame(width: 26, height: 24)
                    }
                    .buttonStyle(.borderless).help(listMode ? "Show Previews" : "Show List")
                    .accessibilityLabel(listMode ? "Show Previews" : "Show List")
                }
            }
        }
        .onChange(of: showingTabs) { PopoverKeys.shared.pageChanged() }
        .onChange(of: tabs) { if tabs == nil { prefersTabs = nil } }
        .onChange(of: listMode) { PopoverKeys.shared.pageChanged() }
        .onChange(of: list.isEmpty) { _, isEmpty in if isEmpty { PopoverCenter.shared.close() } }
    }

    private func showPicker(_ window: WindowInfo) {
        PopoverCenter.shared.close()
        app.windows.showTabPicker(in: window)
    }

    private func tabList(_ windows: [WindowInfo], count: Int) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(Array(windows.enumerated()), id: \.element.id) { index, window in
                    let nodes = app.windows.browserTabs.tabs(in: window)
                    ForEach(Array(nodes.enumerated()), id: \.element) { offset, node in
                        BrowserTabRow(node: node, number: offset + 1, detail: windows.count > 1 ? "Window \(index + 1)" : "") {
                            PopoverCenter.shared.close()
                            app.windows.selectTab(node, in: window)
                        }
                    }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: CGFloat(min(count, 12)) * Metrics.rowHeight)
    }

    private static func cardsWidth(_ count: Int) -> CGFloat { CGFloat(min(max(count, 1), 4)) * 204 - 4 }

    private func cards(_ list: [WindowInfo]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(list) { window in
                    WindowCard(window: window, isActive: list.count > 1 && window.id == app.windows.activeID, showsApp: false,
                               select: { choose(window) }, close: { app.windows.close(window) })
                        .contextMenu { actions(window) }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .frame(height: 151)
    }

    private func rows(_ list: [WindowInfo]) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(list) { window in
                    WindowLine(window: window, isActive: window.id == app.windows.activeID, choose: choose, close: app.windows.close)
                        .contextMenu { actions(window) }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: CGFloat(min(max(list.count, 1), 12)) * Metrics.rowHeight)
    }

    @ViewBuilder private func actions(_ window: WindowInfo) -> some View {
        Button(window.isMinimized ? "Restore" : "Bring to Front") { choose(window) }
        if !window.isMinimized { Button("Minimize") { app.windows.minimize(window) } }
        Divider()
        Button("Close Window") { app.windows.close(window) }
    }

    @ViewBuilder private var explanation: some View {
        PopoverLine()
        if hasAsked {
            PopoverNote("Turn on UniBar under Screen Recording to see pictures. Then open UniBar again.")
            PopoverButton("Open Settings…") { SettingsPage.screenRecording.open() }
        } else {
            PopoverNote("Window previews need Screen Recording.")
            PopoverButton("Allow…") {
                hasAsked = true
                isAllowed = CGRequestScreenCaptureAccess()
                if !isAllowed { PopoverCenter.shared.close() }       // so it does not cover the question from macOS
            }
        }
    }

    private func choose(_ window: WindowInfo) {
        PopoverCenter.shared.close()
        app.windows.focus(window)
    }
}

/// One window as a line. The close button shows only under the pointer.
private struct WindowLine: View {
    let window: WindowInfo
    let isActive: Bool
    let choose: (WindowInfo) -> Void
    let close: (WindowInfo) -> Void
    @State private var isHovered = false

    var body: some View {
        PopoverRow(title: window.shownTitle, detail: window.isMinimized ? "Minimized" : "", isSelected: isActive, endSpace: 20, action: { choose(window) }) {
            IconView(window.appIcon, size: 18)
        }
        .overlay(alignment: .trailing) {
            CloseButton(label: "Close \(window.shownTitle)") { close(window) }.padding(.trailing, 4).opacity(isHovered ? 1 : 0).animation(.hover, value: isHovered)
        }
        .onHover { isHovered = $0 }
    }
}

/// Load titles only for visible rows and discard them with the picker.
private struct BrowserTabRow: View {
    let node: AXNode
    let number: Int
    let detail: String
    let select: () -> Void
    @State private var title: String?

    var body: some View {
        PopoverRow(title: title ?? "Tab \(number)", detail: detail, action: select) {
            Image(systemName: "square.on.square")
        }
        .task(id: node) { title = await TabReader.shared.title(node) }
    }
}

/// Only the current page owns images, including when a browser has hundreds of tabs.
private struct TabGallery: View {
    let app: AppState
    let windows: [WindowInfo]
    let columns: Int
    @State private var page = 0

    private struct Entry: Identifiable {
        let id: AXNode
        let window: WindowInfo
        let number: Int
    }

    var body: some View {
        let entries = windows.flatMap { window in
            app.windows.browserTabs.tabs(in: window).enumerated().map { Entry(id: $0.element, window: window, number: $0.offset + 1) }
        }
        let capacity = columns * 2
        let last = max(0, entries.count - 1) / capacity
        let current = min(page, last)
        let visible = entries.dropFirst(current * capacity).prefix(capacity)
        VStack(spacing: 4) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(172), spacing: 4), count: columns), spacing: 4) {
                ForEach(visible) { entry in
                    TabPictureCard(node: entry.id, number: entry.number, window: entry.window,
                                   hasThumbnail: app.windows.browserTabs.offersPictures(entry.window)) {
                        PopoverCenter.shared.close()
                        app.windows.selectTab(entry.id, in: entry.window)
                    }
                }
            }
            if last > 0 {
                HStack {
                    Button { page = current - 1 } label: { Image(systemName: "chevron.left") }
                        .disabled(current == 0).accessibilityLabel("Previous tabs")
                    Text("\(current + 1) of \(last + 1)").font(.callout.monospacedDigit())
                    Button { page = current + 1 } label: { Image(systemName: "chevron.right") }
                        .disabled(current == last).accessibilityLabel("Next tabs")
                }
                .buttonStyle(.borderless)
            }
        }
        .onChange(of: last) { page = min(page, last) }
    }
}

private struct TabPictureCard: View {
    let node: AXNode
    let number: Int
    let window: WindowInfo
    let hasThumbnail: Bool
    let select: () -> Void
    @State private var title: String?
    @State private var picture: CGImage?
    @State private var hovered = false

    var body: some View {
        Button(action: select) {
            VStack(spacing: 4) {
                ZStack {
                    Color.primary.opacity(0.06)
                    if let picture {
                        Image(decorative: picture, scale: 2).resizable().scaledToFit()
                    } else {
                        VStack(spacing: 6) {
                            IconView(window.appIcon, size: 28)
                            Text(title ?? "Tab \(number)").font(.callout.weight(.medium)).lineLimit(2)
                                .multilineTextAlignment(.center).padding(.horizontal, 8)
                        }
                    }
                }
                .frame(width: 160, height: 100).clipShape(.rect(cornerRadius: 6))
                Text(picture == nil ? "Tab \(number)" : title ?? "Tab \(number)")
                    .font(.callout).lineLimit(1).truncationMode(.middle).frame(width: 160, height: 18)
            }
            .padding(6).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .modifier(KeyTarget(isHovered: hovered, action: select))
        .onHover { hovered = $0 }
        .task(id: node) {
            picture = nil
            if !hasThumbnail {
                title = await TabReader.shared.title(node)
                // Never activate background tabs to take their pictures.
                guard !Task.isCancelled, PreviewCache.isAllowed, await TabReader.shared.selected(node),
                      let image = await WindowPreview.image(of: window, width: 320),
                      !Task.isCancelled, await TabReader.shared.selected(node) else { return }
                picture = image
                return
            }
            while !Task.isCancelled {
                title = await TabReader.shared.title(node)
                let next = await TabPictures.shared.read(node)
                guard !Task.isCancelled else { return }
                picture = next
                try? await Task.sleep(for: .seconds(next == nil ? 5 : 2))
            }
        }
    }
}
