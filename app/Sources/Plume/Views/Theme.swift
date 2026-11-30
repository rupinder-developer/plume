import AppKit
import SwiftUI

/// Mono on pure black: one neutral palette, white as the only accent.
enum Theme {
    static let bg = Color.black
    static let surface = Color(white: 0.04)        // #0a0a0a
    static let raised = Color(white: 0.07)         // #121212
    static let hover = Color(white: 0.10)
    static let line = Color(white: 0.12)           // #1f1f1f
    static let line2 = Color(white: 0.17)          // #2c2c2c
    static let text = Color(white: 0.96)
    static let text2 = Color(white: 0.63)          // #a1a1a6
    static let text3 = Color(white: 0.42)          // #6b6b70
    static let accent = Color.white
    static let accentSoft = Color.white.opacity(0.08)
    static let good = Color(red: 0.29, green: 0.87, blue: 0.50)
    static let warn = Color(red: 0.98, green: 0.75, blue: 0.14)
    static let bad = Color(red: 0.97, green: 0.44, blue: 0.44)
    static let feather = LinearGradient(colors: [.white, Color(red: 0.61, green: 0.64, blue: 0.69)],
                                        startPoint: .topLeading, endPoint: .bottomTrailing)
}

// MARK: Logo

/// The Plume mark: a feather inside a ring (100×100 design grid, top-left origin, as in the design preview).
enum Feather {
    static let ringCenter = CGPoint(x: 50, y: 50)
    static let ringRadius: CGFloat = 33
    static let ringWidth: CGFloat = 6

    private static func mapper(_ rect: CGRect) -> (CGFloat, (CGFloat, CGFloat) -> CGPoint) {
        let s = min(rect.width, rect.height) / 100
        let ox = rect.minX + (rect.width - 100 * s) / 2, oy = rect.minY + (rect.height - 100 * s) / 2
        return (s, { CGPoint(x: ox + $0 * s, y: oy + $1 * s) })
    }

    /// The feather inside the ring.
    static func path(in rect: CGRect) -> CGPath {
        let (_, p) = mapper(rect)
        let path = CGMutablePath()
        path.move(to: p(64, 31))
        path.addCurve(to: p(36, 67), control1: p(47, 33), control2: p(37, 47))
        path.addCurve(to: p(59, 46), control1: p(46, 63), control2: p(54, 56))
        path.addCurve(to: p(49, 47), control1: p(55, 47), control2: p(52, 47))
        path.addCurve(to: p(64, 31), control1: p(55, 44), control2: p(60, 39))
        path.closeSubpath()
        return path
    }

    /// The ring around the feather (a circle to stroke) and its line width.
    static func ring(in rect: CGRect) -> (CGRect, CGFloat) {
        let (s, p) = mapper(rect)
        let c = p(ringCenter.x, ringCenter.y)
        let r = ringRadius * s
        return (CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2), ringWidth * s)
    }

    /// Menu bar template image (black on clear; macOS tints it). The ring is 15 pt across on an 18 pt canvas,
    /// the same visual weight as the system's own menu bar icons.
    static func menuBarImage(size: CGFloat = 18, mark: CGFloat = 15) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            // Scale the grid so the ring (radius 33 + half its line) is `mark` points across.
            let side = mark / ((ringRadius + ringWidth / 2) * 2 / 100)
            let grid = CGRect(x: (size - side) / 2, y: (size - side) / 2, width: side, height: side)
            let (circle, width) = ring(in: grid)
            ctx.setStrokeColor(NSColor.black.cgColor)
            ctx.setLineWidth(max(width, 1.4))
            ctx.strokeEllipse(in: circle)
            ctx.addPath(path(in: grid))
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillPath()
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// The feather ring in the mono gradient.
struct FeatherGlyph: View {
    var size: CGFloat = 16
    var body: some View {
        Canvas { ctx, canvasSize in
            // Fill the frame with the ring, like the menu bar icon.
            let side = canvasSize.width / ((Feather.ringRadius + Feather.ringWidth / 2) * 2 / 100)
            let grid = CGRect(x: (canvasSize.width - side) / 2, y: (canvasSize.height - side) / 2, width: side, height: side)
            let shading = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [.white, Color(red: 0.61, green: 0.64, blue: 0.69)]),
                startPoint: .zero, endPoint: CGPoint(x: canvasSize.width, y: canvasSize.height))
            let (circle, width) = Feather.ring(in: grid)
            ctx.stroke(Path(ellipseIn: circle), with: shading, lineWidth: width)
            ctx.fill(Path(Feather.path(in: grid)), with: shading)
        }
        .frame(width: size, height: size)
    }
}

