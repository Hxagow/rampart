#if DEBUG
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import RempartCore
import SwiftUI

/// Renders the README artwork (`Rampart --render-marketing <folder>`).
/// Real app views are snapshotted first (AppKit controls included), then
/// composed in a pure SwiftUI scene rendered with ImageRenderer.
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
        func status(_ session: BlockSession?) -> DaemonStatus {
            DaemonStatus(version: RempartVersion.build, config: config, session: session, rulesApplied: true,
                         lastError: nil, serverTime: now, developmentMode: false)
        }
        let session = BlockSession(startedAt: now.addingTimeInterval(-35 * 60), endDate: now.addingTimeInterval(25 * 60),
                                   entries: config.blocklist, allowlistMode: false,
                                   includeCommonSubdomains: true, allowLocalNetworks: true)

        // 1. Real UI snapshots (dark appearance).
        model.debugUse(status: status(session))
        let window = PreviewRenderer.image(Chrome { MainWindow(model: model) })
        let activePanel = PreviewRenderer.image(Panel { MenuContent(model: model) })
        let grid = PreviewRenderer.image(
            WeekGrid(week: .constant(config.week), scheduleEnabled: .constant(true),
                     selectedDay: .constant(Calendar.current.component(.weekday, from: now)), selectedSlot: .constant(nil))
                .frame(width: 760)
                .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 14)))
        model.debugUse(status: status(nil))
        let idlePanel = PreviewRenderer.image(Panel { MenuContent(model: model) })

        guard let window, let activePanel, let grid, let idlePanel else { exit(1) }
        let grain = Grain.image(size: CGSize(width: 1600, height: 900))

        // 2. Compositions.
        write(Banner(window: window, panel: activePanel, grain: grain), size: CGSize(width: 1600, height: 860),
              to: dir.appendingPathComponent("banner.png"))
        write(Features(grid: grid, panel: idlePanel, session: session, grain: grain), size: CGSize(width: 1600, height: 560),
              to: dir.appendingPathComponent("features.png"))
        exit(0)
    }

    private static func write<V: View>(_ view: V, size: CGSize, to url: URL) {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        renderer.scale = 2
        guard let cg = renderer.cgImage else { return }
        let rep = NSBitmapImageRep(cgImage: cg)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}

// MARK: - Palette

/// Artwork palette. `--palette <name>` picks one (default: ocean).
private struct Palette {
    let night: Color, deep: Color
    /// Three background glows, the first one also used for the logo and highlights.
    let blue: Color, violet: Color, cyan: Color
    /// Accent for the italic headline line and small icons.
    let lavender: Color

    static func rgb(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    static let all: [String: Palette] = [
        "midnight": Palette(night: rgb(0x080A1A), deep: rgb(0x0F0F2E), blue: rgb(0x4F6BFF), violet: rgb(0x9B5CFF), cyan: rgb(0x22D3EE), lavender: rgb(0xBDC4FF)),
        "ocean": Palette(night: rgb(0x03070F), deep: rgb(0x061329), blue: rgb(0x2F6BFF), violet: rgb(0x1FA8FF), cyan: rgb(0x2DE1E8), lavender: rgb(0x9FCBFF)),
        "emerald": Palette(night: rgb(0x020A08), deep: rgb(0x05181A), blue: rgb(0x10B981), violet: rgb(0x14B8A6), cyan: rgb(0xA3E635), lavender: rgb(0x8FE8C8)),
        "ember": Palette(night: rgb(0x0B0705), deep: rgb(0x1C100A), blue: rgb(0xF59E0B), violet: rgb(0xF97316), cyan: rgb(0xFDE68A), lavender: rgb(0xFFD8A8)),
    ]

    static let current: Palette = {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--palette"), i + 1 < args.count, let p = all[args[i + 1]] { return p }
        return all["ocean"]!
    }()
}

private enum Ink {
    static var night: Color { Palette.current.night }
    static var deep: Color { Palette.current.deep }
    static var blue: Color { Palette.current.blue }
    static var violet: Color { Palette.current.violet }
    static var cyan: Color { Palette.current.cyan }
    static var lavender: Color { Palette.current.lavender }
    static let text = Color.white
    static let muted = Color.white.opacity(0.62)
}

private enum Display {
    static func serif(_ size: CGFloat, italic: Bool = false) -> Font {
        let f = Font.system(size: size, weight: .regular, design: .serif)
        return italic ? f.italic() : f
    }
}

// MARK: - Building blocks

/// Film grain, generated once.
private enum Grain {
    static func image(size: CGSize) -> NSImage {
        let noise = CIFilter.randomGenerator().outputImage!
            .cropped(to: CGRect(origin: .zero, size: CGSize(width: size.width * 2, height: size.height * 2)))
        let mono = CIFilter.colorControls()
        mono.inputImage = noise
        mono.saturation = 0
        let context = CIContext()
        let cg = context.createCGImage(mono.outputImage!, from: mono.outputImage!.extent)!
        return NSImage(cgImage: cg, size: size)
    }
}

private struct NightSky: View {
    let grain: NSImage

