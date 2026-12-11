import AppKit
import QuickshotCore

final class HistoryWindow: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    private let session: HistorySession
    let table = NSTableView()
    private let image = NSImageView()
    private let caption = NSTextField(wrappingLabelWithString: "")
    private let placeholder = NSStackView()
    private let notice = NSTextField(wrappingLabelWithString: "")
    private let empty = NSTextField(wrappingLabelWithString: "Your screenshots will appear here. Take a screenshot or open an image to get started.")
    private let count = NSTextField(labelWithString: "Stored on this Mac")
    private var records: [HistoryRecord] = []
    private var thumbnails: [UUID: NSImage] = [:]
    private var openButton: NSButton!
    private var deleteButton: NSButton!
    private var clearButton: NSButton!
    private var pdfButton: NSButton!
    private var hasLoaded = false
    private var updatingSelection = false
    private var selectionInvalid = false
    private var catalogNotice = ""
    var openEditor: ((Editor) -> Void)?
    var newCapture: (() -> Void)?
    var openImage: (() -> Void)?
    init(session: HistorySession) {
        self.session = session
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1030, height: 670), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Screenshot history"; window.minSize = CGSize(width: 760, height: 480); window.isReleasedWhenClosed = false
        super.init(window: window); window.center()
        openButton = NSButton(title: "Open", target: self, action: #selector(openSelected)); openButton.keyEquivalent = "\r"
        deleteButton = NSButton(title: "Delete…", target: self, action: #selector(deleteSelected))
        clearButton = NSButton(title: "Clear history…", target: self, action: #selector(clearHistory))
        let reloadButton = NSButton(title: "Reload", target: self, action: #selector(reload))
        let capture = NSButton(title: "New capture", target: self, action: #selector(captureImage))
        let importImage = NSButton(title: "Open image…", target: self, action: #selector(importImage))
        QuickshotStyle.button(openButton, symbol: "arrow.up.forward.square")
        QuickshotStyle.button(deleteButton, symbol: "trash")
        QuickshotStyle.button(clearButton)
        QuickshotStyle.button(reloadButton, symbol: "arrow.clockwise")
        QuickshotStyle.button(capture, symbol: "viewfinder", primary: true)
        QuickshotStyle.button(importImage, symbol: "photo")
        let title = NSTextField(labelWithString: "Screenshot history"); title.font = .systemFont(ofSize: 22, weight: .semibold)
        count.textColor = .secondaryLabelColor; count.font = .systemFont(ofSize: 12)
        let heading = NSStackView(views: [title, count]); heading.orientation = .vertical; heading.alignment = .leading; heading.spacing = 3
        let actions = NSStackView(views: [openButton, deleteButton, reloadButton, clearButton]); actions.spacing = 8
        let header = NSStackView(views: [heading, actions]); header.distribution = .fill; header.spacing = 20
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("screenshots")); column.width = 276; column.resizingMask = .autoresizingMask
        table.addTableColumn(column); table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.headerView = nil; table.rowHeight = 94; table.intercellSpacing = CGSize(width: 0, height: 5); table.style = .inset
        table.allowsMultipleSelection = true
        table.dataSource = self; table.delegate = self; table.target = self; table.doubleAction = #selector(openSelected)
        table.setAccessibilityLabel("Previous screenshots")
        let scroll = NSScrollView(); scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.borderType = .noBorder
        image.imageScaling = .scaleProportionallyUpOrDown; image.setAccessibilityLabel("Selected screenshot preview")
        image.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        image.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        caption.textColor = .secondaryLabelColor; caption.alignment = .center
        empty.textColor = .secondaryLabelColor; empty.alignment = .center
        empty.setAccessibilityLabel("History selection guidance")
        let startActions = NSStackView(views: [capture, importImage]); startActions.spacing = 8
        placeholder.addArrangedSubview(empty); placeholder.addArrangedSubview(startActions); placeholder.orientation = .vertical; placeholder.spacing = 16
        notice.textColor = .secondaryLabelColor; notice.font = .systemFont(ofSize: 12)
        let preview = QuickshotSurface(radius: 10)
        let root = NSView(); window.contentView = root
        pdfButton = NSButton(title: "Export PDF…", target: self, action: #selector(exportSelectedPDF))
        QuickshotStyle.button(pdfButton, symbol: "doc.richtext", primary: true)
        pdfButton.setContentHuggingPriority(.required, for: .horizontal)
        for view in [header, scroll, preview, notice, pdfButton!] { view.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(view) }
        for view in [image, caption, placeholder] { view.translatesAutoresizingMaskIntoConstraints = false; preview.addSubview(view) }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 18), header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 18), header.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18),
            header.heightAnchor.constraint(equalToConstant: 48),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 18), scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12), scroll.widthAnchor.constraint(equalToConstant: 276),
            preview.topAnchor.constraint(equalTo: scroll.topAnchor), preview.leadingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: 14), preview.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18), preview.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
            notice.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 10), notice.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 18), notice.trailingAnchor.constraint(equalTo: pdfButton.leadingAnchor, constant: -14), notice.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14), notice.heightAnchor.constraint(greaterThanOrEqualTo: pdfButton.heightAnchor),
            pdfButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18), pdfButton.centerYAnchor.constraint(equalTo: notice.centerYAnchor),
            image.topAnchor.constraint(equalTo: preview.topAnchor, constant: 18), image.leadingAnchor.constraint(equalTo: preview.leadingAnchor, constant: 18), image.trailingAnchor.constraint(equalTo: preview.trailingAnchor, constant: -18), image.bottomAnchor.constraint(equalTo: caption.topAnchor, constant: -12),
            caption.leadingAnchor.constraint(equalTo: image.leadingAnchor), caption.trailingAnchor.constraint(equalTo: image.trailingAnchor), caption.bottomAnchor.constraint(equalTo: preview.bottomAnchor, constant: -18),
            placeholder.centerXAnchor.constraint(equalTo: preview.centerXAnchor), placeholder.centerYAnchor.constraint(equalTo: preview.centerYAnchor), placeholder.widthAnchor.constraint(equalTo: preview.widthAnchor, constant: -48), empty.widthAnchor.constraint(equalTo: placeholder.widthAnchor)
        ])
        reload()
    }
    required init?(coder: NSCoder) { fatalError() }
    var selectedRecord: HistoryRecord? { records.indices.contains(table.selectedRow) ? records[table.selectedRow] : nil }
    var selectedRecords: [HistoryRecord] { table.selectedRowIndexes.compactMap { records.indices.contains($0) ? records[$0] : nil } }
    @objc func reload() {
        let selected = Set(selectedRecords.map(\.id))
        var selectFirst = false
        do {
            let listing = try session.store().list()
            if !selected.isSubset(of: Set(listing.records.map(\.id))) { selectionInvalid = true }
            selectFirst = !hasLoaded; hasLoaded = true
            records = listing.records; thumbnails.removeAll()
            count.stringValue = "\(records.count) \(records.count == 1 ? "screenshot" : "screenshots") · Stored on this Mac"
            clearButton.isEnabled = !records.isEmpty || listing.unreadableCount > 0
            catalogNotice = listing.unreadableCount > 0 ? "Some screenshots couldn’t be loaded. Other screenshots are still available." : "Screenshots and annotations stay here after you quit Quickshot."
            notice.stringValue = catalogNotice
        } catch { clearButton.isEnabled = !records.isEmpty; notice.stringValue = ((error as? QuickshotError)?.code ?? .historyReadFailed).message }
        updatingSelection = true; defer { updatingSelection = false }
        table.reloadData()
        if selectionInvalid { table.deselectAll(nil) }
        else {
            let preserved = IndexSet(records.indices.filter { selected.contains(records[$0].id) })
            table.selectRowIndexes(selectFirst && !records.isEmpty ? IndexSet(integer: 0) : preserved, byExtendingSelection: false)
        }
        if selectionInvalid { notice.stringValue = ErrorCode.pdfSourceUnavailable.message }
        updatePreview()
    }
    func numberOfRows(in tableView: NSTableView) -> Int { records.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let record = records[row]
        let cell = NSTableCellView()
        let thumbnail = NSImageView(); thumbnail.imageScaling = .scaleProportionallyUpOrDown
        if thumbnails[record.id] == nil, let document = try? session.store().load(record.id) { thumbnails[record.id] = try? Renderer.thumbnail(document) }
        thumbnail.image = thumbnails[record.id] ?? NSImage(systemSymbolName: "photo", accessibilityDescription: "Screenshot unavailable")
        let date = NSTextField(labelWithString: DateFormatter.localizedString(from: record.createdAt, dateStyle: .medium, timeStyle: .none)); date.font = .systemFont(ofSize: 12, weight: .medium)
        let time = NSTextField(labelWithString: DateFormatter.localizedString(from: record.createdAt, dateStyle: .none, timeStyle: .short)); time.font = .systemFont(ofSize: 11); time.textColor = .secondaryLabelColor
        let size = NSTextField(labelWithString: "\(record.width) × \(record.height)"); size.font = .systemFont(ofSize: 11); size.textColor = .secondaryLabelColor
        let labels = NSStackView(views: [date, time, size]); labels.orientation = .vertical; labels.alignment = .leading; labels.spacing = 4
        for view in [thumbnail, labels] { view.translatesAutoresizingMaskIntoConstraints = false; cell.addSubview(view) }
        NSLayoutConstraint.activate([thumbnail.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8), thumbnail.centerYAnchor.constraint(equalTo: cell.centerYAnchor), thumbnail.widthAnchor.constraint(equalToConstant: 110), thumbnail.heightAnchor.constraint(equalToConstant: 76), labels.leadingAnchor.constraint(equalTo: thumbnail.trailingAnchor, constant: 10), labels.centerYAnchor.constraint(equalTo: cell.centerYAnchor), labels.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -8)])
        cell.setAccessibilityLabel("\(Self.date(record.createdAt)), \(record.width) by \(record.height)"); return cell
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !updatingSelection else { return }
        if selectionInvalid && selectedRecords.isEmpty { updatePreview(); return }
        if selectionInvalid && notice.stringValue == ErrorCode.pdfSourceUnavailable.message { notice.stringValue = catalogNotice }
        selectionInvalid = false; updatePreview()
    }
    private static func date(_ date: Date) -> String { DateFormatter.localizedString(from: date, dateStyle: .short, timeStyle: .short) }
    private func updatePreview() {
        openButton.isEnabled = selectedRecords.count == 1 && !selectionInvalid; deleteButton.isEnabled = selectedRecords.count == 1 && !selectionInvalid; pdfButton.isEnabled = !selectedRecords.isEmpty && !selectionInvalid
        placeholder.isHidden = selectedRecord != nil; image.isHidden = selectedRecord == nil; caption.isHidden = selectedRecord == nil
        guard let record = selectedRecord else {
            image.image = nil
            empty.stringValue = selectionInvalid ? ErrorCode.pdfSourceUnavailable.message : (records.isEmpty ? "Your screenshots will appear here. Take a screenshot or open an image to get started." : "Select a screenshot to preview it. Select several to export them as one PDF.")
            return
        }
        do {
            image.image = try Renderer.thumbnail(session.store().load(record.id), maximumSize: CGSize(width: 1200, height: 900))
            caption.stringValue = selectedRecords.count > 1 ? "\(selectedRecords.count) screenshots selected for PDF export. Previewing the first selection." : "\(Self.date(record.createdAt)) · \(record.width) × \(record.height)"
        } catch { image.image = nil; caption.stringValue = ((error as? QuickshotError)?.code ?? .historyImageUnreadable).message }
    }
    @objc func openSelected() {
        guard selectedRecords.count == 1, let record = selectedRecord else { return }
        do { openEditor?(try session.open(record.id)) }
        catch { notice.stringValue = ((error as? QuickshotError)?.code ?? .historyImageUnreadable).message }
    }
    @objc private func captureImage() { newCapture?() }
    @objc private func importImage() { openImage?() }
    @objc func exportSelectedPDF() {
        guard !selectedRecords.isEmpty else { return }
        do {
            let exporter = try makePDFExport()
            exporter.present()
        } catch {
            let code = (error as? QuickshotError)?.code ?? .pdfRenderFailed
            notice.stringValue = code.message
            let attempt = Diagnostics.shared.begin("pdf_export"); Diagnostics.shared.finish("pdf_export", attempt, outcome: .failure, code: code, stage: "collect_screenshots")
        }
    }
    func makePDFExport() throws -> PDFExportWindow {
        guard !selectionInvalid else { throw QuickshotError(.pdfSourceUnavailable) }
        guard !selectedRecords.isEmpty else { throw QuickshotError(.pdfNoScreenshots) }
        let ordered = selectedRecords.sorted { $0.createdAt == $1.createdAt ? $0.id.uuidString < $1.id.uuidString : $0.createdAt < $1.createdAt }
        let exporter = PDFExportWindow(documents: try session.documents(ordered.map(\.id)))
        let ids = ordered.map(\.id), snapshots = exporter.documents
        exporter.onSaved = { [weak self] in self?.session.retainExportedSnapshots(ids, documents: snapshots) }
        return exporter
    }
    @objc private func deleteSelected() {
        guard selectedRecords.count == 1, let record = selectedRecord, let window else { return }
        let alert = NSAlert(); alert.messageText = "Delete this screenshot?"; alert.informativeText = "The screenshot from \(Self.date(record.createdAt)) and its annotations will be removed from history. Any open copy will close. Images you saved elsewhere will stay."
        alert.addButton(withTitle: "Cancel"); alert.addButton(withTitle: "Delete")
        alert.beginSheetModal(for: window) { [weak self] result in
            guard let self, result == .alertSecondButtonReturn else { return }
            do { try self.session.delete(record.id); self.selectionInvalid = false; self.table.deselectAll(nil); self.reload() }
            catch { self.reload(); self.notice.stringValue = ((error as? QuickshotError)?.code ?? .historyDeleteFailed).message }
        }
    }
    @objc private func clearHistory() {
        guard let window else { return }
        let alert = NSAlert(); alert.messageText = "Clear screenshot history?"; alert.informativeText = "All screenshots and annotations in history will be deleted. Their open editors will close. Images you saved elsewhere will stay."
        alert.addButton(withTitle: "Cancel"); alert.addButton(withTitle: "Clear history")
        alert.beginSheetModal(for: window) { [weak self] result in
            guard let self, result == .alertSecondButtonReturn else { return }
            do { try self.session.clear(); self.selectionInvalid = false; self.table.deselectAll(nil); self.reload() }
            catch { self.reload(); self.notice.stringValue = ((error as? QuickshotError)?.code ?? .historyClearFailed).message }
        }
    }
}
