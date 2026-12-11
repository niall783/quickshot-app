import AppKit

public enum Tool: Int, CaseIterable, Codable { case select, arrow, box, text }
public enum Ink: Int, CaseIterable, Codable {
    case red, orange, yellow, green, blue, black, white
    public var name: String { ["Red", "Orange", "Yellow", "Green", "Blue", "Black", "White"][rawValue] }
    public var color: NSColor {
        switch self {
        case .red: return NSColor(srgbRed: 0.95, green: 0.16, blue: 0.20, alpha: 1)
        case .orange: return NSColor(srgbRed: 1, green: 0.45, blue: 0.08, alpha: 1)
        case .yellow: return NSColor(srgbRed: 1, green: 0.85, blue: 0.12, alpha: 1)
        case .green: return NSColor(srgbRed: 0.12, green: 0.72, blue: 0.34, alpha: 1)
        case .blue: return NSColor(srgbRed: 0.12, green: 0.45, blue: 1, alpha: 1)
        case .black: return .black
        case .white: return .white
        }
    }
}
public struct Annotation: Equatable, Identifiable, Codable {
    public enum Handle { case start, end, topLeft, topRight, bottomLeft, bottomRight }
    public var id = UUID()
    public var tool: Tool
    public var start: CGPoint
    public var end: CGPoint
    public var ink: Ink
    public var width: CGFloat
    public var fontSize: CGFloat
    public var text: String
    public init(tool: Tool, start: CGPoint, end: CGPoint, ink: Ink = .red, width: CGFloat = 4, fontSize: CGFloat = 28, text: String = "") {
        self.tool = tool; self.start = start; self.end = end; self.ink = ink
        self.width = width; self.fontSize = fontSize; self.text = text
    }
    public var rect: CGRect { CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x-start.x), height: abs(end.y-start.y)) }
    public var textAttributes: [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: fontSize, weight: .semibold), .foregroundColor: ink.color]
    }
    public var bounds: CGRect {
        if tool == .text { return CGRect(origin: start, size: (text as NSString).size(withAttributes: textAttributes)) }
        return rect.insetBy(dx: -width * 2, dy: -width * 2)
    }
    public func hit(_ point: CGPoint, tolerance: CGFloat) -> Bool {
        if tool == .text { return bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point) }
        if tool == .box {
            return rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point) && !rect.insetBy(dx: tolerance, dy: tolerance).contains(point)
        }
        let dx = end.x-start.x, dy = end.y-start.y
        let length = dx*dx + dy*dy
        guard length > 0 else { return false }
        let t = max(0, min(1, ((point.x-start.x)*dx + (point.y-start.y)*dy)/length))
        return hypot(point.x-start.x-t*dx, point.y-start.y-t*dy) <= tolerance + width
    }
    public func moved(dx: CGFloat, dy: CGFloat) -> Annotation {
        var copy = self; copy.start.x += dx; copy.start.y += dy; copy.end.x += dx; copy.end.y += dy; return copy
    }
    public var resizeHandles: [(handle: Handle, point: CGPoint)] {
        if tool == .arrow { return [(.start, start), (.end, end)] }
        guard tool == .box || tool == .text else { return [] }
        let area = tool == .text ? bounds : rect
        return [(.topLeft, CGPoint(x: area.minX, y: area.minY)), (.topRight, CGPoint(x: area.maxX, y: area.minY)),
                (.bottomLeft, CGPoint(x: area.minX, y: area.maxY)), (.bottomRight, CGPoint(x: area.maxX, y: area.maxY))]
    }
    public func resized(using handle: Handle, to point: CGPoint) -> Annotation {
        guard point.x.isFinite, point.y.isFinite else { return self }
        if let current = resizeHandles.first(where: { $0.handle == handle })?.point,
           hypot(current.x-point.x, current.y-point.y) < 0.00000001 { return self }
        var copy = self
        if tool == .arrow {
            if handle == .start { copy.start = point }
            if handle == .end { copy.end = point }
            return copy
        }
        guard tool == .box || tool == .text, handle != .start, handle != .end else { return self }
        let area = tool == .text ? bounds : rect
        let left = handle == .topLeft || handle == .bottomLeft
        let top = handle == .topLeft || handle == .topRight
        let anchor = CGPoint(x: left ? area.maxX : area.minX, y: top ? area.maxY : area.minY)
        if tool == .box { copy.start = anchor; copy.end = point; return copy }
        // Project onto the original diagonal to scale text uniformly, then use
        // actual font metrics to keep the opposite corner in the same place.
        let diagonal = area.width*area.width + area.height*area.height
        guard diagonal > 0 else { return self }
        let factor = ((point.x-anchor.x)*(left ? -1 : 1)*area.width + (point.y-anchor.y)*(top ? -1 : 1)*area.height)/diagonal
        copy.fontSize = min(288, max(8, (fontSize*factor).rounded()))
        if copy.fontSize == fontSize { return self }
        let size = copy.bounds.size
        copy.start = CGPoint(x: left ? anchor.x-size.width : anchor.x, y: top ? anchor.y-size.height : anchor.y)
        copy.end = copy.start
        return copy
    }
}

public final class Document {
    public let cgImage: CGImage
    public let pixelSize: CGSize
    public let colorSpace: CGColorSpace
    public private(set) var annotations: [Annotation] = []
    public let history = UndoManager()
    public var onChange: (() -> Void)?
    public init(cgImage: CGImage) {
        self.cgImage = cgImage
        colorSpace = cgImage.colorSpace?.model == .rgb ? cgImage.colorSpace! : CGColorSpace(name: CGColorSpace.sRGB)!
        pixelSize = CGSize(width: cgImage.width, height: cgImage.height)
        history.levelsOfUndo = 100
        history.groupsByEvent = false
    }
    public func snapshot() -> Document {
        let copy = Document(cgImage: cgImage)
        copy.replace(annotations, action: "Snapshot annotations"); copy.history.removeAllActions()
        return copy
    }
    public convenience init(data: Data) throws {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw QuickshotError(.imageUnreadable) }
        self.init(cgImage: cg)
    }
    public func replace(_ next: [Annotation], action: String) {
        guard annotations != next else { return }
        let previous = annotations
        history.beginUndoGrouping()
        history.registerUndo(withTarget: self) { target in target.replace(previous, action: action) }
        history.setActionName(action)
        history.endUndoGrouping()
        annotations = next; onChange?()
    }
    public func add(_ annotation: Annotation) { replace(annotations + [annotation], action: "Add annotation") }
    public func update(_ annotation: Annotation, action: String = "Edit annotation") { replace(annotations.map { $0.id == annotation.id ? annotation : $0 }, action: action) }
    public func delete(_ id: UUID) { replace(annotations.filter { $0.id != id }, action: "Delete annotation") }
}