/// The app icon: a black tile with the feather ring.
struct PlumeLogo: View {
    var size: CGFloat = 40
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
            .fill(LinearGradient(colors: [Color(white: 0.11), .black], startPoint: .top, endPoint: .bottom))
            .overlay(RoundedRectangle(cornerRadius: size * 0.23, style: .continuous).strokeBorder(Theme.line2, lineWidth: 1))
            .overlay(FeatherGlyph(size: size * 0.6))
            .frame(width: size, height: size)
    }
}

// MARK: Signature line

/// The one moment of colour: a thin spectrum line that flows while the AI writes, then settles.
enum Spectrum {
    static let colors: [Color] = [
        Color(red: 1.0, green: 0.541, blue: 0.357),   // #ff8a5b
        Color(red: 1.0, green: 0.239, blue: 0.467),   // #ff3d77
        Color(red: 0.541, green: 0.357, blue: 1.0),   // #8a5bff
        Color(red: 0.239, green: 0.776, blue: 1.0),   // #3dc6ff
    ]
    static let pink = colors[1]
    static var gradient: LinearGradient { LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing) }
}

struct SpectrumLine: View {
    var flowing: Bool
    var height: CGFloat = 2

    var body: some View {
        TimelineView(.animation(paused: !flowing)) { context in
            let phase = flowing ? context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4) / 2.4 : 0
            GeometryReader { geo in
                let w = geo.size.width
                // Two copies of the gradient side by side, slid left to loop seamlessly.
                LinearGradient(colors: Spectrum.colors + Spectrum.colors + [Spectrum.colors[0]], startPoint: .leading, endPoint: .trailing)
                    .frame(width: w * 2)
                    .offset(x: -w * phase)
            }
            .frame(height: height)
            .clipped()
            .opacity(flowing ? 1 : 0.55)
            .animation(.easeOut(duration: 0.6), value: flowing)
        }
    }
}

// MARK: Components

struct Pill: View {
    enum Kind { case good, warn, neutral, bad }
    let text: String
    var kind: Kind = .neutral

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .foregroundStyle(color)
            .background(Capsule().fill(color.opacity(kind == .neutral ? 0.12 : 0.13)))
    }

    private var color: Color {
        switch kind {
        case .good: Theme.good
        case .warn: Theme.warn
        case .bad: Theme.bad
        case .neutral: Theme.text2
        }
    }
}

extension ProviderStatus {
    var pill: Pill {
        switch self {
        case .ready: Pill(text: "Ready", kind: .good)
        case .checking: Pill(text: "Checking…")
        case .notInstalled: Pill(text: "Not installed", kind: .warn)
        case .signedOut: Pill(text: "Needs sign-in", kind: .warn)
        case .unavailable: Pill(text: "Not available")
        }
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .padding(.horizontal, 13).padding(.vertical, 6)
            .foregroundStyle(.black)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(configuration.isPressed ? 0.8 : 1)))
            .contentShape(Rectangle())
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .foregroundStyle(Theme.text)
            .background(RoundedRectangle(cornerRadius: 7).fill(configuration.isPressed ? Theme.hover : Theme.raised))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.line2))
            .contentShape(Rectangle())
    }
}

