import AppKit
import QuickLookThumbnailing
import QuickLookUI
import SwiftUI
import UniBarCore

/// Reads one folder and keeps the list up to date while its popover is open.
@MainActor @Observable final class FolderModel {
    private(set) var folder: URL
    private(set) var parents: [(folder: URL, query: String)] = []
    /// In the user's order. Sorted only when the files or the order change, not for every movement of the pointer.
    private var files: [FileEntry] = []
    private(set) var visible: [FileEntry] = []
    var count: Int { files.count }
    var order = FileOrder.added { didSet { if order != oldValue { files = order.sort(files); filter() } } }
    var query = "" { didSet { if query != oldValue { filter() } } }
    private var returningTo: URL?
    private(set) var modified: [URL: Date] = [:]
    private(set) var visits = 0
    private(set) var isReading = false
    private(set) var problem: String?
    var selected: URL?
    /// Where the pointer was when it last chose a file. While it rests, the files moving under it change nothing.
    @ObservationIgnored private var pointer = NSPoint.zero
    @ObservationIgnored private var watch: FolderWatch?
    @ObservationIgnored private var reading: Task<Void, Never>?

    init(_ folder: URL) { self.folder = folder }

    func start() {
        stop()
        problem = nil
        read(isNew: true)
    }

    private func filter() {
        holdPointer()
        visible = FolderItems.matching(files, query: query)
        if let selected, visible.contains(where: { $0.url == selected }) { return }
        selected = visible.first?.url
    }

    func point(at url: URL) {
        let now = NSEvent.mouseLocation
        guard now != pointer else { return }
        pointer = now
        if selected != url { selected = url }
    }
    func holdPointer() { pointer = NSEvent.mouseLocation }

    func stop() {
        reading?.cancel()
        watch?.stop()
        watch = nil
    }

    func enter(_ url: URL) {
        parents.append((folder, query))
        change(to: url)
    }

    func goBack() {
        guard let last = parents.popLast() else { return }
        change(to: last.folder, query: last.query, restoring: folder)
    }

    private func change(to url: URL, query: String = "", restoring: URL? = nil) {
        FilePreview.shared.hide()
        folder = url
        files = []
        visible = []
        modified = [:]
        selected = nil
        returningTo = restoring
        self.query = query
        start()
    }

    /// The first look at Downloads makes macOS ask the user, so watching starts only after it worked.
    private func read(isNew: Bool) {
        reading?.cancel()
        let folder = self.folder
        isReading = isNew
        reading = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { Self.contents(of: folder) }.value
            guard !Task.isCancelled, let self else { return }
            isReading = false
            switch result {
            case .success(let contents):
                problem = nil
                files = order.sort(contents.files)
                if let selected {
                    if !files.contains(where: { $0.url == selected }) { FilePreview.shared.hide() }
                    else if modified[selected] != contents.modified[selected] { FilePreview.shared.follow(selected, refresh: true) }
                }
                modified = contents.modified
                if let returningTo { selected = returningTo; self.returningTo = nil }
                filter()
                if isNew { visits += 1 }
                if watch == nil { watch = FolderWatch(folder, delay: .milliseconds(500)) { [weak self] in self?.read(isNew: false) } }
            case .failure(let error):
                watch?.stop()
                watch = nil
                files = []
                visible = []
                modified = [:]
                selected = nil
                problem = error.localizedDescription
            }
        }
    }

    nonisolated private static func contents(of folder: URL) -> Result<(files: [FileEntry], modified: [URL: Date]), any Error> {
        let keys: Set<URLResourceKey> = [.addedToDirectoryDateKey, .contentModificationDateKey, .localizedTypeDescriptionKey, .isDirectoryKey,
                                         .isPackageKey, .localizedNameKey]
        return Result {
            // macOS does not list a folder that is a link to another place.
            let place = folder.resolvingSymlinksInPath()
            let urls = try FileManager.default.contentsOfDirectory(at: place, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
            var modified: [URL: Date] = [:]
            let files = urls.map { url in
                let values = try? url.resourceValues(forKeys: keys)
                modified[url] = values?.contentModificationDate
                return FileEntry(url: url, name: values?.localizedName ?? url.lastPathComponent,
                                 added: values?.addedToDirectoryDate ?? values?.contentModificationDate ?? .distantPast,
                                 kind: values?.localizedTypeDescription ?? "",
                                 isFolder: values?.isDirectory == true && values?.isPackage != true)
            }
            return (files, modified)
        }
    }
}

