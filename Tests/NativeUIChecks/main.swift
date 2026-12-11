import AppKit
import QuickshotCore
import SQLite3
import PDFKit

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let model = Fixture.document()
let editor = Editor(model: model)
let window = editor.window!
var failures = 0
func check(_ condition: Bool, _ name: String) { print("\(condition ? "PASS" : "FAIL") \(name)"); if !condition { failures += 1 } }
for size in [CGSize(width: 850, height: 450), CGSize(width: 1050, height: 720), CGSize(width: 1400, height: 900)] {
    window.setContentSize(size); window.contentView!.layoutSubtreeIfNeeded()
    let canvas = editor.canvas
    check(canvas.bounds.height > 200, "Canvas visible at \(Int(size.width))x\(Int(size.height))")
    check(canvas.imageRect.width <= canvas.bounds.width && canvas.imageRect.height <= canvas.bounds.height, "Image fits native layout")
    check(model.pixelSize == CGSize(width: 960, height: 600), "Resize preserves source pixels")
    let root = window.contentView!
    let controls = views(root).filter { ($0 is NSButton || $0 is NSPopUpButton || $0 is NSSegmentedControl) && !$0.isHiddenOrHasHiddenAncestor }
    check(controls.allSatisfy { root.bounds.contains(root.convert($0.bounds, from: $0)) }, "Editor controls remain visible at \(Int(size.width)) width")
}
let welcome = WelcomeWindow(target: nil, capture: nil, openImage: nil, history: nil)
welcome.contentView!.layoutSubtreeIfNeeded()
let welcomeRoot = welcome.contentView!
check(views(welcomeRoot).filter { $0 is NSControl }.allSatisfy { welcomeRoot.bounds.contains(welcomeRoot.convert($0.bounds, from: $0)) }, "Welcome text and actions fit the compact native window")
welcome.close()
let canvas = editor.canvas
canvas.tool = .arrow
func event(_ type: NSEvent.EventType, at point: CGPoint, canvas: Canvas = canvas, clicks: Int = 1) -> NSEvent {
    let local = CGPoint(x: canvas.imageRect.minX + point.x*canvas.scale, y: canvas.imageRect.minY + point.y*canvas.scale)
    return NSEvent.mouseEvent(with: type, location: canvas.convert(local, to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1)!
}
canvas.mouseDown(with: event(.leftMouseDown, at: CGPoint(x: 100, y: 150)))
canvas.mouseDragged(with: event(.leftMouseDragged, at: CGPoint(x: 400, y: 250)))
canvas.mouseUp(with: event(.leftMouseUp, at: CGPoint(x: 400, y: 250)))
check(model.annotations.count == 1, "Production canvas adds arrow")
check(abs(model.annotations[0].start.x-100) < 0.01 && abs(model.annotations[0].end.y-250) < 0.01, "Scaled view coordinates map to source pixels")
canvas.tool = .select
canvas.mouseDown(with: event(.leftMouseDown, at: CGPoint(x: 250, y: 200)))
canvas.mouseDragged(with: event(.leftMouseDragged, at: CGPoint(x: 300, y: 210)))
canvas.mouseUp(with: event(.leftMouseUp, at: CGPoint(x: 300, y: 210)))
check(abs(model.annotations[0].start.x-150) < 0.01, "Production canvas moves selected arrow")
canvas.deleteSelected(); check(model.annotations.isEmpty, "Production canvas deletes")
editor.undoEdit(); check(model.annotations.count == 1, "Editor undo restores deletion")
editor.redoEdit(); check(model.annotations.isEmpty, "Editor redo repeats deletion")
canvas.tool = .box
canvas.mouseDown(with: event(.leftMouseDown, at: CGPoint(x: 100, y: 150)))
canvas.mouseDragged(with: event(.leftMouseDragged, at: CGPoint(x: 400, y: 250)))
canvas.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
canvas.mouseUp(with: event(.leftMouseUp, at: CGPoint(x: 400, y: 250)))
check(model.annotations.isEmpty, "Escape cancels draft without history mutation")
model.add(Annotation(tool: .text, start: CGPoint(x: 120, y: 160), end: .zero, ink: .blue, text: "Keep this annotation"))
let preserved = model.annotations
let preservedPNG = try Renderer.png(model)
let outputRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: outputRoot, withIntermediateDirectories: false)
defer { try? FileManager.default.removeItem(at: outputRoot) }
for _ in 0..<3 { editor.save(to: outputRoot.appendingPathComponent("missing/image.png")) }
check(Diagnostics.shared.needsAttention, "Production editor save failures activate diagnostics alert")
check(try model.annotations == preserved && (Renderer.png(model)) == preservedPNG, "Failed editor output preserves committed annotations and PNG")
editor.save(to: outputRoot.appendingPathComponent("image.png"))
check(!Diagnostics.shared.needsAttention, "Successful editor retry clears failure alert")
check(try Data(contentsOf: outputRoot.appendingPathComponent("image.png")) == preservedPNG, "Successful retry writes exact annotated PNG")
check(FileManager.default.fileExists(atPath: outputRoot.appendingPathComponent("image.png").path), "Editor saves through real filesystem adapter")

