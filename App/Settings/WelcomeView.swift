import SwiftUI
import UniBarCore

/// First run and the guide available from Settings.
struct WelcomeView: View {
    let app: AppState
    let close: () -> Void
    @State private var page = 0
    @State private var selectedMode: BarMode?
    @State private var state = SystemState()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let warning = app.settings.warning { Label(warning, systemImage: "exclamationmark.triangle") }
                    switch page {
                    case 0: intro
                    case 1: setup
                    case 2: permission
                    default: hiding
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(page)
            .scrollBounceBehavior(.basedOnSize)
            HStack {
                HStack(spacing: 6) {
                    ForEach(0..<4) { Circle().fill(Color.primary.opacity($0 == page ? 0.7 : 0.2)).frame(width: 7, height: 7) }
                }
                .accessibilityElement(children: .ignore).accessibilityLabel("Page \(page + 1) of 4")
                Spacer()
                if page > 0 { Button("Back") { page -= 1 } }
                buttons
            }
        }
        .padding(24)
        .task(id: app.isRunning) { if app.isRunning { await state.follow(app) } }
    }

    /// Return always does what brings the user on. On the third page that is the permission, not skipping it.
    @ViewBuilder private var buttons: some View {
        if page == 2, !app.permitted {
            Button("Not Now") { page += 1 }
            Button("Open Settings…") { Permission.ask() }.keyboardShortcut(.defaultAction)
        } else if page == 3 {
            Button("Done") {
                let mode = proposedMode
                if mode == app.bars.machine.mode { close() } else {
                    OldBars.choose(mode, app: app) {
                        if app.bars.machine.mode == mode { close() }
                    }
                }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(proposedMode != .native && !state.rescueReady && proposedMode != app.bars.machine.mode)
        } else {
            Button("Continue") { page += 1 }.keyboardShortcut(.defaultAction)
        }
    }

    private func title(_ text: String) -> some View { Text(text).font(.title2.bold()).accessibilityAddTraits(.isHeader) }

    @ViewBuilder private var intro: some View {
        IconView(NSApp.applicationIconImage, size: 64).accessibilityHidden(true)
        title("One bar for everything")
        Text("The menu bar and the Dock, together at the bottom of the screen.")
        VStack(alignment: .leading, spacing: 8) {
            Label("The menus of the app you use", systemImage: "filemenu.and.selection")
            Label("Your apps, windows, and desktops", systemImage: "macwindow.on.rectangle")
            Label("Menu bar icons, sound, Wi-Fi, and the clock", systemImage: "switch.2")
        }
        Text("Right-click anything in the bar to see what you can do with it.").foregroundStyle(.secondary)
        ConflictNote(state: state)
    }

    @ViewBuilder private var setup: some View {
        title("Choose your bar")
        Text("Preview a setup, then click Apply. Click Continue to skip this step.")
        SetupPicker(settings: app.settings)
        Label("In the launcher, pause on a recent file and click Info or press ⌘I. Press Esc to return.", systemImage: "info.circle")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var permission: some View {
        title("Let UniBar use menus and windows")
        AccessSteps(app: app, hasButton: false)
    }

    private var proposedMode: BarMode {
        selectedMode ?? BarSetup.suggestedMode(welcomeDone: app.settings.value.welcomeDone,
                                               current: app.bars.machine.mode, rescueReady: state.rescueReady)
    }

    @ViewBuilder private var hiding: some View {
        title("Hide the Dock and menu bar?")
        Text("Click Done to apply your choice. You can change it later in General settings.")
            .font(.callout).foregroundStyle(.secondary)
        HideChoice(app: app, state: state, selection: Binding(get: { proposedMode }, set: { selectedMode = $0 }))
        if !state.rescueReady { RescueStatus(state: state) }
        MenuBarHint(mode: proposedMode, state: state)
        LabeledContent("Emergency shortcut", value: ShortcutCenter.shared.emergencyStatus)
            .foregroundStyle(.secondary)
    }
}

/// How to give UniBar the access it needs, step by step.
struct AccessSteps: View {
    let app: AppState
    var hasButton = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if app.permitted {
                Label("System & App Protection Override is on for UniBar.", systemImage: "checkmark.circle.fill")
            } else {
                Text("1. Open System & App Protection Override.")
                Text("2. Click + and choose UniBar.")
                Text("3. Allow it for all apps.")
                if hasButton { Button("Open Settings…") { Permission.ask() } }
            }
            Text("macOS shows a blue mark while UniBar uses menus and windows.").font(.callout).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Shows whether the rescue helper runs, and turns it on.
struct RescueStatus: View {
    let state: SystemState
    @State private var problem: String?
    @State private var installing = false

    var body: some View {
        LabeledContent {
            Button("Turn On") {
                guard !installing else { return }
                installing = true
                problem = nil
                Task {
                    defer { installing = false }
                    do { try await RescueAgent.install() } catch { problem = error.localizedDescription }
                    if !RescueAgent.isReady { RescueAgent.openSettings() }
                    await state.refresh()
                }
            }
            .disabled(installing)
            .accessibilityLabel("Turn On the Rescue Helper")
        } label: {
            Text(installing ? "Turning on the rescue helper…" : "The rescue helper is off")
            Text(problem ?? "It brings the Dock back if UniBar quits unexpectedly.")
        }
    }
}

/// The three ways to treat the Dock and the menu bar.
struct HideChoice: View {
    let app: AppState
    let state: SystemState
    @Binding var selection: BarMode
    static let all: [BarMode] = [.native, .unified, .enhanced]

    static func title(_ mode: BarMode) -> String {
        switch mode {
        case .native: "Leave as they are"
        case .unified: "Hide automatically"
        case .enhanced: "Keep hidden"
        }
    }
    static func detail(_ mode: BarMode) -> String {
        switch mode {
        case .native: "UniBar covers part of a Dock at the bottom."
        case .unified: "The Dock appears when the pointer touches its edge."
        case .enhanced: "Hold Option and touch the top edge to reach the menu bar."
        }
    }
    /// Shows what is really the case, also after the user has canceled the question about the Dock.
    static func binding(_ app: AppState) -> Binding<BarMode> {
        Binding(get: { app.bars.machine.mode }, set: { OldBars.choose($0, app: app) })
    }

    var body: some View {
        Picker("Dock and menu bar", selection: $selection) {
            ForEach(Self.all, id: \.self) { mode in
                VStack(alignment: .leading, spacing: 1) {
                    Text(Self.title(mode) + (mode == .enhanced ? " (recommended)" : ""))
                    Text(Self.detail(mode)).font(.callout).foregroundStyle(.secondary)
                }
                .tag(mode).selectionDisabled(mode != .native && !state.rescueReady)
            }
        }
        .pickerStyle(.radioGroup).labelsHidden()
        if let message = app.bars.message { Text(message).font(.callout) }
    }
}

/// The menu bar's own auto-hide is the user's setting. UniBar only says where it is.
struct MenuBarHint: View {
    let mode: BarMode
    let state: SystemState
    var body: some View {
        if !state.topBarHides, mode != .native {
            LabeledContent("The menu bar still shows. Set it to hide.") { Button("Open Menu Bar Settings…") { SettingsPage.menuBar.open() } }
        }
    }
}

/// Names other bars that are running. UniBar never quits them.
struct ConflictNote: View {
    let state: SystemState
    var body: some View {
        if !state.conflicts.isEmpty {
            Label("\(state.conflicts.formatted()) \(state.conflicts.count == 1 ? "is" : "are") running. Two bars get in each other's way.",
                  systemImage: "exclamationmark.triangle")
        }
    }
}