/// The popover of a folder: its files as a list or a grid.
struct FolderView: View {
    let folder: URL
    let app: AppState
    @State private var model: FolderModel
    @State private var reveal = 0
    @State private var focusRequest = 0
    @FocusState private var searching: Bool
    @State private var typing = TypeSelect()
    @AppStorage("folderOrder") private var order = FileOrder.added
    @AppStorage("folderGrid") private var isGrid = true
    private static let columns = 4

    init(folder: URL, app: AppState) {
        self.folder = folder
        self.app = app
        _model = State(initialValue: FolderModel(folder))
    }

    var body: some View {
        let files = model.visible
        @Bindable var browser = model
        VStack(alignment: .leading, spacing: 8) {
            header
            SearchField(prompt: "Filter by name or kind", text: $browser.query, isFocused: $searching, move: { direction in
                focusFiles()
                if direction < 0 { model.selected = files.last?.url }
                reveal += 1
            }, submit: { _ = press(.open, files) }) {
                if !searching && model.query.isEmpty { Text("⌘F").font(.caption).foregroundStyle(.secondary) }
            }
            ScrollViewReader { reader in
                ScrollView { if isGrid { grid(files) } else { list(files) } }
                    .onChange(of: reveal) { if let url = model.selected { reader.scrollTo(url) } }
                    .onChange(of: model.query) { reveal += 1 }
                    .onChange(of: isGrid) { reveal += 1 }
                    .onChange(of: model.visits) {
                        if let url = model.selected { reader.scrollTo(url) }
                    }
            }
            .overlay { if files.isEmpty { emptyText } }
            footer
        }
        .frame(width: Metrics.wide, height: 440)
        .background(FolderKeys(focusRequest: focusRequest) { press($0, files) })
        .onAppear {
            model.order = order
            model.start()
            PopoverCenter.shared.onEscape = {
                if FilePreview.shared.hideIfOpen() { return true }
                guard searching || !model.query.isEmpty else { return false }
                model.query = ""
                focusFiles()
                return true
            }
        }
        .onChange(of: order) { _, new in model.order = new; reveal += 1 }
        .onChange(of: model.folder) { focusFiles() }
        .onDisappear {
            model.stop()
            FilePreview.shared.hide()
        }
        .onChange(of: model.selected) { _, url in FilePreview.shared.follow(url) }
    }

    // MARK: Parts

    private var header: some View {
        HStack(spacing: 8) {
            if !model.parents.isEmpty {
                Button { model.goBack() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold)).frame(width: 22, height: 22).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityLabel("Back")
            }
            Text(AppStore.name(of: model.folder)).font(.headline).lineLimit(1).truncationMode(.middle).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Picker("Sort by", selection: $order) {
                Text("Date Added").tag(FileOrder.added)
                Text("Name").tag(FileOrder.name)
                Text("Kind").tag(FileOrder.kind)
            }
            .labelsHidden().fixedSize()
            Picker("View", selection: $isGrid) {
                Image(systemName: "square.grid.2x2").accessibilityLabel("Grid").tag(true)
                Image(systemName: "list.bullet").accessibilityLabel("List").tag(false)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
        }
        .padding(.leading, model.parents.isEmpty ? Metrics.rowSide : 2)
    }

