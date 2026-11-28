#if DEBUG
import AppKit
import RempartCore
import SwiftUI

/// Renders the README images (`Rampart --render-marketing <folder>`):
/// real app views framed as a macOS window and menu bar on a soft gradient.
@MainActor
enum MarketingRenderer {
    static func renderIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--render-marketing"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1])
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        ScreenshotMode.isOn = true
        let model = AppModel.shared
        var config = RempartConfig(scheduleEnabled: true)
        for i in 0..<5 {
            config.week[i].slots = [TimeSlot(start: 9 * 60, end: 12 * 60), TimeSlot(start: 13 * 60 + 30, end: 17 * 60 + 30)]
        }
        config.week[2].slots.append(TimeSlot(start: 21 * 60, end: 23 * 60))
        config.week[4].slots.append(TimeSlot(start: 22 * 60, end: 7 * 60))
        config.week[5].slots = [TimeSlot(start: 10 * 60, end: 12 * 60)]
        let now = Date()
        let session = BlockSession(startedAt: now.addingTimeInterval(-50 * 60), endDate: now.addingTimeInterval(70 * 60),
                                   entries: config.blocklist, allowlistMode: false,
                                   includeCommonSubdomains: true, allowLocalNetworks: true)
        model.debugUse(status: DaemonStatus(version: RempartVersion.build, config: config, session: session,
                                            rulesApplied: true, lastError: nil, serverTime: now, developmentMode: false))

        for scheme in [ColorScheme.light, .dark] {
            let suffix = scheme == .light ? "" : "-dark"
            PreviewRenderer.render(Hero(model: model), size: CGSize(width: 1440, height: 900),
                                   appearance: scheme == .light ? .aqua : .darkAqua,
                                   to: dir.appendingPathComponent("hero\(suffix).png"), background: false)
            PreviewRenderer.render(Stage { MenuPanel(model: model) }, size: CGSize(width: 640, height: 560),
                                   appearance: scheme == .light ? .aqua : .darkAqua,
                                   to: dir.appendingPathComponent("menu\(suffix).png"), background: false)
            PreviewRenderer.render(Stage { FakeWindow { MainWindow(model: model) } }, size: CGSize(width: 900, height: 860),
                                   appearance: scheme == .light ? .aqua : .darkAqua,
                                   to: dir.appendingPathComponent("schedule\(suffix).png"), background: false)
        }
        exit(0)
    }
}

/// Soft mesh-like gradient backdrop.
private struct Backdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            (dark ? Color(red: 0.05, green: 0.06, blue: 0.12) : Color(red: 0.93, green: 0.94, blue: 0.99))
            RadialGradient(colors: [Color(red: 0.36, green: 0.47, blue: 1.0).opacity(dark ? 0.55 : 0.45), .clear],
                           center: UnitPoint(x: 0.15, y: 0.1), startRadius: 0, endRadius: 700)
            RadialGradient(colors: [Color(red: 0.62, green: 0.38, blue: 1.0).opacity(dark ? 0.45 : 0.32), .clear],
                           center: UnitPoint(x: 0.95, y: 0.25), startRadius: 0, endRadius: 650)
            RadialGradient(colors: [Color(red: 0.2, green: 0.8, blue: 0.85).opacity(dark ? 0.3 : 0.28), .clear],
                           center: UnitPoint(x: 0.6, y: 1.05), startRadius: 0, endRadius: 650)
        }
    }
}

private struct Stage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ZStack {
            Backdrop()
            content
        }
    }
}

/// A macOS window frame around real app content.
private struct FakeWindow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: 8) {
                    ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18), Color(red: 0.16, green: 0.78, blue: 0.25)], id: \.self) { c in
                        Circle().fill(c).frame(width: 12, height: 12)
                    }
                    Spacer()
                }
                Text("Rampart").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .frame(height: 30)
            content
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .fixedSize()
        .shadow(color: .black.opacity(0.28), radius: 40, y: 24)
    }
}

/// The menu bar extra panel, as macOS draws it.
private struct MenuPanel: View {
    @ObservedObject var model: AppModel

    var body: some View {
        MenuContent(model: model)
            .background(.regularMaterial)
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.6))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.25), radius: 30, y: 16)
    }
}

private struct MenuBarStrip: View {
    var body: some View {
        HStack(spacing: 18) {
            Image(systemName: "apple.logo").font(.system(size: 14, weight: .medium))
            Text("Rampart").font(.system(size: 13, weight: .bold))
            Spacer()
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 14, weight: .medium))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
            Image(systemName: "wifi").font(.system(size: 13, weight: .medium))
            Image(systemName: "battery.75percent").font(.system(size: 15))
            Text(Date.now.formatted(.dateTime.weekday(.abbreviated).day().month().hour().minute().locale(Locale(identifier: "en_GB"))))
                .font(.system(size: 13, weight: .medium))
        }
        .padding(.horizontal, 18)
        .frame(height: 28)
        .background(.ultraThinMaterial)
    }
}

private struct Hero: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ZStack(alignment: .topLeading) {
            Backdrop()
            FakeWindow { MainWindow(model: model) }
                .scaleEffect(0.92, anchor: .topLeading)
                .offset(x: 190, y: 104)
            VStack(spacing: 0) {
                MenuBarStrip()
                HStack {
                    Spacer()
                    MenuPanel(model: model)
                        .padding(.trailing, 170)
                        .padding(.top, 8)
                }
                Spacer()
            }
        }
        .frame(width: 1440, height: 900)
    }
}
#endif
