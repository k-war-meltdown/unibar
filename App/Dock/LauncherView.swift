import AppKit
import SwiftUI
import UniBarCore

/// Opens with the windows and files the user most likely wants to go back to. Typing finds any app, window, file and command,
/// arranges windows and flips switches.
struct LauncherView: View {
    @State private(set) var model: ContinueModel
    private var hover: LauncherHover { model.hover }
    @State private var byPointer = false
    @State private var inspecting = false
    @FocusState private var isFocused: Bool
    private var app: AppState { model.app }
    private let height: CGFloat

    init(app: AppState, anchor: Anchor) {
        _model = State(initialValue: ContinueModel(app: app, anchor: anchor))
        let available = (anchor.screen?.frame.maxY ?? 0) - anchor.barTop - 40 - 2 * Metrics.popoverPadding
        height = available > 0 ? min(480, available) : 480
    }

    static func open(_ app: AppState, from anchor: Anchor, notice: String?) {
        PopoverCenter.shared.show("launcher", from: anchor, keyboard: true) { LauncherView(app: app, anchor: anchor) }
        app.work.notice = notice
    }

    var body: some View {
        VStack(spacing: 8) {
            message
            if !model.text.isEmpty {
                Picker("Search in", selection: $model.scope) {
                    ForEach(LauncherScope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 2)
                .onChange(of: model.scope) { isFocused = true }
            }
            ScrollViewReader { reader in
                ScrollView { list }
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: model.selected) { _, id in
                        // Scrolling under a resting pointer would select the next row again and again.
                        if !byPointer, let id { reader.scrollTo(id) }
                        byPointer = false
                    }
            }
            .overlay { if model.groups.isEmpty { empty } }
            .opacity(inspecting ? 0 : 1)
            .allowsHitTesting(!inspecting)
            .accessibilityHidden(inspecting)
            .overlay {
                if inspecting, let file = model.selectedFile {
                    LauncherDetails(file: file, model: model) { hover.hold(); inspecting = false; isFocused = true }.id(file.path)
                }
            }
            if let hidden = model.hidden {
                HStack {
                    Text(hidden.text).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Undo") { withAnimation(.bar) { model.undoHide() } }.help("⌘Z")
                }
                .font(.callout).padding(.horizontal, Metrics.rowSide)
            }
            if model.isPage, !model.pinnedApps.isEmpty { PinnedApps(model: model) }
            field
        }
        .frame(width: Metrics.wide, height: height)
        .background { keys }
        .onAppear {
            isFocused = true
            PopoverCenter.shared.onEscape = { [weak search = model, state = $inspecting] in
                if state.wrappedValue { search?.hover.hold(); state.wrappedValue = false; return true }
                guard let search, !search.query.isEmpty else { return false }
                search.query = ""
                return true
            }
        }
        .task { await model.appear() }
        .onDisappear { hover.cancel(); model.disappear() }
        .onChange(of: model.query) { hover.cancel(); inspecting = false; byPointer = false }
        .onChange(of: model.scope) { hover.cancel(); inspecting = false; byPointer = false }
        .onChange(of: model.selectedFile) { if model.selectedFile == nil { inspecting = false } }
        .onChange(of: app.apps.entries) { if !model.text.isEmpty || !model.isPage || !app.settings.value.launcherPinned.isEmpty { model.update(keeps: true) } }
        .onChange(of: app.catalog.apps) { model.update(keeps: true) }
        .onChange(of: app.work.others) { model.update(keeps: true) }
        .onChange(of: app.windows.rows) { model.update(keeps: true) }
        .onChange(of: app.arrivals.files) { model.update(keeps: true) }
        .onChange(of: app.settings.value.launcherPinned) { if model.text.isEmpty { model.update(keeps: true) } }
        .onChange(of: app.permitted) { model.update(keeps: false) }
        .onChange(of: model.commandCount) { if !model.text.isEmpty { model.update(keeps: true) } }
    }

