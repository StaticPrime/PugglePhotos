import AppKit
import Observation
import PuggleUpdate
import SwiftUI

/// What the splash screen shows, and then, while the app updates itself, the update's progress.
@Observable
final class UpdateWindowModel {
    enum Stage: Equatable {
        /// The logo, while the app opens.
        case splash
        /// Downloading the new version: `received` of `total` bytes.
        case downloading
        /// macOS's installer is putting it in place (after asking for an administrator's password).
        case installing
        /// Opening the new version.
        case restarting
    }

    var stage: Stage = .splash
    var version = ""
    var received: Int64 = 0
    var total: Int64 = 0
    /// The installer has started (the password was given): `installFraction` and `phase` come from it.
    var installStarted = false
    var installFraction: Double = 0
    var phase = ""
    var canCancel = false
    var onCancel: () -> Void = {}
}

/// The splash screen: a borderless window with the app's logo, in the middle of the screen while the app opens. When
/// the app updates itself as it opens, the same window says so and shows the download's and then the installation's
/// progress.
final class UpdateWindowController: NSWindowController {
    let model = UpdateWindowModel()
    static let size = NSSize(width: 380, height: 380)
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    init() {
        let window = SplashWindow(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.isExcludedFromWindowsMenu = true
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        // It stays light in Dark Mode, as the About window does: the logo's lettering and outlines are dark, and would
        // all but vanish on a dark background.
        window.appearance = NSAppearance(named: .aqua)
        window.level = .floating
        let host = NSHostingView(rootView: UpdateView(model: model))
        host.wantsLayer = true
        host.layer?.cornerRadius = 18
        host.layer?.cornerCurve = .continuous
        host.layer?.masksToBounds = true
        window.contentView = host
        super.init(window: window)
        // Above the app's other windows while it's in front, but not over other apps' when it isn't.
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak window] _ in
            MainActor.assumeIsolated { window?.level = .normal }
        })
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak window] _ in
            MainActor.assumeIsolated { window?.level = .floating }
        })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    func present() {
        guard let window else { return }
        if !window.isVisible { window.center() }
        window.alphaValue = 1
        window.orderFrontRegardless()
        window.makeKey()
        DispatchQueue.main.async { window.invalidateShadow() }
    }

    func fadeOut(then completion: @escaping @MainActor () -> Void) {
        guard let window, window.isVisible else {
            completion()
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.18
            window.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                window.orderOut(nil)
                completion()
            }
        })
    }
}

/// A borderless window that can still take clicks on its Cancel button.
private final class SplashWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

struct UpdateView: View {
    let model: UpdateWindowModel

    private var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? ProcessInfo.processInfo.processName
    }

    private var isSplash: Bool { model.stage == .splash }

    var body: some View {
        VStack(spacing: 0) {
            Image("AboutLogo")
                .resizable()
                .interpolation(.high)
                .frame(width: isSplash ? 240 : 170, height: isSplash ? 240 : 170)
                .accessibilityLabel(appName)
            if isSplash {
                Text(AboutView.version)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.top, 14)
            } else {
                progress
            }
        }
        .padding(.horizontal, 40)
        .frame(width: UpdateWindowController.size.width, height: UpdateWindowController.size.height)
        .background(Color.white)
        .animation(.easeInOut(duration: 0.25), value: model.stage)
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(appName) is Updating")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 16)
            ProgressView(value: fraction)
                .progressViewStyle(.linear)
                .tint(Color.pugglePink)
                .accessibilityLabel(caption)
            HStack(alignment: .firstTextBaseline) {
                Text(caption)
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                    .monospacedDigit()
                Spacer(minLength: 8)
                if model.canCancel {
                    Button("Cancel") { model.onCancel() }
                        .controlSize(.small)
                }
            }
            .frame(height: 22)
            .padding(.top, 6)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
                .padding(.top, 2)
        }
    }

    /// The bar: the download, then the installation.
    private var fraction: Double {
        switch model.stage {
        case .splash: 0
        case .downloading: model.total > 0 ? min(1, Double(model.received) / Double(model.total)) : 0
        case .installing: model.installStarted ? model.installFraction : 0
        case .restarting: 1
        }
    }

    private var caption: String {
        switch model.stage {
        case .splash:
            ""
        case .downloading:
            model.total > 0
                ? "Downloading… \(Self.bytes(model.received)) of \(Self.bytes(model.total))"
                : "Downloading…"
        case .installing:
            "Updating…"
        case .restarting:
            "Opening \(appName) \(model.version)…"
        }
    }

    private var detail: String {
        switch model.stage {
        case .splash, .restarting: ""
        case .downloading: "Version \(model.version)"
        case .installing: model.installStarted ? model.phase : "macOS asks for an administrator’s password to install version \(model.version)."
        }
    }

    private static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }
}

