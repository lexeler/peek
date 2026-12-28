import AppKit

/// No header: the headphone glyphs say it, and five devices fit without scrolling.
final class BluetoothCard: CardView {
    private let bluetooth: BluetoothService
    private let k: CGFloat
    private let list = NSScrollView()
    private let rowsView = LayerView(frame: .zero)
    private var rows: [String: DeviceRow] = [:]
    private let message: TextLabel
    private let allow: CapsuleButton
    private var tracker: Tracker?

    var isLive = false

    init(bluetooth: BluetoothService, scale k: CGFloat) {
        self.bluetooth = bluetooth
        self.k = k
        message = TextLabel(size: 11.5 * k, color: .secondaryLabelColor, lines: 3)
        allow = CapsuleButton("Разрешить", size: 11 * k, padding: CGSize(width: 9 * k, height: 4 * k), label: "Открыть настройки доступа к Bluetooth")
        super.init(radius: 16 * k)
        list.drawsBackground = false
        list.hasVerticalScroller = false
        list.hasHorizontalScroller = false
        list.horizontalScrollElasticity = .none
        list.documentView = rowsView
        [list, message, allow].forEach(addSubview)
        allow.action = { bluetooth.openSystemSettings() }
        tracker = Tracker { [weak self] in self?.update() }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        arrange(bluetooth.devices)
    }

    private func update() {
        let devices = bluetooth.devices
        let text: String? = switch bluetooth.access {
        case .denied: "Нет доступа к Bluetooth"
        case .poweredOff: "Bluetooth выключен"
        case .unknown where devices.isEmpty: "Жду разрешения…"
        default: devices.isEmpty ? "Нет устройств. Добавить можно в настройках" : nil
        }
        message.set(text ?? "", fading: isLive)
        message.isHidden = text == nil
        allow.isHidden = bluetooth.access != .denied
        list.isHidden = text != nil

        let ids = Set(devices.map(\.id))
        for (id, row) in rows where !ids.contains(id) {
            row.removeFromSuperview()
            rows[id] = nil
        }
        for device in devices {
            if let row = rows[device.id] {
                row.show(device, fading: isLive)
            } else {
                let row = DeviceRow(scale: k)
                row.show(device, fading: false)
                row.action = { [weak self] in self?.toggle(device.id) }
                rows[device.id] = row
                rowsView.addSubview(row)
            }
        }
        arrange(devices)
    }

    private func toggle(_ id: String) {
        if let device = bluetooth.devices.first(where: { $0.id == id }) { bluetooth.toggle(device) }
    }

    /// Five rows fill the card exactly; with more, the last visible one is cut in half to hint at scrolling.
    private static func rowHeight(count: Int) -> CGFloat {
        switch count {
        case ...4: 23
        case 5: 18
        default: 20
        }
    }

    private func arrange(_ devices: [BluetoothService.Device]) {
        let inner = bounds.insetBy(dx: 7 * k, dy: 7 * k)
        guard inner.width > 0, inner.height > 0 else { return }
        list.frame = inner
        let height = Self.rowHeight(count: devices.count) * k
        for (index, device) in devices.enumerated() {
            rows[device.id]?.frame = CGRect(x: 0, y: CGFloat(index) * (height + 2 * k), width: inner.width, height: height)
        }
        let total = CGFloat(devices.count) * (height + 2 * k) - 2 * k
        rowsView.setFrameSize(CGSize(width: inner.width, height: max(total, inner.height)))
        list.verticalScrollElasticity = total > inner.height + 1 ? .allowed : .none

        let width = inner.width - 12 * k
        message.frame = CGRect(x: inner.minX + 6 * k, y: inner.minY, width: width, height: message.height(forWidth: width))
        allow.frame = CGRect(x: message.frame.minX, y: message.frame.maxY + 6 * k, width: allow.fittingWidth, height: allow.fittingHeight)
    }

    /// Every open starts at the top of the list.
    func scrollToTop() { rowsView.scroll(.zero) }
}

private final class DeviceRow: PressButton {
    private let k: CGFloat
    private let icon: SymbolView
    private let name: TextLabel
    private let nameBold: TextLabel
    private let battery: TextLabel
    private let dot = LayerView(frame: .zero)
    private let spinner: Spinner
    private var device: BluetoothService.Device?

    init(scale k: CGFloat) {
        self.k = k
        icon = SymbolView("headphones", size: 12 * k, weight: .medium)
        name = TextLabel(size: 12 * k)
        nameBold = TextLabel(size: 12 * k, weight: .semibold)
        battery = TextLabel(size: 10.5 * k, weight: .medium, color: .secondaryLabelColor)
        spinner = Spinner(size: 11 * k)
        super.init(label: "")
        pressedScale = 0.97
        layer?.cornerRadius = 8 * k
        layer?.cornerCurve = .continuous
        battery.alignment = .right
        dot.layer?.backgroundColor = Palette.green.cgColor
        dot.layer?.cornerRadius = 2.5 * k
        [icon, name, nameBold, battery, dot, spinner].forEach(addSubview)
    }

    func show(_ device: BluetoothService.Device, fading: Bool) {
        guard device != self.device else { return }
        self.device = device
        if fading { layer?.crossfade() }
        icon.set(device.symbol, fading: false)
        icon.contentTintColor = device.isConnected ? .labelColor : .secondaryLabelColor
        name.set(device.name, fading: false)
        nameBold.set(device.name, fading: false)
        name.isHidden = device.isConnected
        nameBold.isHidden = !device.isConnected
        battery.set(device.battery.map { "\($0)%" } ?? "", fading: false)
        battery.isHidden = !device.isConnected || device.isBusy
        dot.isHidden = !device.isConnected || device.isBusy
        spinner.isHidden = !device.isBusy
        toolTip = device.isConnected ? "Отключить" : "Подключить"
        setAccessibilityLabel("\(device.name): \(toolTip ?? "")")
        arrange()
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        arrange()
    }

    private func arrange() {
        let middle = bounds.midY
        let line = name.lineHeight
        icon.frame = CGRect(x: 7 * k, y: 0, width: 16 * k, height: bounds.height)
        var right = bounds.width - 7 * k
        spinner.setFrameOrigin(CGPoint(x: right - spinner.frame.width, y: middle - spinner.frame.height / 2))
        dot.frame = CGRect(x: right - 5 * k, y: middle - 2.5 * k, width: 5 * k, height: 5 * k)
        if !spinner.isHidden { right -= spinner.frame.width + 4 * k }
        if !dot.isHidden { right -= 10 * k }
        if !battery.isHidden, !battery.stringValue.isEmpty {
            let (width, height) = (battery.textWidth + 2, battery.lineHeight)
            battery.frame = CGRect(x: right - width, y: ((bounds.height - height) / 2).rounded(), width: width, height: height)
            right -= width + 4 * k
        }
        let x = icon.frame.maxX + 8 * k
        name.frame = CGRect(x: x, y: ((bounds.height - line) / 2).rounded(), width: max(right - x, 0), height: line)
        nameBold.frame = name.frame
    }

    override func hoverChanged() {
        layer?.crossfade(0.12)
        needsDisplay = true
    }

    override func paint() {
        layer?.backgroundColor = ink(isHovering ? 0.09 : (device?.isConnected == true ? 0.05 : 0))
    }
}