    @ViewBuilder private var empty: some View {
        if model.isSearching || model.text.isEmpty {
            ProgressView(model.isSearching ? "Searching…" : "Looking for your apps…").controlSize(.small)
        } else {
            ContentUnavailableView {
                Label("No Results", systemImage: "magnifyingglass")
            } description: {
                Text(model.scope == .all ? "Try a different app, file, window, or command." : "No matches in \(model.scope.rawValue).")
            } actions: {
                if model.scope != .all { Button("Search All") { model.scope = .all } }
            }
        }
    }

    // MARK: Parts

    /// One message at a time, so the list never moves far down: trouble first, then what is missing, then a question.
    @ViewBuilder private var message: some View {
        if let notice = app.work.notice {
            NoticeLine(text: notice) { app.work.notice = nil }
        } else if model.text.isEmpty {
            if model.state == .needsPermission {
                line("UniBar needs a permission to show your recent work.") { Button("Allow…") { PopoverCenter.shared.close(); Permission.ask() } }
            } else if !model.showsApps, app.permitted, app.settings.value.asksForArrivals {
                // macOS asks about each folder, so the user hears about it here first.
                line("Show new downloads and screenshots here? macOS will ask first.") {
                    Button("No") { withAnimation(.bar) { model.declineArrivals() } }.accessibilityLabel("Do not show new downloads and screenshots")
                    Button("Show") { model.allowArrivals() }.accessibilityLabel("Show new downloads and screenshots")
                }
            } else if model.state == .learning, !model.showsApps {
                line("The windows and files you use will show here.") { EmptyView() }
            }
        }
    }

