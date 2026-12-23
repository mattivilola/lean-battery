import AppKit
import LeanBatteryCore

// MARK: - Theme (Battery-Saver Dark + Amber Phosphor CRT)

enum Theme {
    static let bg = NSColor(srgbRed: 0.067, green: 0.063, blue: 0.055, alpha: 1.0)            // #11100E
    static let heroBg = NSColor(srgbRed: 0.090, green: 0.078, blue: 0.065, alpha: 1.0)        // #171411
    static let cardBg = NSColor(srgbRed: 0.110, green: 0.098, blue: 0.086, alpha: 1.0)        // #1C1916
    static let cardHover = NSColor(srgbRed: 0.145, green: 0.129, blue: 0.112, alpha: 1.0)     // #25211C
    static let pillBg = NSColor(srgbRed: 0.165, green: 0.145, blue: 0.125, alpha: 1.0)        // #2A2520
    static let pillHover = NSColor(srgbRed: 0.215, green: 0.190, blue: 0.160, alpha: 1.0)     // #373029
    static let pillPressed = NSColor(srgbRed: 0.125, green: 0.110, blue: 0.095, alpha: 1.0)   // #201C18
    static let hairline = NSColor(srgbRed: 1.0, green: 0.80, blue: 0.48, alpha: 0.11)
    static let hairlineStrong = NSColor(srgbRed: 1.0, green: 0.80, blue: 0.48, alpha: 0.22)

    static let textPrimary = NSColor(srgbRed: 0.961, green: 0.945, blue: 0.918, alpha: 1.0)   // #F5F1EA
    static let textSecondary = NSColor(srgbRed: 0.635, green: 0.596, blue: 0.545, alpha: 1.0) // #A2988B
    static let textMuted = NSColor(srgbRed: 0.47, green: 0.44, blue: 0.40, alpha: 1.0)

    static let amber = NSColor(srgbRed: 0.965, green: 0.745, blue: 0.285, alpha: 1.0)         // #F6BE49
    static let amberBright = NSColor(srgbRed: 1.0, green: 0.855, blue: 0.48, alpha: 1.0)      // #FFDA7A
    static let amberFill = NSColor(srgbRed: 0.965, green: 0.745, blue: 0.285, alpha: 0.14)
    static let amberFillHover = NSColor(srgbRed: 0.965, green: 0.745, blue: 0.285, alpha: 0.24)
    static let amberFillPressed = NSColor(srgbRed: 0.965, green: 0.745, blue: 0.285, alpha: 0.32)
    static let amberBorder = NSColor(srgbRed: 0.965, green: 0.745, blue: 0.285, alpha: 0.36)

    static let emerald = NSColor(srgbRed: 0.30, green: 0.86, blue: 0.52, alpha: 1.0)          // #4CDB85
    static let emeraldFill = NSColor(srgbRed: 0.30, green: 0.86, blue: 0.52, alpha: 0.13)
    static let emeraldBorder = NSColor(srgbRed: 0.30, green: 0.86, blue: 0.52, alpha: 0.30)

    static let coral = NSColor(srgbRed: 0.97, green: 0.45, blue: 0.45, alpha: 1.0)            // #F77373
    static let coralFill = NSColor(srgbRed: 0.97, green: 0.45, blue: 0.45, alpha: 0.13)
    static let coralBorder = NSColor(srgbRed: 0.97, green: 0.45, blue: 0.45, alpha: 0.32)

    static let segmentEmpty = NSColor(srgbRed: 0.16, green: 0.14, blue: 0.12, alpha: 1.0)

    static func wattsColor(_ watts: Double?, isCharging: Bool) -> NSColor {
        if isCharging { return emerald }
        guard let w = watts else { return textPrimary }
        if w < 12.0 { return emerald }
        if w <= 18.0 { return amberBright }
        return coral
    }

    static func chargeColor(percent: Int, isCharging: Bool) -> NSColor {
        if isCharging { return emerald }
        if percent <= 20 { return coral }
        return amber
    }
}

// MARK: - Action Feedback

enum ActionFeedbackKind: Equatable {
    case working
    case success
    case warning
}

struct ActionFeedback: Equatable {
    let kind: ActionFeedbackKind
    let message: String
}

// MARK: - Actions Delegate

@MainActor
protocol PopoverActionDelegate: AnyObject {
    func popoverDidRequestSaveBattery(_ report: AnalysisReport)
    func popoverDidRequestScan()
    func popoverDidRequestOpenBatterySettings()
    func popoverDidRequestOpenDisplaysSettings()
    func popoverDidRequestOpenActivityMonitor()
    func popoverDidRequestCheckForUpdates()
    func popoverDidRequestShowSettingsMenu(from view: NSView)
    func popoverDidRequestQuitSelf()
    func popoverDidRequestQuitApp(name: String, pid: pid_t)
    func popoverDidRequestCleanStale(_ items: [StaleProcess])
    func popoverDidRequestSnooze(name: String)
    func popoverDidRequestShowProcessMenu(sample: ProcessSample, from view: NSView)
    func popoverDidRequestShowWatchlistMenu(match: WatchlistMatch, from view: NSView)
    func popoverDidRequestShowAssertionMenu(assertion: SleepAssertion, from view: NSView)
    func popoverDidDismissFeedback()
}

// MARK: - Static Retro-Modern Segmented Battery Bar (zero animation, zero timers)

