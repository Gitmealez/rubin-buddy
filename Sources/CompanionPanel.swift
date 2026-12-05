import AppKit

// MARK: - Companion panel (2.0)
//
// Opened from the menu bar head. Everything it shows comes from one PanelModel,
// so the controller only ever describes the moment and the panel draws it.

struct PanelModel {
    var status = "Keeping you company"
    var statusPhase: String? = nil
    /// The pose that matches the status, for the header.
    var pose: NSImage? = nil
    var version = ""
    var sessions: [AgentSession] = []
    var now = Date().timeIntervalSince1970
    /// Bundle ID to app name, for "Take me there".
    var hostNames: [String: String] = [:]
    var emptyHint = ""
    var thought = ""
    var thoughtKept = false
    var focusing = false
    var focusMinutesLeft = 0
    var breathing = false
    var quiet = false
    var canClearReady = false
    var notice = ""
}

/// One agent session: a status dot, the project, how long it's been in this
/// phase, its helpers, and the last hour as a thin coloured bar.
final class SessionRowView: NSView {
    var session: AgentSession? { didSet { needsDisplay = true } }
    var now: Double = 0 { didSet { needsDisplay = true } }
    var hostName: String? { didSet { goButton.isHidden = hostName == nil; goButton.toolTip = hostName.map { "Take me to \($0)" } } }
    let goButton = TileButton(.icon, title: "Take me there", symbol: "arrow.up.forward.app")

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 54) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(goButton)
        NSLayoutConstraint.activate([
            goButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            goButton.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            goButton.widthAnchor.constraint(equalToConstant: 28),
            goButton.heightAnchor.constraint(equalToConstant: 28),
        ])
        goButton.isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    static func label(for phase: String) -> String {
        switch phase {
        case "waiting": return "Needs you"
        case "working": return "Working"
        case "ready": return "Ready"
        case "unknown": return "Quiet a while"
        default: return "Connected"
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let session else { return }
        let phase = session.effectivePhase(at: now)
        let color = Palette.color(for: phase)
        let right = bounds.width - (goButton.isHidden ? 0 : 34)

        // The dot. Needs-you gets a soft halo, so it reads first.
        let dot = NSRect(x: 1, y: 7, width: 9, height: 9)
        if phase == "waiting" {
            color.withAlphaComponent(0.22).setFill()
            NSBezierPath(ovalIn: dot.insetBy(dx: -3, dy: -3)).fill()
        }
        color.setFill()
        NSBezierPath(ovalIn: dot).fill()

        // Right: "Needs you · 2m".
        let since = AgentSession.shortDuration(now - session.phaseSince)
        let state = "\(Self.label(for: phase)) · \(since)"
        let stateAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .medium), .foregroundColor: phase == "waiting" ? color : NSColor.secondaryLabelColor]
        let stateWidth = (state as NSString).size(withAttributes: stateAttrs).width
        (state as NSString).draw(at: NSPoint(x: right - stateWidth, y: 3), withAttributes: stateAttrs)

        // Project, truncated to leave room for the state.
        let projectAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor,
            .paragraphStyle: Self.truncating]
        (session.project as NSString).draw(
            in: NSRect(x: 18, y: 1, width: max(20, right - stateWidth - 26), height: 18), withAttributes: projectAttrs)

        // Under it: which agent, what it said, its helpers.
        var parts = [session.agentName]
        if phase == "waiting" { parts.append(session.detail) }
        let helpers = session.helperCount
        if helpers > 0 { parts.append(helpers == 1 ? "1 helper" : "\(helpers) helpers") }
        let detailAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: Self.truncating]
        (parts.joined(separator: " · ") as NSString).draw(
            in: NSRect(x: 18, y: 20, width: right - 18, height: 16), withAttributes: detailAttrs)

        // The last hour, oldest on the left. Gaps are time before we knew.
        let track = NSRect(x: 18, y: 41, width: right - 18, height: 5)
        NSColor.labelColor.withAlphaComponent(0.06).setFill()
        NSBezierPath(roundedRect: track, xRadius: 2.5, yRadius: 2.5).fill()
        let window = 3600.0
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: track, xRadius: 2.5, yRadius: 2.5).addClip()
        for run in session.segments(endingAt: now, window: window) where run.phase != "idle" {
            let x0 = track.minX + track.width * CGFloat((run.start - (now - window)) / window)
            let x1 = track.minX + track.width * CGFloat((run.end - (now - window)) / window)
            Palette.color(for: run.phase).withAlphaComponent(run.phase == "unknown" ? 0.35 : 0.9).setFill()
            NSRect(x: x0, y: track.minY, width: max(1.5, x1 - x0), height: track.height).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private static let truncating: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return style
    }()

    override func accessibilityLabel() -> String? {
        guard let session else { return nil }
        let phase = session.effectivePhase(at: now)
        return "\(session.project), \(session.agentName), \(Self.label(for: phase))"
            + (session.helperCount > 0 ? ", \(session.helperCount) helpers" : "")
    }
}

