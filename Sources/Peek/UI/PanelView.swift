import AppKit

/// Everything inside the open panel. Built once per screen and kept up to date by the cards
/// themselves, so opening the panel only has to reveal it.
final class PanelView: LayerView {
    private let geometry: IslandGeometry
    private let gear: IconButton
    private let music: MusicCard
    private let vpn: VPNCard
    private let bluetooth: BluetoothCard
    private let translator: TranslatorCard

    /// Current height of the whole panel, including the band at the top.
    private(set) var height: CGFloat = 0
    var onHeightChange: () -> Void = {}

    /// On screen: changes are animated.
    private(set) var isLive = false {
        didSet {
            music.isLive = isLive
            bluetooth.isLive = isLive
            translator.isLive = isLive
        }
    }

    init(geometry: IslandGeometry, environment: AppEnvironment, actions: IslandActions) {
        self.geometry = geometry
        let k = geometry.panelScale
        let inner = geometry.expandedBodyWidth - 28 * k
        gear = IconButton("gearshape.fill", label: "Настройки", size: 11.5 * k, dim: 0.45, bright: 0.9)
        music = MusicCard(player: environment.nowPlaying, scale: k)
        vpn = VPNCard(vpn: environment.vpn, scale: k)
        bluetooth = BluetoothCard(bluetooth: environment.bluetooth, scale: k)
        translator = TranslatorCard(translator: environment.translator, width: inner, scale: k)
        super.init(frame: .zero)

        gear.action = actions.openSettings
        translator.onEscape = actions.close
        translator.onDownload = actions.downloadLanguages
        translator.onHeightChange = { [weak self] in self?.resize() }
        [gear, music, vpn, bluetooth, translator].forEach(addSubview)

        let gearSize = CGSize(width: 26 * k, height: 22 * k)
        gear.frame = CGRect(x: geometry.expandedBodyWidth - 16 * k - gearSize.width,
                            y: ((geometry.bandHeight - gearSize.height) / 2).rounded(), width: gearSize.width, height: gearSize.height)
        let (x, y, rowHeight, gap) = (14 * k, geometry.bandHeight + 8 * k, 112 * k, 10 * k)
        bluetooth.frame = CGRect(x: x + inner - 200 * k, y: y, width: 200 * k, height: rowHeight)
        vpn.frame = CGRect(x: bluetooth.frame.minX - gap - 112 * k, y: y, width: 112 * k, height: rowHeight)
        music.frame = CGRect(x: x, y: y, width: vpn.frame.minX - gap - x, height: rowHeight)
        translator.setFrameOrigin(CGPoint(x: x, y: y + rowHeight + gap))
        translator.resize(from: translator.height, animated: false)
        height = translator.frame.maxY + 14 * k
        setFrameSize(CGSize(width: geometry.expandedBodyWidth, height: height))
    }

    private func resize() {
        translator.resize(from: translator.frame.height, animated: isLive)
        height = translator.frame.maxY + 14 * geometry.panelScale
        setFrameSize(CGSize(width: bounds.width, height: height))
        onHeightChange()
    }

    func willAppear() {
        layer?.removeAnimation(forKey: "opacity")
        bluetooth.scrollToTop()
        isLive = true
        for (index, view) in [music, vpn, bluetooth, translator].enumerated() {
            view.slideIn(delay: 0.04 + Double(index) * 0.025)
        }
        gear.slideIn(delay: 0.04)
    }

    func willDisappear() {
        isLive = false
        // Only on screen: with a real alpha of zero AppKit drops the text at once, before the fade.
        layer?.ease("opacity", from: layer?.onScreen.opacity, to: 0, duration: 0.12, staysAtEnd: true)
    }

    func focus() { translator.focus() }
}
