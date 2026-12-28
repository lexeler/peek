import AppKit
import QuartzCore

/// What the panel can ask its controller for.
struct IslandActions {
    var close: () -> Void
    var openSettings: () -> Void
    var downloadLanguages: () -> Void
}

/// Owns one screen's panel: hover intent, open/close, keyboard focus hand-off.
/// Pointer monitors exist only while the island is open, so the idle cost is zero.
final class IslandController {
    private(set) var slot: ScreenSlot
    private let panel: NotchPanel
    private var view: IslandView! // installed by init, replaced when the screen changes
    private unowned let environment: AppEnvironment
    private let onWillOpen: (IslandController) -> Void

    private var openTask: Task<Void, Never>?
    private var settleTask: Task<Void, Never>?
    private var monitors: [Any] = []
    /// Height used for pointer hit-testing while open. Growth applies at once; shrinking waits for the
    /// resize animation, so the panel can't close under a pointer that is still visibly inside it.
    private var hitHeight: CGFloat = 0
    private var shrinkTask: Task<Void, Never>?
    /// When pinned the island ignores the pointer leaving / outside clicks (used for screenshots).
    var pinned = false

    /// Sub-pixel tolerance only: leaving the visible panel closes it immediately.
    private static let exitMargin: CGFloat = 1

    init(slot: ScreenSlot, environment: AppEnvironment, onWillOpen: @escaping (IslandController) -> Void) {
        self.slot = slot
        self.environment = environment
        self.onWillOpen = onWillOpen
        panel = NotchPanel(frame: slot.collapsedWindowFrame)
        installView()
        panel.onCommandComma = { [weak self] in self?.openSettings() }
        panel.onCancel = { [weak self] in self?.close() }
        panel.orderFrontRegardless()
    }

    /// The view is laid out for one geometry; another screen size simply gets a new one.
    private func installView() {
        let actions = IslandActions(
            close: { [weak self] in self?.close() },
            openSettings: { [weak self] in self?.openSettings() },
            downloadLanguages: { [weak self] in self?.openSettings(downloadLanguages: true) })
        let view = IslandView(geometry: slot.geometry, environment: environment, actions: actions)
        self.view = view
        view.onHover = { [weak self] inside in self?.hoverChanged(inside) }
        view.onClick = { [weak self] in self?.open() }
        view.makeMenu = { [weak self] in self?.makeMenu() }
        view.onHeightChange = { [weak self] in self?.panelHeightChanged() }
        panel.contentView = view
        // Not during launch or a display change, and long before anyone can move the pointer here.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak view] in view?.prewarm() }
    }

    func update(_ newSlot: ScreenSlot) {
        guard newSlot != slot else { return }
        close()
        let sameLayout = newSlot.geometry == slot.geometry
        slot = newSlot
        if !sameLayout { installView() }
        settle()
    }

    /// Re-asserts the panel after sleep, Space or display changes.
    func ensureVisible() {
        if view.phase != .expanded, settleTask == nil { panel.setFrame(slot.collapsedWindowFrame, display: false) }
        panel.orderFrontRegardless()
    }

    func tearDown() {
        close()
        settleTask?.cancel()
        panel.orderOut(nil)
        panel.close()
    }

    // MARK: - Hover / open / close