final class CompanionPanel: NSViewController {
    var onAction: ((String) -> Void)?
    /// The panel's height changed while open (sessions came or went).
    var onResize: (() -> Void)?
    var icon: NSImage?

    private let poseView = SpriteView(frame: .zero)
    private let statusLabel = NSTextField(labelWithString: "Keeping you company")
    private let versionPill = TileButton(.pill, title: "2.0")
    private let sessionsHeader = NSStackView()
    private let clearButton = TileButton(.link, title: "Clear ready")
    private let sessionsStack = NSStackView()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")
    private let thoughtLabel = NSTextField(wrappingLabelWithString: "")
    private let keepButton = TileButton(.icon, title: "Keep this thought", symbol: "bookmark")
    private let pictureButton = TileButton(.icon, title: "Copy picture to share", symbol: "photo.on.rectangle")
    private let focusTile = TileButton(.tile, title: "Sit with me", subtitle: "25 minutes", symbol: "sun.max")
    private let breathTile = TileButton(.tile, title: "Breathe", subtitle: "1 minute", symbol: "wind")
    private let quietTile = TileButton(.tile, title: "Quiet", subtitle: "1 hour", symbol: "moon")
    private let noticeLabel = NSTextField(wrappingLabelWithString: "")
    private var rows: [SessionRowView] = []
    private(set) var model = PanelModel()

    static let width: CGFloat = 360

    override func loadView() {
        let surface = NSVisualEffectView()
        surface.material = .popover
        surface.state = .active
        view = surface

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(stack)
        NSLayoutConstraint.activate([
            surface.widthAnchor.constraint(equalToConstant: Self.width),
            stack.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: surface.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -16),
        ])
        func add(_ child: NSView, after spacing: CGFloat? = nil) {
            stack.addArrangedSubview(child)
            child.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            if let spacing { stack.setCustomSpacing(spacing, after: child) }
        }
        func rule() -> NSBox { let box = NSBox(); box.boxType = .separator; return box }

        // Header: his pose for the moment, his name, what's going on.
        poseView.image = icon
        poseView.translatesAutoresizingMaskIntoConstraints = false
        let aspect = icon.map { $0.size.height / max(1, $0.size.width) } ?? (38.0 / 26.0)
        poseView.widthAnchor.constraint(equalToConstant: 39).isActive = true
        poseView.heightAnchor.constraint(equalToConstant: 39 * aspect).isActive = true
        let name = NSTextField(labelWithString: "Rick")
        name.font = NSFont(name: "Georgia", size: 25) ?? .systemFont(ofSize: 25)
        versionPill.translatesAutoresizingMaskIntoConstraints = false
        versionPill.tint = Palette.working
        let nameRow = NSStackView(views: [name, versionPill])
        nameRow.alignment = .centerY
        nameRow.spacing = 8
        statusLabel.font = .systemFont(ofSize: 13, weight: .medium)
        statusLabel.lineBreakMode = .byTruncatingTail
        let titles = NSStackView(views: [nameRow, statusLabel])
        titles.orientation = .vertical
        titles.alignment = .leading
        titles.spacing = 3
        let header = NSStackView(views: [poseView, titles])
        header.alignment = .centerY
        header.spacing = 14
        add(header)
        add(rule())

        // Sessions.
        sessionsHeader.orientation = .horizontal
        sessionsHeader.distribution = .fill
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        clearButton.onPress = { [weak self] in self?.onAction?("review") }
        for child in [sectionLabel("Sessions"), spacer, clearButton] { sessionsHeader.addArrangedSubview(child) }
        add(sessionsHeader, after: 8)
        sessionsStack.orientation = .vertical
        sessionsStack.alignment = .leading
        sessionsStack.spacing = 10
        add(sessionsStack)
        emptyLabel.font = .systemFont(ofSize: 12)
        emptyLabel.textColor = .secondaryLabelColor
        add(emptyLabel)

