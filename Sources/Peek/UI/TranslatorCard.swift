import AppKit

/// At rest: a bare, slim line — no icon, no hint, no buttons. It grows only once there is text.
final class TranslatorCard: CardView, NSTextFieldDelegate {
    static let restingHeight: CGFloat = 28

    private let translator: TranslatorService
    private let k: CGFloat
    private let field = NSTextField()
    private let direction: CapsuleButton
    private let divider = LayerView(frame: .zero)
    private let result: ResultRow
    private let note: TextLabel
    private let download: CapsuleButton
    private let spinner: Spinner
    private var tracker: Tracker?
    private var copiedAt: Date?
    private var copiedReset: Task<Void, Never>?

    var isLive = false
    var onEscape: () -> Void = {}
    var onDownload: () -> Void = {}
    /// The card wants another height; the panel lays everything out and animates it.
    var onHeightChange: () -> Void = {}
    private(set) var height: CGFloat

    init(translator: TranslatorService, width: CGFloat, scale k: CGFloat) {
        self.translator = translator
        self.k = k
        height = Self.restingHeight * k
        direction = CapsuleButton("RU → EN", size: 10 * k, color: .secondaryLabelColor,
                                  padding: CGSize(width: 7 * k, height: 3 * k), label: "Поменять направление")
        direction.title.font = .monospacedSystemFont(ofSize: 10 * k, weight: .semibold)
        direction.fill = 0.08
        result = ResultRow(scale: k)
        note = TextLabel(size: 12 * k, color: .secondaryLabelColor, lines: 3)
        download = CapsuleButton("Скачать", size: 11.5 * k, padding: CGSize(width: 10 * k, height: 4 * k), label: "Скачать языки")
        spinner = Spinner(size: 15 * k)
        super.init(radius: Self.restingHeight * k / 2)
        layer?.masksToBounds = true

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13.5 * k)
        field.textColor = .labelColor
        field.cell?.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = self
        field.setAccessibilityLabel("Текст для перевода")

        [field, direction, divider, result, note, download, spinner].forEach(addSubview)
        direction.action = { translator.flipDirection() }
        result.action = { translator.copyOutput() }
        download.action = { [weak self] in self?.onDownload() }
        setFrameSize(CGSize(width: width, height: height))
        tracker = Tracker { [weak self] in self?.update() }
    }

    // MARK: - Text field

    /// On every open the field takes focus and selects its text, so ⌘V replaces the previous phrase.
    func focus() {
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    func controlTextDidChange(_ notification: Notification) { translator.input = field.stringValue }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)): onEscape()
        case #selector(NSResponder.insertNewline(_:)): translator.copyOutput()
        default: return false
        }
        return true
    }

    // MARK: - State

    private func update() {
        let phase = translator.phase
        // Keystrokes already match; a difference means the model changed (reset, clear).
        if field.stringValue != translator.input { field.stringValue = translator.input }
        let hasText = !translator.input.isEmpty
        isQuiet = !hasText

        if translator.copiedAt != copiedAt {
            copiedAt = translator.copiedAt
            showCopied(copiedAt != nil)
        }
        if !result.isCopied { direction.title.set(translator.direction.label, fading: isLive) }

        let hint: String? = switch phase {
        case .needsLanguages: translator.isDownloading ? "Скачиваю русский и английский…"
            : "Один раз скачай русский и английский — дальше перевод работает офлайн."
        case .failed: "Не получилось перевести. Нажми ↩, чтобы попробовать ещё раз."
        case .translating where translator.output.isEmpty: "Перевожу…"
        default: nil
        }
        note.set(hint ?? "", fading: false)
        result.set(translator.output, stale: phase == .translating, fading: isLive)

        let showsResult = hasText && hint == nil && !translator.output.isEmpty
        reveal(direction, hasText)
        reveal(note, hint != nil)
        reveal(result, showsResult)
        reveal(divider, hint != nil || showsResult)
        download.isHidden = phase != .needsLanguages || translator.isDownloading
        spinner.isHidden = phase != .needsLanguages || !translator.isDownloading
        arrange()
    }

    private func reveal(_ view: NSView, _ visible: Bool) {
        guard view.isHidden == visible else { return }
        view.isHidden = !visible
        if visible, isLive { view.layer?.ease("opacity", from: 0, to: 1, duration: 0.2) }
    }

    /// For a moment the direction pill says "copied" and the translation lights up.
    private func showCopied(_ copied: Bool) {
        copiedReset?.cancel()
        result.isCopied = copied
        if copied {
            direction.title.set("Скопировано", fading: isLive)
            direction.title.textColor = Palette.green
            copiedReset = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.3))
                guard !Task.isCancelled else { return }
                self?.showCopied(false)
                self?.arrange()
            }
        } else {
            direction.title.textColor = .secondaryLabelColor
            direction.title.set(translator.direction.label, fading: isLive)
        }
    }

    // MARK: - Layout

    private func arrange() {
        let width = bounds.width
        let inset = 12 * k
        let row = (direction.isHidden ? Self.restingHeight : 36) * k
        let pill = CGSize(width: direction.fittingWidth, height: direction.fittingHeight)
        direction.frame = CGRect(x: width - inset - pill.width, y: ((row - pill.height) / 2).rounded(), width: pill.width, height: pill.height)
        let line = (field.cell?.cellSize.height ?? 0).rounded(.up)
        field.frame = CGRect(x: inset - 2, y: ((row - line) / 2).rounded(),
                             width: (direction.isHidden ? width - inset : direction.frame.minX - 8 * k) - inset + 2, height: line)
        divider.frame = CGRect(x: inset, y: row, width: width - 2 * inset, height: 0.5)

        var total = row
        if !note.isHidden {
            let extra = !download.isHidden ? download.fittingWidth + 10 * k : (!spinner.isHidden ? spinner.frame.width + 10 * k : 0)
            let textWidth = width - 2 * inset - extra
            let textHeight = note.height(forWidth: textWidth)
            note.frame = CGRect(x: inset, y: row + 10 * k, width: textWidth, height: textHeight)
            download.frame = CGRect(x: width - inset - download.fittingWidth, y: note.frame.midY - download.fittingHeight / 2,
                                    width: download.fittingWidth, height: download.fittingHeight)
            spinner.setFrameOrigin(CGPoint(x: width - inset - spinner.frame.width, y: note.frame.midY - spinner.frame.height / 2))
            total += textHeight + 20 * k
        } else if !result.isHidden {
            let resultHeight = result.height(forWidth: width)
            result.frame = CGRect(x: 0, y: row, width: width, height: resultHeight)
            total += resultHeight
        }
        total = total.rounded()
        if total != height {
            height = total
            onHeightChange()
        }
    }

    /// Called by the panel with the height announced through `height`.
    func resize(from old: CGFloat, animated: Bool) {
        let radius = (direction.isHidden ? Self.restingHeight / 2 : 16) * k
        guard let layer else { return }
        let (fromRadius, fromBounds) = (layer.onScreen.cornerRadius, layer.onScreen.bounds)
        Motion.instantly {
            setFrameSize(CGSize(width: bounds.width, height: height))
            layer.cornerRadius = radius
        }
        guard animated else { return }
        layer.spring("bounds", from: fromBounds, to: layer.bounds, Motion.resize)
        layer.spring("cornerRadius", from: fromRadius, to: radius, Motion.resize)
    }

    override func paint() {
        super.paint()
        divider.layer?.backgroundColor = ink(0.08)
    }
}