    var body: some View {
        ZStack {
            LinearGradient(colors: [Ink.night, Ink.deep], startPoint: .top, endPoint: .bottom)
            Ellipse().fill(Ink.blue.opacity(0.55)).frame(width: 980, height: 520).blur(radius: 170).offset(x: 380, y: -230)
            Ellipse().fill(Ink.violet.opacity(0.45)).frame(width: 760, height: 460).blur(radius: 170).offset(x: 620, y: 300)
            Ellipse().fill(Ink.cyan.opacity(0.22)).frame(width: 640, height: 380).blur(radius: 160).offset(x: -560, y: 420)
            DotGrid()
                .mask(RadialGradient(colors: [.white, .clear], center: .init(x: 0.7, y: 0.5), startRadius: 50, endRadius: 760))
                .opacity(0.5)
            Image(nsImage: grain).resizable().blendMode(.overlay).opacity(0.10)
        }
        .clipped()
    }
}

private struct DotGrid: View {
    var body: some View {
        Canvas { context, size in
            let step: CGFloat = 28
            for x in stride(from: 0, through: size.width, by: step) {
                for y in stride(from: 0, through: size.height, by: step) {
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.6, height: 1.6)), with: .color(.white.opacity(0.18)))
                }
            }
        }
    }
}

/// The app mark: a lock shield on a gradient squircle.
private struct AppMark: View {
    var size: CGFloat = 44

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
            .fill(LinearGradient(colors: [AppIconArt.top, AppIconArt.bottom], startPoint: .top, endPoint: .bottom))
            .overlay(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                .fill(LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center)))
            .frame(width: size, height: size)
            .overlay(EmblemView().frame(width: size * 0.52).offset(y: size * 0.015))
            .shadow(color: Ink.blue.opacity(0.5), radius: 16, y: 6)
    }
}

private struct DomainPill: View {
    let domain: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(Ink.lavender)
            Text(domain).font(.system(size: 15, weight: .medium, design: .rounded)).foregroundStyle(.white.opacity(0.9))
                .strikethrough(true, color: .white.opacity(0.45))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Capsule().fill(Color.white.opacity(0.08)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
    }
}

/// Window frame drawn around the real window content (dark).
private struct Chrome<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18), Color(red: 0.16, green: 0.78, blue: 0.25)], id: \.self) {
                    Circle().fill($0).frame(width: 12, height: 12)
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .frame(height: 30)
            content
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
        .fixedSize()
    }
}

private struct Panel<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .background(Color(nsColor: .windowBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
            .fixedSize()
    }
}

// MARK: - Banner

private struct Banner: View {
    let window: NSImage
    let panel: NSImage
    let grain: NSImage

