import AppKit

final class WelcomeWindow: NSWindow {
    init(target: AnyObject?, capture: Selector?, openImage: Selector?, history: Selector?) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 620, height: 350), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        title = "Quickshot"; isReleasedWhenClosed = false
        let root = contentView!
        let icon = NSImageView()
        icon.image = NSImage(named: "Quickshot") ?? NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "Quickshot")
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.contentTintColor = .controlAccentColor
        let name = NSTextField(labelWithString: "QUICKSHOT")
        name.font = .systemFont(ofSize: 11, weight: .semibold); name.textColor = .secondaryLabelColor
        let heading = NSTextField(labelWithString: "Clear evidence.\nReady to attach.")
        heading.font = .systemFont(ofSize: 32, weight: .semibold)
        let detail = NSTextField(wrappingLabelWithString: "Capture a system screen, highlight the detail and prepare an attachment for your validation protocol.")
        detail.font = .systemFont(ofSize: 15); detail.textColor = .secondaryLabelColor
        let captureButton = NSButton(title: "Capture region", target: target, action: capture)
        QuickshotStyle.button(captureButton, symbol: "viewfinder", primary: true)
        let open = NSButton(title: "Open image…", target: target, action: openImage)
        QuickshotStyle.button(open, symbol: "photo")
        let library = NSButton(title: "History", target: target, action: history)
        QuickshotStyle.button(library, symbol: "clock.arrow.circlepath")
        let buttons = NSStackView(views: [captureButton, open, library]); buttons.spacing = 10
        let shortcut = NSTextField(labelWithString: "⌃ ⌥ ⌘ 4  ·  Capture from anywhere")
        shortcut.font = .systemFont(ofSize: 12); shortcut.textColor = .secondaryLabelColor
        let local = NSTextField(labelWithString: "PNG for electronic attachments. PDF for paper. Always on your Mac.")
        local.font = .systemFont(ofSize: 11); local.textColor = .secondaryLabelColor
        let text = NSStackView(views: [name, heading, detail, buttons, shortcut])
        text.orientation = .vertical; text.alignment = .leading; text.spacing = 16
        text.setCustomSpacing(8, after: name); text.setCustomSpacing(24, after: detail)
        for view in [icon, text, local] { view.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(view) }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 34), icon.topAnchor.constraint(equalTo: root.topAnchor, constant: 40),
            icon.widthAnchor.constraint(equalToConstant: 64), icon.heightAnchor.constraint(equalToConstant: 64),
            text.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 24), text.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -34), text.topAnchor.constraint(equalTo: icon.topAnchor),
            detail.widthAnchor.constraint(equalTo: text.widthAnchor),
            local.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 34), local.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -26)
        ])
        center()
    }
}