// Exercise native gestures and actual inspector target/actions against a separate
// production editor, then carry edited state through real output failure/retry.
let editModel = Fixture.document()
let editEditor = Editor(model: editModel)
let editCanvas = editEditor.canvas
editEditor.window!.contentView!.layoutSubtreeIfNeeded()
editCanvas.tool = .select
let arrow = Annotation(tool: .arrow, start: CGPoint(x: 100, y: 160), end: CGPoint(x: 400, y: 240), ink: .red)
let box = Annotation(tool: .box, start: CGPoint(x: 500, y: 120), end: CGPoint(x: 780, y: 260), ink: .orange)
let text = Annotation(tool: .text, start: CGPoint(x: 120, y: 420), end: .zero, ink: .blue, text: "Editable text")
editModel.replace([arrow, box, text], action: "Test fixture"); editModel.history.removeAllActions()
func drag(_ from: CGPoint, _ to: CGPoint, via: CGPoint? = nil) {
    editCanvas.mouseDown(with: event(.leftMouseDown, at: from, canvas: editCanvas))
    if let via { editCanvas.mouseDragged(with: event(.leftMouseDragged, at: via, canvas: editCanvas)) }
    editCanvas.mouseDragged(with: event(.leftMouseDragged, at: to, canvas: editCanvas))
    editCanvas.mouseUp(with: event(.leftMouseUp, at: to, canvas: editCanvas))
}
func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap { views($0) } }
func popup(_ label: String) -> NSPopUpButton { views(editEditor.window!.contentView!).compactMap { $0 as? NSPopUpButton }.first { $0.accessibilityLabel() == label }! }
func choose(_ control: NSPopUpButton, _ index: Int) {
    control.selectItem(at: index); _ = app.sendAction(control.action!, to: control.target, from: control)
}
func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a-b) < 0.01 }
let colours = popup("Annotation colour"), widths = popup("Line width"), sizes = popup("Text size")
let defaultInk = editCanvas.ink, defaultWidth = editCanvas.lineWidth, defaultFont = editCanvas.fontSize
editCanvas.selected = arrow.id
check(widths.isEnabled && !sizes.isEnabled && colours.indexOfSelectedItem == Ink.red.rawValue, "Arrow selection shows its style and relevant controls")
drag(arrow.end, CGPoint(x: 450, y: 300), via: CGPoint(x: 430, y: 270))
check(editModel.annotations[0].start == arrow.start && editModel.annotations[0].end == CGPoint(x: 450, y: 300), "Endpoint drag resizes arrow from a fixed original")
editEditor.undoEdit(); check(editModel.annotations[0] == arrow && !editModel.history.canUndo, "Whole multi-event resize is one undo step")
editEditor.redoEdit(); check(editModel.annotations[0].end == CGPoint(x: 450, y: 300), "Redo restores endpoint resize")
choose(colours, Ink.green.rawValue); choose(widths, 2)
check(editModel.annotations[0].ink == .green && editModel.annotations[0].width == 8 && editModel.annotations[1] == box, "Inspector changes only selected arrow colour and width")
check(editCanvas.ink == defaultInk && editCanvas.lineWidth == defaultWidth, "Selected style edits preserve creation defaults")
editEditor.undoEdit(); check(editModel.annotations[0].width == 4 && widths.indexOfSelectedItem == 1, "Undo refreshes selected inspector")
editEditor.redoEdit(); check(editModel.annotations[0].width == 8 && widths.indexOfSelectedItem == 2, "Redo refreshes selected inspector")
editCanvas.selected = box.id
check(colours.indexOfSelectedItem == Ink.orange.rawValue && widths.indexOfSelectedItem == 1, "Changing selection reads existing box style")
drag(CGPoint(x: 600, y: 180), CGPoint(x: 620, y: 200))
let movedBox = editModel.annotations[1].rect
check(near(movedBox.minX, 520) && near(movedBox.minY, 140) && near(movedBox.width, 280) && near(movedBox.height, 140), "Selected box moves from its interior")
drag(CGPoint(x: 800, y: 280), CGPoint(x: 850, y: 330))
let resizedBox = editModel.annotations[1].rect
check(near(resizedBox.minX, 520) && near(resizedBox.minY, 140) && near(resizedBox.width, 330) && near(resizedBox.height, 190), "Box corner resize anchors the opposite corner")
choose(colours, Ink.red.rawValue); choose(widths, 0)
check(editModel.annotations[1].ink == .red && editModel.annotations[1].width == 2, "Existing box colour and line width are editable")
editCanvas.selected = text.id
check(!widths.isEnabled && sizes.isEnabled && sizes.indexOfSelectedItem == 1, "Text selection enables font size and disables line width")
let textCorner = text.resizeHandles.last!.point
let doubled = CGPoint(x: text.start.x+(textCorner.x-text.start.x)*2, y: text.start.y+(textCorner.y-text.start.y)*2)
drag(textCorner, doubled)
check(editModel.annotations[2].fontSize == 56 && editModel.annotations[2].start == text.start && editModel.annotations[2].text == text.text, "Native text handle scales font and preserves anchor/content")
check(sizes.numberOfItems == 4 && sizes.titleOfSelectedItem == "Custom (56)", "Inspector accurately displays dragged custom text size")
choose(sizes, 2); choose(colours, Ink.orange.rawValue)
check(editModel.annotations[2].fontSize == 42 && editModel.annotations[2].ink == .orange, "Existing text font size and colour are editable")
check(editCanvas.fontSize == defaultFont && editCanvas.ink == defaultInk, "Text edits do not overwrite new-text defaults")
let textBeforeMove = editModel.annotations[2]
let center = CGPoint(x: textBeforeMove.bounds.midX, y: textBeforeMove.bounds.midY)
drag(center, CGPoint(x: center.x+30, y: center.y-20))
let movedText = editModel.annotations[2]
check(near(movedText.start.x, textBeforeMove.start.x+30) && near(movedText.start.y, textBeforeMove.start.y-20) && movedText.fontSize == 42 && movedText.ink == .orange && movedText.text == textBeforeMove.text && movedText.id == textBeforeMove.id, "Styled text remains movable")
let baseline = editModel.annotations
editModel.history.removeAllActions()
let corner = editModel.annotations[2].resizeHandles.last!.point
editCanvas.mouseDown(with: event(.leftMouseDown, at: corner, canvas: editCanvas))
editCanvas.mouseDragged(with: event(.leftMouseDragged, at: CGPoint(x: corner.x+80, y: corner.y+80), canvas: editCanvas))
editCanvas.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: editEditor.window!.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
editCanvas.mouseUp(with: event(.leftMouseUp, at: corner, canvas: editCanvas))
check(editModel.annotations == baseline && !editModel.history.canUndo && editCanvas.selected == nil, "Escape restores resized preview with no history")
editCanvas.selected = arrow.id
let currentArrow = editModel.annotations[0]
drag(currentArrow.end, CGPoint(x: currentArrow.start.x+0.1, y: currentArrow.start.y+0.1))
check(editModel.annotations == baseline && !editModel.history.canUndo, "Tiny arrow resize preserves original and history")
editCanvas.selected = box.id
let currentBox = editModel.annotations[1]
drag(currentBox.resizeHandles.last!.point, CGPoint(x: currentBox.rect.minX+0.1, y: currentBox.rect.maxY))
check(editModel.annotations == baseline && !editModel.history.canUndo, "Tiny box side is rejected without mutating the model")
for size in [CGSize(width: 850, height: 450), CGSize(width: 1400, height: 900)] {
    editEditor.window!.setContentSize(size); editEditor.window!.contentView!.layoutSubtreeIfNeeded()
    editCanvas.selected = arrow.id
    let endpoint = editModel.annotations[0].end
    let handleHit = CGPoint(x: endpoint.x+6/editCanvas.scale, y: endpoint.y)
    drag(handleHit, CGPoint(x: endpoint.x+40, y: endpoint.y+20))
    let expectedEnd = CGPoint(x: endpoint.x+40, y: endpoint.y+20)
    check(editModel.annotations[0].start == currentArrow.start && hypot(editModel.annotations[0].end.x-expectedEnd.x, editModel.annotations[0].end.y-expectedEnd.y) < 0.000001, "Handle hit tolerance stays in view points at \(Int(size.width)) width")
}
editCanvas.selected = text.id
var editedText: Annotation?
editCanvas.editText = { _, annotation in editedText = annotation }
let textArea = editModel.annotations[2].bounds
editCanvas.mouseDown(with: event(.leftMouseDown, at: CGPoint(x: textArea.midX, y: textArea.midY), canvas: editCanvas, clicks: 2))
editCanvas.mouseUp(with: event(.leftMouseUp, at: CGPoint(x: textArea.midX, y: textArea.midY), canvas: editCanvas))
check(editedText == editModel.annotations[2], "Double-click text passes its edited style/geometry to text editor")
editCanvas.selected = nil
check(colours.indexOfSelectedItem == defaultInk.rawValue && sizes.numberOfItems == 3, "Deselection restores creation controls and removes custom size")
let editedState = editModel.annotations, editedPNG = try Renderer.png(editModel)
for _ in 0..<3 { editEditor.save(to: outputRoot.appendingPathComponent("missing/edited.png")) }
check(try editModel.annotations == editedState && Renderer.png(editModel) == editedPNG && Diagnostics.shared.needsAttention, "Edited geometry/styles survive real export failure and alert")
editEditor.save(to: outputRoot.appendingPathComponent("edited.png"))
check(try Data(contentsOf: outputRoot.appendingPathComponent("edited.png")) == editedPNG && !Diagnostics.shared.needsAttention, "Edited output retry writes exact PNG and clears alert")
let board = NSPasteboard(name: NSPasteboard.Name("quickshot-edit-check-\(UUID().uuidString)"))
try Output.copy(editModel, to: board)
check(board.data(forType: .png) == editedPNG, "Edited flattened PNG reaches actual isolated pasteboard")
board.releaseGlobally()
check(Diagnostics.shared.outcomes[.cancelled, default: 0] >= 3, "Cancelled annotation gestures record privacy-safe outcomes")


