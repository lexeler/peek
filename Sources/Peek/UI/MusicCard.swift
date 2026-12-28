import AppKit

final class MusicCard: CardView {
    private let player: NowPlayingService
    private let k: CGFloat
    private let art: Artwork
    private let title: TextLabel
    private let artist: TextLabel
    private let previous: IconButton
    private let play: IconButton
    private let next: IconButton
    private let progress: ProgressLine
    private let launch: CapsuleButton
    private var tracker: Tracker?
    private var timer: Timer?

    /// The panel is on screen: animate changes and keep the progress line moving.
    var isLive = false { didSet { updateTimer() } }

    init(player: NowPlayingService, scale k: CGFloat) {
        self.player = player
        self.k = k
        art = Artwork(scale: k)
        title = TextLabel(size: 13 * k, weight: .semibold)
        artist = TextLabel(size: 11.5 * k, color: .secondaryLabelColor, lines: 2)
        previous = IconButton("backward.fill", label: "Назад", size: 12.5 * k)
        play = IconButton("play.fill", label: "Играть / пауза", size: 17 * k)
        next = IconButton("forward.fill", label: "Дальше", size: 12.5 * k)
        progress = ProgressLine(frame: .zero)
        launch = CapsuleButton("Яндекс Музыка", icon: "play.fill", size: 11 * k,
                               padding: CGSize(width: 9 * k, height: 5 * k), label: "Открыть Яндекс Музыку")
        super.init(radius: 16 * k)
        [art, title, artist, previous, play, next, progress, launch].forEach(addSubview)
        previous.action = { player.previous() }
        play.action = { player.togglePlayPause() }
        next.action = { player.next() }
        art.action = { player.openPlayer() }
        launch.action = { player.openPlayer() }
        tracker = Tracker { [weak self] in self?.update() }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        arrange()
    }

    private func update() {
        let track = player.track
        // Nothing playing: no words about it, just the button that opens the player.
        title.set(track?.title ?? "", fading: isLive)
        artist.set(track?.artist ?? (player.isAvailable ? "" : "Плеер недоступен"), fading: isLive)
        art.show(player.artwork, fading: isLive)
        play.symbol.set(track?.playing == true ? "pause.fill" : "play.fill", fading: isLive)
        let idle = track == nil
        [previous, play, next].forEach { $0.isHidden = idle }
        launch.isHidden = !idle
        progress.isHidden = (track?.duration ?? 0) <= 0
        arrange()
        updateProgress()
        updateTimer()
    }

    private func arrange() {
        let side = 88 * k
        art.frame = CGRect(x: 11 * k, y: ((bounds.height - side) / 2).rounded(), width: side, height: side)
        let x = art.frame.maxX + 12 * k
        let width = bounds.width - x - 11 * k
        guard width > 0 else { return }
        title.frame = CGRect(x: x, y: 11 * k, width: width, height: title.lineHeight)
        // Two lines only for the hint; a long artist name is cut like the title.
        let artistHeight = player.track == nil ? artist.height(forWidth: width) : TextLabel.oneLine(artist)
        artist.frame = CGRect(x: x, y: title.frame.maxY + k, width: width, height: artistHeight)

        let bottom = bounds.height - 11 * k
        progress.frame = CGRect(x: x, y: bottom - 3 * k, width: width, height: 3 * k)
        let center = progress.frame.minY - 6 * k - 15 * k
        var left = x - 6 * k
        for (button, size) in [(previous, 26 * k), (play, 30 * k), (next, 26 * k)] {
            button.frame = CGRect(x: left, y: center - size / 2, width: size, height: size)
            left += size + 14 * k
        }
        launch.shrink(toFit: width)
        let height = launch.fittingHeight
        launch.frame = CGRect(x: x, y: ((bounds.height - height) / 2).rounded(), width: min(launch.fittingWidth, width), height: height)
    }

    // MARK: - Progress

    /// One step per second, only while the panel is open and music plays.
    private func updateTimer() {
        let needed = isLive && player.track?.playing == true && !progress.isHidden
        guard needed != (timer != nil) else { return }
        timer?.invalidate()
        timer = nil
        guard needed else { return }
        updateProgress()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateProgress() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func updateProgress() {
        guard let track = player.track, track.duration > 0 else { return }
        progress.fraction = min(max(track.elapsed(at: Date()) / track.duration, 0), 1)
    }
}

private extension TextLabel {
    static func oneLine(_ label: TextLabel) -> CGFloat {
        label.font.map { ($0.ascender - $0.descender + $0.leading).rounded(.up) + 1 } ?? 0
    }
}

/// Cover art, or a note on a soft gradient. A click opens the player.
private final class Artwork: PressButton {
    private let note: SymbolView
    private let picture = CALayer()
    private let backdrop = CAGradientLayer()
    private let clip = CALayer()
    private let radius: CGFloat
    private var image: CGImage?

    init(scale k: CGFloat) {
        note = SymbolView("music.note", size: 22 * k, weight: .medium, tint: .secondaryLabelColor)
        radius = 13 * k
        super.init(label: "Открыть плеер")
        pressedScale = 0.96
        layer?.shadowColor = Palette.black
        layer?.shadowOpacity = 0.28
        layer?.shadowRadius = 8 * k
        layer?.shadowOffset = CGSize(width: 0, height: 4)
        clip.cornerRadius = radius
        clip.cornerCurve = .continuous
        clip.masksToBounds = true
        clip.borderWidth = 0.5
        clip.borderColor = NSColor(gray: 1, alpha: 0.12).cgColor
        picture.contentsGravity = .resizeAspectFill
        picture.minificationFilter = .trilinear
        backdrop.startPoint = .zero
        backdrop.endPoint = CGPoint(x: 1, y: 1)
        clip.addSublayer(backdrop)
        clip.addSublayer(picture)
        layer?.addSublayer(clip)
        addSubview(note)
    }

    func show(_ image: CGImage?, fading: Bool) {
        guard image !== self.image else { return }
        self.image = image
        if fading { layer?.crossfade(0.35) }
        Motion.instantly { picture.contents = image }
        note.isHidden = image != nil
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        note.frame = bounds
        Motion.instantly {
            [clip, picture, backdrop].forEach { $0.frame = bounds }
            layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
    }

    override func paint() { backdrop.colors = [ink(0.16), ink(0.06)] }
}

private final class ProgressLine: LayerView {
    private let fill = CALayer()

    var fraction: Double = 0 { didSet { if fraction != oldValue { arrange() } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer?.addSublayer(fill)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        arrange()
    }

    private func arrange() {
        Motion.instantly {
            layer?.cornerRadius = bounds.height / 2
            fill.cornerRadius = bounds.height / 2
            fill.frame = CGRect(x: 0, y: 0, width: max(bounds.height, bounds.width * fraction), height: bounds.height)
        }
    }

    override func paint() {
        layer?.backgroundColor = ink(0.14)
        fill.backgroundColor = ink(0.75)
    }
}