    private func line(_ text: String, @ViewBuilder buttons: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            buttons()
        }
        .font(.callout).padding(.horizontal, Metrics.rowSide).padding(.top, 4)
    }

    private var field: some View {
        SearchField(prompt: "Search apps, windows, files, and commands", text: $model.query, isFocused: $isFocused,
                    move: { model.move($0) }, submit: { model.open() }) {
            if let file = model.selectedFile {
                Button {
                    hover.hold()
                    if let id = model.selected { _ = model.point(at: id) }
                    inspecting.toggle()
                    isFocused = true
                } label: {
                    Label(inspecting ? "Back" : "Info", systemImage: inspecting ? "chevron.backward" : "info.circle")
                        .font(.callout.weight(.medium)).fixedSize().padding(.horizontal, 7).frame(height: 24)
                        .background(.primary.opacity(0.065), in: Capsule()).contentShape(.capsule)
                }
                .buttonStyle(.plain).keyboardShortcut("i").help("\(file.name) (⌘I)")
                .accessibilityLabel(inspecting ? "Back to results" : "Info for \(file.name)")
            }
            if model.text.isEmpty, model.state == .ready {
                Button { model.showsApps.toggle(); isFocused = true } label: {
                    HStack(spacing: 5) {
                        Text(model.showsApps ? "Continue" : "All Apps").fontWeight(.medium)
                        Text("⌘L").foregroundStyle(.secondary)
                    }
                    .font(.callout).fixedSize().padding(.horizontal, 8).frame(height: 24)
                    .background(.primary.opacity(0.065), in: Capsule()).contentShape(.capsule)
                }
                .buttonStyle(.plain).keyboardShortcut("l").accessibilityLabel(model.showsApps ? "Continue" : "All apps")
            }
        }
    }

    private var list: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(model.groups) { group in
                HStack {
                    PopoverHeading(group.title)
                    Spacer()
                    Text(group.items.count, format: .number).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .padding(.trailing, Metrics.rowSide).padding(.top, 6).accessibilityLabel("\(group.items.count) results")
                }
                ForEach(group.items) { item in row(item) }
            }
        }
    }

    private func row(_ item: LauncherItem) -> some View {
        LauncherRow(item: item, model: model)
            .contentShape(.rect)
            .onTapGesture { model.open(item) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.spoken(item))
            .accessibilityAddTraits(item.id == model.selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { model.open(item) }
            .modifier(RowExtras(item: item, model: model))
            .overlay(alignment: .trailing) {
                if model.resultsAreCurrent, let row = model.file(item) {
                    Button {
                        hover.hold()
                        guard model.resultsAreCurrent else { return }
                        if model.point(at: item.id) { byPointer = true }
                        guard model.selectedFile?.path == row.path else { return }
                        inspecting = true
                        isFocused = true
                    } label: {
                        Image(systemName: "info.circle").frame(width: 28, height: 28).contentShape(.rect)
                    }
                    .buttonStyle(.plain).foregroundStyle(item.id == model.selected ? .primary : .secondary)
                    .padding(.trailing, 3).accessibilityLabel("Info for \(row.name)")
                }
            }
            .onContinuousHover { phase in
                switch phase {
                case .active:
                    guard !inspecting else { return }
                    hover.enter(item.id, model: model) { byPointer = true }
                case .ended: hover.leave(item.id)
                }
            }
            .onDisappear { hover.leave(item.id) }
            .id(item.id)
    }

    /// The row actions by key. The shortcuts belong to buttons nobody sees, because UniBar has no menu of its own.
    private var keys: some View {
        ZStack {
            // Each one asks for the selected file when the key is pressed, so it never acts on a row from before.
            Button("Pin") { onFile { row in withAnimation(.bar) { model.togglePin(row) } } }.keyboardShortcut("p")
            Button("Show in Finder") { onFile(model.showInFinder) }.keyboardShortcut("r")
            Button("Copy Path") { onFile(model.copyPath) }.keyboardShortcut("c", modifiers: [.command, .option])
            Button("Open With") { onFile(model.chooseApp) }.keyboardShortcut("o")
            // In a search, these keys delete the text. The delete key of a Mac sends the second character.
            ForEach(["\u{8}", "\u{7f}"], id: \.self) { key in
                Button("Hide") { hide() }
                    .keyboardShortcut(KeyEquivalent(Character(key))).disabled(!model.query.isEmpty)
            }
            if model.hidden != nil, model.query.isEmpty { Button("Undo") { withAnimation(.bar) { model.undoHide() } }.keyboardShortcut("z") }
            if !model.text.isEmpty {
                ForEach(Array(LauncherScope.allCases.enumerated()), id: \.element) { index, scope in
                    Button(scope.rawValue) { model.scope = scope }.keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                }
            } else if model.isPage {
                ForEach(Array(model.pinnedApps.prefix(9).enumerated()), id: \.element.id) { i, item in
                    Button(item.name) { model.open(item) }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
                }
            }
        }
        .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
    }

    private func hide() {
        // An open window is there, whatever is remembered, so it cannot be hidden.
        switch model.items.first(where: { $0.id == model.selected }) {
        case .closed(let window): withAnimation(.bar) { model.forget(window) }
        case .file(let row): withAnimation(.bar) { model.hide(row) }
        default: NSSound.beep()
        }
    }

    private func onFile(_ action: (ContinueRow) -> Void) {
        if let row = model.selectedFile { action(row) } else { NSSound.beep() }
    }
}

/// What went wrong with the last choice.
private struct NoticeLine: View {
    let text: String
    let close: () -> Void
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Label(text, systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true)
            Spacer()
            CloseButton(label: "Close this message", action: close)
        }
        .font(.callout).padding(.horizontal, Metrics.rowSide)
        .onAppear { AccessibilityNotification.Announcement(text).post() }
    }
}

/// The apps pinned in the launcher, as a row of icons.
private struct PinnedApps: View {
    let model: ContinueModel
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(model.pinnedApps.enumerated()), id: \.element.id) { i, item in
                    PinnedApp(icon: model.app.apps.icon(model.entry(item)), name: item.name, key: i < 9 ? "⌘\(i + 1)" : nil) { model.open(item) }
                    .contextMenu { AppChoices(item: item, app: model.app) }
                }
            }
            .padding(.horizontal, 8)
        }
        .frame(height: 40)
    }
}