// Supported small annotations can have overlapping hit areas. The exact handle
// under the pointer must win, including font-size8 narrow text.
for kind in [Tool.arrow, .box, .text] {
    editCanvas.cancelGesture(); editCanvas.tool = .select
    let origin = CGPoint(x: 200, y: 200)
    let end = kind == .arrow ? CGPoint(x: 200+6/editCanvas.scale, y: 200) : CGPoint(x: 200+5/editCanvas.scale, y: 200+5/editCanvas.scale)
    let tiny = Annotation(tool: kind, start: origin, end: end, fontSize: 8, text: "i")
    editModel.replace([tiny], action: "Small fixture"); editModel.history.removeAllActions(); editCanvas.selected = tiny.id
    let entry = kind == .text ? tiny.resizeHandles[1] : tiny.resizeHandles.last!
    let target = CGPoint(x: entry.point.x+40, y: entry.point.y+(kind == .text ? -40 : 40))
    drag(entry.point, target)
    let result = editModel.annotations[0]
    if kind == .text {
        check(near(result.bounds.minX, tiny.bounds.minX) && near(result.bounds.maxY, tiny.bounds.maxY) && result.fontSize > 8, "Nearest overlapping text handle keeps correct opposite anchor")
    } else {
        check(result.start == origin && near(result.end.x, target.x) && near(result.end.y, target.y), "Nearest overlapping \(kind == .arrow ? "arrow endpoint" : "box corner") resizes intended handle")
    }
}
let releaseArrow = Annotation(tool: .arrow, start: CGPoint(x: 100, y: 200), end: CGPoint(x: 300, y: 200))
editModel.replace([releaseArrow], action: "Release fixture"); editModel.history.removeAllActions(); editCanvas.selected = releaseArrow.id
editCanvas.mouseDown(with: event(.leftMouseDown, at: releaseArrow.end, canvas: editCanvas))
editCanvas.mouseDragged(with: event(.leftMouseDragged, at: CGPoint(x: 350, y: 250), canvas: editCanvas))
editCanvas.mouseUp(with: event(.leftMouseUp, at: CGPoint(x: 400, y: 300), canvas: editCanvas))
check(near(editModel.annotations[0].end.x, 400) && near(editModel.annotations[0].end.y, 300) && editModel.annotations[0].start == releaseArrow.start, "Transform commits final release location beyond last dragged event")
editEditor.undoEdit(); check(editModel.annotations == [releaseArrow] && !editModel.history.canUndo, "Final-release transform remains one undo step")

