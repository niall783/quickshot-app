import AppKit

public enum Fixture {
    public static func document() -> Document {
        let width = 960, height = 600
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width*4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor(srgbRed: 0.96, green: 0.95, blue: 0.91, alpha: 1).cgColor); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(NSColor(srgbRed: 0.12, green: 0.25, blue: 0.36, alpha: 1).cgColor); context.fill(CGRect(x: 0, y: 490, width: width, height: 110))
        context.setFillColor(NSColor(srgbRed: 0.18, green: 0.58, blue: 0.52, alpha: 1).cgColor); context.fill(CGRect(x: 70, y: 90, width: 270, height: 300))
        context.setFillColor(NSColor(srgbRed: 0.88, green: 0.65, blue: 0.30, alpha: 1).cgColor); context.fill(CGRect(x: 400, y: 220, width: 470, height: 170))
        let doc = Document(cgImage: context.makeImage()!)
        // Synthetic content only: no personal screen data.
        doc.add(Annotation(tool: .text, start: CGPoint(x: 55, y: 30), end: .zero, ink: .white, fontSize: 36, text: "A clearer picture."))
        let data = try! Renderer.png(doc)
        return try! Document(data: data)
    }
}