final class SegmentedBatteryView: NSView {
    var percent: Int = 0 { didSet { needsDisplay = true } }
    var fillColor: NSColor = Theme.amber { didSet { needsDisplay = true } }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 22) }

    override func draw(_ dirtyRect: NSRect) {
        let nubWidth: CGFloat = 4.5
        let nubGap: CGFloat = 2.0
        let bodyRect = NSRect(x: 0.5, y: 0.5, width: bounds.width - nubWidth - nubGap - 1, height: bounds.height - 1)

        // Outer beveled shell
        let shellPath = NSBezierPath(roundedRect: bodyRect, xRadius: 5, yRadius: 5)
        NSColor(srgbRed: 0.055, green: 0.048, blue: 0.040, alpha: 1.0).setFill()
        shellPath.fill()
        Theme.hairlineStrong.setStroke()
        shellPath.lineWidth = 1.0
        shellPath.stroke()

        // Positive terminal nub
        let nubH: CGFloat = 9
        let nubRect = NSRect(
            x: bodyRect.maxX + nubGap,
            y: (bounds.height - nubH) / 2,
            width: nubWidth,
            height: nubH
        )
        let nubPath = NSBezierPath(roundedRect: nubRect, xRadius: 2, yRadius: 2)
        Theme.hairlineStrong.setFill()
        nubPath.fill()

        // 12 crisp phosphor segments
        let segments = 12
        let pad: CGFloat = 3.5
        let gap: CGFloat = 2.5
        let inner = bodyRect.insetBy(dx: pad, dy: pad)
        let segW = (inner.width - gap * CGFloat(segments - 1)) / CGFloat(segments)
        let filledCount = max(0, min(segments, Int(ceil(Double(percent) / 100.0 * Double(segments)))))

        for i in 0..<segments {
            let x = inner.minX + CGFloat(i) * (segW + gap)
            let segRect = NSRect(x: x, y: inner.minY, width: segW, height: inner.height)
            let segPath = NSBezierPath(roundedRect: segRect, xRadius: 2, yRadius: 2)
            if i < filledCount {
                fillColor.setFill()
                segPath.fill()
                // Subtle top highlight for tactile retro-CRT feel
                let hi = NSRect(x: segRect.minX + 1, y: segRect.maxY - 2.2, width: max(0, segRect.width - 2), height: 1.2)
                NSColor.white.withAlphaComponent(0.28).setFill()
                NSBezierPath(roundedRect: hi, xRadius: 0.6, yRadius: 0.6).fill()
            } else {
                Theme.segmentEmpty.setFill()
                segPath.fill()
            }
        }
    }
}

// MARK: - Tactile Pill Button (hover + press + busy state, zero idle timers)

final class PillButton: NSView {
    private let stack = NSStackView()
    private let label = NSTextField(labelWithString: "")
    private let iconView = NSImageView()
    private var normalBg: NSColor
    private var hoverBg: NSColor
    private var pressedBg: NSColor
    private var borderColor: NSColor
    private let fontSize: CGFloat
    private let weight: NSFont.Weight
    private let onClick: (PillButton) -> Void

    private var isHovered = false
    private var isPressed = false
    private var trackingArea: NSTrackingArea?
    private var accessibilityTitle: String

    var isEnabled: Bool = true {
        didSet {
            if !isEnabled {
                isPressed = false
                isHovered = false
            }
            applyVisualState()
            window?.invalidateCursorRects(for: self)
        }
    }

    init(
        title: String,
        symbol: String? = nil,
        accessibilityLabel: String? = nil,
        textColor: NSColor = Theme.textPrimary,
        fontSize: CGFloat = 11,
        weight: NSFont.Weight = .medium,
        background: NSColor = Theme.pillBg,
        hoverBackground: NSColor = Theme.pillHover,
        pressedBackground: NSColor? = nil,
        borderColor: NSColor = Theme.hairline,
        cornerRadius: CGFloat = 6,
        horizontalPadding: CGFloat = 8,
        verticalPadding: CGFloat = 3.5,
        onClick: @escaping (PillButton) -> Void
    ) {
        self.normalBg = background
        self.hoverBg = hoverBackground
        self.pressedBg = pressedBackground ?? (background == .clear ? Theme.pillBg : Theme.pillPressed)
        self.borderColor = borderColor
        self.fontSize = fontSize
        self.weight = weight
        self.onClick = onClick
        self.accessibilityTitle = accessibilityLabel ?? (title.isEmpty ? (symbol ?? "Button") : title)
        super.init(frame: .zero)

        wantsLayer = true
        layer?.cornerRadius = cornerRadius

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false

        if let symbol, let img = NSImage(systemSymbolName: symbol, accessibilityDescription: accessibilityTitle) {
            iconView.image = img
            iconView.contentTintColor = textColor
            iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: fontSize, weight: weight)
            stack.addArrangedSubview(iconView)
        }

        if !title.isEmpty {
            label.stringValue = title
            label.font = NSFont.systemFont(ofSize: fontSize, weight: weight)
            label.textColor = textColor
            label.lineBreakMode = .byTruncatingTail
            stack.addArrangedSubview(label)
        }

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontalPadding),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -horizontalPadding),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: verticalPadding),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -verticalPadding),
        ])

        applyVisualState()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Immediately transitions the button to a disabled working state on click.
    func setBusy(title: String, symbol: String? = nil) {
        if let symbol, let img = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            iconView.image = img
            iconView.contentTintColor = Theme.amberBright
            iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: fontSize, weight: weight)
            if iconView.superview == nil {
                stack.insertArrangedSubview(iconView, at: 0)
            }
        }
        if !title.isEmpty {
            label.stringValue = title
            label.font = NSFont.systemFont(ofSize: fontSize, weight: weight)
            label.textColor = Theme.amberBright
            if label.superview == nil {
                stack.addArrangedSubview(label)
            }
        }
        normalBg = Theme.amberFill
        hoverBg = Theme.amberFill
        pressedBg = Theme.amberFill
        borderColor = Theme.amberBorder
        accessibilityTitle = title
        isEnabled = false
        needsLayout = true
    }

    // Route all clicks within button bounds directly to PillButton so child NSTextField/NSImageView
    // controls never intercept or swallow mouseDown/mouseUp events.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01 else { return nil }
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func resetCursorRects() {
        if isEnabled {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let ta = trackingArea { removeTrackingArea(ta) }
        let ta = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(ta)
        trackingArea = ta
    }

    override func mouseEntered(with event: NSEvent) {
        guard isEnabled else { return }
        isHovered = true
        applyVisualState()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyVisualState()
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
        applyVisualState()
    }

    override func mouseDragged(with event: NSEvent) {
        guard isEnabled else { return }
        let loc = convert(event.locationInWindow, from: nil)
        let inside = bounds.contains(loc)
        if isPressed != inside {
            isPressed = inside
            applyVisualState()
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard isEnabled else { return }
        let loc = convert(event.locationInWindow, from: nil)
        let inside = bounds.contains(loc)
        let shouldFire = isPressed && inside
        isPressed = false
        isHovered = inside
        applyVisualState()
        if shouldFire {
            onClick(self)
        }
    }

    private func applyVisualState() {
        let bg: NSColor
        let border: NSColor
        if !isEnabled {
            bg = normalBg
            border = borderColor
            alphaValue = 0.85
        } else if isPressed {
            bg = pressedBg
            border = borderColor.alphaComponent > 0 ? Theme.amberBorder : Theme.hairlineStrong
            alphaValue = 0.92
        } else if isHovered {
            bg = hoverBg
            border = borderColor.alphaComponent > 0 ? Theme.hairlineStrong : .clear
            alphaValue = 1.0
        } else {
            bg = normalBg
            border = borderColor
            alphaValue = 1.0
        }
        layer?.backgroundColor = bg.cgColor
        layer?.borderWidth = border.alphaComponent > 0 ? 1 : 0
        layer?.borderColor = border.cgColor
    }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { accessibilityTitle }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        onClick(self)
        return true
    }
}