let historyRoot = URL(fileURLWithPath: "/private/tmp").appendingPathComponent("quickshot-native-history-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: historyRoot, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
defer { try? FileManager.default.removeItem(at: historyRoot) }
let historyStore = try HistoryStore(directory: historyRoot)
var failInitialSave = true
let initiallyFailingSession = HistorySession(factory: {
    if failInitialSave { throw QuickshotError(.historyWriteFailed) }; return historyStore
})
let initiallyUnsaved = Editor(model: Fixture.document())
initiallyFailingSession.track(initiallyUnsaved)
check(initiallyUnsaved.historyIssue == .historyWriteFailed && initiallyUnsaved.window!.isDocumentEdited, "Failed initial save protects even an unannotated image on close or quit")
failInitialSave = false; initiallyUnsaved.retryHistory?()
check(initiallyUnsaved.historyIssue == nil && !initiallyUnsaved.window!.isDocumentEdited, "Initial save retry makes original image safely retained")
try initiallyFailingSession.delete(initiallyUnsaved.historyID!)
let historySession = HistorySession(factory: { historyStore })
let historyModel = Fixture.document()
let historyEditor = Editor(model: historyModel)
historySession.track(historyEditor)
let historyID = historyEditor.historyID!
check(try historyEditor.historyIssue == nil && historyStore.list().records.count == 1, "Native session retains new image immediately")
let retainedMark = Annotation(tool: .text, start: CGPoint(x: 120, y: 160), end: .zero, ink: .blue, fontSize: 38, text: "Retained editable fixture")
historyModel.add(retainedMark)
check(try historyStore.load(historyID).annotations == [retainedMark], "Committed native edit reaches actual history database")
historyEditor.undoEdit()
check(try historyStore.load(historyID).annotations.isEmpty, "Native undo updates retained snapshot")
historyEditor.redoEdit()
check(try historyStore.load(historyID).annotations == [retainedMark], "Native redo updates retained snapshot")
check(try historySession.open(historyID) === historyEditor, "History reuses existing writable editor")
let restartSession = HistorySession(factory: { try HistoryStore(directory: historyRoot) })
let reopenedEditor = try restartSession.open(historyID)
check(reopenedEditor.model.annotations == [retainedMark] && !reopenedEditor.model.history.canUndo, "New session reopens editable state with fresh undo stack")
let browser = HistoryWindow(session: historySession)
var opened: Editor?
browser.openEditor = { opened = $0 }
browser.openSelected()
check(browser.table.numberOfRows == 1 && opened === historyEditor, "History selection and Open connect to retained editor")
for dimensions in [CGSize(width: 760, height: 480), CGSize(width: 1030, height: 670), CGSize(width: 1400, height: 900)] {
    browser.window!.setContentSize(dimensions); browser.window!.contentView!.layoutSubtreeIfNeeded()
    let preview = views(browser.window!.contentView!).compactMap { $0 as? NSImageView }.first { $0.accessibilityLabel() == "Selected screenshot preview" }!
    check(preview.bounds.width > 300 && preview.bounds.height > 250 && preview.image != nil, "History preview fits native layout at \(Int(dimensions.width))x\(Int(dimensions.height))")
    let root = browser.window!.contentView!
    check(abs(root.bounds.width-dimensions.width) < 1 && abs(root.bounds.height-dimensions.height) < 1, "History image cannot force the requested window size larger")
    check(views(root).compactMap { $0 as? NSButton }.filter { !$0.isHiddenOrHasHiddenAncestor }.allSatisfy { root.bounds.contains(root.convert($0.bounds, from: $0)) }, "History actions stay visible at \(Int(dimensions.width)) width")
    let primary = views(root).compactMap { $0 as? NSButton }.first { $0.title == "Open" }!
    check(root.bounds.height - root.convert(primary.bounds, from: primary).maxY < 100, "History primary action appears near the top at every desktop size")
}
func faultSQL(_ sql: String) throws {
    var db: OpaquePointer?
    guard sqlite3_open(historyStore.databaseURL.path, &db) == SQLITE_OK else { throw NSError(domain: "fixture", code: 1) }
    defer { sqlite3_close(db) }
    guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw NSError(domain: "fixture", code: 2) }
}
try faultSQL("CREATE TRIGGER fail_update BEFORE UPDATE ON screenshots BEGIN SELECT RAISE(ABORT,'fixture'); END")
var updatedMark = retainedMark; updatedMark.ink = .orange
historyModel.update(updatedMark)
check(historyEditor.historyIssue == .historyWriteFailed && historyModel.annotations == [updatedMark], "Failed history update preserves editable state and exposes safe recovery")
check(try historyStore.load(historyID).annotations == [retainedMark], "Failed native update leaves last retained state intact")
let historyExport = historyRoot.appendingPathComponent("retained-export.png")
historyEditor.save(to: historyExport)
check(try !historyEditor.window!.isDocumentEdited && Data(contentsOf: historyExport) == Renderer.png(historyModel), "Exact PNG export safely retains snapshot despite history failure")
check(views(historyEditor.window!.contentView!).compactMap { $0 as? NSTextField }.contains { $0.stringValue.contains(ErrorCode.historyWriteFailed.message) }, "Export success keeps history recovery message visible")
let retry = views(historyEditor.window!.contentView!).compactMap { $0 as? NSButton }.first { $0.title == "Retry history save" }!
check(!retry.isHidden, "History retry control remains visible after failure")
try faultSQL("DROP TRIGGER fail_update")
_ = app.sendAction(retry.action!, to: retry.target, from: retry)
check(try historyEditor.historyIssue == nil && retry.isHidden && historyStore.load(historyID).annotations == [updatedMark], "Actual native Retry action retains current edits")
try faultSQL("CREATE TRIGGER fail_delete BEFORE DELETE ON screenshots BEGIN SELECT RAISE(ABORT,'fixture'); END")
var closed = false; historyEditor.onClose = { closed = true }
do { try historySession.delete(historyID); check(false, "Delete fixture must fail") } catch {}
check(try !closed && historyEditor.onDocumentChange != nil && historyStore.list().records.count == 1, "Failed delete keeps entry and live editor")
try faultSQL("DROP TRIGGER fail_delete")
try historySession.delete(historyID)
check(try historyEditor.onDocumentChange == nil && historyStore.list().records.isEmpty, "Successful delete disconnects editor only after database commit")
browser.reload()
check(browser.table.numberOfRows == 0 && browser.selectedRecord == nil, "History returns to empty state after removal")
browser.window!.setContentSize(CGSize(width: 760, height: 480)); browser.window!.contentView!.layoutSubtreeIfNeeded()
let emptyRoot = browser.window!.contentView!
let emptyCopy = views(emptyRoot).compactMap { $0 as? NSTextField }.first { $0.accessibilityLabel() == "History selection guidance" }!
check(emptyCopy.bounds.width < emptyRoot.bounds.width - 276 && emptyCopy.bounds.height > 20, "Empty history copy wraps within the preview area")

