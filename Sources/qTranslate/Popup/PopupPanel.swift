import AppKit
import SwiftUI

/// Floating, non-activating panel shown next to the mouse pointer.
/// It never steals focus from the app the user is reading in.
final class PopupPanel: NSPanel, NSWindowDelegate {
    /// Top-left corner the panel stays pinned to while its content grows.
    private var anchor: NSPoint = .zero
    private var clickMonitor: Any?
    var onClose: (() -> Void)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 160),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: true
        )
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false // the glass/material view draws its own shadow; a window shadow shows square corners
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isReleasedWhenClosed = false
        delegate = self
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    static let cornerRadius: CGFloat = 22

    private var hosting: NSViewController?
    private var sizeObservation: NSKeyValueObservation?

    func show<Content: View>(_ view: Content, near point: NSPoint) {
        let hosting = NSHostingController(rootView: view)
        hosting.sizingOptions = [.preferredContentSize]
        hosting.view.wantsLayer = true
        hosting.view.layer?.backgroundColor = NSColor.clear.cgColor
        // Clip the SwiftUI layer to the rounded shape so nothing square shows at the corners.
        hosting.view.layer?.cornerRadius = Self.cornerRadius
        hosting.view.layer?.cornerCurve = .continuous
        hosting.view.layer?.masksToBounds = true
        self.hosting = hosting

        // Real Liquid Glass at the window level on macOS 26+; SwiftUI draws a
        // material fallback itself on older systems.
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = Self.cornerRadius
            glass.contentView = hosting.view
            contentView = glass
        } else {
            contentView = hosting.view
        }

        let size = hosting.view.fittingSize
        anchor = clampedAnchor(for: NSPoint(x: point.x - 16, y: point.y - 14), size: size)
        setContentSize(size)
        setFrameTopLeftPoint(anchor)

        // Grow/shrink with the SwiftUI content (streamed text).
        sizeObservation = hosting.observe(\.preferredContentSize, options: [.new]) { [weak self] controller, _ in
            let newSize = controller.preferredContentSize
            DispatchQueue.main.async {
                guard let self, newSize.width > 0, newSize.height > 0, self.frame.size != newSize else { return }
                self.setContentSize(newSize)
            }
        }

        orderFrontRegardless()
        makeKey()
        installClickOutsideMonitor()
    }

    func dismiss() {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        sizeObservation = nil
        orderOut(nil)
        contentView = nil
        hosting = nil
        onClose?()
    }

    /// Esc closes the panel.
    override func cancelOperation(_ sender: Any?) {
        dismiss()
    }

    // Keep the top-left corner fixed as streamed text grows the content.
    func windowDidResize(_ notification: Notification) {
        let adjusted = clampedAnchor(for: anchor, size: frame.size)
        if adjusted != anchor { anchor = adjusted }
        if frame.origin != NSPoint(x: anchor.x, y: anchor.y - frame.height) {
            setFrameTopLeftPoint(anchor)
        }
    }

    func windowDidMove(_ notification: Notification) {
        // User dragged the panel: remember the new top-left.
        anchor = NSPoint(x: frame.minX, y: frame.maxY)
    }

    private func clampedAnchor(for point: NSPoint, size: NSSize) -> NSPoint {
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return point }
        let margin: CGFloat = 8
        var x = point.x
        var top = point.y
        x = min(max(x, visible.minX + margin), visible.maxX - size.width - margin)
        // If it would run off the bottom, push it up just enough to fit.
        top = max(top, visible.minY + margin + size.height)
        top = min(top, visible.maxY - margin)
        return NSPoint(x: x, y: top)
    }

    private func installClickOutsideMonitor() {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        // Global monitors only fire for clicks in other apps, i.e. outside this panel.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.dismiss()
        }
    }
}