/// A switch in the mono theme: white track with a black knob when on.
struct MonoSwitchStyle: ToggleStyle {
    var small = false
    func makeBody(configuration: Configuration) -> some View {
        let w: CGFloat = small ? 26 : 32, h: CGFloat = small ? 15 : 19
        HStack(spacing: 8) {
            configuration.label
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule().fill(configuration.isOn ? Color.white : Theme.line2)
                Circle().fill(configuration.isOn ? Color.black : Color(white: 0.75))
                    .padding(2)
                    .frame(width: h, height: h)
            }
            .frame(width: w, height: h)
            .animation(.easeOut(duration: 0.12), value: configuration.isOn)
            .contentShape(Capsule())
            .onTapGesture { configuration.isOn.toggle() }
        }
    }
}

extension ToggleStyle where Self == MonoSwitchStyle {
    static var mono: MonoSwitchStyle { .init() }
    static var monoSmall: MonoSwitchStyle { .init(small: true) }
}

extension ButtonStyle where Self == PrimaryButtonStyle { static var primary: PrimaryButtonStyle { .init() } }
extension ButtonStyle where Self == SecondaryButtonStyle { static var secondary: SecondaryButtonStyle { .init() } }

/// A rounded group of rows, like System Settings.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .padding(.horizontal, 14)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.raised))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line))
    }
}

struct Row<Leading: View, Trailing: View>: View {
    var last = false
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                leading.frame(maxWidth: .infinity, alignment: .leading)
                trailing
            }
            .padding(.vertical, 10)
            if !last { Rectangle().fill(Theme.line).frame(height: 1) }
        }
    }
}

struct RowLabel: View {
    let title: String
    var detail: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 13)).foregroundStyle(Theme.text)
            if let detail, !detail.isEmpty {
                Text(detail).font(.system(size: 11.5)).foregroundStyle(Theme.text3).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A key cap, e.g. ⌥.
struct KeyCap: View {
    let key: String
    var big = false
    var body: some View {
        Text(key)
            .font(.system(size: big ? 20 : 12, weight: .medium))
            .frame(minWidth: big ? 44 : 22)
            .padding(.horizontal, big ? 8 : 5).padding(.vertical, big ? 6 : 2)
            .background(RoundedRectangle(cornerRadius: 6).fill(Theme.raised))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.line2))
            .overlay(alignment: .bottom) { RoundedRectangle(cornerRadius: 6).fill(Theme.line2).frame(height: 1.5).padding(.horizontal, 2) }
    }
}

/// The provider's logo on a black tile.
struct ProviderIcon: View {
    let id: ProviderID
    var size: CGFloat = 30

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.13), Color(white: 0.05)], startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                .strokeBorder(Theme.line2, lineWidth: 1)
            Image(nsImage: ProviderLogo.image(id))
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size * (id == .apple ? 0.5 : 0.58), height: size * (id == .apple ? 0.5 : 0.58))
                .offset(y: id == .apple ? -size * 0.02 : 0)
        }
        .frame(width: size, height: size)
        .accessibilityLabel(id.name)
    }
}

/// A command the user copies or runs in Terminal.
struct CommandBox: View {
    let command: String
    var runInTerminal = true
    @State private var copied = false

    var body: some View {
        HStack(spacing: 8) {
            Text(command)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(copied ? "Copied" : "Copy") {
                Selection.copyToClipboard(command)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
            }
            .buttonStyle(MiniButtonStyle())
            if runInTerminal {
                Button("Run in Terminal") { Terminal.run(command) }
                    .buttonStyle(MiniButtonStyle())
            }
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.bg))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line))
    }
}

struct MiniButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11))
            .foregroundStyle(Theme.text2)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5).fill(configuration.isPressed ? Theme.hover : .clear))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.line2))
            .contentShape(Rectangle())
    }
}

/// Opens Terminal running a command (via a temporary .command file, so no Automation permission is needed).
enum Terminal {
    static func run(_ command: String) {
        let file = Env.workDirectory.appendingPathComponent("plume-setup-\(UUID().uuidString.prefix(6)).command")
        let script = """
        #!/bin/zsh -il
        clear
        echo "Plume setup: \(command.replacingOccurrences(of: "\"", with: "'"))"
        echo
        \(command)
        echo
        echo "Done. You can close this window and go back to Plume."
        rm -f "$0"
        """
        do {
            try script.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            NSWorkspace.shared.open(file)
        } catch {
            Selection.copyToClipboard(command)
        }
    }
}