/// One pinned app. It reacts like everything else in the launcher.
private struct PinnedApp: View {
    let icon: NSImage
    let name: String
    let key: String?
    let open: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: open) { IconView(icon, size: 32).frame(width: 40, height: 40).contentShape(.rect) }
            .buttonStyle(PressedSmaller()).background { RowShade(isHovered: isHovered) }.onHover { isHovered = $0 }
            .help(key.map { "\(name) (\($0))" } ?? name).accessibilityLabel(name)
    }
}

/// Gives way under the pointer like the buttons of the bar.
private struct PressedSmaller: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.92 : 1).animation(.press, value: configuration.isPressed)
    }
}

/// One line: picture, name, and what it is or why it is here.
private struct LauncherRow: View {
    let item: LauncherItem
    let model: ContinueModel

    var body: some View {
        switch item {
        case .file(let row):
            line(row.name, model.copied == row.path ? "Path copied" : ContinueText.reason(row), symbol: row.isPinned ? "pin.fill" : nil) {
                // New files are in folders UniBar may read, so they can show what is in them. A name says little about a screenshot.
                if case .arrived = row.reason { FilePicture(url: URL(filePath: row.path), side: 24) } else {
                    picture(FileKind.icon(for: row.path, isFolder: model.isFolder(row.path)))
                }
            }
            .opacity(row.isMissing ? 0.5 : 1)
        case .window(let window): line(ContinueText.title(window), ContinueText.detail(window), app: window.app) { picture(model.app.work.icon(of: window)) }
        case .back(let window): line(ContinueText.title(window), "You were here", app: window.app) { picture(model.app.work.icon(of: window)) }
        case .news(let row): line(row.title, row.detail, app: row.app) { picture(row.icon) }
        case .closed(let window): line(window.title, "Opens \(window.name)") { picture(icon(window.app)) }
        case .plan(let steps): PlanRow(steps: steps, isSelected: item.id == model.selected) { icon($0) }
        case .toggle(let match): SwitchRow(match: match, model: model, isSelected: item.id == model.selected)
        case .appCommand(let command, let owner): CommandRow(command: command, isSelected: item.id == model.selected, app: owner.name)
        case .app(let app): line(app.name, "") { picture(model.app.apps.icon(model.entry(app))) }
        case .command(let command): CommandRow(command: command, isSelected: item.id == model.selected)
        }
    }

    private func picture(_ icon: NSImage) -> some View { IconView(icon, size: 24) }
    private func icon(_ id: String) -> NSImage {
        let state = model.app, app = state.catalog.all(with: state.apps.entries).first { $0.id == id }
        return app.map { state.apps.icon(model.entry($0)) } ?? NSWorkspace.shared.icon(for: .application)
    }

    /// `app` stands beside the name, unless the name says it already.
    private func line(_ name: String, _ detail: String, app: String = "", symbol: String? = nil, @ViewBuilder icon: () -> some View) -> some View {
        HStack(spacing: 8) {
            icon()
            Text(name).lineLimit(1).truncationMode(.middle).layoutPriority(1)
            if !app.isEmpty, app != name { Text(app).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
            Spacer(minLength: 8)
            if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary) }
            if !detail.isEmpty {
                // A long name gives way, so the reason can always be read.
                Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                    .frame(maxWidth: 170, alignment: .trailing).fixedSize(horizontal: detail.count < 24, vertical: false)
            }
        }
        .padding(.trailing, model.file(item) == nil ? 0 : 24)
        .padding(.horizontal, Metrics.rowSide).frame(height: Metrics.tallRow)
        .background { RowShade(isChosen: item.id == model.selected) }
    }
}

/// Every step of a line, before Return runs them, with a small plan of the screen.
private struct PlanRow: View {
    let steps: [LineStep]
    let isSelected: Bool
    let icon: (String) -> NSImage
    private static let size = CGSize(width: 132, height: 72)