    var body: some View {
        ZStack(alignment: .topLeading) {
            NightSky(grain: grain)

            // Product, in perspective.
            Image(nsImage: window)
                .resizable().interpolation(.high)
                .frame(width: window.size.width * 0.86, height: window.size.height * 0.86)
                .rotation3DEffect(.degrees(18), axis: (x: 0.12, y: -1, z: 0.02), anchor: .center, perspective: 0.45)
                .shadow(color: .black.opacity(0.55), radius: 50, x: -20, y: 40)
                .shadow(color: Ink.blue.opacity(0.35), radius: 90)
                .offset(x: 780, y: 120)

            Image(nsImage: panel)
                .resizable().interpolation(.high)
                .frame(width: panel.size.width * 1.0, height: panel.size.height * 1.0)
                .rotation3DEffect(.degrees(10), axis: (x: 0.05, y: -1, z: 0), perspective: 0.5)
                .shadow(color: .black.opacity(0.6), radius: 40, x: -10, y: 30)
                .offset(x: 690, y: 400)

            // Blocked websites drifting in depth.
            Group {
                DomainPill(domain: "instagram.com").offset(x: 1290, y: 66)
                DomainPill(domain: "tiktok.com").offset(x: 1400, y: 760).blur(radius: 1.2).opacity(0.8)
                DomainPill(domain: "youtube.com").scaleEffect(0.85).offset(x: 760, y: 70).blur(radius: 2).opacity(0.55)
                DomainPill(domain: "x.com").offset(x: 1030, y: 790)
                DomainPill(domain: "reddit.com").scaleEffect(0.8).offset(x: 1470, y: 380).blur(radius: 2.5).opacity(0.5)
            }

            // Copy.
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    AppMark()
                    Text("Rampart").font(.system(size: 26, weight: .semibold)).foregroundStyle(Ink.text)
                }
                Spacer().frame(height: 120)
                Text("Guard your focus,").font(Display.serif(76)).foregroundStyle(Ink.text).tracking(-1.5)
                Text("on your schedule.").font(Display.serif(76, italic: true)).foregroundStyle(Ink.lavender).tracking(-1.5)
                Spacer().frame(height: 28)
                Text("Block distracting websites during the hours you choose.\nFree and open source, for macOS.")
                    .font(.system(size: 22))
                    .foregroundStyle(Ink.muted)
                    .lineSpacing(6)
                Spacer()
                HStack(spacing: 22) {
                    fact("calendar", "Weekly schedule")
                    fact("key.fill", "One password, once")
                    fact("lock.fill", "Blocks can't be cut short")
                }
            }
            .padding(.leading, 96)
            .padding(.vertical, 80)
            .frame(width: 760, height: 860, alignment: .topLeading)
        }
        .frame(width: 1600, height: 860)
    }

    private func fact(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.lavender)
            Text(text).font(.system(size: 15, weight: .medium)).foregroundStyle(.white.opacity(0.8))
        }
    }
}

// MARK: - Features

private struct Features: View {
    let grid: NSImage
    let panel: NSImage
    let session: BlockSession
    let grain: NSImage

    var body: some View {
        ZStack {
            NightSky(grain: grain)
            HStack(alignment: .top, spacing: 24) {
                card("Draw your week", "Drag across a day to create a time window. Copy it to every weekday in one click.") {
                    Image(nsImage: grid).resizable().interpolation(.high).scaledToFit()
                        .frame(width: 600)
                }
                card("Block in one click", "Pick a duration from the menu bar. No password, no setup.") {
                    Image(nsImage: panel).resizable().interpolation(.high).scaledToFit()
                        .frame(width: 330)
                }
                card("No way out", "Quitting the app or restarting your Mac won't end a block early.") {
                    Countdown(session: session)
                }
            }
            .padding(40)
        }
        .frame(width: 1600, height: 560)
    }

    private func card<V: View>(_ title: String, _ text: String, @ViewBuilder visual: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(Display.serif(34)).foregroundStyle(Ink.text).tracking(-0.6)
            Text(text).font(.system(size: 16)).foregroundStyle(Ink.muted).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 24)
            HStack { Spacer(); visual(); Spacer() }
                .frame(maxHeight: .infinity, alignment: .top)
                .mask(LinearGradient(stops: [.init(color: .white, location: 0.75), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Color.white.opacity(0.045)))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 1))
    }
}
/// The running block, set large: what the menu bar panel shows, at poster size.
private struct Countdown: View {
    let session: BlockSession

    var body: some View {
        // Poster values: a long block, well under way.
        let remaining: TimeInterval = 1 * 3600 + 24 * 60 + 56
        let progress = 0.42
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "lock.shield.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(Ink.lavender)
                Text("Block in progress").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
            }
            Text(Formatters.remaining(remaining))
                .font(.system(size: 92, weight: .light, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Ink.text)
                .tracking(-2)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.1))
                    Capsule().fill(LinearGradient(colors: [Ink.blue, Ink.violet], startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * progress)
                        .shadow(color: Ink.violet.opacity(0.6), radius: 10)
                }
            }
            .frame(width: 360, height: 8)
            Text("Until \(Formatters.time(Date().addingTimeInterval(remaining))) · \(Formatters.entrySummary(session))")
                .font(.system(size: 15)).foregroundStyle(Ink.muted)
        }
        .padding(.top, 8)
    }
}
#endif