let pdfDefaultsName = "quickshot-pdf-test-\(UUID().uuidString)"
let pdfDefaults = UserDefaults(suiteName: pdfDefaultsName)!
let pdfModel = Fixture.document()
pdfModel.add(Annotation(tool: .text, start: CGPoint(x: 160, y: 200), end: .zero, text: "Frozen screenshot"))
let pdfOther = Fixture.document()
pdfOther.add(Annotation(tool: .text, start: CGPoint(x: 160, y: 200), end: .zero, text: "Second screenshot"))
let pdfExporter = PDFExportWindow(documents: [pdfModel, pdfOther], defaults: pdfDefaults)
check(pdfExporter.pdfView.document?.pageCount == 2 && pdfExporter.saveButton.isEnabled, "Native PDF window builds valid actual preview")
pdfModel.delete(pdfModel.annotations[0].id)
pdfExporter.header.stringValue = "Protocol SYNTHETIC-001"; pdfExporter.footer.stringValue = "Attachment revision 2"; pdfExporter.updatePreview()
check((pdfExporter.pdfView.document?.page(at: 0)?.string ?? "").contains("Frozen screenshot"), "Later editor changes do not alter frozen PDF preview")
check((pdfExporter.pdfView.document?.page(at: 1)?.string ?? "").contains("Page 2 of 2"), "Native preview includes configured page numbering")
pdfExporter.reverse.state = .on; pdfExporter.updatePreview()
check((pdfExporter.pdfView.document?.page(at: 0)?.string ?? "").contains("Second screenshot"), "Reverse order changes actual PDF pages")
pdfExporter.orientation.selectItem(at: 1); _ = app.sendAction(pdfExporter.orientation.action!, to: pdfExporter.orientation.target, from: pdfExporter.orientation)
let pdfPage = pdfExporter.pdfView.document!.page(at: 0)!.bounds(for: .mediaBox)
check(pdfPage.width > pdfPage.height, "Native orientation target/action produces landscape PDF")
pdfExporter.header.stringValue = String(repeating: "Too much header ", count: 100); pdfExporter.updatePreview()
check(pdfExporter.previewData == nil && !pdfExporter.saveButton.isEnabled && pdfExporter.issue == .pdfTextTooLong, "Invalid PDF settings clear stale preview and disable save")
pdfExporter.header.stringValue = "Protocol SYNTHETIC-001"; pdfExporter.updatePreview()
check(pdfExporter.previewData != nil && pdfExporter.saveButton.isEnabled && pdfExporter.issue == nil, "Corrected PDF settings restore export")
for size in [CGSize(width: 820, height: 570), CGSize(width: 1080, height: 760), CGSize(width: 1400, height: 900)] {
    pdfExporter.window!.setContentSize(size); pdfExporter.window!.contentView!.layoutSubtreeIfNeeded()
    let root = pdfExporter.window!.contentView!
    check(pdfExporter.pdfView.bounds.width > 400 && pdfExporter.pdfView.bounds.height > 500, "PDF preview fits native window at \(Int(size.width)) width")
    let buttonRect = root.convert(pdfExporter.saveButton.bounds, from: pdfExporter.saveButton)
    check(root.bounds.contains(buttonRect), "Save PDF stays visible without scrolling at every desktop size")
    let heading = views(root).compactMap { $0 as? NSTextField }.first { $0.stringValue == "Print-ready screenshots" }!
    check(root.bounds.height - root.convert(heading.bounds, from: heading).maxY < 80, "PDF controls begin at the top of the scroll area")
    pdfExporter.windowDidResize(Notification(name: NSWindow.didResizeNotification, object: pdfExporter.window))
    let previewPage = pdfExporter.pdfView.document!.page(at: 0)!.bounds(for: .mediaBox)
    check(previewPage.height * pdfExporter.pdfView.scaleFactor <= pdfExporter.pdfView.bounds.height, "Whole PDF page fits initial preview including header/footer")
}
let previewBytes = pdfExporter.previewData!
pdfExporter.save(to: historyRoot.appendingPathComponent("missing/pdf.pdf"))
check(pdfExporter.previewData == previewBytes && pdfExporter.issue == .pdfSaveFailed, "Failed PDF export preserves exact preview and settings")
let pdfTarget = historyRoot.appendingPathComponent("native-evidence.pdf")
var pdfSaved = false; pdfExporter.onSaved = { pdfSaved = true }
pdfExporter.save(to: pdfTarget)
check(try Data(contentsOf: pdfTarget) == previewBytes && pdfSaved && pdfExporter.issue == nil, "Native PDF retry atomically saves exact preview bytes")
check(!(pdfDefaults.dictionaryRepresentation().values.contains { ($0 as? String)?.contains("SYNTHETIC-001") == true }), "Header/footer content is absent from saved preferences")
pdfDefaults.removePersistentDomain(forName: pdfDefaultsName)
let exportEditor = Editor(model: Fixture.document()); exportEditor.historySaveFailed(.historyWriteFailed)
let emptySnapshot = exportEditor.model.annotations
exportEditor.retainExportedSnapshot(emptySnapshot)
check(!exportEditor.window!.isDocumentEdited && exportEditor.historyIssue == .historyWriteFailed, "Exact PDF snapshot retention permits close while preserving history warning")
exportEditor.model.add(Annotation(tool: .box, start: .zero, end: CGPoint(x: 30, y: 30)))
exportEditor.retainExportedSnapshot(emptySnapshot)
check(exportEditor.window!.isDocumentEdited, "Saving an earlier PDF snapshot never marks later edits retained")
let editorPDF = exportEditor.makePDFExport(), editorSnapshot = editorPDF.documents[0].annotations
editorPDF.save(to: historyRoot.appendingPathComponent("editor.pdf"))
check(!exportEditor.window!.isDocumentEdited && exportEditor.historyIssue == .historyWriteFailed, "Actual editor PDF builder/save callback retains the exact committed snapshot")
exportEditor.model.add(Annotation(tool: .text, start: CGPoint(x: 40, y: 40), end: .zero, text: "After preview"))
editorPDF.save(to: historyRoot.appendingPathComponent("editor.pdf"))
check(exportEditor.window!.isDocumentEdited && editorPDF.documents[0].annotations == editorSnapshot, "Re-saving earlier preview keeps newer live edits unretained")
let olderDoc = Fixture.document(), newerDoc = Fixture.document()
olderDoc.add(Annotation(tool: .text, start: CGPoint(x: 90, y: 120), end: .zero, text: "Oldest selected"))
newerDoc.add(Annotation(tool: .text, start: CGPoint(x: 90, y: 120), end: .zero, text: "Newest selected"))
let olderRecord = try historyStore.create(olderDoc, createdAt: Date(timeIntervalSince1970: 100))
let newerRecord = try historyStore.create(newerDoc, createdAt: Date(timeIntervalSince1970: 200))
browser.reload(); browser.table.selectRowIndexes(IndexSet([0,1]), byExtendingSelection: false)
let historyControls = views(browser.window!.contentView!).compactMap { $0 as? NSButton }
check(browser.selectedRecords.count == 2 && historyControls.first { $0.title == "Open" }!.isEnabled == false && historyControls.first { $0.title == "Delete…" }!.isEnabled == false, "Multiple PDF selection disables ambiguous single-entry Open/Delete")
browser.reload(); check(browser.selectedRecords.count == 2, "History refresh preserves multiple selected identities")
let historyPDF = try browser.makePDFExport()
check((historyPDF.pdfView.document!.page(at: 0)!.string ?? "").contains("Oldest selected") && (historyPDF.pdfView.document!.page(at: 1)!.string ?? "").contains("Newest selected"), "Selected history factory produces every page in chronological order")
try faultSQL("UPDATE screenshots SET original_png=X'00' WHERE id='\(newerRecord.id.uuidString)'")
do { _ = try browser.makePDFExport(); check(false, "Corrupt selected source must reject PDF creation") } catch { check(true, "Corrupt selection fails safely without silently omitting a page") }
try historyStore.delete(newerRecord.id); try historyStore.delete(olderRecord.id)
let lostFirst = try historyStore.create(olderDoc, createdAt: Date(timeIntervalSince1970: 100))
let lostSecond = try historyStore.create(newerDoc, createdAt: Date(timeIntervalSince1970: 200))
let untouched = try historyStore.create(Fixture.document(), createdAt: Date(timeIntervalSince1970: 300))
browser.reload(); browser.table.selectRowIndexes(IndexSet([1,2]), byExtendingSelection: false)
try faultSQL("UPDATE screenshots SET record=X'00' WHERE id='\(lostFirst.id.uuidString)'")
browser.reload()
check(browser.selectedRecords.isEmpty && historyControls.first { $0.title == "Export PDF…" }!.isEnabled == false, "Partial selected metadata loss clears selection and disables PDF export")
do { _ = try browser.makePDFExport(); check(false, "Partial selection loss must block PDF factory") } catch { check((error as? QuickshotError)?.code == .pdfSourceUnavailable, "Partial selection loss returns stable rejection instead of omitting a page") }
var deliveredSelectionCallback = false
DispatchQueue.main.async {
    browser.tableViewSelectionDidChange(Notification(name: NSTableView.selectionDidChangeNotification, object: browser.table))
    deliveredSelectionCallback = true
}
let selectionDeadline = Date().addingTimeInterval(1)
while !deliveredSelectionCallback && Date() < selectionDeadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
do { _ = try browser.makePDFExport(); check(false, "Delayed selection callback must not clear invalid selection") } catch { check(deliveredSelectionCallback && (error as? QuickshotError)?.code == .pdfSourceUnavailable, "Delayed empty-selection callbacks retain the corruption warning until valid reselection") }
browser.reload(); check(browser.selectedRecords.isEmpty, "Repeated reload never substitutes an unselected screenshot")
browser.table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
check(try browser.makePDFExport().pdfView.document?.pageCount == 1, "Explicit valid reselection recovers PDF export")
try faultSQL("UPDATE screenshots SET record=X'00' WHERE id='\(lostSecond.id.uuidString)'")
browser.reload()
check(browser.selectedRecords.isEmpty, "All selected metadata loss never auto-selects the unrelated healthy record")
do { _ = try browser.makePDFExport(); check(false, "All selection loss must block PDF factory") } catch { check((error as? QuickshotError)?.code == .pdfSourceUnavailable, "All selection loss returns stable rejection") }
browser.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
check(browser.selectedRecords.map(\.id) == [untouched.id], "Only explicit user selection can choose the remaining healthy screenshot")
try historyStore.clear()

// Disposable native fixtures are explicitly removed: exit skips top-level defer.
try? FileManager.default.removeItem(at: outputRoot)
try? FileManager.default.removeItem(at: historyRoot)
print("Native AppKit checks: \(failures) failures")
exit(failures == 0 ? 0 : 1)