    private var places: [(app: LineApp, zone: SnapZone)] {
        steps.compactMap { if case .place(let app, let zone) = $0 { (app, zone) } else { nil } }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                if Arranger.leavesStage(steps) { line("Turn off Stage Manager") { RowSymbol("squares.leading.rectangle") } }
                ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                    switch step {
                    case .open(let app): line("Open \(app.name)") { IconView(icon(app.id), size: 24) }
                    case .place(let app, let zone): line(app.name, zone.title) { IconView(icon(app.id), size: 24) }
                    }
                }
            }
            Spacer(minLength: 0)
            plan.padding(.trailing, 4)
        }
        .padding(.horizontal, Metrics.rowSide).padding(.vertical, 6)
        .background { RowShade(isChosen: isSelected) }
    }

    private func line(_ name: String, _ detail: String = "", @ViewBuilder lead: () -> some View) -> some View {
        HStack(spacing: 8) {
            lead().frame(width: 24)
            Text(name).lineLimit(1)
            if !detail.isEmpty { Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
        }
        .frame(height: Metrics.rowHeight)
    }

    /// The same places the windows will take.
    private var plan: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.primary.opacity(0.06))
            ForEach(places, id: \.app.id) { app, zone in
                let frame = zone.frame(in: CGRect(origin: .zero, size: Self.size), gap: 4, current: CGSize(width: 70, height: 44))
                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.primary.opacity(0.1))
                    .overlay { IconView(icon(app.id), size: 18) }
                    .frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height).accessibilityHidden(true)
    }
}

/// A switch of the Mac in the search.
private struct SwitchRow: View {
    let match: ToggleMatch
    let model: ContinueModel
    let isSelected: Bool
    var body: some View {
        HStack(spacing: 8) {
            RowSymbol(match.symbol).foregroundStyle(.secondary).frame(width: 24)
            Text(match.title).lineLimit(1)
            Spacer(minLength: 8)
            Toggle(match.title, isOn: .constant(model.isOn(match.toggle)))
                .labelsHidden().toggleStyle(.switch).controlSize(.small).allowsHitTesting(false)
        }
        .padding(.horizontal, Metrics.rowSide).frame(height: Metrics.tallRow).background { RowShade(isChosen: isSelected) }
    }
}

/// Right click, dragging out, and the same actions for VoiceOver.
private struct RowExtras: ViewModifier {
    let item: LauncherItem
    let model: ContinueModel

    func body(content: Content) -> some View {
        switch item {
        case .file(let row) where row.isMissing:
            content.contextMenu { Button("Unpin") { change { model.togglePin(row) } } }
                .accessibilityAction(named: "Unpin") { change { model.togglePin(row) } }
        case .file(let row):
            content.onDrag { NSItemProvider(object: URL(filePath: row.path) as NSURL) }
                .contextMenu { choices(row) }
                .accessibilityAction(named: row.isPinned ? "Unpin" : "Pin") { change { model.togglePin(row) } }
                .accessibilityAction(named: "Hide") { change { model.hide(row) } }
                .accessibilityAction(named: "Show in Finder") { model.showInFinder(row) }
                .accessibilityAction(named: "Copy Path") { model.copyPath(row) }
                .accessibilityAction(named: "Open With") { model.chooseApp(for: row) }
        case .app(let app): content.contextMenu { AppChoices(item: app, app: model.app) }
        case .window(let window), .back(let window):
            content.contextMenu {
                if let row = model.file(item) { choices(row, canHide: false); Divider() }
                skip(window.appID, window.app)
            }
        case .closed(let window):
            content.contextMenu {
                Button("Remove from List") { change { model.forget(window) } }.keyboardShortcut(.delete)
                skip(window.app, window.name)
            }
            .accessibilityAction(named: "Remove from List") { change { model.forget(window) } }
        case .command(let command): content.contextMenu { KeepButton(path: command.path, menus: model.app.menus) }
        case .appCommand(let command, let owner): content.contextMenu { KeepButton(path: command.path, menus: model.app.menus, app: owner.id) }
        case .news, .plan, .toggle: content
        }
    }

    @ViewBuilder private func skip(_ id: String?, _ name: String) -> some View {
        if let id, !model.app.settings.value.continueSkips.contains(id) {
            Button("Don't Remember This App") { change { model.skip(id, name) } }.accessibilityLabel("Don't remember \(name)")
        }
    }

