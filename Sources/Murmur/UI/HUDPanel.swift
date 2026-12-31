import AppKit
import MurmurDesign
import MurmurKit
import SwiftUI

/// Shows the listening capsule for as long as a hold is live, in a window made for that hold.
///
/// Never keep one window for the life of the app. macOS lists the Spaces a `.canJoinAllSpaces` window
/// belongs to, and that list goes stale: on 2026-12-31 the window made at launch belonged to two of four
/// Spaces, so over a full-screen app it faded in with nobody to see it. A new window joins them all.
@MainActor
final class HUD {
    private let controller: DictationController
    private var panel: HUDPanel?

    init(controller: DictationController) {
        self.controller = controller
    }

    /// Called on every move between active states, not only the first; the capsule fades in once.
    func present() {
        guard panel == nil else { return }
        let panel = HUDPanel(controller: controller)
        self.panel = panel
        panel.present()
        if !panel.isOnActiveSpace { Log.app.error("HUD: the panel is not on the Space in front") }
    }

    func dismiss() {
        panel?.dismiss()
        panel = nil
    }
}

/// The listening capsule's window, used for one hold (`HUD`).
///
/// It must never become key and never take focus: dictation inserts text into the field
/// another app has focused, and a panel that took key status or activated Murmur would pull
/// focus away and leave that insertion with no target. Several independent pieces hold that
/// line, and all of them must stay:
///  - the style mask includes `.nonactivatingPanel`, set at creation (changing it later is
///    unreliable);
///  - `canBecomeKey` and `canBecomeMain` are false, so a stray make-key call is refused;
///  - it is ordered in with `orderFrontRegardless()` only; nothing here calls `makeKey`,
///    `makeMain` or `NSApp.activate`;
///  - mouse events pass through to whatever is underneath;
///  - the hosted view has nothing focusable in it.
@MainActor
final class HUDPanel: NSPanel {
    init(controller: DictationController) {
        let inset = 2 * DS.HUD.margin
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: DS.HUD.width + inset, height: DS.HUD.height + inset),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .statusBar
        // The app is not active while the user dictates into another app; the default
        // would hide the panel exactly then.
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isMovableByWindowBackground = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false

        let host = NSHostingView(rootView: HUDView(controller: controller))
        host.wantsLayer = true
        host.layer?.isOpaque = false
        host.layer?.backgroundColor = NSColor.clear.cgColor
        contentView = host
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Centred above the Dock. `NSScreen.main` follows the key window, which this app never
    /// has, so it can be nil.
    func reposition() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            Log.app.error("HUD: no screen to place the panel on")
            return
        }
        let visible = screen.visibleFrame
        setFrameOrigin(NSPoint(
            x: visible.midX - frame.width / 2,
            y: visible.minY + DS.HUD.dockOffset
        ))
    }

    func present() {
        reposition()
        alphaValue = 0
        orderFrontRegardless()
        fade(to: 1, completion: nil)
    }

    /// Fades out and leaves the screen. The completion keeps the panel alive until then: its owner has
    /// already let go of it.
    func dismiss() {
        fade(to: 0) {
            // Not main-actor isolated, so hop rather than assume.
            Task { @MainActor in self.orderOut(nil) }
        }
    }

    private func fade(to alpha: CGFloat, completion: (@Sendable () -> Void)?) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = DS.HUD.fadeDuration
            animator().alphaValue = alpha
        }, completionHandler: completion)
    }
}
