import AppKit
import SwiftUI

/// Borderless, transparent panel that floats above other windows. It is non-activating so
/// clicking pause/stop doesn't steal focus from the app you're working in.
final class FloatingPanel: NSPanel {
    /// Called after the user drags the widget to a new spot.
    var onUserMoved: (() -> Void)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 80),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        appearance = NSAppearance(named: .aqua)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Owns the panel. The widget is anchored by its top-right corner so expanding the card
/// grows it downward from the pill, like the dropdown in the Moxie web app.
@MainActor
final class PanelController {
    let panel = FloatingPanel()
    private let model: AppModel
    private var anchor: NSPoint
    private var contentSize = CGSize(width: 320, height: 80)
    private let anchorKey = "panelAnchor"
    private var displayKey: String?

    private static func key(for screen: NSScreen) -> String {
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return "panelAnchor." + (number?.stringValue ?? screen.localizedName)
    }

    static func clampedFrame(anchor: NSPoint, size: CGSize, visible: NSRect) -> NSRect {
        let width = min(size.width, visible.width)
        let height = min(size.height, visible.height)
        return NSRect(x: min(max(anchor.x - width, visible.minX), visible.maxX - width),
                      y: min(max(anchor.y - height, visible.minY), visible.maxY - height),
                      width: width, height: height)
    }

    init(model: AppModel) {
        self.model = model
        anchor = Self.defaultAnchor()
        if let saved = UserDefaults.standard.string(forKey: anchorKey) {
            let point = NSPointFromString(saved)
            if NSScreen.screens.contains(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(point) }) { anchor = point }
        }

        updateDisplaySize()
        displayObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.restoreDisplay() } }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.restoreDisplay() } }
        restoreDisplay()

        let root = WidgetRoot { [weak self] size in self?.resize(to: size) }
            .widgetEnvironment(model)

        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        panel.contentView = host
        panel.onUserMoved = { [weak self] in self?.userMovedPanel() }

        model.settings.onWindowPreferencesChange = { [weak self] in self?.applyPreferences() }
        model.ui.resetPanelPosition = { [weak self] in self?.resetPosition() }
        model.ui.onVisibilityRequest = { [weak self] visible in self?.setVisible(visible) }
        applyPreferences()
        layout()
        panel.orderFrontRegardless()

        // Clicks that go to other apps (desktop, Finder, browser…) close the open card, like a popover.
        // Global mouse monitors don't need Accessibility permission; clicks in our own windows aren't reported here.
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleOutsideClick() }
        }
    }

    private var outsideClickMonitor: Any?
    private var displayObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?

    private func restoreDisplay() {
        if let screen = NSScreen.screens.first(where: { Self.key(for: $0) == displayKey }) ?? NSScreen.main {
            let frame = screen.visibleFrame
            if let saved = UserDefaults.standard.string(forKey: Self.key(for: screen)) {
                let offset = NSPointFromString(saved)
                anchor = NSPoint(x: frame.maxX - offset.x, y: frame.maxY - offset.y)
            } else if !screen.frame.contains(anchor) {
                anchor = NSPoint(x: frame.maxX - 8, y: frame.maxY - 4)
            }
        }
        updateDisplaySize()
        layout()
    }

    deinit {
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        if let displayObserver { NotificationCenter.default.removeObserver(displayObserver) }
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
    }

    private var anchorScreen: NSScreen? {
        NSScreen.screens.first { $0.frame.contains(NSPoint(x: anchor.x - 1, y: anchor.y - 1)) } ?? NSScreen.main
    }

    private func updateDisplaySize() {
        if let screen = anchorScreen {
            model.ui.displaySize = screen.visibleFrame.size
            displayKey = Self.key(for: screen)
        }
    }

    private func handleOutsideClick() {
        guard model.settings.closeOnOutsideClick, model.ui.expanded, panel.isVisible,
              !panel.frame.contains(NSEvent.mouseLocation) else { return }
        model.ui.collapse()
    }

    var isVisible: Bool { panel.isVisible }

    func setVisible(_ visible: Bool) {
        if visible {
            panel.orderFrontRegardless()
        } else {
            model.ui.collapse()
            panel.orderOut(nil)
        }
    }

    func applyPreferences() {
        panel.level = model.settings.keepOnTop ? .floating : .normal
        var behavior: NSWindow.CollectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        behavior.insert(model.settings.showOnAllSpaces ? .canJoinAllSpaces : .moveToActiveSpace)
        panel.collectionBehavior = behavior
    }

    func resetPosition() {
        if let displayKey { UserDefaults.standard.removeObject(forKey: displayKey) }
        anchor = Self.defaultAnchor()
        updateDisplaySize()
        UserDefaults.standard.removeObject(forKey: anchorKey)
        layout()
    }

    private func resize(to size: CGSize) {
        guard size.width > 0, size.height > 0, size != contentSize else { return }
        contentSize = size
        layout()
    }

    private func layout() {
        guard let visible = anchorScreen?.visibleFrame else { return }
        let frame = Self.clampedFrame(anchor: anchor, size: contentSize, visible: visible)
        panel.setFrame(frame, display: true)
    }

    private func userMovedPanel() {
        anchor = NSPoint(x: panel.frame.maxX, y: panel.frame.maxY)
        updateDisplaySize()
        if let displayKey, let visible = anchorScreen?.visibleFrame {
            let offset = NSPoint(x: visible.maxX - anchor.x, y: visible.maxY - anchor.y)
            UserDefaults.standard.set(NSStringFromPoint(offset), forKey: displayKey)
        }
        UserDefaults.standard.set(NSStringFromPoint(anchor), forKey: anchorKey)
        layout()
    }

    private static func defaultAnchor() -> NSPoint {
        let visible = NSScreen.screens.first?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(x: visible.maxX - 8, y: visible.maxY - 4)
    }
}

// MARK: - Drag handle

/// Transparent AppKit view that drags the window, or reports a click if the mouse didn't move.
struct WindowDragArea: NSViewRepresentable {
    var onClick: () -> Void = {}

    func makeNSView(context: Context) -> DragView {
        let view = DragView()
        view.onClick = onClick
        return view
    }

    func updateNSView(_ view: DragView, context: Context) {
        view.onClick = onClick
    }

    final class DragView: NSView {
        var onClick: () -> Void = {}
        /// Screen position of the cursor. Tests replace it so they never move the real one.
        var cursor: () -> NSPoint = { NSEvent.mouseLocation }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            let startMouse = cursor()
            let startOrigin = window.frame.origin
            var dragged = false

            while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
                if next.type == .leftMouseUp { break }
                let mouse = cursor()
                let dx = mouse.x - startMouse.x, dy = mouse.y - startMouse.y
                if !dragged, hypot(dx, dy) < 3 { continue }
                dragged = true
                window.setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
            }
            if dragged {
                (window as? FloatingPanel)?.onUserMoved?()
            } else {
                onClick()
            }
        }
    }
}


extension View {
    @MainActor func widgetEnvironment(_ model: AppModel) -> some View {
        self
            .environment(model.settings)
            .environment(model.history)
            .environment(model.catalog)
            .environment(model.timer)
            .environment(model.ui)
            .environment(model.clock)
            .environment(model.updater)
            .environment(model.ai)
            .environment(model.inbox)
            .environment(model.focus)
            .environment(model.idle)
            .environment(model.activity)
            .environment(model.stats)
            .environment(model.pet)
            .environment(model.voice)
            .environment(model.petLines)
            .environment(model.petSkills)
            .environment(model.calls)
            .environment(model.live)
            .environment(model.reports)
            .environment(model.callFollowUp)
            .environment(model.coach)
    }
}
