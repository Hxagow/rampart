import AppKit
import RempartCore
import SwiftUI

struct MainWindow: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            ServiceBanner(model: model)
                .padding([.horizontal, .top], 16)

            TabView {
                ScheduleTab(model: model)
                    .tabItem { Label("Schedule", systemImage: "calendar") }
                BlocklistTab(model: model)
                    .tabItem { Label("Websites", systemImage: "list.bullet") }
                SettingsTab(model: model)
                    .tabItem { Label("Settings", systemImage: "gearshape") }
            }
            .padding(16)
            .disabled(model.status == nil)

            Divider()

            footer
        }
        .frame(width: 740, height: 700)
        .background(WindowCloseGuard { window in
            guard model.isDirty else { return true }
            Task { @MainActor in
                if await model.resolvePendingChanges() { window.close() }
            }
            return false
        })
        .onChange(of: model.draft) { _ in
            if model.isDirty { model.notice = nil }
        }
    }

    @ViewBuilder
    private var footer: some View {
        HStack(spacing: 12) {
            if model.isDirty {
                Image(systemName: "pencil.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Unapplied changes").font(.callout.weight(.semibold))
                    Text("They only take effect once you click Apply.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Circle()
                    .fill(model.isBlocking ? Color.accentColor : (model.status == nil ? Color.gray : Color.green))
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                StatusLine(model: model)
                if let notice = model.notice {
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer()
            Button("Revert") { model.discardDraft() }
                .disabled(!model.isDirty || model.busy)
            Button("Apply") { Task { await model.applyDraft() } }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(!model.isDirty || model.busy || model.status == nil)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(model.isDirty ? Color.accentColor.opacity(0.08) : Color.clear)
        .animation(.easeOut(duration: 0.2), value: model.isDirty)
    }
}

/// Intercepts closing the SwiftUI window without replacing its delegate:
/// every other message is forwarded to the original delegate.
struct WindowCloseGuard: NSViewRepresentable {
    let shouldClose: (NSWindow) -> Bool

    func makeNSView(context: Context) -> GuardView {
        let view = GuardView()
        view.shouldClose = shouldClose
        return view
    }

    func updateNSView(_ view: GuardView, context: Context) {
        view.shouldClose = shouldClose
        view.proxy?.shouldClose = shouldClose
    }

    final class GuardView: NSView {
        var shouldClose: ((NSWindow) -> Bool)?
        var proxy: CloseProxy?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, let shouldClose, !(window.delegate is CloseProxy) else { return }
            let proxy = CloseProxy(original: window.delegate, shouldClose: shouldClose)
            window.delegate = proxy
            self.proxy = proxy
        }
    }

    final class CloseProxy: NSObject, NSWindowDelegate {
        weak var original: NSWindowDelegate?
        var shouldClose: (NSWindow) -> Bool

        init(original: NSWindowDelegate?, shouldClose: @escaping (NSWindow) -> Bool) {
            self.original = original
            self.shouldClose = shouldClose
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            guard shouldClose(sender) else { return false }
            return original?.windowShouldClose?(sender) ?? true
        }

        override func responds(to aSelector: Selector!) -> Bool {
            super.responds(to: aSelector) || (original?.responds(to: aSelector) ?? false)
        }

        override func forwardingTarget(for aSelector: Selector!) -> Any? {
            original?.responds(to: aSelector) == true ? original : nil
        }
    }
}

// MARK: - Websites

struct BlocklistTab: View {
    @ObservedObject var model: AppModel
    @State private var input = ""
    @State private var rejected: [String] = []
    @State private var selection = Set<String>()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("", selection: $model.draft.allowlistMode) {
                Text("Blocklist — block only these websites").tag(false)
                Text("Allowlist — block everything except these websites").tag(true)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()

            HStack {
                TextField("example.com, 1.2.3.4, 10.0.0.0/8, example.com:443 — paste several at once", text: $input)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("Add", action: add)
                    .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !rejected.isEmpty {
                Text("Not recognized: \(rejected.joined(separator: ", "))")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            List(selection: $selection) {
                ForEach(model.draft.blocklist, id: \.self) { entry in
                    HStack {
                        Text(entry).font(.body.monospaced())
                        Spacer()
                        if lockedEntries.contains(entry) {
                            Image(systemName: "lock.fill")
                                .foregroundStyle(.secondary)
                                .help("Stays blocked until the current block ends")
                        }
                    }
                    .tag(entry)
                }
            }
            .onDeleteCommand(perform: removeSelection)
            .frame(minHeight: 220)

            HStack {
                Button("Remove", action: removeSelection).disabled(selection.isEmpty)
                Button("Import SelfControl List…") { model.importSelfControlList() }
                Spacer()
                Text(Formatters.entryCount(model.draft.blocklist.count)).font(.caption).foregroundStyle(.secondary)
            }

            Toggle("Also block common variants (www., m., api.…)", isOn: $model.draft.includeCommonSubdomains)
            Toggle("Always allow the local network (allowlist mode)", isOn: $model.draft.allowLocalNetworks)
                .disabled(!model.draft.allowlistMode)

            if model.isBlocking {
                Text("A block is in progress: websites you add are blocked right away; websites you remove stay blocked until the next block.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(8)
    }

    private var lockedEntries: Set<String> {
        guard let session = model.session, !session.allowlistMode else { return [] }
        return Set(session.entries)
    }

    private func add() {
        let parts = input.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace }).map(String.init)
        var accepted: [String] = []
        rejected = []
        for part in parts {
            if let entry = BlockEntry.parse(part) { accepted.append(entry.description) } else { rejected.append(part) }
        }
        model.draft.blocklist = BlockEntry.normalizedList(model.draft.blocklist + accepted)
        input = rejected.joined(separator: " ")
    }

    private func removeSelection() {
        model.draft.blocklist.removeAll { selection.contains($0) }
        selection.removeAll()
    }
}

// MARK: - Settings

struct SettingsTab: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section("Blocking Service") {
                LabeledContent("Status") {
                    if model.status?.developmentMode == true {
                        Text("Development mode (dry run)").foregroundStyle(.orange)
                    } else if model.status != nil {
                        Text("Installed and running — version \(model.status!.version)").foregroundStyle(.green)
                    } else if model.helperInstalled {
                        Text("Installed but not responding").foregroundStyle(.orange)
                    } else {
                        Text("Not installed").foregroundStyle(.red)
                    }
                }
                HStack {
                    Button(model.helperInstalled ? L("Reinstall / Update…") : L("Install…")) {
                        Task { await model.installHelper() }
                    }
                    Button("Uninstall…") { Task { await model.uninstallHelper() } }
                        .disabled(!model.helperInstalled || model.isBlocking)
                }
                .disabled(model.busy)
                Text("The service runs in the background with administrator rights: it applies your schedule, edits /etc/hosts and the pf firewall, and removes everything when a block ends. It cannot be uninstalled during a block.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("App") {
                Toggle("Show Rampart in the menu bar at login", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                ))
                Text("Optional: your schedule is applied even when the app is not open.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Import") {
                Button("Import Schedule from SelfControl Scheduler") { model.importLegacySchedule() }
                    .disabled(!model.legacyScheduleAvailable)
                Button("Import SelfControl List (.selfcontrol)…") { model.importSelfControlList() }
            }
        }
        .formStyle(.grouped)
    }
}