/// The banner across the top of the library window's middle when there's a newer version: Click Here installs it (or,
/// for a copy from the App Store, opens its page there). It follows Light and Dark Mode, as the window does.
struct UpdateBannerView: View {
    let banner: UpdateBanner

    private var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? ProcessInfo.processInfo.processName
    }

    var body: some View {
        if let update = banner.visibleUpdate {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(Color.pugglePink)
                    .padding(.trailing, 4)
                    .accessibilityHidden(true)
                // The whole sentence when there's room for it, a shorter one when the middle is narrow.
                ViewThatFits(in: .horizontal) {
                    message(update, saying: update.isFromAppStore
                            ? "A new version of \(appName) (\(update.version.description)) is available on the App Store."
                            : "A new version of \(appName) (\(update.version.description)) is available.")
                    message(update, saying: update.isFromAppStore
                            ? "\(appName) \(update.version.description) is on the App Store."
                            : "\(appName) \(update.version.description) is available.")
                }
                .layoutPriority(1)
                Spacer(minLength: 8)
                Button("Dismiss") { banner.isDismissed = true }
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.pugglePink)
                    .fixedSize()
            }
            .font(.system(size: 12.5))
            .lineLimit(1)
            .padding(.horizontal, 11)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // A fill of its own over the glass, so it's noticed whether or not the window is in front.
            .background(Capsule().fill(Color.pugglePink.opacity(0.14)))
            .glass(in: Capsule())
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
        }
    }

    /// The sentence, then Click Here and "to update.", which keep their size: when even the shorter sentence doesn't
    /// fit, it's the sentence that's cut short.
    private func message(_ update: AvailableUpdate, saying words: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(words)
                .foregroundStyle(.primary)
            Button("Click Here") { UpdateController.shared.installFromBanner() }
                .buttonStyle(.plain)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color.pugglePink)
                .help(update.isFromAppStore ? "Open \(appName) in the App Store" : "Download and install version \(update.version.description)")
                .fixedSize()
            Text("to update.")
                .foregroundStyle(.primary)
                .fixedSize()
        }
    }
}

/// The banner as an AppKit view for the top of the library window's middle, under the toolbar: one line high while
/// there's a newer version to offer and no height at all otherwise, so what's below it moves down and up with it.
final class UpdateBannerBar: NSView {
    private static let height: CGFloat = 40
    private let banner: UpdateBanner
    private var heightConstraint: NSLayoutConstraint?

    init(banner: UpdateBanner) {
        self.banner = banner
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let host = NSHostingView(rootView: UpdateBannerView(banner: banner))
        // The bar gives the banner its size, rather than the banner the bar.
        host.sizingOptions = []
        host.translatesAutoresizingMaskIntoConstraints = false
        addSubview(host)
        let height = heightAnchor.constraint(equalToConstant: 0)
        heightConstraint = height
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.topAnchor.constraint(equalTo: topAnchor),
            host.heightAnchor.constraint(equalToConstant: Self.height),
            height,
        ])
        followBanner()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Shows the bar while the banner has something to say, hides it otherwise, and keeps watching.
    private func followBanner() {
        let shows = withObservationTracking {
            banner.visibleUpdate != nil
        } onChange: { [weak self] in
            DispatchQueue.main.async { self?.followBanner() }
        }
        heightConstraint?.constant = shows ? Self.height : 0
        isHidden = !shows
    }
}
