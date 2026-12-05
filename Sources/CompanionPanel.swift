import AppKit
import CoreAudio
import Darwin
import ImageIO
import UniformTypeIdentifiers

final class CompanionPanel: NSViewController {
    let statusLabel = NSTextField(wrappingLabelWithString: "Keeping you company")
    let detailLabel = NSTextField(wrappingLabelWithString: "")
    let thoughtLabel = NSTextField(wrappingLabelWithString: "")
    let focusButton = NSButton(title: "Sit with me · 25 minutes", target: nil, action: nil)
    let breathButton = NSButton(title: "Take a breath · 1 minute", target: nil, action: nil)
    let keepButton = NSButton(title: "Keep this thought", target: nil, action: nil)
    let quietButton = NSButton(title: "A little quiet · 1 hour", target: nil, action: nil)
    let reviewButton = NSButton(title: "Clear reviewed completions", target: nil, action: nil)
    let noticeLabel = NSTextField(wrappingLabelWithString: "")
    var onAction: ((String) -> Void)?
    var icon: NSImage?

    override func loadView() {
        let surface = NSVisualEffectView()
        surface.material = .popover
        surface.state = .active
        view = surface
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 11
        stack.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(stack)
        NSLayoutConstraint.activate([
            surface.widthAnchor.constraint(equalToConstant: 346),
            stack.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -22),
            stack.topAnchor.constraint(equalTo: surface.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -20),
        ])
        let title = NSTextField(labelWithString: "Rick")
        title.font = NSFont(name: "Georgia", size: 26) ?? .systemFont(ofSize: 26)
        let subtitle = NSTextField(labelWithString: "A little company for the work.")
        subtitle.textColor = .secondaryLabelColor
        let heading = NSStackView(views: [title, subtitle])
        heading.orientation = .vertical
        heading.alignment = .leading
        let sprite = NSImageView()
        sprite.image = icon
        sprite.imageScaling = .scaleProportionallyUpOrDown
        let aspect = icon.map { $0.size.height / max(1, $0.size.width) } ?? (51.0 / 39.0)
        sprite.widthAnchor.constraint(equalToConstant: 39).isActive = true
        sprite.heightAnchor.constraint(equalToConstant: 39 * aspect).isActive = true
        let top = NSStackView(views: [sprite, heading])
        top.spacing = 14
        stack.addArrangedSubview(top)
        func add(_ child: NSView) {
            stack.addArrangedSubview(child)
            child.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        func line() { let rule = NSBox(); rule.boxType = .separator; add(rule) }
        line()
        statusLabel.font = .systemFont(ofSize: 14, weight: .medium)
        detailLabel.font = .systemFont(ofSize: 12)
        detailLabel.textColor = .secondaryLabelColor
        add(statusLabel); add(detailLabel)
        thoughtLabel.font = NSFont(name: "Georgia", size: 19) ?? .systemFont(ofSize: 19)
        add(thoughtLabel)
        func action(_ button: NSButton, _ name: String) {
            button.identifier = NSUserInterfaceItemIdentifier(name)
            let symbols = ["keep":"bookmark", "picture":"photo.on.rectangle", "focus":"sun.max", "breath":"wind", "quiet":"moon", "review":"checkmark"]
            if let symbol = symbols[name] { button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil); button.imagePosition = .imageLeading }
            button.target = self; button.action = #selector(clicked(_:))
            button.bezelStyle = .rounded
            button.controlSize = .large
            button.alignment = .left
            add(button)
        }
        action(keepButton, "keep")
        action(NSButton(title: "Copy picture to share", target: nil, action: nil), "picture")
        line()
        action(focusButton, "focus")
        action(breathButton, "breath")
        action(quietButton, "quiet")
        action(reviewButton, "review")
        let footer = NSStackView()
        footer.distribution = .fillEqually
        for (label, name) in [("Saved thoughts", "saved"), ("Settings", "settings")] {
            let button = NSButton(title: label, target: self, action: #selector(clicked(_:)))
            button.identifier = NSUserInterfaceItemIdentifier(name)
            button.bezelStyle = .rounded
            footer.addArrangedSubview(button)
        }
        add(footer)
        noticeLabel.font = .systemFont(ofSize: 12)
        noticeLabel.textColor = .secondaryLabelColor
        add(noticeLabel)
    }

    @objc private func clicked(_ sender: NSButton) {
        if let name = sender.identifier?.rawValue { onAction?(name) }
    }
}

extension Render {
    /// The companion panel with made-up sessions, for review.
    static func renderPanels(to directory: URL, suffix: String, sprites: SpriteSet, appearance: NSAppearance?) {
        let panel = CompanionPanel()
        panel.icon = sprites.animations["idle"]?.frames.first?.image
        _ = panel.view
        panel.statusLabel.stringValue = "Claude needs you"
        panel.detailLabel.stringValue = "Claude · acme-web · Permission requested\nCodex · notes · Working"
        panel.thoughtLabel.stringValue = "“Remove one more thing.”"
        panel.view.frame.size = NSSize(width: 346, height: panel.view.fittingSize.height)
        write(panel.view, to: directory.appendingPathComponent("panel-\(suffix).png"), appearance: appearance)
    }
}
