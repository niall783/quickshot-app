import AppKit

public enum PDFPaper: String, CaseIterable {
    case a4, a3, letter, legal
    public var title: String { switch self { case .a4: return "A4"; case .a3: return "A3"; case .letter: return "US Letter"; case .legal: return "US Legal" } }
    public var size: CGSize {
        switch self {
        case .a4: return CGSize(width: 210 * 72 / 25.4, height: 297 * 72 / 25.4)
        case .a3: return CGSize(width: 297 * 72 / 25.4, height: 420 * 72 / 25.4)
        case .letter: return CGSize(width: 612, height: 792)
        case .legal: return CGSize(width: 612, height: 1008)
        }
    }
}
public struct PDFSettings {
    public var paper: PDFPaper
    public var landscape: Bool
    public var marginMM: CGFloat
    public var header: String
    public var footer: String
    public var pageNumbers: Bool
    public init(paper: PDFPaper = .a4, landscape: Bool = false, marginMM: CGFloat = 15, header: String = "", footer: String = "", pageNumbers: Bool = true) {
        self.paper = paper; self.landscape = landscape; self.marginMM = marginMM
        self.header = header; self.footer = footer; self.pageNumbers = pageNumbers
    }
}
public struct PDFPageLayout {
    public let page: CGRect
    public let imageArea: CGRect
    public let header: CGRect
    public let footer: CGRect
    public let pageNumber: CGRect
    public func imageRect(for size: CGSize) throws -> CGRect {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { throw QuickshotError(.pdfRenderFailed) }
        let scale = min(imageArea.width / size.width, imageArea.height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: imageArea.midX - fitted.width/2, y: imageArea.midY - fitted.height/2, width: fitted.width, height: fitted.height)
    }
}

