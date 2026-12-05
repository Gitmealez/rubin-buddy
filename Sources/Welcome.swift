import AppKit

// MARK: - Welcome (2.0)
//
// A first-run card for new people, and "What's new" for everyone who had him
// before: what changed, then what he should follow, in one place. Every toggle
// is the same switch as in Settings; nothing here is a separate preference.

final class WelcomePanel: NSViewController {
    struct Choice {
        let id: String
        let title: String
        let note: String
    }

    var choices: [Choice] = []
    var isOn: ((String) -> Bool)?
    var onToggle: ((String, Bool) -> Void)?
    var onDone: (() -> Void)?
    var icon: NSImage?
    var returning = false

    static let width: CGFloat = 400

    static let news: [(String, String, String)] = [
        ("person.2", "Little helpers",
         "One appears beside him for every subagent Claude Code runs, and leaves when it’s done."),
        ("hand.raised", "A knock on the glass",
         "When an agent asks permission he knocks and says which project. Click him to go straight there."),
        ("chart.bar.xaxis", "Every session at a glance",
         "A new companion panel with a timeline of the last hour for each session."),
        ("pc", "Rick on Windows",
         "Same Rick, same lines, now on Windows 10 and 11 too."),
        ("sparkles", "Beta updates, if you like",
         "Get new things a little early. In Settings, whenever you want."),
    ]

    override func loadView() {
        let surface = NSVisualEffectView()
        surface.material = .popover
        surface.state = .active
        view = surface
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(stack)
        NSLayoutConstraint.activate([
            surface.widthAnchor.constraint(equalToConstant: Self.width),
            stack.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 26),
            stack.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -26),
            stack.topAnchor.constraint(equalTo: surface.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -20),
        ])
        func add(_ child: NSView, after spacing: CGFloat? = nil) {
            stack.addArrangedSubview(child)
            child.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            if let spacing { stack.setCustomSpacing(spacing, after: child) }
        }

        let sprite = SpriteView(frame: .zero)
        sprite.image = icon
        sprite.translatesAutoresizingMaskIntoConstraints = false
        let aspect = icon.map { $0.size.height / max(1, $0.size.width) } ?? (38.0 / 26.0)
        sprite.widthAnchor.constraint(equalToConstant: 52).isActive = true
        sprite.heightAnchor.constraint(equalToConstant: 52 * aspect).isActive = true
        let title = NSTextField(labelWithString: returning ? "Rick 2.0" : "Hello. I’m Rick.")
        title.font = NSFont(name: "Georgia", size: 28) ?? .systemFont(ofSize: 28)
        let subtitle = NSTextField(wrappingLabelWithString: returning
            ? "A little more company. Here’s what’s new."
            : "A little company for the work. Here’s what I can do.")
        subtitle.font = .systemFont(ofSize: 13)
        subtitle.textColor = .secondaryLabelColor
        let titles = NSStackView(views: [title, subtitle])
        titles.orientation = .vertical
        titles.alignment = .leading
        titles.spacing = 4
        let header = NSStackView(views: [sprite, titles])
        header.alignment = .centerY
        header.spacing = 16
        add(header, after: 18)

        add(sectionLabel(returning ? "New in 2.0" : "What he does"), after: 10)
        for (symbol, name, text) in Self.news {
            add(newsRow(symbol: symbol, title: name, text: text), after: 10)
        }
        let rule = NSBox()
        rule.boxType = .separator
        add(rule, after: 14)

        add(sectionLabel("He follows, and he’s around"), after: 8)
        for choice in choices {
            let row = CheckRow(title: choice.title, note: choice.note, isOn: isOn?(choice.id) ?? false) { [weak self] on in
                self?.onToggle?(choice.id, on)
            }
            add(row, after: 6)
        }

        let done = TileButton(.pill, title: returning ? "Lovely" : "Let’s begin")
        done.tint = Palette.working
        done.onPress = { [weak self] in self?.onDone?() }
        done.heightAnchor.constraint(equalToConstant: 28).isActive = true
        done.widthAnchor.constraint(greaterThanOrEqualToConstant: 110).isActive = true
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let footer = NSStackView(views: [spacer, done])
        footer.distribution = .fill
        stack.setCustomSpacing(18, after: stack.arrangedSubviews.last ?? rule)
        add(footer)
    }

    private func newsRow(symbol: String, title: String, text: String) -> NSView {
        let icon = NSImageView()
        if let image = Palette.symbol(symbol, size: 16, weight: .medium) {
            icon.image = Palette.tinted(image, Palette.working)
        }
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 24).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 20).isActive = true
        let name = NSTextField(labelWithString: title)
        name.font = .systemFont(ofSize: 13, weight: .semibold)
        let body = NSTextField(wrappingLabelWithString: text)
        body.font = .systemFont(ofSize: 12)
        body.textColor = .secondaryLabelColor
        body.preferredMaxLayoutWidth = Self.width - 52 - 36
        let words = NSStackView(views: [name, body])
        words.orientation = .vertical
        words.alignment = .leading
        words.spacing = 2
        let row = NSStackView(views: [icon, words])
        row.alignment = .top
        row.spacing = 10
        return row
    }
}

extension Render {
    static func renderWelcome(to directory: URL, suffix: String, sprites: SpriteSet, appearance: NSAppearance?) {
        let welcome = WelcomePanel()
        welcome.icon = sprites.animations["wave"]?.frames.first?.image ?? sprites.animations["idle"]?.frames.first?.image
        welcome.returning = suffix == "light"
        welcome.choices = [
            .init(id: "claude", title: "Follow Claude Code", note: "Status, helpers and knocks. Never your prompts or code."),
            .init(id: "codex", title: "Follow Codex", note: "Trust his hooks in Codex /hooks afterwards."),
            .init(id: "perch", title: "Stand on your window", note: ""),
            .init(id: "groove", title: "Headphones when music plays", note: ""),
            .init(id: "login", title: "Start at login", note: ""),
        ]
        welcome.isOn = { ["claude", "perch", "groove", "login"].contains($0) }
        if let appearance { welcome.view.appearance = appearance }
        _ = welcome.view
        welcome.view.frame.size = NSSize(width: WelcomePanel.width, height: welcome.view.fittingSize.height)
        write(welcome.view, to: directory.appendingPathComponent("welcome-\(suffix).png"), appearance: appearance)
    }
}
