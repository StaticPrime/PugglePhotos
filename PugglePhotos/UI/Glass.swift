import AppKit
import SwiftUI

/// PugglePhotos' glass: Liquid Glass on macOS 26 and later, and frosted glass (a system material with a lit edge) before
/// that. It's for what floats over the window and its controls; photos, and what's read or typed, stay on solid
/// surfaces, and pictures aren't tinted by what's behind the window. With Reduce Transparency on, it's all solid.
enum GlassLook {
    /// Whether this is Liquid Glass. `-PHFrostedGlass YES` shows a debug build as earlier versions of macOS do.
    static var isLiquid: Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "PHFrostedGlass") { return false }
        #endif
        if #available(macOS 26.0, *) { return true }
        return false
    }
}

extension View {
    /// A pane of glass behind a control or a floating bar, in a shape. A window that isn't in front loses Liquid Glass's
    /// tint, so nothing that has to be read or noticed counts on it: give that a fill of its own over the glass.
    /// `interactive` glass answers the pointer where it's Liquid Glass.
    @ViewBuilder func glass(in shape: some InsettableShape, interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *), GlassLook.isLiquid {
            glassEffect(.regular.interactive(interactive), in: shape)
        } else {
            background {
                ZStack {
                    shape.fill(.regularMaterial)
                    shape.strokeBorder(.white.opacity(0.3), lineWidth: 0.5)
                }
                .compositingGroup()
                .shadow(color: .black.opacity(0.12), radius: 5, y: 1.5)
            }
        }
    }
}

/// A pane of glass in AppKit, for what floats over the window's contents. What it holds goes in `content`, over a fill
/// of its own if it's given one: a window that isn't in front loses Liquid Glass's tint, and a bright photo shows
/// through the glass, so words and arrows count on neither. Liquid Glass draws itself in around what's on it: what gives
/// a pane its size has to hold that size above the default low priority.
final class GlassPane: NSView {
    let content: NSView

    init(cornerRadius: CGFloat, fill: NSColor? = nil) {
        content = GlassFill(cornerRadius: cornerRadius, fill: fill)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        if #available(macOS 26.0, *), GlassLook.isLiquid {
            let glass = NSGlassEffectView()
            glass.cornerRadius = cornerRadius
            glass.contentView = content
            pin(glass)
        } else {
            let frost = NSVisualEffectView()
            frost.material = .hudWindow
            frost.blendingMode = .withinWindow
            frost.state = .active
            frost.maskImage = Self.mask(cornerRadius: cornerRadius)
            pin(frost)
            pin(content)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func pin(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: leadingAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor),
            view.topAnchor.constraint(equalTo: topAnchor),
            view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    /// A rounded rectangle that stretches to any size, to cut a material to shape.
    private static func mask(cornerRadius: CGFloat) -> NSImage {
        let side = cornerRadius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: cornerRadius, left: cornerRadius, bottom: cornerRadius, right: cornerRadius)
        image.resizingMode = .stretch
        return image
    }
}

/// A glass pane's own surface: its fill, and before Liquid Glass the lit edge.
private final class GlassFill: NSView {
    private let fill: NSColor?

    init(cornerRadius: CGFloat, fill: NSColor?) {
        self.fill = fill
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = fill?.cgColor
        if !GlassLook.isLiquid {
            layer?.borderWidth = 0.5
            layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
        }
    }
}

/// What the library window and Info windows are made of: what's behind them shows through, softened, under a wash of
/// the window's own color. With Reduce Transparency on, it's that color alone.
final class WindowBackdropView: NSView {
    private let blur = NSVisualEffectView()
    private let wash = Wash()
    private var observer: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        blur.material = .sidebar
        blur.blendingMode = .behindWindow
        blur.state = .followsWindowActiveState
        for view in [blur, wash] as [NSView] {
            view.autoresizingMask = [.width, .height]
            view.frame = bounds
            addSubview(view)
        }
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                                                                     object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.followAccessibility() }
        }
        followAccessibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    isolated deinit {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }

    private func followAccessibility() {
        let reduces = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        blur.isHidden = reduces
        wash.alpha = reduces ? 1 : 0.55
    }

    private final class Wash: NSView {
        var alpha: CGFloat = 0.55 { didSet { needsDisplay = true } }

        override var wantsUpdateLayer: Bool { true }

        override func updateLayer() {
            layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(alpha).cgColor
        }
    }
}

/// The window backdrop behind a SwiftUI view.
struct WindowBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowBackdropView { WindowBackdropView() }

    func updateNSView(_ view: WindowBackdropView, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: WindowBackdropView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}
