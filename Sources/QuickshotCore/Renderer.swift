import AppKit

public enum Renderer {
    // Both editor and PNG use a top-left coordinate system in source pixels.
    public static func drawImage(_ document: Document) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        cg.saveGState(); defer { cg.restoreGState() }
        cg.translateBy(x: 0, y: document.pixelSize.height); cg.scaleBy(x: 1, y: -1)
        cg.draw(document.cgImage, in: CGRect(origin: .zero, size: document.pixelSize))
    }
    public static func draw(_ annotation: Annotation) {
        annotation.ink.color.setStroke(); annotation.ink.color.setFill()
        if annotation.tool == .text {
            (annotation.text as NSString).draw(at: annotation.start, withAttributes: annotation.textAttributes)
            return
        }
        let path = NSBezierPath(); path.lineWidth = annotation.width; path.lineCapStyle = .round; path.lineJoinStyle = .round
        if annotation.tool == .box { path.appendRect(annotation.rect) }
        if annotation.tool == .arrow {
            path.move(to: annotation.start); path.line(to: annotation.end)
            let angle = atan2(annotation.end.y-annotation.start.y, annotation.end.x-annotation.start.x)
            let head = max(14, annotation.width*4)
            for offset in [-CGFloat.pi/6, CGFloat.pi/6] {
                path.move(to: annotation.end)
                path.line(to: CGPoint(x: annotation.end.x-head*cos(angle+offset), y: annotation.end.y-head*sin(angle+offset)))
            }
        }
        path.stroke()
    }
    public static func png(_ document: Document) throws -> Data {
        let image = try bitmap(document, scale: 1)
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { throw QuickshotError(.renderFailed) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw QuickshotError(.renderFailed) }
        return data as Data
    }
    public static func thumbnail(_ document: Document, maximumSize: CGSize = CGSize(width: 240, height: 160)) throws -> NSImage {
        let scale = min(1, min(maximumSize.width/document.pixelSize.width, maximumSize.height/document.pixelSize.height))
        guard scale.isFinite, scale > 0 else { throw QuickshotError(.renderFailed) }
        let image = try bitmap(document, scale: scale)
        return NSImage(cgImage: image, size: CGSize(width: image.width, height: image.height))
    }
    private static func bitmap(_ document: Document, scale: CGFloat) throws -> CGImage {
        let size = document.pixelSize
        let width = max(1, Int(size.width*scale)), height = max(1, Int(size.height*scale))
        guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width*4, space: document.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw QuickshotError(.renderFailed) }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        cg.translateBy(x: 0, y: CGFloat(height)); cg.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        drawImage(document)
        for annotation in document.annotations { draw(annotation) }
        guard let image = cg.makeImage() else { throw QuickshotError(.renderFailed) }
        return image
    }
}
public enum Output {
    public static func save(_ document: Document, to url: URL) throws {
        let data = try Renderer.png(document)
        do { try data.write(to: url, options: .atomic) } catch { throw QuickshotError(.saveFailed) }
    }
    public static func copy(_ document: Document, to pasteboard: NSPasteboard = .general) throws {
        let data = try Renderer.png(document)
        pasteboard.clearContents()
        guard pasteboard.setData(data, forType: .png) else { throw QuickshotError(.copyFailed) }
    }
}