        // His last thought, on paper.
        let card = NSView()
        card.wantsLayer = true
        card.layer?.cornerRadius = 12
        card.translatesAutoresizingMaskIntoConstraints = false
        thoughtLabel.font = NSFont(name: "Georgia", size: 18) ?? .systemFont(ofSize: 18)
        thoughtLabel.textColor = .labelColor
        thoughtLabel.translatesAutoresizingMaskIntoConstraints = false
        thoughtLabel.preferredMaxLayoutWidth = Self.width - 40 - 32
        keepButton.onPress = { [weak self] in self?.onAction?("keep") }
        pictureButton.onPress = { [weak self] in self?.onAction?("picture") }
        keepButton.toolTip = "Keep this thought"
        pictureButton.toolTip = "Copy as a picture to share"
        let thoughtButtons = NSStackView(views: [keepButton, pictureButton])
        thoughtButtons.spacing = 2
        thoughtButtons.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(thoughtLabel)
        card.addSubview(thoughtButtons)
        NSLayoutConstraint.activate([
            thoughtLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            thoughtLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            thoughtLabel.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            thoughtButtons.topAnchor.constraint(equalTo: thoughtLabel.bottomAnchor, constant: 4),
            thoughtButtons.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8),
            thoughtButtons.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8),
        ])
        add(card)
        cardView = card

        // Three things to do together.
        focusTile.onPress = { [weak self] in self?.onAction?("focus") }
        breathTile.onPress = { [weak self] in self?.onAction?("breath") }
        quietTile.onPress = { [weak self] in self?.onAction?("quiet") }
        breathTile.tint = Palette.ready
        quietTile.tint = NSColor.systemIndigo
        let tiles = NSStackView(views: [focusTile, breathTile, quietTile])
        tiles.distribution = .fillEqually
        tiles.spacing = 8
        add(tiles)

        // Footer.
        let footer = NSStackView()
        footer.spacing = 14
        for (title, action) in [("Saved thoughts", "saved"), ("What’s new", "whatsnew"), ("Settings", "settings")] {
            let link = TileButton(.link, title: title)
            link.onPress = { [weak self] in self?.onAction?(action) }
            footer.addArrangedSubview(link)
        }
        add(footer)
        noticeLabel.font = .systemFont(ofSize: 11.5)
        noticeLabel.textColor = .secondaryLabelColor
        add(noticeLabel)
        update(model)
    }

    private var cardView: NSView?

    func update(_ next: PanelModel) {
        model = next
        guard isViewLoaded else { return }
        let heightBefore = view.fittingSize.height

        if let pose = next.pose { poseView.image = pose; poseView.needsDisplay = true }
        statusLabel.stringValue = next.status
        statusLabel.textColor = next.statusPhase == "waiting" ? Palette.waiting : .labelColor
        versionPill.title = next.version.isEmpty ? "2.0" : next.version
        versionPill.invalidateIntrinsicContentSize()
        clearButton.isHidden = !next.canClearReady

        // Rows are kept and redrawn each second; rebuilt only when the count changes.
        let shown = Array(next.sessions.prefix(5))
        if rows.count != shown.count {
            rows.forEach { $0.removeFromSuperview() }
            rows = shown.map { _ in SessionRowView(frame: .zero) }
            for row in rows {
                sessionsStack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: sessionsStack.widthAnchor).isActive = true
            }
        }
        for (row, session) in zip(rows, shown) {
            row.session = session
            row.now = next.now
            row.hostName = session.host.flatMap { next.hostNames[$0] }
            let id = session.id
            row.goButton.onPress = { [weak self] in self?.onAction?("go:" + id) }
        }
        sessionsStack.isHidden = shown.isEmpty
        let extra = next.sessions.count - shown.count
        emptyLabel.stringValue = shown.isEmpty ? next.emptyHint : (extra > 0 ? "+\(extra) more sessions" : "")
        emptyLabel.isHidden = emptyLabel.stringValue.isEmpty

        cardView?.layer?.backgroundColor = Palette.card.resolvedCGColor(for: view.effectiveAppearance)
        thoughtLabel.stringValue = next.thought.isEmpty ? "Here when you need me." : "“\(next.thought)”"
        keepButton.isOn = next.thoughtKept
        keepButton.symbolName = next.thoughtKept ? "bookmark.fill" : "bookmark"
        keepButton.isEnabled = !next.thought.isEmpty
        pictureButton.isEnabled = !next.thought.isEmpty

        focusTile.isOn = next.focusing
        focusTile.title = next.focusing ? "End our sit" : "Sit with me"
        focusTile.subtitle = next.focusing ? "\(max(1, next.focusMinutesLeft)) min left" : "25 minutes"
        breathTile.isOn = next.breathing
        breathTile.title = next.breathing ? "End breath" : "Breathe"
        quietTile.isOn = next.quiet
        quietTile.title = next.quiet ? "End quiet" : "Quiet"

        noticeLabel.stringValue = next.notice
        noticeLabel.isHidden = next.notice.isEmpty

        if abs(view.fittingSize.height - heightBefore) > 0.5 { onResize?() }
    }
}