    private func hoverChanged(_ inside: Bool) {
        switch view.phase {
        case .expanded:
            // Becoming key rebuilds tracking areas and can report a false exit — verify the real pointer.
            if !inside { evaluatePointer() }
        case .collapsed, .peeking:
            openTask?.cancel()
            openTask = nil
            let delay = environment.settings.hoverDelay
            if inside, delay <= 0 {
                open()
            } else if inside {
                view.show(.peeking, Motion.peek)
                openTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(delay))
                    guard !Task.isCancelled else { return }
                    self?.open()
                }
            } else {
                view.show(.collapsed, Motion.close)
            }
        }
    }

    func open() {
        openTask?.cancel()
        openTask = nil
        guard view.phase != .expanded else { return }
        onWillOpen(self)
        settleTask?.cancel()
        settleTask = nil
        shrinkTask?.cancel()
        shrinkTask = nil
        hitHeight = view.panel.height
        // Grow the (transparent) window first; the island is pinned top-centre, so nothing moves.
        panel.setFrame(slot.windowFrame, display: false)
        view.show(.expanded, Motion.open)
        // The animation is with the window server from here on; whatever follows can't make it stutter.
        CATransaction.flush()
        installMonitors()
        DispatchQueue.main.async { [weak self] in self?.didOpen() }
    }

    private func didOpen() {
        guard view.phase == .expanded else { return }
        panel.allowsKey = true
        panel.makeKeyAndOrderFront(nil)
        view.panel.focus()
        environment.panelDidOpen()
    }

    func close() {
        openTask?.cancel()
        openTask = nil
        guard view.phase != .collapsed else { return }
        let wasExpanded = view.phase == .expanded
        removeMonitors()
        view.show(.collapsed, Motion.close)
        guard wasExpanded else { return }
        settleTask?.cancel()
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.settle()
        }
        CATransaction.flush()
        relinquishKeyFocus()
        environment.panelDidClose()
    }

    /// The closing animation is over: drop the glass and shrink the window to the island. A big
    /// transparent window would still receive every mouse move over the tab bars beneath it.
    private func settle() {
        settleTask?.cancel()
        settleTask = nil
        guard view.phase == .collapsed else { return }
        view.settle()
        panel.setFrame(slot.collapsedWindowFrame, display: true)
    }

    /// Hands keyboard focus back to the app the user was working in.
    private func relinquishKeyFocus() {
        panel.allowsKey = false
        guard panel.isKeyWindow else { return }
        panel.makeFirstResponder(nil)
        panel.orderOut(nil)
        panel.orderFrontRegardless()
    }

    private func openSettings(downloadLanguages: Bool = false) {
        close()
        environment.showSettings(downloadLanguages: downloadLanguages)
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(ActionItem.make("Настройки…") { [weak self] in self?.openSettings() })
        menu.addItem(.separator())
        menu.addItem(ActionItem.make("Выйти из Peek") { NSApp.terminate(nil) })
        return menu
    }

    // MARK: - Pointer tracking while open

    private func panelHeightChanged() {
        shrinkTask?.cancel()
        shrinkTask = nil
        let height = view.panel.height
        guard height < hitHeight else { hitHeight = height; return }
        shrinkTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            self?.hitHeight = height
        }
    }

    private var expandedScreenRect: CGRect {
        let geometry = slot.geometry
        let width = geometry.expandedTotalWidth
        let height = geometry.topInset + hitHeight
        return CGRect(x: slot.anchorX - width / 2, y: slot.screenTop - height, width: width, height: height + 2)
    }

    /// Closes the moment the pointer leaves the panel — no grace period.
    private func evaluatePointer() {
        guard view.phase == .expanded, !pinned else { return }
        if !expandedScreenRect.insetBy(dx: -Self.exitMargin, dy: -Self.exitMargin).contains(NSEvent.mouseLocation) { close() }
    }

    private func clickedOutside() {
        guard view.phase == .expanded, !pinned else { return }
        if !expandedScreenRect.contains(NSEvent.mouseLocation) { close() }
    }

    private func installMonitors() {
        removeMonitors()
        panel.acceptsMouseMovedEvents = true
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: moves) { [weak self] _ in self?.evaluatePointer() },
            NSEvent.addLocalMonitorForEvents(matching: moves) { [weak self] event in
                self?.evaluatePointer()
                return event
            },
            NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in self?.clickedOutside() },
            NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
                self?.clickedOutside()
                return event
            },
        ].compactMap { $0 }
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        panel.acceptsMouseMovedEvents = false
    }
}

/// A menu item that runs a closure.
private final class ActionItem: NSObject {
    private let run: () -> Void

    private init(run: @escaping () -> Void) { self.run = run }

    static func make(_ title: String, run: @escaping () -> Void) -> NSMenuItem {
        let target = ActionItem(run: run)
        let item = NSMenuItem(title: title, action: #selector(fire), keyEquivalent: "")
        item.target = target
        item.representedObject = target // the item's target is weak
        return item
    }

    @objc private func fire() { run() }
}
