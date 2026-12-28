import AppKit

final class VPNCard: CardView {
    private let vpn: VPNService
    private let k: CGFloat
    private let button: PowerButton
    private let name: TextLabel
    private let status: TextLabel
    private var tracker: Tracker?

    init(vpn: VPNService, scale k: CGFloat) {
        self.vpn = vpn
        self.k = k
        button = PowerButton(scale: k)
        name = TextLabel(size: 12 * k, weight: .semibold)
        status = TextLabel(size: 11 * k)
        super.init(radius: 16 * k)
        name.alignment = .center
        status.alignment = .center
        [button, name, status].forEach(addSubview)
        button.action = { vpn.toggle() }
        tracker = Tracker { [weak self] in self?.update() }
    }

    private func update() {
        let state = vpn.state
        name.set(vpn.displayName, fading: false)
        let text = switch state {
        case .connected: "Включён"
        case .connecting: "Подключение…"
        case .disconnecting: "Отключение…"
        case .disconnected: "Выключен"
        case .unavailable: "Не найден"
        }
        status.set(text, fading: false)
        status.textColor = state.isOn ? Palette.green : .secondaryLabelColor
        button.show(state)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let side = 54 * k
        let (nameHeight, statusHeight) = (name.lineHeight, status.lineHeight)
        let height = side + 9 * k + nameHeight + k + statusHeight
        let top = ((bounds.height - height) / 2).rounded()
        button.frame = CGRect(x: ((bounds.width - side) / 2).rounded(), y: top, width: side, height: side)
        name.frame = CGRect(x: 4, y: button.frame.maxY + 9 * k, width: bounds.width - 8, height: nameHeight)
        status.frame = CGRect(x: 4, y: name.frame.maxY + k, width: bounds.width - 8, height: statusHeight)
    }
}

private final class PowerButton: PressButton {
    private let disc = CAGradientLayer()
    private let symbol: SymbolView
    private let spinner: Spinner
    private var state: VPNService.State = .unavailable

    init(scale k: CGFloat) {
        symbol = SymbolView("power", size: 19 * k)
        spinner = Spinner(size: 18 * k)
        super.init(label: "VPN")
        pressedScale = 0.9
        layer?.shadowColor = Palette.green.cgColor
        layer?.shadowRadius = 14 * k
        layer?.shadowOffset = CGSize(width: 0, height: 2)
        disc.borderWidth = 0.5
        layer?.addSublayer(disc)
        addSubview(symbol)
        addSubview(spinner)
    }

    func show(_ state: VPNService.State) {
        self.state = state
        isEnabled = state != .unavailable
        toolTip = state.isOn ? "Выключить VPN" : "Включить VPN"
        setAccessibilityLabel(toolTip)
        symbol.isHidden = state.isBusy
        spinner.isHidden = !state.isBusy
        symbol.contentTintColor = state.isOn ? .white : .labelColor
        paint()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        symbol.frame = bounds
        spinner.setFrameOrigin(CGPoint(x: (bounds.width - spinner.frame.width) / 2, y: (bounds.height - spinner.frame.height) / 2))
        Motion.instantly {
            disc.frame = bounds
            disc.cornerRadius = bounds.width / 2
            layer?.shadowPath = CGPath(ellipseIn: bounds, transform: nil)
        }
    }

    override func paint() {
        let top = Palette.green.mixed(0.15, gray: 1)
        Motion.instantly {
            disc.colors = state.isOn ? [top.cgColor, Palette.green.cgColor] : [ink(0.1), ink(0.1)]
            disc.borderColor = NSColor(gray: 1, alpha: state.isOn ? 0.4 : 0.12).cgColor
            layer?.shadowOpacity = state.isOn ? 0.55 : 0
        }
    }
}