extension NSColor {
    /// A dynamic colour as a CGColor for one appearance; layers don't follow
    /// light and dark on their own.
    func resolvedCGColor(for appearance: NSAppearance) -> CGColor {
        var resolved = cgColor
        appearance.performAsCurrentDrawingAppearance { resolved = self.cgColor }
        return resolved
    }
}

extension Render {
    /// The companion panel with made-up sessions, for review.
    static func renderPanels(to directory: URL, suffix: String, sprites: SpriteSet, appearance: NSAppearance?) {
        let now = Date().timeIntervalSince1970
        func session(_ id: String, _ project: String, _ phase: String, _ detail: String, provider: String = "claude",
                     helpers: Int = 0, host: String? = nil, marks: [(Double, String)]) -> AgentSession {
            var s = AgentSession(id: id, project: project, phase: phase, detail: detail, updated: now - 30,
                                 event: phase == "working" ? "PreToolUse" : "Stop", provider: provider)
            s.helpers = helpers
            s.host = host
            s.timeline = marks.map { AgentSession.Mark(time: now - $0.0, phase: $0.1) }
            return s
        }
        let sessions = [
            session("a", "acme-web", "waiting", "Permission requested", helpers: 2, host: "com.googlecode.iterm2",
                    marks: [(3300, "working"), (2400, "ready"), (1500, "working"), (140, "waiting")]),
            session("b", "notes", "working", "Working", provider: "codex",
                    marks: [(2000, "working"), (1200, "waiting"), (1100, "working")]),
            session("c", "rick", "ready", "Ready for your review", host: "com.apple.Terminal",
                    marks: [(900, "working"), (240, "ready")]),
        ]
        let panel = CompanionPanel()
        panel.icon = sprites.animations["idle"]?.frames.first?.image
        if let appearance { panel.view.appearance = appearance }
        _ = panel.view
        var model = PanelModel()
        model.status = "Claude needs you in acme-web"
        model.statusPhase = "waiting"
        model.pose = sprites.animations["look"]?.frames.first?.image
        model.version = "2.0"
        model.sessions = sessions
        model.now = now
        model.hostNames = ["com.googlecode.iterm2": "iTerm", "com.apple.Terminal": "Terminal"]
        model.thought = "Remove one more thing."
        model.focusing = suffix == "dark"
        model.focusMinutesLeft = 18
        model.canClearReady = true
        panel.update(model)
        panel.view.frame.size = NSSize(width: CompanionPanel.width, height: panel.view.fittingSize.height)
        write(panel.view, to: directory.appendingPathComponent("panel-\(suffix).png"), appearance: appearance)

        // And with nothing connected yet.
        let empty = CompanionPanel()
        empty.icon = sprites.animations["idle"]?.frames.first?.image
        if let appearance { empty.view.appearance = appearance }
        _ = empty.view
        var quiet = PanelModel()
        quiet.version = "2.0"
        quiet.emptyHint = "Works on his own. Connect Claude Code or Codex in Settings."
        quiet.thought = "Begin badly. Begin anyway."
        empty.update(quiet)
        empty.view.frame.size = NSSize(width: CompanionPanel.width, height: empty.view.fittingSize.height)
        write(empty.view, to: directory.appendingPathComponent("panel-empty-\(suffix).png"), appearance: appearance)

        renderWelcome(to: directory, suffix: suffix, sprites: sprites, appearance: appearance)
    }
}