    private var footer: some View {
        HStack {
            if model.problem == nil && !model.isReading {
                let count = model.visible.count
                Text(model.query.isEmpty ? (count == 1 ? "1 item" : "\(count) items") : "\(count) of \(model.count)")
                    .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            Button("Open in Finder") {
                PopoverCenter.shared.close()
                NSWorkspace.shared.open(model.folder)
            }
        }
    }

    @ViewBuilder private var emptyText: some View {
        if let problem = model.problem {
            VStack(spacing: 8) {
                Text("This folder could not be read").font(.headline)
                Text(problem).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Try Again") { model.start(); focusFiles() }
                Button("Open Files & Folders Settings…") { SettingsPage.files.open() }
            }
            .padding(24)
        } else if model.isReading {
            ProgressView("Loading…").controlSize(.small)
        } else if model.count > 0 {
            VStack(spacing: 8) {
                Text("No matching items").font(.headline)
                Button("Clear Filter") { model.query = ""; searching = true }
            }
        } else {
            Text("This folder is empty").foregroundStyle(.secondary)
        }
    }

    private func grid(_ files: [FileEntry]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: Self.columns), spacing: 4) {
            ForEach(files) { file in
                cell(file) {
                    VStack(spacing: 4) {
                        FilePicture(url: file.url, side: 64, modified: model.modified[file.url])
                        Text(file.name).font(.subheadline).lineLimit(2).multilineTextAlignment(.center).truncationMode(.middle)
                            .frame(height: 30, alignment: .top)
                    }
                    .frame(maxWidth: .infinity).padding(6)
                }
            }
        }
    }

    private func list(_ files: [FileEntry]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(files) { file in
                cell(file) {
                    HStack(spacing: 8) {
                        FilePicture(url: file.url, side: 24, modified: model.modified[file.url])
                        Text(file.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(order == .kind ? file.kind : file.added.formatted(date: .abbreviated, time: .omitted))
                            .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        if file.isFolder { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary) }
                    }
                    .padding(.horizontal, Metrics.rowSide).frame(height: Metrics.rowHeight)
                }
            }
        }
    }

    /// What a file does is the same in both views: click opens it, dragging takes it out.
    private func cell(_ file: FileEntry, @ViewBuilder content: () -> some View) -> some View {
        content()
            .background { RowShade(isChosen: model.selected == file.url) }
            .contentShape(.rect)
            .onContinuousHover { if case .active = $0 { model.point(at: file.url) } }
            .onTapGesture { open(file) }
            .onDrag { NSItemProvider(object: file.url as NSURL) }
            .contextMenu {
                Button("Open") { open(file) }
                Button("Quick Look") { model.selected = file.url; FilePreview.shared.toggle(file.url) }
                Button("Show in Finder") {
                    PopoverCenter.shared.close()
                    NSWorkspace.shared.activateFileViewerSelecting([file.url])
                }
                Divider()
                Button("Move to Trash") { app.trash.recycle([file.url]) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(model.selected == file.url ? .isSelected : [])
            .accessibilityAction { open(file) }
            .id(file.url)
    }

    // MARK: Actions

    private func focusFiles() {
        searching = false
        typing = TypeSelect()
        model.holdPointer()
        focusRequest += 1
    }

    private func open(_ file: FileEntry) {
        if file.isFolder { model.enter(file.url); return }
        PopoverCenter.shared.close()
        NSWorkspace.shared.open(file.url)
    }

    /// Returns false for keys the popover does not use.
    private func press(_ key: FolderKeys.Key, _ files: [FileEntry]) -> Bool {
        let now = files.firstIndex { $0.url == model.selected }
        switch key {
        case .find:
            searching = true
        case .space:
            guard let now else { return true }
            FilePreview.shared.toggle(files[now].url)
        case .open:
            if let now { open(files[now]) }
        case .back:
            model.goBack()
        case .letters(let text):
            let typed = typing.add(text, at: ProcessInfo.processInfo.systemUptime)
            guard let found = TypeSelect.index(of: typed, in: files.map(\.name)) else { return true }
            model.holdPointer()
            model.selected = files[found].url
            reveal += 1
        case .move(let across, let down):
            if !isGrid, across != 0 { return false }
            guard let next = FolderItems.next(now, count: files.count, columns: isGrid ? Self.columns : 1,
                                              across: across, down: down) else { return true }
            model.holdPointer()
            model.selected = files[next].url
            reveal += 1
        }
        return true
    }
}

/// A small picture of a file: its icon at once, then what is inside.
struct FilePicture: View {
    let url: URL
    let side: CGFloat
    var modified: Date?
    private struct Request: Equatable { let url: URL; let modified: Date?; let side: CGFloat; let scale: CGFloat }
    @State private var picture: CGImage?
    @State private var icon: NSImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        Group {
            if let picture { Image(decorative: picture, scale: scale).resizable().scaledToFit() } else {
                IconView(icon ?? NSImage(), size: side)
            }
        }
        .frame(width: side, height: side)
        .task(id: Request(url: url, modified: modified, side: side, scale: scale)) {
            picture = nil
            icon = nil
            // Rows scrolled out of view before the next frame need neither a file lookup nor Quick Look.
            if side <= 64 { try? await Task.sleep(for: .milliseconds(16)) }
            guard !Task.isCancelled else { return }
            icon = NSWorkspace.shared.icon(forFile: url.path)
            let loaded = await Self.load(url, side: side, scale: scale)
            guard !Task.isCancelled else { return }
            picture = loaded
        }
    }

    private static func load(_ url: URL, side: CGFloat, scale: CGFloat) async -> CGImage? {
        let size = CGSize(width: side, height: side)
        let request = QLThumbnailGenerator.Request(fileAt: url, size: size, scale: scale, representationTypes: .thumbnail)
        request.iconMode = true
        return await withCheckedContinuation { waiting in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { @Sendable found, _ in waiting.resume(returning: found?.cgImage) }
        }
    }
}

