import SwiftUI

/// The native switch. In debug screenshot mode it is drawn in its active
/// colors, because AppKit draws a gray switch while the app is in the background.
struct AppSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        #if DEBUG
        if ScreenshotMode.isOn { return AnyView(ScreenshotSwitch(configuration: configuration)) }
        #endif
        return AnyView(Toggle(configuration).toggleStyle(.switch))
    }
}

/// The native linear progress bar, with the same screenshot exception.
struct AppProgressStyle: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        #if DEBUG
        if ScreenshotMode.isOn {
            return AnyView(GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.1))
                    Capsule().fill(Color.accentColor)
                        .frame(width: geo.size.width * (configuration.fractionCompleted ?? 0))
                }
            }
            .frame(height: 6))
        }
        #endif
        return AnyView(ProgressView(configuration).progressViewStyle(.linear))
    }
}

#if DEBUG
enum ScreenshotMode {
    static var isOn = false
}

private struct ScreenshotSwitch: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.controlSize) private var controlSize

    var body: some View {
        let small = controlSize == .small
        let width: CGFloat = small ? 32 : 38, height: CGFloat = small ? 18 : 22
        HStack(spacing: 8) {
            configuration.label
            Capsule()
                .fill(configuration.isOn ? Color.accentColor : Color.primary.opacity(0.15))
                .frame(width: width, height: height)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(.white)
                        .shadow(color: .black.opacity(0.2), radius: 1, y: 0.5)
                        .padding(2)
                }
        }
    }
}
#endif