// MARK: - Static Mini CPU Bar

final class MiniBarView: NSView {
    private let fraction: CGFloat
    private let color: NSColor

    init(cpuPercent: Double) {
        self.fraction = CGFloat(min(1.0, max(0.04, cpuPercent / 100.0)))
        if cpuPercent >= 35 { self.color = Theme.coral }
        else if cpuPercent >= 15 { self.color = Theme.amber }
        else { self.color = Theme.emerald }
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 44),
            heightAnchor.constraint(equalToConstant: 4),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        Theme.segmentEmpty.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 2, yRadius: 2).fill()
        let fill = NSRect(x: 0, y: 0, width: bounds.width * fraction, height: bounds.height)
        color.setFill()
        NSBezierPath(roundedRect: fill, xRadius: 2, yRadius: 2).fill()
    }
}

// MARK: - Flipped Clip Helper

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - PopoverViewController

@MainActor
final class PopoverViewController: NSViewController {
    static let width: CGFloat = 352
    private static let maxScrollHeight: CGFloat = 380

    weak var delegate: PopoverActionDelegate?
    private var report: AnalysisReport
    private var settings: AppSettings
    private var updatesAvailable: Bool
    private var feedback: ActionFeedback?

    private let rootStack = NSStackView()
    private weak var activeScrollView: NSScrollView?
    private weak var feedbackSlot: NSStackView?
    private var lastScrollContentHeight: CGFloat = 0
    private var hasRenderedOnce = false

