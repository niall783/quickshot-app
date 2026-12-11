import AppKit
import UniformTypeIdentifiers
import QuickshotCore

final class Editor: NSWindowController, NSWindowDelegate {
    let model: Document
    let canvas: Canvas
    private let tools = NSSegmentedControl(labels: ["Select", "Arrow", "Box", "Text"], trackingMode: .selectOne, target: nil, action: nil)
    private let colours = NSPopUpButton()
    private let widths = NSPopUpButton()
    private let sizes = NSPopUpButton()
    private let feedback = NSTextField(labelWithString: "")
    private var undoButton: NSButton!
    private var redoButton: NSButton!
    private var deleteButton: NSButton!
    var onClose: (() -> Void)?
    var newCapture: (() -> Void)?
    var openHistory: (() -> Void)?
    var onDocumentChange: (() -> Void)?
    var retryHistory: (() -> Void)?
    var historyID: UUID?
    private(set) var historyIssue: ErrorCode?
    private var historyRetryButton: NSButton!
    private var textSheet: NSWindow?
    private var textField: NSTextField?
    private var textPoint = CGPoint.zero
    private var editing: Annotation?
    private var discarded = false
    private var exported: [Annotation] = []
    private var imageRetained = false
    init(model: Document) {
        self.model = model; canvas = Canvas(document: model)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1050, height: 720), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Quickshot — \(Int(model.pixelSize.width)) × \(Int(model.pixelSize.height))"
        window.minSize = NSSize(width: 850, height: 450)
        super.init(window: window); window.delegate = self; window.center(); window.isReleasedWhenClosed = false
        let defaults = UserDefaults.standard
        canvas.tool = Tool(rawValue: defaults.object(forKey: "tool") as? Int ?? Tool.arrow.rawValue) ?? .arrow
        canvas.ink = Ink(rawValue: defaults.integer(forKey: "ink")) ?? .red
        canvas.lineWidth = [2, 4, 8].contains(defaults.double(forKey: "width")) ? defaults.double(forKey: "width") : 4
        canvas.fontSize = [18, 28, 42].contains(defaults.double(forKey: "fontSize")) ? defaults.double(forKey: "fontSize") : 28
        tools.selectedSegment = canvas.tool.rawValue; tools.target = self; tools.action = #selector(changeTool)
        tools.setAccessibilityLabel("Annotation tool")
        tools.toolTip = "Select (V), Arrow (A), Box (B), Text (T)"
        for ink in Ink.allCases { colours.addItem(withTitle: ink.name); colours.lastItem?.image = swatch(ink.color) }
        colours.selectItem(at: canvas.ink.rawValue); colours.target = self; colours.action = #selector(changeColour); colours.setAccessibilityLabel("Annotation colour")
        widths.addItems(withTitles: ["Thin", "Medium", "Thick"]); widths.selectItem(at: [CGFloat(2),4,8].firstIndex(of: canvas.lineWidth) ?? 1); widths.target = self; widths.action = #selector(changeWidth); widths.setAccessibilityLabel("Line width")
        sizes.addItems(withTitles: ["Small text", "Medium text", "Large text"]); sizes.selectItem(at: [CGFloat(18),28,42].firstIndex(of: canvas.fontSize) ?? 1); sizes.target = self; sizes.action = #selector(changeSize); sizes.setAccessibilityLabel("Text size")
        undoButton = icon("arrow.uturn.backward", "Undo", #selector(undoEdit))
        redoButton = icon("arrow.uturn.forward", "Redo", #selector(redoEdit))
        deleteButton = icon("trash", "Delete selected annotation", #selector(deleteEdit))
        for (index, symbol) in ["cursorarrow", "arrow.up.right", "rectangle", "textformat"].enumerated() {
            tools.setImage(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), forSegment: index)
            tools.setWidth(72, forSegment: index)
        }
        for control in [colours, widths, sizes] { control.font = .systemFont(ofSize: 12) }
        let first = NSStackView(views: [tools, QuickshotStyle.separator(), colours, widths, sizes, QuickshotStyle.separator(), undoButton, redoButton, deleteButton]); first.spacing = 8
        let capture = NSButton(title: "New capture", target: self, action: #selector(captureAgain))
        let history = NSButton(title: "History", target: self, action: #selector(showHistory))
        let copy = NSButton(title: "Copy image", target: self, action: #selector(copyImage))
        let save = NSButton(title: "Save…", target: self, action: #selector(saveImage)); save.keyEquivalent = "s"
        let pdf = NSButton(title: "Export PDF…", target: self, action: #selector(exportPDF))
        QuickshotStyle.button(capture, symbol: "viewfinder")
        QuickshotStyle.button(history, symbol: "clock.arrow.circlepath")
        QuickshotStyle.button(copy, symbol: "doc.on.doc")
        QuickshotStyle.button(save, symbol: "square.and.arrow.down")
        QuickshotStyle.button(pdf, symbol: "doc.richtext", primary: true)
        historyRetryButton = NSButton(title: "Retry history save", target: self, action: #selector(retryHistorySave)); historyRetryButton.isHidden = true
        QuickshotStyle.button(historyRetryButton)
        let navigation = NSStackView(views: [capture, history]); navigation.spacing = 8
        let output = NSStackView(views: [copy, save, pdf, historyRetryButton]); output.spacing = 8
        feedback.textColor = .secondaryLabelColor; feedback.font = .systemFont(ofSize: 12)
        feedback.stringValue = "Select an annotation to move, resize or change its style."
        let header = QuickshotSurface()
        let divider = NSBox(); divider.boxType = .separator
        let root = NSView(); window.contentView = root
        for view in [header, canvas, feedback] { view.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(view) }
        for view in [navigation, output, first, divider] { view.translatesAutoresizingMaskIntoConstraints = false; header.addSubview(view) }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor), header.leadingAnchor.constraint(equalTo: root.leadingAnchor), header.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            navigation.topAnchor.constraint(equalTo: header.topAnchor, constant: 14), navigation.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 18),
            output.centerYAnchor.constraint(equalTo: navigation.centerYAnchor), output.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -18), output.leadingAnchor.constraint(greaterThanOrEqualTo: navigation.trailingAnchor, constant: 16),
            first.topAnchor.constraint(equalTo: navigation.bottomAnchor, constant: 14), first.leadingAnchor.constraint(equalTo: navigation.leadingAnchor), first.trailingAnchor.constraint(lessThanOrEqualTo: header.trailingAnchor, constant: -18), first.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -14),
            divider.leadingAnchor.constraint(equalTo: header.leadingAnchor), divider.trailingAnchor.constraint(equalTo: header.trailingAnchor), divider.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            canvas.topAnchor.constraint(equalTo: header.bottomAnchor), canvas.leadingAnchor.constraint(equalTo: root.leadingAnchor), canvas.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            feedback.topAnchor.constraint(equalTo: canvas.bottomAnchor, constant: 6), feedback.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 18), feedback.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -18), feedback.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12)
        ])
        model.onChange = { [weak self] in self?.refresh(); self?.onDocumentChange?() }
        canvas.onCopy = { [weak self] in self?.copyImage() }
        canvas.onSelection = { [weak self] in self?.refresh() }
        canvas.onTool = { [weak self] tool in self?.tools.selectedSegment = tool.rawValue; self?.changeTool() }
        canvas.editText = { [weak self] point, annotation in self?.showText(at: point, annotation: annotation) }
        refresh(); window.makeFirstResponder(canvas)
    }
    required init?(coder: NSCoder) { fatalError() }
    private func swatch(_ colour: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in colour.setFill(); NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill(); NSColor.gray.setStroke(); NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).stroke(); return true }
    }
    private func icon(_ name: String, _ title: String, _ action: Selector) -> NSButton {
        let b = NSButton(image: NSImage(systemSymbolName: name, accessibilityDescription: title)!, target: self, action: action)
        b.bezelStyle = .texturedRounded; b.toolTip = title; b.setAccessibilityLabel(title); return b
    }
    private func refresh() {
        if canvas.selected != nil && canvas.selectedAnnotation == nil { canvas.selected = nil; return }
        let annotation = canvas.selectedAnnotation
        let kind = annotation?.tool ?? canvas.tool
        colours.selectItem(at: (annotation?.ink ?? canvas.ink).rawValue)
        colours.isEnabled = annotation != nil || kind != .select
        showSize(widths, values: [2,4,8], value: annotation?.width ?? canvas.lineWidth)
        showSize(sizes, values: [18,28,42], value: annotation?.fontSize ?? canvas.fontSize)
        widths.isEnabled = kind == .arrow || kind == .box
        sizes.isEnabled = kind == .text
        if let historyIssue { feedback.stringValue = historyIssue.message }
        else if annotation != nil { feedback.stringValue = "Drag to move. Drag a handle to resize. Change colour or size above." }
        else { feedback.stringValue = "Select an annotation to move, resize or change its style." }
        undoButton.isEnabled = model.history.canUndo; redoButton.isEnabled = model.history.canRedo; deleteButton.isEnabled = canvas.selected != nil
        window?.isDocumentEdited = model.annotations != exported || (historyIssue != nil && !imageRetained)
        canvas.needsDisplay = true
    }
    private func showSize(_ control: NSPopUpButton, values: [CGFloat], value: CGFloat) {
        while control.numberOfItems > values.count { control.removeItem(at: values.count) }
        if let index = values.firstIndex(of: value) { control.selectItem(at: index) }
        else {
            control.addItem(withTitle: String(format: "Custom (%g)", Double(value)))
            control.selectItem(at: values.count); control.lastItem?.isEnabled = false
        }
    }
    @objc func changeTool() { canvas.tool = Tool(rawValue: tools.selectedSegment) ?? .arrow; UserDefaults.standard.set(canvas.tool.rawValue, forKey: "tool"); refresh(); window?.makeFirstResponder(canvas) }
    private func updateStyle(_ change: (inout Annotation) -> Void) -> Bool {
        canvas.cancelGesture()
        guard var annotation = canvas.selectedAnnotation else { return false }
        let previous = annotation; change(&annotation)
        if annotation != previous {
            let attempt = Diagnostics.shared.begin("annotation_style")
            model.update(annotation, action: "Change annotation style")
            Diagnostics.shared.finish("annotation_style", attempt, outcome: .success)
        }
        return true
    }
    @objc private func changeColour() {
        let ink = Ink(rawValue: colours.indexOfSelectedItem) ?? .red
        if !updateStyle({ $0.ink = ink }) { canvas.ink = ink; UserDefaults.standard.set(ink.rawValue, forKey: "ink") }
    }
    @objc private func changeWidth() {
        guard (0..<3).contains(widths.indexOfSelectedItem) else { return }
        let width: CGFloat = [2,4,8][widths.indexOfSelectedItem]
        if !updateStyle({ if $0.tool != .text { $0.width = width } }) { canvas.lineWidth = width; UserDefaults.standard.set(width, forKey: "width") }
    }
    @objc private func changeSize() {
        guard (0..<3).contains(sizes.indexOfSelectedItem) else { return }
        let size: CGFloat = [18,28,42][sizes.indexOfSelectedItem]
        if !updateStyle({ if $0.tool == .text { $0.fontSize = size } }) { canvas.fontSize = size; UserDefaults.standard.set(size, forKey: "fontSize") }
    }
    @objc func undoEdit() { canvas.cancelGesture(); model.history.undo(); refresh() }
    @objc func redoEdit() { canvas.cancelGesture(); model.history.redo(); refresh() }
    @objc private func deleteEdit() { canvas.deleteSelected() }
    @objc private func captureAgain() { newCapture?() }
    @objc private func showHistory() { openHistory?() }
    @objc private func retryHistorySave() { retryHistory?() }
    func historySaveSucceeded() { historyIssue = nil; historyRetryButton.isHidden = true; exported = model.annotations; imageRetained = true; refresh() }
    func historySaveFailed(_ code: ErrorCode) { historyIssue = code; historyRetryButton.isHidden = false; refresh() }
    func closeAfterHistoryRemoval() { discarded = true; onDocumentChange = nil; window?.close() }
    @objc func copyImage() { runOutput("copy") { try Output.copy(model) }; }
    @objc func exportPDF() {
        canvas.cancelGesture()
        makePDFExport().present()
    }
    func makePDFExport() -> PDFExportWindow {
        let exporter = PDFExportWindow(documents: [model])
        let snapshot = exporter.documents[0].annotations
        exporter.onSaved = { [weak self] in
            self?.retainExportedSnapshot(snapshot)
        }
        return exporter
    }
    func retainExportedSnapshot(_ annotations: [Annotation]) {
        guard model.annotations == annotations else { return }
        exported = annotations; imageRetained = true; refresh()
    }
    @objc func saveImage() {
        guard let window else { return }
        let panel = NSSavePanel(); panel.allowedContentTypes = [.png]; panel.nameFieldStringValue = "Quickshot.png"; panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { [weak self] result in
            guard let self, result == .OK, let url = panel.url else { return }
            self.save(to: url)
        }
    }
    func save(to url: URL) { runOutput("save") { try Output.save(model, to: url) } }
    private func runOutput(_ operation: String, body: () throws -> Void) {
        let attempt = Diagnostics.shared.begin(operation)
        do {
            try body(); exported = model.annotations; imageRetained = true; refresh()
            let success = operation == "copy" ? "Copied image." : "Saved image."
            feedback.stringValue = historyIssue.map { "\(success) \($0.message)" } ?? success
            Diagnostics.shared.finish(operation, attempt, outcome: .success)
        } catch {
            let code = (error as? QuickshotError)?.code ?? .renderFailed
            feedback.stringValue = historyIssue.map { "\(code.message) \($0.message)" } ?? code.message
            Diagnostics.shared.finish(operation, attempt, outcome: .failure, code: code)
        }
    }
    private func showText(at point: CGPoint, annotation: Annotation?) {
        guard textSheet == nil, let window else { return }
        textPoint = point; editing = annotation
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 150), styleMask: [.titled], backing: .buffered, defer: false)
        sheet.title = annotation == nil ? "Add text" : "Edit text"
        let field = NSTextField(string: annotation?.text ?? ""); field.placeholderString = "Type your annotation"; field.setAccessibilityLabel("Annotation text")
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelText)); cancel.keyEquivalent = "\u{1b}"
        let add = NSButton(title: annotation == nil ? "Add text" : "Update text", target: self, action: #selector(commitText)); add.keyEquivalent = "\r"
        let buttons = NSStackView(views: [cancel, add]); buttons.spacing = 8
        let content = NSStackView(views: [field, buttons]); content.orientation = .vertical; content.alignment = .trailing; content.spacing = 16
        content.translatesAutoresizingMaskIntoConstraints = false; sheet.contentView!.addSubview(content)
        NSLayoutConstraint.activate([content.leadingAnchor.constraint(equalTo: sheet.contentView!.leadingAnchor, constant: 20), content.trailingAnchor.constraint(equalTo: sheet.contentView!.trailingAnchor, constant: -20), content.centerYAnchor.constraint(equalTo: sheet.contentView!.centerYAnchor), field.widthAnchor.constraint(equalTo: content.widthAnchor)])
        textSheet = sheet; textField = field; window.beginSheet(sheet); sheet.makeFirstResponder(field)
    }
    @objc private func cancelText() { if let textSheet { window?.endSheet(textSheet) }; textSheet = nil; textField = nil; window?.makeFirstResponder(canvas) }
    @objc private func commitText() {
        let text = textField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { textField?.placeholderString = "Enter some text to continue"; return }
        var annotation = editing ?? Annotation(tool: .text, start: textPoint, end: textPoint, ink: canvas.ink, width: canvas.lineWidth, fontSize: canvas.fontSize)
        annotation.text = text
        if editing != nil { model.update(annotation) } else { model.add(annotation) }
        canvas.selected = annotation.id
        cancelText()
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if discarded || !sender.isDocumentEdited { return true }
        let alert = NSAlert()
        alert.messageText = historyIssue == nil ? "Discard these annotations?" : "Close without saving to history?"
        alert.informativeText = historyIssue == nil ? "Copy or save the image first if you want to keep them." : "This image and its latest annotations haven’t been saved to history. Keep editing to retry, or copy or save a PNG before closing."
        alert.addButton(withTitle: "Keep editing"); alert.addButton(withTitle: "Discard")
        alert.beginSheetModal(for: sender) { [weak self] result in if result == .alertSecondButtonReturn { self?.discarded = true; sender.close() } }
        return false
    }
    func windowWillClose(_ notification: Notification) { model.onChange = nil; onClose?() }
}