/// The whole translation row is one target: a click anywhere copies the translation.
private final class ResultRow: PressButton {
    private let k: CGFloat
    private let text: TextLabel
    private let icon: SymbolView
    private let wash = CALayer()
    var isCopied = false {
        didSet {
            guard isCopied != oldValue else { return }
            icon.set(isCopied ? "checkmark" : "doc.on.doc", fading: true)
            hoverChanged()
        }
    }

    init(scale k: CGFloat) {
        self.k = k
        text = TextLabel(size: 13.5 * k, lines: 8)
        icon = SymbolView("doc.on.doc", size: 12 * k, weight: .medium, tint: .secondaryLabelColor)
        super.init(label: "Нажми, чтобы скопировать перевод (или ↩)")
        pressedScale = 0.985
        wash.cornerRadius = 12 * k
        wash.cornerCurve = .continuous
        layer?.addSublayer(wash)
        addSubview(text)
        addSubview(icon)
    }

    func set(_ string: String, stale: Bool, fading: Bool) {
        text.alphaValue = stale ? 0.55 : 1
        guard string != text.stringValue else { return }
        if fading { text.layer?.crossfade(0.15) }
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2
        text.attributedStringValue = NSAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: 13.5 * k), .foregroundColor: NSColor.labelColor, .paragraphStyle: style,
        ])
        setAccessibilityValue(string)
    }

    private func textWidth(_ width: CGFloat) -> CGFloat { width - (24 + 10 + 16) * k }
    func height(forWidth width: CGFloat) -> CGFloat { text.height(forWidth: textWidth(width)) + 20 * k }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let width = textWidth(newSize.width)
        text.frame = CGRect(x: 12 * k, y: 10 * k, width: width, height: max(newSize.height - 20 * k, 0))
        icon.frame = CGRect(x: newSize.width - 28 * k, y: 10 * k, width: 16 * k, height: 18 * k)
        Motion.instantly { wash.frame = bounds.insetBy(dx: 4 * k, dy: 4 * k) }
    }

    override func hoverChanged() {
        icon.contentTintColor = isCopied ? Palette.green : (isHovering ? .labelColor : .secondaryLabelColor)
        needsDisplay = true
    }

    override func paint() {
        wash.backgroundColor = isCopied ? Palette.green.withAlphaComponent(0.16).cgColor : ink(isHovering ? 0.06 : 0)
    }
}
