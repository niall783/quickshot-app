import AppKit
import PDFKit
import UniformTypeIdentifiers
import QuickshotCore

// A flipped document view keeps short forms at the top of a native scroll area.
private final class PDFControlsView: NSView { override var isFlipped: Bool { true } }

final class PDFExportWindow: NSWindowController, NSTextFieldDelegate, NSWindowDelegate {
    private static var visibleExports: [PDFExportWindow] = []
    let documents: [Document]
    let pdfView = PDFView()
    let paper = NSPopUpButton(), orientation = NSPopUpButton(), margins = NSPopUpButton()
    let header = NSTextField(), footer = NSTextField()
    let numbering = NSButton(checkboxWithTitle: "Page numbers", target: nil, action: nil)
    let reverse = NSButton(checkboxWithTitle: "Reverse screenshot order", target: nil, action: nil)
    private let notice = NSTextField(wrappingLabelWithString: "")
    private(set) var previewData: Data?
    private(set) var settings = PDFSettings()
    private(set) var issue: ErrorCode?
    private(set) var saveButton: NSButton!
    var onSaved: (() -> Void)?
    private let defaults: UserDefaults
    init(documents: [Document], defaults: UserDefaults = .standard) {
        self.documents = documents.map { $0.snapshot() }; self.defaults = defaults
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 760), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Printable PDF"; window.minSize = CGSize(width: 820, height: 570); window.isReleasedWhenClosed = false
        super.init(window: window); window.center(); window.delegate = self
        paper.addItems(withTitles: PDFPaper.allCases.map(\.title)); paper.setAccessibilityLabel("PDF paper size")
        orientation.addItems(withTitles: ["Portrait", "Landscape"]); orientation.setAccessibilityLabel("PDF orientation")
        margins.addItems(withTitles: ["10 mm", "15 mm", "20 mm", "25 mm"]); margins.setAccessibilityLabel("PDF margins")
        paper.selectItem(at: PDFPaper.allCases.firstIndex(of: PDFPaper(rawValue: defaults.string(forKey: "pdfPaper") ?? "") ?? .a4) ?? 0)
        orientation.selectItem(at: defaults.bool(forKey: "pdfLandscape") ? 1 : 0)
        margins.selectItem(at: [10.0,15,20,25].firstIndex(of: defaults.object(forKey: "pdfMarginMM") as? Double ?? 15) ?? 1)
        numbering.state = defaults.object(forKey: "pdfPageNumbers") as? Bool == false ? .off : .on
        reverse.isEnabled = documents.count > 1
        header.placeholderString = "Protocol reference or title"; header.setAccessibilityLabel("PDF header")
        footer.placeholderString = "Test step, revision or note"; footer.setAccessibilityLabel("PDF footer")
        header.delegate = self; footer.delegate = self
        for control in [paper, orientation, margins] { control.target = self; control.action = #selector(updatePreview) }
        for control in [numbering, reverse] { control.target = self; control.action = #selector(updatePreview) }
        let title = NSTextField(labelWithString: "Print-ready screenshots"); title.font = .systemFont(ofSize: 21, weight: .semibold)
        let detail = NSTextField(wrappingLabelWithString: "\(documents.count) \(documents.count == 1 ? "screenshot" : "screenshots") · One per page\nHeader and footer repeat on every page."); detail.textColor = .secondaryLabelColor
        saveButton = NSButton(title: "Save PDF…", target: self, action: #selector(savePDF)); saveButton.keyEquivalent = "\r"
        QuickshotStyle.button(saveButton, symbol: "square.and.arrow.down", primary: true)
        notice.textColor = .secondaryLabelColor; notice.font = .systemFont(ofSize: 12)
        let section = NSTextField(labelWithString: "PAGE SETUP"); section.font = .systemFont(ofSize: 10, weight: .semibold); section.textColor = .secondaryLabelColor
        let form = NSStackView(views: [title, detail, section, field("Paper size", paper), field("Orientation", orientation), field("Margins", margins), field("Header", header), field("Footer", footer), numbering, reverse, notice])
        form.orientation = .vertical; form.alignment = .leading; form.spacing = 14; form.setCustomSpacing(22, after: detail)
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.documentView = PDFControlsView()
        let root = NSView(); window.contentView = root
        pdfView.autoScales = false; pdfView.displayMode = .singlePageContinuous; pdfView.displayDirection = .vertical
        pdfView.backgroundColor = .underPageBackgroundColor; pdfView.setAccessibilityLabel("Printable PDF preview")
        for view in [scroll, pdfView, saveButton!] { view.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(view) }
        let content = scroll.documentView!; content.translatesAutoresizingMaskIntoConstraints = false
        form.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(form)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20), scroll.topAnchor.constraint(equalTo: root.topAnchor, constant: 20), scroll.bottomAnchor.constraint(equalTo: saveButton.topAnchor, constant: -16), scroll.widthAnchor.constraint(equalToConstant: 280),
            saveButton.leadingAnchor.constraint(equalTo: scroll.leadingAnchor), saveButton.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -20), saveButton.widthAnchor.constraint(equalToConstant: 268),
            content.widthAnchor.constraint(equalTo: scroll.widthAnchor), form.leadingAnchor.constraint(equalTo: content.leadingAnchor), form.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12), form.topAnchor.constraint(equalTo: content.topAnchor), form.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
            pdfView.leadingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: 18), pdfView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16), pdfView.topAnchor.constraint(equalTo: root.topAnchor, constant: 16), pdfView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            notice.widthAnchor.constraint(equalTo: form.widthAnchor)
        ])
        updatePreview()
    }
    required init?(coder: NSCoder) { fatalError() }
    func present() { Self.visibleExports.append(self); showWindow(nil) }
    func windowWillClose(_ notification: Notification) { Self.visibleExports.removeAll { $0 === self } }
    private func field(_ title: String, _ control: NSView) -> NSStackView {
        let label = NSTextField(labelWithString: title); label.font = .systemFont(ofSize: 12, weight: .medium)
        let stack = NSStackView(views: [label, control]); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 5
        control.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        stack.widthAnchor.constraint(equalToConstant: 268).isActive = true; return stack
    }
    func controlTextDidChange(_ obj: Notification) { updatePreview() }
    func controlTextDidEndEditing(_ obj: Notification) { updatePreview() }
    @objc func updatePreview() {
        settings = PDFSettings(paper: PDFPaper.allCases[paper.indexOfSelectedItem], landscape: orientation.indexOfSelectedItem == 1, marginMM: [10,15,20,25][margins.indexOfSelectedItem], header: header.stringValue, footer: footer.stringValue, pageNumbers: numbering.state == .on)
        let attempt = Diagnostics.shared.begin("pdf_preview")
        do {
            let bytes = try PDFExport.data(reverse.state == .on ? Array(documents.reversed()) : documents, settings: settings)
            guard let pdf = PDFDocument(data: bytes) else { throw QuickshotError(.pdfRenderFailed) }
            previewData = bytes; pdfView.document = pdf; issue = nil; saveButton.isEnabled = true
            fitPreview()
            notice.stringValue = "The whole screenshot fits inside the margins. PDFs keep this snapshot; editable originals stay in Quickshot."
            defaults.set(settings.paper.rawValue, forKey: "pdfPaper"); defaults.set(settings.landscape, forKey: "pdfLandscape"); defaults.set(Double(settings.marginMM), forKey: "pdfMarginMM"); defaults.set(settings.pageNumbers, forKey: "pdfPageNumbers")
            Diagnostics.shared.finish("pdf_preview", attempt, outcome: .success)
        } catch {
            let code = (error as? QuickshotError)?.code ?? .pdfRenderFailed
            previewData = nil; pdfView.document = nil; issue = code; saveButton.isEnabled = false; notice.stringValue = code.message
            Diagnostics.shared.finish("pdf_preview", attempt, outcome: code == .pdfRenderFailed ? .failure : .rejected, code: code, stage: "prepare_preview")
        }
    }
    func windowDidResize(_ notification: Notification) { fitPreview() }
    private func fitPreview() {
        window?.contentView?.layoutSubtreeIfNeeded()
        guard let page = pdfView.document?.page(at: 0) else { return }
        let size = page.bounds(for: .mediaBox).size
        let scale = min((pdfView.bounds.width-24)/size.width, (pdfView.bounds.height-24)/size.height)
        if scale.isFinite && scale > 0 { pdfView.scaleFactor = scale }
        pdfView.goToFirstPage(nil)
    }
    @objc private func savePDF() {
        updatePreview()
        guard let window, previewData != nil else { return }
        let panel = NSSavePanel(); panel.allowedContentTypes = [.pdf]; panel.nameFieldStringValue = "Quickshot.pdf"; panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { [weak self] result in
            guard let self else { return }
            if result == .OK, let url = panel.url { self.save(to: url) }
            else { let attempt = Diagnostics.shared.begin("pdf_export"); Diagnostics.shared.finish("pdf_export", attempt, outcome: .cancelled) }
        }
    }
    func save(to url: URL) {
        guard let bytes = previewData else { return }
        do { try PDFExport.save(bytes, to: url); issue = nil; notice.stringValue = "Saved PDF. Your editable screenshots stay in Quickshot."; onSaved?() }
        catch { let code = (error as? QuickshotError)?.code ?? .pdfSaveFailed; issue = code; notice.stringValue = code.message }
    }
}