/// Receives the keys for the folder popover. An AppKit view is needed, because Quick Look asks the focused view for control.
private struct FolderKeys: NSViewRepresentable {
    enum Key { case find, space, open, back, move(Int, Int), letters(String) }
    let focusRequest: Int
    let press: (Key) -> Bool

    func makeNSView(context: Context) -> FolderKeyView { FolderKeyView() }
    func updateNSView(_ view: FolderKeyView, context: Context) {
        view.press = press
        if view.focusRequest != focusRequest {
            view.focusRequest = focusRequest
            view.takeFocus()
        }
    }
}

private final class FolderKeyView: NSView {
    var focusRequest = 0
    var press: (FolderKeys.Key) -> Bool = { _ in false }
    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        takeFocus()
    }

    func takeFocus() {
        // The popover is still being put together, so take the keyboard a moment later.
        Task { [weak self] in
            guard let self, let window else { return }
            window.makeKey()
            window.makeFirstResponder(self)
        }
    }

    override func keyDown(with event: NSEvent) {
        let isCommand = event.modifierFlags.contains(.command)
        if isCommand, event.charactersIgnoringModifiers?.lowercased() == "f", press(.find) { return }
        let key: FolderKeys.Key? = switch event.keyCode {
        case 126 where isCommand: .back
        case 125 where isCommand: .open
        case 49: .space
        case 36, 76: .open
        case 51: .back
        case 123: .move(-1, 0)
        case 124: .move(1, 0)
        case 125: .move(0, 1)
        case 126: .move(0, -1)
        default: isCommand || event.modifierFlags.contains(.control) ? nil
            : event.characters.flatMap { $0.first.map { $0.isLetter || $0.isNumber || $0.isPunctuation } == true ? .letters($0) : nil }
        }
        if let key, press(key) { return }
        super.keyDown(with: event)
    }

    nonisolated override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    nonisolated override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { FilePreview.shared.takeControl() }
    }
    nonisolated override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {}
}

/// Shows one file in Apple's Quick Look window. It lives as long as the app, because the window keeps no strong link to it.
@MainActor private final class FilePreview: NSObject, QLPreviewPanelDataSource {
    static let shared = FilePreview()
    private var url: URL?

    private var panel: QLPreviewPanel? { QLPreviewPanel.sharedPreviewPanelExists() ? QLPreviewPanel.shared() : nil }

    func toggle(_ url: URL) { if panel?.isVisible == true && url == self.url { hide() } else { show(url) } }

    /// Keeps the open preview on the selected file.
    func follow(_ url: URL?, refresh: Bool = false) {
        guard let url else { hide(); return }
        guard let panel, panel.isVisible, refresh || url != self.url else { return }
        self.url = url
        panel.reloadData()
    }

    func takeControl() { QLPreviewPanel.shared()?.dataSource = self }

    /// Returns true when there was something to close.
    func hideIfOpen() -> Bool {
        guard panel?.isVisible == true else { return false }
        hide()
        return true
    }

    func hide() {
        guard url != nil else { return }
        url = nil
        panel?.orderOut(nil)
    }

    private func show(_ url: URL) {
        guard let panel = QLPreviewPanel.shared() else { return }
        self.url = url
        panel.hidesOnDeactivate = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)       // above the popover
        panel.updateController()
        if panel.dataSource == nil { panel.dataSource = self }
        panel.reloadData()
        panel.orderFrontRegardless()        // the popover keeps the keyboard, so the arrow keys still work
        closeWithPopover()
    }

    /// The preview belongs to the popover and closes with it.
    private func closeWithPopover() {
        withObservationTracking { _ = PopoverCenter.shared.openID } onChange: {
            Task { @MainActor in FilePreview.shared.hide() }
        }
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { url == nil ? 0 : 1 }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        let shown = MainActor.assumeIsolated { url }
        return shown.map { $0 as NSURL }
    }
}