    private func change(_ action: () -> Void) { withAnimation(.bar) { action() } }

    @ViewBuilder private func choices(_ row: ContinueRow, canHide: Bool = true) -> some View {
        Button("Open") { model.open(item) }
        Menu("Open With") {
            ForEach(FileKind.apps(for: row.path, isFolder: model.isFolder(row.path))) { choice in
                Button { model.open(row, with: choice.url) } label: { Label { Text(choice.name) } icon: { Image(nsImage: choice.icon) } }
            }
        }
        Divider()
        Button("Show in Finder") { model.showInFinder(row) }.keyboardShortcut("r")
        Button("Copy Path") { model.copyPath(row) }.keyboardShortcut("c", modifiers: [.command, .option])
        Divider()
        Button(row.isPinned ? "Unpin" : "Pin") { change { model.togglePin(row) } }.keyboardShortcut("p")
        if canHide { Button("Hide") { change { model.hide(row) } }.keyboardShortcut(.delete) }
    }
}

/// The menu of an app in the launcher.
private struct AppChoices: View {
    let item: CatalogApp
    let app: AppState
    var body: some View {
        if item.id != AppStore.finder {
            Toggle("Keep in UniBar", isOn: Binding(get: { app.apps.pinned.contains(item.id) }, set: { $0 ? app.apps.pin(item.id) : app.apps.unpin(item.id) }))
        }
        Toggle("Pin in Launcher", isOn: Binding(get: { app.settings.value.launcherPinned.contains(item.id) },
                                                set: { _ in app.settings.toggle(item.id, in: \.launcherPinned) }))
        Divider()
        Button("Show in Finder") {
            PopoverCenter.shared.close()
            NSWorkspace.shared.activateFileViewerSelecting([item.url])
        }
    }
}

private struct LauncherDetails: View {
    let file: ContinueRow
    let model: ContinueModel
    let back: () -> Void
    @State private var details: FileFacts.Details?
    @State private var loaded = false

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Button(action: back) { Label("Results", systemImage: "chevron.backward") }
                Spacer()
                Button { model.togglePin(file) } label: {
                    Label(file.isPinned ? "Unpin" : "Pin", systemImage: file.isPinned ? "pin.slash" : "pin")
                }
                .disabled(file.isMissing && !file.isPinned)
            }
            .buttonStyle(.borderless)
            ScrollView {
                VStack(spacing: 6) {
                    if let details, details.canPreview {
                        FilePicture(url: URL(filePath: file.path), side: 112, modified: details.modified)
                    } else if loaded {
                        Image(systemName: file.isMissing ? "questionmark.folder" : "doc").font(.largeTitle).foregroundStyle(.secondary)
                    } else { ProgressView().controlSize(.small) }
                    Text(file.name).font(.headline).lineLimit(2).truncationMode(.middle)
                    Text((file.path as NSString).abbreviatingWithTildeInPath).lineLimit(2).truncationMode(.middle)
                        .font(.callout).foregroundStyle(.secondary).help(file.path)
                    if let details {
                        HStack {
                            Text(details.kind)
                            if let size = details.size { Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)) }
                        }.font(.callout.weight(.medium))
                        if let modified = details.modified {
                            Text("Modified \(modified.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                        }
                    } else if loaded { Text("File details unavailable").font(.callout).foregroundStyle(.secondary) }
                }.frame(maxWidth: .infinity).multilineTextAlignment(.center)
            }.scrollBounceBehavior(.basedOnSize)
            HStack {
                Button(model.copied == file.path ? "Copied" : "Copy Path") { model.copyPath(file) }
                Button("Show in Finder") { model.showInFinder(file) }.disabled(file.isMissing)
                Button("Open") { model.open(.file(file)) }.buttonStyle(.borderedProminent).disabled(file.isMissing)
            }
        }
        .padding(.horizontal, Metrics.rowSide)
        .task {
            let result = await FileFacts.details(file.path)
            guard !Task.isCancelled else { return }
            details = result
            loaded = true
        }
    }
}
