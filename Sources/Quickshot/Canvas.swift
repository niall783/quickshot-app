import AppKit
import QuickshotCore

final class Canvas: NSView {
    let document: Document
    var tool: Tool = .arrow {
        didSet { cancelGesture(); if tool != .select { selected = nil }; needsDisplay = true }
    }
    var ink: Ink = .red
    var lineWidth: CGFloat = 4
    var fontSize: CGFloat = 28
    var selected: UUID? {
        didSet { needsDisplay = true; window?.invalidateCursorRects(for: self); onSelection?() }
    }
    var selectedAnnotation: Annotation? { document.annotations.first { $0.id == selected } }
    var onSelection: (() -> Void)?
    var onTool: ((Tool) -> Void)?
    var onCopy: (() -> Void)?
    @objc func copy(_ sender: Any?) { onCopy?() }
    var editText: ((CGPoint, Annotation?) -> Void)?
    private var draft: Annotation?
    private var origin: CGPoint?
    private var original: Annotation?
    private var preview: Annotation?
    private var handle: Annotation.Handle?
    private var gestureAttempt: (UUID, Date)?
    private var gestureOperation: String { handle == nil ? "annotation_move" : "annotation_resize" }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    init(document: Document) { self.document = document; super.init(frame: .zero); setAccessibilityLabel("Screenshot annotation canvas") }
    required init?(coder: NSCoder) { fatalError() }
    var scale: CGFloat { max(0.001, min((bounds.width-40)/document.pixelSize.width, (bounds.height-40)/document.pixelSize.height)) }
    var imageRect: CGRect {
        let size = CGSize(width: document.pixelSize.width*scale, height: document.pixelSize.height*scale)
        return CGRect(x: (bounds.width-size.width)/2, y: (bounds.height-size.height)/2, width: size.width, height: size.height)
    }
    func imagePoint(_ event: NSEvent, clamped: Bool = true) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        let point = CGPoint(x: (p.x-imageRect.minX)/scale, y: (p.y-imageRect.minY)/scale)
        return clamped ? CGPoint(x: max(0, min(document.pixelSize.width, point.x)), y: max(0, min(document.pixelSize.height, point.y))) : point
    }
    private func handleAt(_ point: CGPoint, annotation: Annotation) -> Annotation.Handle? {
        let nearest = annotation.resizeHandles.min {
            hypot($0.point.x-point.x, $0.point.y-point.y) < hypot($1.point.x-point.x, $1.point.y-point.y)
        }
        guard let nearest, hypot(nearest.point.x-point.x, nearest.point.y-point.y) <= 7/scale else { return nil }
        return nearest.handle
    }
    override func resetCursorRects() {
        super.resetCursorRects()
        guard let annotation = selectedAnnotation else { return }
        let area = annotation.tool == .box ? annotation.rect : annotation.bounds
        addCursorRect(CGRect(x: imageRect.minX+area.minX*scale, y: imageRect.minY+area.minY*scale, width: area.width*scale, height: area.height*scale), cursor: .openHand)
        for entry in annotation.resizeHandles {
            addCursorRect(CGRect(x: imageRect.minX+entry.point.x*scale-7, y: imageRect.minY+entry.point.y*scale-7, width: 14, height: 14), cursor: .crosshair)
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.underPageBackgroundColor.setFill(); bounds.fill()
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.12); shadow.shadowBlurRadius = 12; shadow.shadowOffset = CGSize(width: 0, height: 2); shadow.set()
        NSColor.white.setFill(); imageRect.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        let transform = NSAffineTransform(); transform.translateX(by: imageRect.minX, yBy: imageRect.minY); transform.scale(by: scale); transform.concat()
        Renderer.drawImage(document)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: CGRect(origin: .zero, size: document.pixelSize)).addClip()
        for annotation in document.annotations where preview?.id != annotation.id { Renderer.draw(annotation) }
        if let draft { Renderer.draw(draft) }
        if let preview { Renderer.draw(preview) }
        NSGraphicsContext.restoreGraphicsState()
        if let annotation = preview ?? selectedAnnotation {
            NSColor.controlAccentColor.setStroke()
            let area = annotation.tool == .box ? annotation.rect : annotation.bounds
            let border = NSBezierPath(rect: area); border.lineWidth = 1/scale
            border.setLineDash([4/scale, 3/scale], count: 2, phase: 0); border.stroke()
            for entry in annotation.resizeHandles {
                let rect = CGRect(x: entry.point.x-4.5/scale, y: entry.point.y-4.5/scale, width: 9/scale, height: 9/scale)
                let path = annotation.tool == .arrow ? NSBezierPath(ovalIn: rect) : NSBezierPath(rect: rect)
                NSColor.white.setFill(); path.fill(); NSColor.controlAccentColor.setStroke(); path.lineWidth = 1.5/scale; path.stroke()
            }
        }
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self); cancelGesture()
        let p = imagePoint(event, clamped: false)
        if let annotation = selectedAnnotation, let handle = handleAt(p, annotation: annotation) {
            original = annotation; preview = annotation; self.handle = handle; origin = p
        } else {
            guard imageRect.contains(convert(event.locationInWindow, from: nil)) else { return }
            let current = selectedAnnotation
            let hitsCurrent = current.map { $0.hit(p, tolerance: 7/scale) || ($0.tool == .box ? $0.rect : $0.bounds).contains(p) } ?? false
            if tool == .select || hitsCurrent {
                selected = hitsCurrent ? current?.id : document.annotations.reversed().first(where: { $0.hit(p, tolerance: 7/scale) })?.id
                original = selectedAnnotation; preview = original; origin = p
                if event.clickCount == 2, let annotation = original, annotation.tool == .text {
                    cancelGesture(); editText?(annotation.start, annotation)
                }
            } else {
                selected = nil
                if tool == .text { editText?(imagePoint(event), nil) }
                else { origin = imagePoint(event); draft = Annotation(tool: tool, start: origin!, end: origin!, ink: ink, width: lineWidth, fontSize: fontSize) }
            }
        }
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard let origin else { return }
        if let original {
            if gestureAttempt == nil { gestureAttempt = Diagnostics.shared.begin(gestureOperation) }
            let p = imagePoint(event, clamped: false)
            preview = handle.map { original.resized(using: $0, to: p) } ?? original.moved(dx: p.x-origin.x, dy: p.y-origin.y)
        } else { draft?.end = imagePoint(event) }
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        if gestureAttempt != nil, let original, let origin {
            let p = imagePoint(event, clamped: false)
            preview = handle.map { original.resized(using: $0, to: p) } ?? original.moved(dx: p.x-origin.x, dy: p.y-origin.y)
        }
        if draft != nil { draft?.end = imagePoint(event) }
        if let preview, let original {
            let valid = handle == nil || (preview.tool == .text || (preview.tool == .box ? min(preview.rect.width, preview.rect.height) : hypot(preview.end.x-preview.start.x, preview.end.y-preview.start.y))*scale >= 3)
            let changed = valid && preview != original
            if changed { document.update(preview, action: handle == nil ? "Move annotation" : "Resize annotation") }
            if let attempt = gestureAttempt { Diagnostics.shared.finish(gestureOperation, attempt, outcome: changed ? .success : .cancelled) }
            gestureAttempt = nil
        }
        if let draft, hypot(draft.end.x-draft.start.x, draft.end.y-draft.start.y)*scale >= 3 {
            document.add(draft); selected = draft.id
        }
        cancelGesture(); window?.invalidateCursorRects(for: self)
    }
    func cancelGesture() {
        if let attempt = gestureAttempt { Diagnostics.shared.finish(gestureOperation, attempt, outcome: .cancelled) }
        gestureAttempt = nil; preview = nil; original = nil; handle = nil; draft = nil; origin = nil; needsDisplay = true
    }
    func deleteSelected() { cancelGesture(); if let selected { document.delete(selected); self.selected = nil } }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { cancelGesture(); selected = nil; return }
        if event.keyCode == 51 || event.keyCode == 117 { deleteSelected(); return }
        let tools: [String: Tool] = ["v": .select, "a": .arrow, "b": .box, "t": .text]
        if let tool = tools[event.charactersIgnoringModifiers?.lowercased() ?? ""], event.modifierFlags.intersection([.command, .control, .option]).isEmpty { onTool?(tool); return }
        super.keyDown(with: event)
    }
}
