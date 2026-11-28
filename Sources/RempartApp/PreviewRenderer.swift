#if DEBUG
import AppKit
import RempartCore
import SwiftUI

/// Renders the main screens offscreen with sample data, to check
/// the design and produce screenshots without taking over the screen.
@MainActor
enum PreviewRenderer {
    static func renderIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--render-previews"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1])
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let model = AppModel.shared
        var config = RempartConfig(scheduleEnabled: true)
        for i in 0..<5 {
            config.week[i].slots = [TimeSlot(start: 9 * 60, end: 12 * 60), TimeSlot(start: 14 * 60, end: 18 * 60)]
        }
        config.week[4].slots.append(TimeSlot(start: 22 * 60, end: 6 * 60))
        let now = Date()
        func status(_ session: BlockSession?) -> DaemonStatus {
            DaemonStatus(version: RempartVersion.build, config: config, session: session, rulesApplied: true,
                         lastError: nil, serverTime: now, developmentMode: false)
        }
        let session = BlockSession(startedAt: now.addingTimeInterval(-40 * 60), endDate: now.addingTimeInterval(80 * 60),
                                   entries: config.blocklist, allowlistMode: false,
                                   includeCommonSubdomains: true, allowLocalNetworks: true)

        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let suffix = appearance == .aqua ? "light" : "dark"
            model.debugUse(status: status(nil))
            render(MenuContent(model: model), size: nil, appearance: appearance, to: dir.appendingPathComponent("menu-idle-\(suffix).png"))
            model.debugUse(status: status(session))
            render(MenuContent(model: model), size: nil, appearance: appearance, to: dir.appendingPathComponent("menu-active-\(suffix).png"))
            render(MainWindow(model: model), size: nil, appearance: appearance, to: dir.appendingPathComponent("window-\(suffix).png"))
            var fresh = status(nil)
            fresh.config = RempartConfig()
            model.debugUse(status: fresh)
            render(MainWindow(model: model), size: nil, appearance: appearance, to: dir.appendingPathComponent("window-firstrun-\(suffix).png"))
            var disabled = status(nil)
            disabled.config.scheduleEnabled = false
            model.debugUse(status: disabled)
            render(MainWindow(model: model), size: nil, appearance: appearance, to: dir.appendingPathComponent("window-disabled-\(suffix).png"))
            model.debugUse(status: status(nil))
            model.draft.week[0].slots.append(TimeSlot(start: 19 * 60, end: 21 * 60))
            render(MainWindow(model: model), size: nil, appearance: appearance, to: dir.appendingPathComponent("window-dirty-\(suffix).png"))
        }
        exit(0)
    }

    static func render<V: View>(_ view: V, size: CGSize?, appearance: NSAppearance.Name, to url: URL, background: Bool = true) {
        guard let rep = bitmap(view, size: size, appearance: appearance, background: background) else { return }
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// Draws real app views (AppKit-backed controls included) into a bitmap at screen scale.
    static func bitmap<V: View>(_ view: V, size: CGSize?, appearance: NSAppearance.Name, background: Bool = true) -> NSBitmapImageRep? {
        let host = NSHostingView(rootView: view
            .background(background ? Color(nsColor: .windowBackgroundColor) : Color.clear)
            .environment(\.controlActiveState, .key)
            .environment(\.colorScheme, appearance == .aqua ? .light : .dark)
            .environment(\.locale, AppLocale.current))
        host.appearance = NSAppearance(named: appearance)
        let fitting = size ?? host.fittingSize
        let window = KeyLookingWindow(contentRect: NSRect(origin: .zero, size: fitting), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: fitting)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep
    }

    static func image<V: View>(_ view: V, appearance: NSAppearance.Name = .darkAqua) -> NSImage? {
        guard let rep = bitmap(view, size: nil, appearance: appearance, background: false) else { return nil }
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}
/// Offscreen window that reports itself as key, so controls draw in their
/// active colors in screenshots.
final class KeyLookingWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var canBecomeKey: Bool { true }
}
#endif
