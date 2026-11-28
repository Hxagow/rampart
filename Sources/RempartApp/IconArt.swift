#if DEBUG
import AppKit
import SwiftUI

/// The Rampart emblem: a shield whose top edge is a battlement, with a keyhole.
/// Drawn by hand (SF Symbols may not be used in app icons or logos).
struct EmblemShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * w, y: rect.minY + y * h) }
        var path = Path()
        // Battlement: three merlons, two crenels.
        path.move(to: p(0, 0.02))
        path.addLine(to: p(0.25, 0.02))
        path.addLine(to: p(0.25, 0.15))
        path.addLine(to: p(0.375, 0.15))
        path.addLine(to: p(0.375, 0.02))
        path.addLine(to: p(0.625, 0.02))
        path.addLine(to: p(0.625, 0.15))
        path.addLine(to: p(0.75, 0.15))
        path.addLine(to: p(0.75, 0.02))
        path.addLine(to: p(1, 0.02))
        // Shield body down to the point.
        path.addLine(to: p(1, 0.52))
        path.addCurve(to: p(0.5, 1), control1: p(1, 0.78), control2: p(0.78, 0.92))
        path.addCurve(to: p(0, 0.52), control1: p(0.22, 0.92), control2: p(0, 0.78))
        path.closeSubpath()
        return path
    }
}

/// Keyhole: a circle over a tapered stem, cut out of the shield.
struct KeyholeShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * w, y: rect.minY + y * h) }
        var path = Path()
        path.addEllipse(in: CGRect(origin: p(0.405, 0.36), size: CGSize(width: 0.19 * w, height: 0.19 * w)))
        path.move(to: p(0.455, 0.46))
        path.addLine(to: p(0.545, 0.46))
        path.addLine(to: p(0.575, 0.74))
        path.addLine(to: p(0.425, 0.74))
        path.closeSubpath()
        return path
    }
}

struct EmblemView: View {
    var color: Color = .white

    var body: some View {
        ZStack {
            EmblemShape().fill(color)
            KeyholeShape().fill(.black, style: FillStyle(eoFill: false)).blendMode(.destinationOut)
        }
        .compositingGroup()
        .aspectRatio(0.86, contentMode: .fit)
    }
}

/// Full-size macOS app icon artwork (1024 × 1024, Big Sur grid).
struct AppIconArt: View {
    static let top = Color(red: 0.25, green: 0.52, blue: 1.0)
    static let bottom = Color(red: 0.08, green: 0.30, blue: 0.86)

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 185, style: .continuous)
                .fill(LinearGradient(colors: [Self.top, Self.bottom], startPoint: .top, endPoint: .bottom))
                .overlay(
                    RoundedRectangle(cornerRadius: 185, style: .continuous)
                        .fill(RadialGradient(colors: [Color(red: 0.18, green: 0.88, blue: 0.93).opacity(0.55), .clear],
                                             center: .init(x: 0.85, y: 0.95), startRadius: 0, endRadius: 520))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 185, style: .continuous)
                        .fill(LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 185, style: .continuous)
                        .strokeBorder(.white.opacity(0.18), lineWidth: 2)
                )
                .frame(width: 824, height: 824)
                .shadow(color: .black.opacity(0.28), radius: 18, y: 10)
            EmblemView()
                .frame(width: 430)
                .shadow(color: Color(red: 0.02, green: 0.10, blue: 0.40).opacity(0.45), radius: 24, y: 14)
                .offset(y: 12)
        }
        .frame(width: 1024, height: 1024)
    }
}

@MainActor
enum IconRenderer {
    /// `Rampart --render-icon <file.png>` writes the 1024 px icon artwork.
    static func renderIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--render-icon"), i + 1 < args.count else { return }
        let renderer = ImageRenderer(content: AppIconArt())
        renderer.scale = 1
        guard let cg = renderer.cgImage else { exit(1) }
        let rep = NSBitmapImageRep(cgImage: cg)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[i + 1]))
        exit(0)
    }
}
#endif