public enum PDFExport {
    private static let headerFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
    private static let footerFont = NSFont.systemFont(ofSize: 10)
    private static func attributes(_ font: NSFont) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byWordWrapping
        return [.font: font, .foregroundColor: NSColor.black, .paragraphStyle: paragraph]
    }
    private static func textHeight(_ text: String, width: CGFloat, font: NSFont, maximum: CGFloat) throws -> CGFloat {
        guard text.count <= 400 else { throw QuickshotError(.pdfTextTooLong) }
        if text.isEmpty { return 0 }
        let bounds = (text as NSString).boundingRect(with: CGSize(width: width, height: 1000), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes(font))
        guard bounds.height.isFinite, bounds.height <= maximum else { throw QuickshotError(.pdfTextTooLong) }
        // A single unbreakable word also must fit instead of clipping silently.
        for word in text.components(separatedBy: .whitespacesAndNewlines) {
            guard (word as NSString).size(withAttributes: attributes(font)).width <= width else { throw QuickshotError(.pdfTextTooLong) }
        }
        return ceil(bounds.height)
    }
    public static func layout(_ settings: PDFSettings, pageCount: Int) throws -> PDFPageLayout {
        guard pageCount > 0 else { throw QuickshotError(.pdfNoScreenshots) }
        guard settings.marginMM.isFinite, (5...40).contains(settings.marginMM) else { throw QuickshotError(.pdfSettingsInvalid) }
        let base = settings.paper.size
        let size = settings.landscape ? CGSize(width: base.height, height: base.width) : base
        let margin = settings.marginMM * 72 / 25.4, width = size.width - 2 * margin
        let numberWidth = settings.pageNumbers ? ceil(("Page \(pageCount) of \(pageCount)" as NSString).size(withAttributes: attributes(footerFont)).width) : 0
        let footerWidth = width - (settings.pageNumbers ? numberWidth + 16 : 0)
        let headHeight = try textHeight(settings.header, width: width, font: headerFont, maximum: 54)
        let footHeight = try textHeight(settings.footer, width: footerWidth, font: footerFont, maximum: 42)
        let footerBand = max(footHeight, settings.pageNumbers ? 14 : 0)
        let top = size.height - margin - (headHeight > 0 ? headHeight + 18 : 0)
        let bottom = margin + (footerBand > 0 ? footerBand + 18 : 0)
        guard width > 0, top - bottom > 72 else { throw QuickshotError(.pdfSettingsInvalid) }
        return PDFPageLayout(page: CGRect(origin: .zero, size: size), imageArea: CGRect(x: margin, y: bottom, width: width, height: top-bottom),
                             header: CGRect(x: margin, y: size.height-margin-headHeight, width: width, height: headHeight),
                             footer: CGRect(x: margin, y: margin, width: footerWidth, height: footerBand),
                             pageNumber: CGRect(x: size.width-margin-numberWidth, y: margin, width: numberWidth, height: footerBand))
    }
    public static func data(_ documents: [Document], settings: PDFSettings) throws -> Data {
        let layout = try layout(settings, pageCount: documents.count)
        guard documents.allSatisfy({ document in document.annotations.allSatisfy { a in
            a.tool != .select && a.start.x.isFinite && a.start.y.isFinite && a.end.x.isFinite && a.end.y.isFinite &&
            a.width.isFinite && a.width > 0 && a.fontSize.isFinite && (8...288).contains(a.fontSize) &&
            (a.tool != .text || !a.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } }) else { throw QuickshotError(.pdfRenderFailed) }
        let data = NSMutableData(); var page = layout.page
        guard let consumer = CGDataConsumer(data: data as CFMutableData), let cg = CGContext(consumer: consumer, mediaBox: &page, nil) else { throw QuickshotError(.pdfRenderFailed) }
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        for (index, document) in documents.enumerated() {
            cg.beginPDFPage(nil)
            NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
            cg.setFillColor(NSColor.white.cgColor); cg.fill(layout.page)
            if !settings.header.isEmpty {
                (settings.header as NSString).draw(with: layout.header, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes(headerFont))
                rule(cg, from: CGPoint(x: layout.imageArea.minX, y: layout.imageArea.maxY+9), to: CGPoint(x: layout.imageArea.maxX, y: layout.imageArea.maxY+9))
            }
            if !settings.footer.isEmpty || settings.pageNumbers {
                rule(cg, from: CGPoint(x: layout.imageArea.minX, y: layout.imageArea.minY-9), to: CGPoint(x: layout.imageArea.maxX, y: layout.imageArea.minY-9))
                (settings.footer as NSString).draw(with: layout.footer, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes(footerFont))
                if settings.pageNumbers {
                    let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .right
                    ("Page \(index+1) of \(documents.count)" as NSString).draw(in: layout.pageNumber, withAttributes: [.font: footerFont, .foregroundColor: NSColor.black, .paragraphStyle: paragraph])
                }
            }
            let fitted = try layout.imageRect(for: document.pixelSize)
            cg.saveGState(); cg.clip(to: fitted)
            cg.translateBy(x: fitted.minX, y: fitted.maxY); cg.scaleBy(x: fitted.width/document.pixelSize.width, y: -fitted.height/document.pixelSize.height)
            NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
            Renderer.drawImage(document)
            for annotation in document.annotations { Renderer.draw(annotation) }
            cg.restoreGState(); cg.endPDFPage()
        }
        cg.closePDF()
        guard let source = CGDataProvider(data: data as CFData), let pdf = CGPDFDocument(source), pdf.numberOfPages == documents.count else { throw QuickshotError(.pdfRenderFailed) }
        return data as Data
    }
    private static func rule(_ cg: CGContext, from: CGPoint, to: CGPoint) {
        cg.setStrokeColor(NSColor(white: 0.75, alpha: 1).cgColor); cg.setLineWidth(0.5)
        cg.move(to: from); cg.addLine(to: to); cg.strokePath()
    }
    // Saving preview bytes avoids a mismatch if the live editor changes while
    // the save panel is open. The complete PDF is built before target mutation.
    public static func save(_ preview: Data, to url: URL, diagnostics: Diagnostics = .shared) throws {
        let attempt = diagnostics.begin("pdf_export"); var stage = "validate_pdf"
        do {
            guard let provider = CGDataProvider(data: preview as CFData), let pdf = CGPDFDocument(provider), pdf.numberOfPages > 0 else { throw QuickshotError(.pdfRenderFailed) }
            stage = "write_file"
            try preview.write(to: url, options: .atomic)
            diagnostics.finish("pdf_export", attempt, outcome: .success)
        } catch {
            let code = (error as? QuickshotError)?.code ?? .pdfSaveFailed
            diagnostics.finish("pdf_export", attempt, outcome: .failure, code: code, stage: stage)
            throw QuickshotError(code)
        }
    }
}
