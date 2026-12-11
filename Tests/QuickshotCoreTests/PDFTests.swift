import AppKit
import PDFKit
@testable import QuickshotCore

extension QuickshotCoreTests {
    func testPDFPaperLayoutAndValidation() throws {
        let settings = PDFSettings(header: "Protocol VAL-001 - System evidence", footer: "Revision 2 - Test attachment")
        let layout = try PDFExport.layout(settings, pageCount: 2)
        expectTrue(abs(layout.page.width - 595.275590551) < 0.001)
        expectTrue(abs(layout.page.height - 841.88976378) < 0.001)
        expectTrue(layout.header.minY > layout.imageArea.maxY)
        expectTrue(layout.footer.maxY < layout.imageArea.minY)
        expectTrue(layout.footer.maxX < layout.pageNumber.minX)
        for size in [CGSize(width: 2000, height: 300), CGSize(width: 300, height: 2000)] {
            let fitted = try layout.imageRect(for: size)
            expectTrue(layout.imageArea.insetBy(dx: -0.000001, dy: -0.000001).contains(fitted))
            expectTrue(abs(fitted.width/fitted.height - size.width/size.height) < 0.0001)
        }
        let rotated = try PDFExport.layout(PDFSettings(landscape: true), pageCount: 1)
        expectEqual(rotated.page.width, layout.page.height); expectEqual(rotated.page.height, layout.page.width)
        expectEqual(try PDFExport.layout(PDFSettings(paper: .letter), pageCount: 1).page.size, CGSize(width: 612, height: 792))
        expectEqual(try PDFExport.layout(PDFSettings(paper: .legal), pageCount: 1).page.height, 1008)
        expectGreaterThan(try PDFExport.layout(PDFSettings(paper: .a3), pageCount: 1).page.height, layout.page.height)
        expectThrows(try PDFExport.layout(PDFSettings(marginMM: .nan), pageCount: 1)) { expectEqual(($0 as? QuickshotError)?.code, .pdfSettingsInvalid) }
        expectThrows(try PDFExport.layout(PDFSettings(header: String(repeating: "Long protocol text ", count: 100)), pageCount: 1)) { expectEqual(($0 as? QuickshotError)?.code, .pdfTextTooLong) }
        expectThrows(try PDFExport.layout(PDFSettings(footer: String(repeating: "W", count: 100)), pageCount: 1)) { expectEqual(($0 as? QuickshotError)?.code, .pdfTextTooLong) }
        expectThrows(try PDFExport.data([], settings: settings)) { expectEqual(($0 as? QuickshotError)?.code, .pdfNoScreenshots) }
        let invalid = Document(cgImage: image()); invalid.add(Annotation(tool: .arrow, start: CGPoint(x: CGFloat.nan, y: 0), end: CGPoint(x: 10, y: 10)))
        expectThrows(try PDFExport.data([invalid], settings: settings)) { expectEqual(($0 as? QuickshotError)?.code, .pdfRenderFailed) }
    }
    func pdfDocuments() -> [Document] {
        let first = Fixture.document(), second = Document(cgImage: image())
        first.add(Annotation(tool: .box, start: CGPoint(x: 65, y: 140), end: CGPoint(x: 390, y: 425), ink: .red, width: 4))
        first.add(Annotation(tool: .arrow, start: CGPoint(x: 430, y: 390), end: CGPoint(x: 670, y: 310), ink: .blue, width: 4))
        first.add(Annotation(tool: .text, start: CGPoint(x: 480, y: 460), end: .zero, ink: .orange, fontSize: 32, text: "Screenshot ONE"))
        second.add(Annotation(tool: .text, start: CGPoint(x: 25, y: 35), end: .zero, ink: .black, fontSize: 12, text: "Screenshot TWO"))
        return [first, second]
    }
    func testPDFActualPagesTextOrderAndSnapshots() throws {
        let documents = pdfDocuments(), settings = PDFSettings(header: "Protocol VAL-001", footer: "Attachment - Revision 2")
        let snapshots = documents.map { $0.snapshot() }
        documents[0].delete(documents[0].annotations.last!.id)
        let data = try PDFExport.data(snapshots, settings: settings), pdf = try unwrap(PDFDocument(data: data))
        expectEqual(pdf.pageCount, 2)
        for index in 0..<2 {
            let page = try unwrap(pdf.page(at: index)), text = page.string ?? ""
            expectTrue(text.contains("Protocol VAL-001")); expectTrue(text.contains("Attachment - Revision 2"))
            expectTrue(text.contains("Page \(index+1) of 2"))
            expectTrue(text.contains(index == 0 ? "Screenshot ONE" : "Screenshot TWO"))
            expectFalse(text.contains(index == 0 ? "Screenshot TWO" : "Screenshot ONE"))
            expectTrue(abs(page.bounds(for: .mediaBox).width - 595.275590551) < 0.001)
        }
        let unnumbered = try unwrap(PDFDocument(data: PDFExport.data(snapshots, settings: PDFSettings(pageNumbers: false))))
        expectFalse((unnumbered.string ?? "").contains("Page 1 of"))
        let reversed = try unwrap(PDFDocument(data: PDFExport.data(Array(snapshots.reversed()), settings: settings)))
        expectTrue((reversed.page(at: 0)?.string ?? "").contains("Screenshot TWO"))
        expectTrue(snapshots[0].annotations.contains { $0.text == "Screenshot ONE" })
        expectFalse(snapshots[0].history.canUndo)
    }
    func testPDFActualFileFailureAndRetry() throws {
        let root = try privateHistoryDirectory(); defer { try? FileManager.default.removeItem(at: root) }
        let data = try PDFExport.data(pdfDocuments(), settings: PDFSettings(header: "Synthetic protocol"))
        let target = root.appendingPathComponent("evidence.pdf"), diagnostics = Diagnostics()
        try PDFExport.save(data, to: target, diagnostics: diagnostics)
        expectEqual(try Data(contentsOf: target), data)
        expectEqual(PDFDocument(url: target)?.pageCount, 2)
        expectThrows(try PDFExport.save(Data("invalid".utf8), to: target, diagnostics: diagnostics)) { expectEqual(($0 as? QuickshotError)?.code, .pdfRenderFailed) }
        expectEqual(try Data(contentsOf: target), data)
        for _ in 0..<3 { expectThrows(try PDFExport.save(data, to: root.appendingPathComponent("missing/evidence.pdf"), diagnostics: diagnostics)) { expectEqual(($0 as? QuickshotError)?.code, .pdfSaveFailed) } }
        expectTrue(diagnostics.needsAttention)
        diagnostics.finish("copy", diagnostics.begin("copy"), outcome: .success); expectTrue(diagnostics.needsAttention)
        try PDFExport.save(data, to: target, diagnostics: diagnostics)
        expectFalse(diagnostics.needsAttention); expectEqual(try Data(contentsOf: target), data)
        expectFalse(diagnostics.summary.contains("Synthetic protocol")); expectFalse(diagnostics.summary.contains(root.path))
    }
    func testPDFRenderFixtures() throws {
        // Stable synthetic artifacts for an independent Poppler/native visual
        // inspection. Source/user capture data never enters this evidence.
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/pdf-evidence")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for paper in PDFPaper.allCases {
            for landscape in [false, true] {
                let settings = PDFSettings(paper: paper, landscape: landscape, header: "Protocol VAL-001 - System screenshot evidence", footer: "Synthetic print attachment - Revision 2")
                try PDFExport.save(PDFExport.data(pdfDocuments(), settings: settings), to: root.appendingPathComponent("\(paper.rawValue)-\(landscape ? "landscape" : "portrait").pdf"))
            }
        }
        expectEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".pdf") }.count, 8)
    }
}
