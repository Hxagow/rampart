import AppKit
import RempartCore
import SwiftUI

@main
struct RempartApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
                .environment(\.locale, AppLocale.current)
        } label: {
            Image(systemName: model.isBlocking ? "lock.shield.fill" : "shield")
        }
        .menuBarExtraStyle(.window)

        Window("Rampart", id: "main") {
            MainWindow(model: model)
                .environment(\.locale, AppLocale.current)
        }
        .windowResizability(.contentSize)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let dirty = MainActor.assumeIsolated { AppModel.shared.isDirty }
        guard dirty else { return .terminateNow }
        Task { @MainActor in
            let proceed = await AppModel.shared.resolvePendingChanges()
            NSApp.reply(toApplicationShouldTerminate: proceed)
        }
        return .terminateLater
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        MainActor.assumeIsolated {
            PreviewRenderer.renderIfRequested()
            MarketingRenderer.renderIfRequested()
            IconRenderer.renderIfRequested()
        }
        #endif
        Task { @MainActor in
            let model = AppModel.shared
            guard !model.helperInstalled else { return }
            try? await Task.sleep(nanoseconds: 300_000_000)
            if model.confirm(
                title: L("Install the blocking service?"),
                message: L("Rampart blocks websites with a small system service (just like SelfControl). It is installed once with your administrator password; after that, your schedule runs without asking again."),
                confirmTitle: L("Install")
            ) {
                await model.installHelper()
            }
        }
    }
}

// MARK: - Menu bar panel

struct MenuContent: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @AppStorage("quickBlockMinutes") private var minutes = 60
    @AppStorage("quickBlockCustom") private var customDuration = false

    private static let presets = [30, 60, 120, 240]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            MenuHeader(model: model)

            ServiceBanner(model: model, compact: true)

            if model.status != nil {
                Divider()
                quickBlock
            }

            Divider()
            footer
        }
        .padding(16)
        .frame(width: 320)
        .task { await model.refresh() }
    }

    // MARK: Quick block

    private var isCustom: Bool { customDuration || !Self.presets.contains(minutes) }

    private var durationChoice: Binding<Int> {
        Binding(
            get: { isCustom ? 0 : minutes },
            set: { value in
                if value == 0 {
                    customDuration = true
                } else {
                    customDuration = false
                    minutes = value
                }
            }
        )
    }

    private var quickBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.isBlocking ? L("Extend by") : L("Block for"))
                .font(.subheadline.weight(.semibold))

            Picker("Duration", selection: durationChoice) {
                ForEach(Self.presets, id: \.self) { preset in
                    Text(Formatters.duration(minutes: preset)).tag(preset)
                }
                Text("Custom").tag(0)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if isCustom {
                HStack(spacing: 10) {
                    // No `step:`: on macOS it draws a row of tick marks.
                    Slider(value: Binding(
                        get: { Double(minutes) },
                        set: { minutes = max(15, Int(($0 / 15).rounded()) * 15) }
                    ), in: 15...1440)
                    .labelsHidden()
                    Text(Formatters.duration(minutes: minutes))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 58, alignment: .trailing)
                }
            }

            TimelineView(.everyMinute) { context in
                // During a block, the chosen duration is added to the current end.
                let base = max(context.date, model.session?.endDate ?? context.date)
                let end = base.addingTimeInterval(TimeInterval(minutes * 60))
                let total = Int((end.timeIntervalSince(context.date) / 60).rounded(.up))
                Button {
                    Task { await model.startBlock(minutes: min(total, SessionPolicy.maxManualMinutes)) }
                } label: {
                    Label(model.isBlocking ? L("Extend until \(Formatters.dateTime(end))") : L("Block until \(Formatters.dateTime(end))"),
                          systemImage: "lock.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(model.busy || model.isDirty || emptyBlocklist)
            }

            if model.isDirty {
                Label("You have schedule changes that are not applied yet.",
                      systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if emptyBlocklist {
                Text("Add some websites in “Schedule & Websites…” first.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var emptyBlocklist: Bool {
        guard let config = model.savedConfig else { return true }
        return !config.allowlistMode && config.blocklist.isEmpty && !model.isBlocking
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    Label("Schedule & Websites…", systemImage: "calendar")
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            Text("Your schedule and blocks keep running even when the app is closed.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

/// Panel header: app identity when idle, countdown during a block.
struct MenuHeader: View {
    @ObservedObject var model: AppModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let session = model.session {
                active(session, now: context.date)
            } else {
                HStack(spacing: 12) {
                    ShieldBadge(active: false)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Rampart").font(.headline)
                        StatusLine(model: model, showsIdlePrefix: false)
                    }
                }
            }
        }
    }

    private func active(_ session: BlockSession, now: Date) -> some View {
        let total = max(1, session.endDate.timeIntervalSince(session.startedAt))
        let elapsed = min(total, max(0, now.timeIntervalSince(session.startedAt)))
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ShieldBadge(active: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Block in progress").font(.headline)
                    Text("Until \(Formatters.dateTime(session.endDate)) · \(Formatters.entrySummary(session))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(Formatters.remaining(session.endDate.timeIntervalSince(now)))
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                    .accessibilityLabel("Time remaining")
            }
            ProgressView(value: elapsed, total: total)
                .progressViewStyle(AppProgressStyle())
                .tint(.accentColor)
                .accessibilityLabel("Block progress")
        }
    }
}

struct ShieldBadge: View {
    let active: Bool

    var body: some View {
        Image(systemName: active ? "lock.shield.fill" : "shield")
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(active ? Color.accentColor : Color.secondary)
            .frame(width: 36, height: 36)
            .background(Circle().fill(active ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.1)))
            .accessibilityHidden(true)
    }
}

/// Status line: running block with countdown, or the next window.
struct StatusLine: View {
    @ObservedObject var model: AppModel
    var showsIdlePrefix = true

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(text(now: context.date))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(model.isBlocking ? Color.primary : Color.secondary)
                .lineLimit(1)
        }
    }

    private func text(now: Date) -> String {
        if let session = model.session {
            return L("Blocked until \(Formatters.dateTime(session.endDate)) · \(Formatters.remaining(session.endDate.timeIntervalSince(now))) left")
        }
        guard let config = model.savedConfig else { return L("Service not connected") }
        let detail: String
        if !config.scheduleEnabled {
            detail = L("schedule off")
        } else if let next = ScheduleEngine.nextWindow(after: now, week: config.week) {
            detail = L("next window \(Formatters.dateTime(next.start))")
        } else {
            detail = L("no upcoming window")
        }
        return showsIdlePrefix ? L("No block · \(detail)") : detail.prefix(1).uppercased() + detail.dropFirst()
    }
}

/// Banner for "service not installed / not responding / outdated".
struct ServiceBanner: View {
    @ObservedObject var model: AppModel
    var compact = false

    var body: some View {
        if let content {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 6) {
                    Text(content.text).font(compact ? .caption : .callout)
                        .fixedSize(horizontal: false, vertical: true)
                    if let action = content.action {
                        Button(action) { Task { await model.installHelper() } }
                            .disabled(model.busy)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private var content: (text: String, action: String?)? {
        if !model.helperInstalled {
            return (L("The blocking service is not installed."), L("Install Service…"))
        }
        if model.helperNeedsUpdate {
            return (L("The installed service (\(model.status?.version ?? "?")) does not match the app (\(RempartVersion.build))."), L("Update Service…"))
        }
        if let error = model.connectionError {
            return (error, L("Reinstall Service…"))
        }
        if let error = model.status?.lastError {
            return (L("Service error: \(error)"), nil)
        }
        return nil
    }
}