    init(
        report: AnalysisReport,
        settings: AppSettings,
        updatesAvailable: Bool,
        feedback: ActionFeedback?,
        delegate: PopoverActionDelegate
    ) {
        self.report = report
        self.settings = settings
        self.updatesAvailable = updatesAvailable
        self.feedback = feedback
        self.delegate = delegate
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: Self.width, height: 300))
        root.wantsLayer = true
        root.layer?.backgroundColor = Theme.bg.cgColor
        root.appearance = NSAppearance(named: .darkAqua)
        self.view = root

        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 0
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(rootStack)

        NSLayoutConstraint.activate([
            rootStack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            rootStack.topAnchor.constraint(equalTo: root.topAnchor),
            rootStack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            root.widthAnchor.constraint(equalToConstant: Self.width),
        ])

        render()
    }

    func update(report: AnalysisReport, settings: AppSettings, feedback: ActionFeedback?) {
        self.report = report
        self.settings = settings
        self.feedback = feedback
        if isViewLoaded {
            render()
        }
    }

    /// Updates just the pinned action feedback bar without tearing down the scroll view or
    /// interrupting in-place button states (such as "Cleaning…" / "Quitting…").
    func updateFeedbackOnly(_ feedback: ActionFeedback?) {
        self.feedback = feedback
        guard isViewLoaded, let slot = feedbackSlot else { return }
        populateFeedbackSlot(slot)
        slot.invalidateIntrinsicContentSize()
        view.layoutSubtreeIfNeeded()
        let feedbackHeight = feedback == nil ? 0 : slot.fittingSize.height
        preferredContentSize = NSSize(width: Self.width, height: lastScrollContentHeight + feedbackHeight + 1 + 42)
    }

    private func render() {
        let savedScrollY = activeScrollView?.contentView.bounds.origin.y ?? 0

        for v in rootStack.arrangedSubviews {
            rootStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }

        // Scrollable body
        let body = FlippedView()
        body.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false
        body.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            stack.topAnchor.constraint(equalTo: body.topAnchor),
            stack.bottomAnchor.constraint(equalTo: body.bottomAnchor),
            body.widthAnchor.constraint(equalToConstant: Self.width),
        ])

        // 1. Hero battery card
        let hero = buildHeroCard()
        stack.addArrangedSubview(hero)
        pinFullWidth(hero, in: stack, inset: 28)

        // 2. Primary CTA: Save Battery Now
        if report.canQuickSaveBattery {
            let cta = buildSaveBatteryCTA()
            stack.addArrangedSubview(cta)
            pinFullWidth(cta, in: stack, inset: 28)
        }

        // 3. Compact nudges (brightness / duplicate runtimes)
        if report.battery.source == .battery && report.isHighBrightness, let br = report.brightness {
            let nits = br.nits.map { " · \($0) nits" } ?? ""
            let banner = buildBanner(
                symbol: "sun.max.fill",
                tint: Theme.amber,
                text: "High brightness (\(br.percent)%\(nits))",
                buttonTitle: "Displays"
            ) { [weak self] _ in
                self?.delegate?.popoverDidRequestOpenDisplaysSettings()
            }
            stack.addArrangedSubview(banner)
            pinFullWidth(banner, in: stack, inset: 28)
        }

        if let dup = report.duplicateRuntimes {
            let card = buildDuplicateRuntimesCard(dup)
            stack.addArrangedSubview(card)
            pinFullWidth(card, in: stack, inset: 28)
        }

        // 4. Preventing sleep
        if !report.sleepAssertions.isEmpty {
            addSection(to: stack, title: "PREVENTING SLEEP", badge: "\(report.sleepAssertions.count)")
            let card = makeCardContainer()
            for (idx, a) in report.sleepAssertions.enumerated() {
                if idx > 0 { addDivider(to: card) }
                let row = buildAssertionRow(a)
                card.addArrangedSubview(row)
                pinFullWidth(row, in: card)
            }
            stack.addArrangedSubview(card)
            pinFullWidth(card, in: stack, inset: 28)
        }

        // 5. Watchlist heavy apps
        if !report.watchlistMatches.isEmpty {
            addSection(to: stack, title: "WATCHLIST APPS", badge: "\(report.watchlistMatches.count)")
            let card = makeCardContainer()
            for (idx, m) in report.watchlistMatches.enumerated() {
                if idx > 0 { addDivider(to: card) }
                let row = buildWatchlistRow(m)
                card.addArrangedSubview(row)
                pinFullWidth(row, in: card)
            }
            stack.addArrangedSubview(card)
            pinFullWidth(card, in: stack, inset: 28)
        }

        // 6. Sustained high CPU
        if !report.heavyAlerts.isEmpty {
            addSection(to: stack, title: "SUSTAINED HIGH CPU", badge: "\(report.heavyAlerts.count)")
            let card = makeCardContainer()
            for (idx, alert) in report.heavyAlerts.enumerated() {
                if idx > 0 { addDivider(to: card) }
                let row = buildProcessRow(alert.sample, showQuit: alert.sample.appName != nil)
                card.addArrangedSubview(row)
                pinFullWidth(row, in: card)
            }
            stack.addArrangedSubview(card)
            pinFullWidth(card, in: stack, inset: 28)
        }

        // 7. Stale helpers
        if !report.staleProcesses.isEmpty {
            let mem = String(format: "%.0f MB", report.totalStaleMemoryMB)
            let headerRow = NSStackView()
            headerRow.orientation = .horizontal
            headerRow.alignment = .centerY
            headerRow.addArrangedSubview(makeSectionLabel("STALE HELPERS  •  \(report.staleProcesses.count) (\(mem))"))
            headerRow.addArrangedSubview(makeSpacer())
            let cleanBtn = PillButton(
                title: "Clean All",
                symbol: "trash",
                textColor: Theme.amberBright,
                fontSize: 10.5,
                background: Theme.amberFill,
                hoverBackground: Theme.amberFillHover,
                pressedBackground: Theme.amberFillPressed,
                borderColor: Theme.amberBorder,
                horizontalPadding: 7,
                verticalPadding: 2.5
            ) { [weak self] btn in
                guard let self else { return }
                btn.setBusy(title: "Cleaning…", symbol: "hourglass")
                self.delegate?.popoverDidRequestCleanStale(self.report.staleProcesses)
            }
            headerRow.addArrangedSubview(cleanBtn)
            stack.addArrangedSubview(headerRow)
            pinFullWidth(headerRow, in: stack, inset: 28)

            let card = makeCardContainer()
            for (idx, group) in report.staleGroups.enumerated() {
                if idx > 0 { addDivider(to: card) }
                let oldest = group.items.first.map { Formatting.age(seconds: $0.ageSeconds) } ?? ""
                let row = buildStaleGroupRow(
                    title: "\(group.items.count)× \(group.reason.label)",
                    subtitle: "oldest \(oldest)",
                    items: group.items
                )
                card.addArrangedSubview(row)
                pinFullWidth(row, in: card)
            }
            stack.addArrangedSubview(card)
            pinFullWidth(card, in: stack, inset: 28)
        }

        // 8. All-clear calm card
        if report.totalAlertCount == 0 && report.battery.source == .battery {
            let calm = buildAllClearCard()
            stack.addArrangedSubview(calm)
            pinFullWidth(calm, in: stack, inset: 28)
        }

        // 9. Top CPU snapshot (compact)
        if !report.topProcesses.isEmpty {
            addSection(to: stack, title: "TOP CPU", badge: nil)
            let card = makeCardContainer()
            let visible = Array(report.topProcesses.prefix(5))
            for (idx, s) in visible.enumerated() {
                if idx > 0 { addDivider(to: card) }
                let row = buildProcessRow(s, showQuit: false)
                card.addArrangedSubview(row)
                pinFullWidth(row, in: card)
            }
            stack.addArrangedSubview(card)
            pinFullWidth(card, in: stack, inset: 28)
        }

        // Compute natural height
        body.layoutSubtreeIfNeeded()
        let contentHeight = body.fittingSize.height
        let clampedHeight = min(contentHeight, Self.maxScrollHeight + 140)
        lastScrollContentHeight = clampedHeight

        let sv = NSScrollView()
        sv.drawsBackground = false
        sv.hasVerticalScroller = contentHeight > clampedHeight
        sv.autohidesScrollers = true
        sv.borderType = .noBorder
        sv.documentView = body
        sv.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(sv)
        activeScrollView = sv

        // Pinned action feedback slot (always visible right above the footer)
        let slot = NSStackView()
        slot.orientation = .vertical
        slot.alignment = .leading
        slot.spacing = 0
        slot.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(slot)
        feedbackSlot = slot
        populateFeedbackSlot(slot)

        let footerDivider = makeDivider()
        rootStack.addArrangedSubview(footerDivider)

        let footer = buildFooterBar()
        rootStack.addArrangedSubview(footer)

        NSLayoutConstraint.activate([
            sv.widthAnchor.constraint(equalToConstant: Self.width),
            sv.heightAnchor.constraint(equalToConstant: clampedHeight),
            slot.widthAnchor.constraint(equalToConstant: Self.width),
            footerDivider.widthAnchor.constraint(equalToConstant: Self.width),
            footer.widthAnchor.constraint(equalToConstant: Self.width),
        ])

        // Preserve scroll offset across live updates; start at top on initial open.
        if let doc = sv.documentView {
            let maxY = max(0, contentHeight - clampedHeight)
            let targetY = hasRenderedOnce ? min(savedScrollY, maxY) : 0
            doc.scroll(NSPoint(x: 0, y: targetY))
        }
        hasRenderedOnce = true

        slot.layoutSubtreeIfNeeded()
        let feedbackHeight = feedback == nil ? 0 : slot.fittingSize.height
        let totalHeight = clampedHeight + feedbackHeight + 1 + 42
        preferredContentSize = NSSize(width: Self.width, height: totalHeight)
    }

    private func populateFeedbackSlot(_ slot: NSStackView) {
        for v in slot.arrangedSubviews {
            slot.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        guard let fb = feedback else { return }

        let topLine = NSView()
        topLine.wantsLayer = true
        topLine.translatesAutoresizingMaskIntoConstraints = false
        topLine.heightAnchor.constraint(equalToConstant: 1).isActive = true

        let tint: NSColor
        let bg: NSColor
        let border: NSColor
        let symbol: String
        switch fb.kind {
        case .working:
            tint = Theme.amberBright
            bg = Theme.amberFill
            border = Theme.amberBorder
            symbol = "arrow.triangle.2.circlepath"
        case .success:
            tint = Theme.emerald
            bg = Theme.emeraldFill
            border = Theme.emeraldBorder
            symbol = "checkmark.circle.fill"
        case .warning:
            tint = Theme.coral
            bg = Theme.coralFill
            border = Theme.coralBorder
            symbol = "exclamationmark.triangle.fill"
        }

        topLine.layer?.backgroundColor = border.cgColor
        slot.addArrangedSubview(topLine)
        pinFullWidth(topLine, in: slot)

        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = bg.cgColor
        container.translatesAutoresizingMaskIntoConstraints = false

        let h = NSStackView()
        h.orientation = .horizontal
        h.alignment = .centerY
        h.spacing = 7
        h.edgeInsets = NSEdgeInsets(top: 7, left: 12, bottom: 7, right: 8)
        h.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(h)
        NSLayoutConstraint.activate([
            h.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            h.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            h.topAnchor.constraint(equalTo: container.topAnchor),
            h.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            let iv = NSImageView(image: img)
            iv.contentTintColor = tint
            iv.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
            iv.setContentHuggingPriority(.required, for: .horizontal)
            h.addArrangedSubview(iv)
        }

        let lbl = NSTextField(wrappingLabelWithString: fb.message)
        lbl.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        lbl.textColor = tint
        lbl.maximumNumberOfLines = 2
        lbl.preferredMaxLayoutWidth = Self.width - (fb.kind == .working ? 46 : 70)
        lbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        h.addArrangedSubview(lbl)

        h.addArrangedSubview(makeSpacer())

        if fb.kind != .working {
            let closeBtn = PillButton(
                title: "",
                symbol: "xmark",
                accessibilityLabel: "Dismiss",
                textColor: tint,
                fontSize: 9.5,
                weight: .semibold,
                background: .clear,
                hoverBackground: Theme.cardHover,
                borderColor: .clear,
                cornerRadius: 4,
                horizontalPadding: 5,
                verticalPadding: 4
            ) { [weak self] _ in
                self?.delegate?.popoverDidDismissFeedback()
            }
            h.addArrangedSubview(closeBtn)
        }

        slot.addArrangedSubview(container)
        pinFullWidth(container, in: slot)
    }

    // MARK: - Section Builders

    private func buildHeroCard() -> NSView {
        let b = report.battery
        let card = NSView()
        card.wantsLayer = true
        card.layer?.backgroundColor = Theme.heroBg.cgColor
        card.layer?.cornerRadius = 12
        card.layer?.borderWidth = 1
        card.layer?.borderColor = Theme.hairlineStrong.cgColor
        card.translatesAutoresizingMaskIntoConstraints = false

        let v = NSStackView()
        v.orientation = .vertical
        v.alignment = .leading
        v.spacing = 10
        v.edgeInsets = NSEdgeInsets(top: 13, left: 14, bottom: 13, right: 14)
        v.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            v.topAnchor.constraint(equalTo: card.topAnchor),
            v.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])

        // Top row: Charge % on left, Watts + Remaining on right
        let top = NSStackView()
        top.orientation = .horizontal
        top.alignment = .bottom
        top.spacing = 8

        let left = NSStackView()
        left.orientation = .vertical
        left.alignment = .leading
        left.spacing = 1

        let stateText: String
        if b.source == .ac {
            stateText = b.isCharging ? "CHARGING" : "AC POWER"
        } else {
            stateText = "ON BATTERY"
        }
        let stateLabel = NSTextField(labelWithString: stateText)
        stateLabel.font = NSFont.systemFont(ofSize: 9.5, weight: .semibold)
        stateLabel.textColor = b.isCharging ? Theme.emerald : Theme.amber
        left.addArrangedSubview(stateLabel)

        let pctLabel = NSTextField(labelWithString: "\(b.chargePercent)%")
        pctLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 34, weight: .bold)
        pctLabel.textColor = Theme.textPrimary
        left.addArrangedSubview(pctLabel)

        let right = NSStackView()
        right.orientation = .vertical
        right.alignment = .trailing
        right.spacing = 2

        let wattsStr = b.displayWatts.map { Formatting.watts($0) } ?? "— W"
        let wattsLabel = NSTextField(labelWithString: wattsStr)
        wattsLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 20, weight: .semibold)
        wattsLabel.textColor = Theme.wattsColor(b.displayWatts, isCharging: b.isCharging)
        right.addArrangedSubview(wattsLabel)

        let subStr: String
        if b.source == .ac {
            subStr = b.isCharging ? "\(b.formattedTimeRemaining) to full" : "Sleeping · 0.0% CPU"
        } else {
            subStr = "\(b.formattedTimeRemaining) remaining"
        }
        let subLabel = NSTextField(labelWithString: subStr)
        subLabel.font = NSFont.systemFont(ofSize: 11)
        subLabel.textColor = Theme.textSecondary
        right.addArrangedSubview(subLabel)

        top.addArrangedSubview(left)
        top.addArrangedSubview(makeSpacer())
        top.addArrangedSubview(right)
        v.addArrangedSubview(top)
        pinFullWidth(top, in: v, inset: 28)

        // Segmented battery bar
        let bar = SegmentedBatteryView()
        bar.percent = b.chargePercent
        bar.fillColor = Theme.chargeColor(percent: b.chargePercent, isCharging: b.isCharging)
        bar.translatesAutoresizingMaskIntoConstraints = false
        v.addArrangedSubview(bar)
        pinFullWidth(bar, in: v, inset: 28)

        // Metadata pills
        let pills = NSStackView()
        pills.orientation = .horizontal
        pills.alignment = .centerY
        pills.spacing = 6

        if b.isLowPowerMode {
            pills.addArrangedSubview(makeStaticPill("Low Power", symbol: "leaf.fill", color: Theme.emerald, bg: Theme.emeraldFill, border: Theme.emeraldBorder))
        } else if b.source == .battery {
            pills.addArrangedSubview(PillButton(
                title: "Low Power: Off",
                symbol: "leaf",
                textColor: Theme.amberBright,
                fontSize: 10.5,
                background: Theme.amberFill,
                hoverBackground: Theme.amberFillHover,
                pressedBackground: Theme.amberFillPressed,
                borderColor: Theme.amberBorder,
                cornerRadius: 10,
                horizontalPadding: 7,
                verticalPadding: 2.5
            ) { [weak self] _ in
                self?.delegate?.popoverDidRequestOpenBatterySettings()
            })
        } else {
            pills.addArrangedSubview(makeStaticPill("Idle on AC", symbol: "zzz", color: Theme.textSecondary, bg: Theme.pillBg, border: Theme.hairline))
        }

        if let cycles = b.cycleCount, let health = b.maxCapacityPercent {
            pills.addArrangedSubview(makeStaticPill("\(cycles) cycles · \(health)%", symbol: nil, color: Theme.textSecondary, bg: Theme.pillBg, border: Theme.hairline))
        } else if let cycles = b.cycleCount {
            pills.addArrangedSubview(makeStaticPill("\(cycles) cycles", symbol: nil, color: Theme.textSecondary, bg: Theme.pillBg, border: Theme.hairline))
        }

        if report.isThermalElevated {
            pills.addArrangedSubview(makeStaticPill(report.thermalLevel.rawValue, symbol: "thermometer.high", color: Theme.coral, bg: Theme.coralFill, border: Theme.coralBorder))
        }

        v.addArrangedSubview(pills)
        return card
    }

    private func buildSaveBatteryCTA() -> NSView {
        var parts: [String] = []
        if !report.watchlistMatches.isEmpty { parts.append("quit \(report.watchlistMatches.count)") }
        if !report.staleProcesses.isEmpty { parts.append("clean \(report.staleProcesses.count)") }

        let cta = PillButton(
            title: "Save Battery Now   (\(parts.joined(separator: " · ")))",
            symbol: "bolt.shield.fill",
            textColor: Theme.amberBright,
            fontSize: 12,
            weight: .semibold,
            background: Theme.amberFill,
            hoverBackground: Theme.amberFillHover,
            pressedBackground: Theme.amberFillPressed,
            borderColor: Theme.amberBorder,
            cornerRadius: 9,
            horizontalPadding: 12,
            verticalPadding: 8
        ) { [weak self] btn in
            guard let self else { return }
            btn.setBusy(title: "Saving battery…", symbol: "hourglass")
            self.delegate?.popoverDidRequestSaveBattery(self.report)
        }
        cta.translatesAutoresizingMaskIntoConstraints = false
        return cta
    }

    private func buildBanner(symbol: String, tint: NSColor, text: String, buttonTitle: String, onClick: @escaping (PillButton) -> Void) -> NSView {
        let card = NSView()
        card.wantsLayer = true
        card.layer?.backgroundColor = Theme.cardBg.cgColor
        card.layer?.cornerRadius = 9
        card.layer?.borderWidth = 1
        card.layer?.borderColor = Theme.hairline.cgColor
        card.translatesAutoresizingMaskIntoConstraints = false

        let h = NSStackView()
        h.orientation = .horizontal
        h.alignment = .centerY
        h.spacing = 7
        h.edgeInsets = NSEdgeInsets(top: 7, left: 10, bottom: 7, right: 8)
        h.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(h)
        NSLayoutConstraint.activate([
            h.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            h.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            h.topAnchor.constraint(equalTo: card.topAnchor),
            h.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])

        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            let iv = NSImageView(image: img)
            iv.contentTintColor = tint
            iv.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
            h.addArrangedSubview(iv)
        }

        let lbl = NSTextField(labelWithString: text)
        lbl.font = NSFont.systemFont(ofSize: 11.5)
        lbl.textColor = Theme.textPrimary
        lbl.lineBreakMode = .byTruncatingTail
        h.addArrangedSubview(lbl)
        h.addArrangedSubview(makeSpacer())

        h.addArrangedSubview(PillButton(title: buttonTitle, fontSize: 10.5, onClick: onClick))
        return card
    }

    private func buildDuplicateRuntimesCard(_ dup: DuplicateRuntimeWarning) -> NSView {
        let card = NSView()
        card.wantsLayer = true
        card.layer?.backgroundColor = Theme.coralFill.cgColor
        card.layer?.cornerRadius = 9
        card.layer?.borderWidth = 1
        card.layer?.borderColor = Theme.coralBorder.cgColor
        card.translatesAutoresizingMaskIntoConstraints = false

        let v = NSStackView()
        v.orientation = .vertical
        v.alignment = .leading
        v.spacing = 6
        v.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        v.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            v.topAnchor.constraint(equalTo: card.topAnchor),
            v.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])

        let lbl = NSTextField(labelWithString: "Duplicate runtimes: \(dup.summary)")
        lbl.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        lbl.textColor = Theme.coral
        v.addArrangedSubview(lbl)

        let btns = NSStackView()
        btns.orientation = .horizontal
        btns.spacing = 6
        for rt in dup.runtimes {
            btns.addArrangedSubview(PillButton(
                title: "Quit \(rt.appName)",
                textColor: Theme.textPrimary,
                fontSize: 10.5,
                background: Theme.cardBg,
                hoverBackground: Theme.cardHover,
                borderColor: Theme.coralBorder
            ) { [weak self] btn in
                btn.setBusy(title: "Quitting…")
                self?.delegate?.popoverDidRequestQuitApp(name: rt.appName, pid: rt.representativePID)
            })
        }
        btns.addArrangedSubview(PillButton(title: "Snooze", fontSize: 10.5, background: .clear, hoverBackground: Theme.cardHover, borderColor: .clear) { [weak self] btn in
            btn.setBusy(title: "Snoozed")
            self?.delegate?.popoverDidRequestSnooze(name: "duplicate-runtimes")
        })
        v.addArrangedSubview(btns)
        return card
    }

    private func buildAssertionRow(_ a: SleepAssertion) -> NSView {
        let h = NSStackView()
        h.orientation = .horizontal
        h.alignment = .centerY
        h.spacing = 8
        h.edgeInsets = NSEdgeInsets(top: 7, left: 10, bottom: 7, right: 8)

        if let img = NSImage(systemSymbolName: "moon.zzz.fill", accessibilityDescription: nil) {
            let iv = NSImageView(image: img)
            iv.contentTintColor = Theme.amber
            iv.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            h.addArrangedSubview(iv)
        }

        let textCol = NSStackView()
        textCol.orientation = .vertical
        textCol.alignment = .leading
        textCol.spacing = 1

        let name = NSTextField(labelWithString: a.processName)
        name.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        name.textColor = Theme.textPrimary
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textCol.addArrangedSubview(name)

        let reason = NSTextField(labelWithString: a.reason)
        reason.font = NSFont.systemFont(ofSize: 10)
        reason.textColor = Theme.textSecondary
        reason.lineBreakMode = .byTruncatingTail
        reason.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textCol.addArrangedSubview(reason)

        h.addArrangedSubview(textCol)
        h.addArrangedSubview(makeSpacer())

        if ProcessActions.isSystemProtected(pid: a.pid) {
            h.addArrangedSubview(PillButton(title: "Snooze", fontSize: 10.5) { [weak self] btn in
                btn.setBusy(title: "Snoozed")
                self?.delegate?.popoverDidRequestSnooze(name: a.processName)
            })
        } else {
            h.addArrangedSubview(PillButton(title: "Quit", fontSize: 10.5) { [weak self] btn in
                btn.setBusy(title: "Quitting…")
                self?.delegate?.popoverDidRequestQuitApp(name: a.processName, pid: a.pid)
            })
        }
        h.addArrangedSubview(makeOverflowButton { [weak self] v in
            self?.delegate?.popoverDidRequestShowAssertionMenu(assertion: a, from: v)
        })
        return h
    }

    private func buildWatchlistRow(_ m: WatchlistMatch) -> NSView {
        let h = NSStackView()
        h.orientation = .horizontal
        h.alignment = .centerY
        h.spacing = 8
        h.edgeInsets = NSEdgeInsets(top: 7, left: 10, bottom: 7, right: 8)

        h.addArrangedSubview(appIconView(for: m.appName, size: 20))

        let col = NSStackView()
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = 1
        let name = NSTextField(labelWithString: m.appName)
        name.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        name.textColor = Theme.textPrimary
        col.addArrangedSubview(name)

        let meta = NSTextField(labelWithString: "\(Formatting.cpu(m.totalCPUPercent))  ·  \(Formatting.memory(bytes: m.totalResidentBytes))")
        meta.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        meta.textColor = Theme.textSecondary
        col.addArrangedSubview(meta)

        h.addArrangedSubview(col)
        h.addArrangedSubview(makeSpacer())

        h.addArrangedSubview(PillButton(title: "Quit", fontSize: 10.5) { [weak self] btn in
            btn.setBusy(title: "Quitting…")
            self?.delegate?.popoverDidRequestQuitApp(name: m.appName, pid: m.representativePID)
        })
        h.addArrangedSubview(makeOverflowButton { [weak self] v in
            self?.delegate?.popoverDidRequestShowWatchlistMenu(match: m, from: v)
        })
        return h
    }

    private func buildProcessRow(_ s: ProcessSample, showQuit: Bool) -> NSView {
        let h = NSStackView()
        h.orientation = .horizontal
        h.alignment = .centerY
        h.spacing = 8
        h.edgeInsets = NSEdgeInsets(top: 6.5, left: 10, bottom: 6.5, right: 8)

        h.addArrangedSubview(appIconView(for: s.appName ?? s.name, size: showQuit ? 20 : 16))

        let col = NSStackView()
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = 1
        let name = NSTextField(labelWithString: s.displayName)
        name.font = NSFont.systemFont(ofSize: showQuit ? 12 : 11.5, weight: .medium)
        name.textColor = Theme.textPrimary
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        col.addArrangedSubview(name)

        if showQuit {
            let meta = NSTextField(labelWithString: "\(Formatting.cpu(s.cpuPercent))  ·  \(Formatting.memory(bytes: s.residentBytes))")
            meta.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
            meta.textColor = Theme.textSecondary
            col.addArrangedSubview(meta)
        }
        h.addArrangedSubview(col)
        h.addArrangedSubview(makeSpacer())

        h.addArrangedSubview(MiniBarView(cpuPercent: s.cpuPercent))

        if !showQuit {
            let cpu = NSTextField(labelWithString: Formatting.cpu(s.cpuPercent))
            cpu.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            cpu.textColor = Theme.textSecondary
            cpu.alignment = .right
            cpu.translatesAutoresizingMaskIntoConstraints = false
            cpu.widthAnchor.constraint(equalToConstant: 42).isActive = true
            h.addArrangedSubview(cpu)
        } else if let appName = s.appName {
            h.addArrangedSubview(PillButton(title: "Quit", fontSize: 10.5) { [weak self] btn in
                btn.setBusy(title: "Quitting…")
                self?.delegate?.popoverDidRequestQuitApp(name: appName, pid: s.pid)
            })
        }

        h.addArrangedSubview(makeOverflowButton { [weak self] v in
            self?.delegate?.popoverDidRequestShowProcessMenu(sample: s, from: v)
        })
        return h
    }

    private func buildStaleGroupRow(title: String, subtitle: String, items: [StaleProcess]) -> NSView {
        let h = NSStackView()
        h.orientation = .horizontal
        h.alignment = .centerY
        h.spacing = 8
        h.edgeInsets = NSEdgeInsets(top: 6.5, left: 10, bottom: 6.5, right: 8)

        let col = NSStackView()
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = 1
        let t = NSTextField(labelWithString: title)
        t.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        t.textColor = Theme.textPrimary
        t.lineBreakMode = .byTruncatingTail
        t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        col.addArrangedSubview(t)

        let sub = NSTextField(labelWithString: subtitle)
        sub.font = NSFont.systemFont(ofSize: 10)
        sub.textColor = Theme.textSecondary
        col.addArrangedSubview(sub)

        h.addArrangedSubview(col)
        h.addArrangedSubview(makeSpacer())

        h.addArrangedSubview(PillButton(title: "Clean", fontSize: 10.5) { [weak self] btn in
            btn.setBusy(title: "Cleaning…", symbol: "hourglass")
            self?.delegate?.popoverDidRequestCleanStale(items)
        })
        return h
    }

    private func buildAllClearCard() -> NSView {
        let card = NSView()
        card.wantsLayer = true
        card.layer?.backgroundColor = Theme.emeraldFill.cgColor
        card.layer?.cornerRadius = 9
        card.layer?.borderWidth = 1
        card.layer?.borderColor = Theme.emeraldBorder.cgColor
        card.translatesAutoresizingMaskIntoConstraints = false

        let h = NSStackView()
        h.orientation = .horizontal
        h.alignment = .centerY
        h.spacing = 8
        h.edgeInsets = NSEdgeInsets(top: 9, left: 12, bottom: 9, right: 12)
        h.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(h)
        NSLayoutConstraint.activate([
            h.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            h.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            h.topAnchor.constraint(equalTo: card.topAnchor),
            h.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])

        if let img = NSImage(systemSymbolName: "checkmark.seal.fill", accessibilityDescription: nil) {
            let iv = NSImageView(image: img)
            iv.contentTintColor = Theme.emerald
            iv.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
            h.addArrangedSubview(iv)
        }

        let lbl = NSTextField(labelWithString: "All clear — running lean (every \(settings.pollIntervalSeconds)s)")
        lbl.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        lbl.textColor = Theme.emerald
        h.addArrangedSubview(lbl)
        return card
    }

    private func buildFooterBar() -> NSView {
        let bar = NSView()
        bar.wantsLayer = true
        bar.layer?.backgroundColor = Theme.heroBg.cgColor
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.heightAnchor.constraint(equalToConstant: 42).isActive = true

        let h = NSStackView()
        h.orientation = .horizontal
        h.alignment = .centerY
        h.spacing = 4
        h.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
        h.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(h)
        NSLayoutConstraint.activate([
            h.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            h.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            h.topAnchor.constraint(equalTo: bar.topAnchor),
            h.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
        ])

        h.addArrangedSubview(makeFooterButton("Scan", symbol: "arrow.clockwise", accessibilityLabel: "Scan now") { [weak self] btn in
            btn.setBusy(title: "Scanning…", symbol: "arrow.clockwise")
            self?.delegate?.popoverDidRequestScan()
        })
        h.addArrangedSubview(makeFooterButton("Activity", symbol: "waveform.path.ecg", accessibilityLabel: "Open Activity Monitor") { [weak self] _ in
            self?.delegate?.popoverDidRequestOpenActivityMonitor()
        })
        h.addArrangedSubview(makeFooterButton("Updates", symbol: "arrow.down.circle", accessibilityLabel: "Check for Updates") { [weak self] _ in
            self?.delegate?.popoverDidRequestCheckForUpdates()
        })
        h.addArrangedSubview(makeSpacer())
        h.addArrangedSubview(makeFooterButton("", symbol: "gearshape", accessibilityLabel: "Settings") { [weak self] v in
            self?.delegate?.popoverDidRequestShowSettingsMenu(from: v)
        })
        h.addArrangedSubview(makeFooterButton("", symbol: "power", accessibilityLabel: "Quit LeanBattery") { [weak self] _ in
            self?.delegate?.popoverDidRequestQuitSelf()
        })
        return bar
    }

    // MARK: - Primitives

    private func makeFooterButton(_ title: String, symbol: String, accessibilityLabel: String, onClick: @escaping (PillButton) -> Void) -> PillButton {
        PillButton(
            title: title,
            symbol: symbol,
            accessibilityLabel: accessibilityLabel,
            textColor: Theme.textSecondary,
            fontSize: 11,
            weight: .medium,
            background: .clear,
            hoverBackground: Theme.cardHover,
            borderColor: .clear,
            cornerRadius: 6,
            horizontalPadding: title.isEmpty ? 6 : 7,
            verticalPadding: 5,
            onClick: onClick
        )
    }

    private func makeOverflowButton(onClick: @escaping (PillButton) -> Void) -> PillButton {
        PillButton(
            title: "",
            symbol: "ellipsis",
            accessibilityLabel: "More options",
            textColor: Theme.textSecondary,
            fontSize: 11,
            background: .clear,
            hoverBackground: Theme.cardHover,
            borderColor: .clear,
            cornerRadius: 5,
            horizontalPadding: 5,
            verticalPadding: 5,
            onClick: onClick
        )
    }

    private func makeStaticPill(_ title: String, symbol: String?, color: NSColor, bg: NSColor, border: NSColor) -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = bg.cgColor
        v.layer?.cornerRadius = 10
        v.layer?.borderWidth = 1
        v.layer?.borderColor = border.cgColor

        let h = NSStackView()
        h.orientation = .horizontal
        h.alignment = .centerY
        h.spacing = 4
        h.edgeInsets = NSEdgeInsets(top: 2.5, left: 7, bottom: 2.5, right: 7)
        h.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(h)
        NSLayoutConstraint.activate([
            h.leadingAnchor.constraint(equalTo: v.leadingAnchor),
            h.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            h.topAnchor.constraint(equalTo: v.topAnchor),
            h.bottomAnchor.constraint(equalTo: v.bottomAnchor),
        ])

        if let symbol, let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            let iv = NSImageView(image: img)
            iv.contentTintColor = color
            iv.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .semibold)
            h.addArrangedSubview(iv)
        }
        let lbl = NSTextField(labelWithString: title)
        lbl.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        lbl.textColor = color
        h.addArrangedSubview(lbl)
        return v
    }

    private func makeCardContainer() -> NSStackView {
        let card = NSStackView()
        card.orientation = .vertical
        card.alignment = .leading
        card.spacing = 0
        card.wantsLayer = true
        card.layer?.backgroundColor = Theme.cardBg.cgColor
        card.layer?.cornerRadius = 10
        card.layer?.borderWidth = 1
        card.layer?.borderColor = Theme.hairline.cgColor
        card.translatesAutoresizingMaskIntoConstraints = false
        return card
    }

    private func addSection(to stack: NSStackView, title: String, badge: String?) {
        let text = badge.map { "\(title)  •  \($0)" } ?? title
        stack.addArrangedSubview(makeSectionLabel(text))
    }

    private func makeSectionLabel(_ text: String) -> NSTextField {
        let lbl = NSTextField(labelWithString: text)
        lbl.font = NSFont.systemFont(ofSize: 9.5, weight: .semibold)
        lbl.textColor = Theme.textMuted
        return lbl
    }

    private func addDivider(to card: NSStackView) {
        let d = makeDivider()
        card.addArrangedSubview(d)
        pinFullWidth(d, in: card)
    }

    private func makeDivider() -> NSView {
        let d = NSView()
        d.wantsLayer = true
        d.layer?.backgroundColor = Theme.hairline.cgColor
        d.translatesAutoresizingMaskIntoConstraints = false
        d.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return d
    }

    private func makeSpacer() -> NSView {
        let s = NSView()
        s.setContentHuggingPriority(.defaultLow, for: .horizontal)
        s.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return s
    }

    private func pinFullWidth(_ child: NSView, in parent: NSView, inset: CGFloat = 0) {
        child.translatesAutoresizingMaskIntoConstraints = false
        child.widthAnchor.constraint(equalTo: parent.widthAnchor, constant: -inset).isActive = true
    }

    private func appIconView(for name: String, size: CGFloat) -> NSImageView {
        let iv = NSImageView()
        iv.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iv.widthAnchor.constraint(equalToConstant: size),
            iv.heightAnchor.constraint(equalToConstant: size),
        ])

        let candidates = [
            "/Applications/\(name).app",
            name == "Docker Desktop" ? "/Applications/Docker.app" : "",
            name == "VS Code" ? "/Applications/Visual Studio Code.app" : "",
            "/System/Applications/\(name).app",
            "\(NSHomeDirectory())/Applications/\(name).app",
        ]
        for path in candidates where !path.isEmpty && FileManager.default.fileExists(atPath: path) {
            iv.image = NSWorkspace.shared.icon(forFile: path)
            return iv
        }
        if let sym = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) {
            iv.image = sym
            iv.contentTintColor = Theme.textMuted
        }
        return iv
    }
}
