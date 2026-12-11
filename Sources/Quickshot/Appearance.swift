import AppKit

// Shared native treatment for the editor, library and print workspace.
enum QuickshotStyle {
    static func button(_ button: NSButton, symbol: String? = nil, primary: Bool = false) {
        button.bezelStyle = .rounded
        button.font = .systemFont(ofSize: 12, weight: primary ? .semibold : .regular)
        if let symbol {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.imagePosition = .imageLeading
        }
        if primary { button.bezelColor = .controlAccentColor }
    }

    static func separator() -> NSView {
        let view = NSBox(); view.boxType = .separator
        view.widthAnchor.constraint(equalToConstant: 1).isActive = true
        view.heightAnchor.constraint(equalToConstant: 22).isActive = true
        return view
    }

}

final class QuickshotSurface: NSView {
    private let colour: NSColor
    init(colour: NSColor = .controlBackgroundColor, radius: CGFloat = 0) {
        self.colour = colour
        super.init(frame: .zero)
        wantsLayer = true; layer?.cornerRadius = radius
        if radius > 0 { layer?.borderWidth = 1 }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = colour.cgColor
        layer?.borderColor = NSColor.separatorColor.cgColor
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance(); needsDisplay = true
    }
}
