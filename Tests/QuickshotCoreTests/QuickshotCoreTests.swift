import AppKit
@testable import QuickshotCore

final class QuickshotCoreTests {
    func image() -> CGImage {
        let ctx = CGContext(data: nil, width: 120, height: 80, bitsPerComponent: 8, bytesPerRow: 480, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(NSColor.white.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
        ctx.setFillColor(NSColor.blue.cgColor); ctx.fill(CGRect(x: 0, y: 60, width: 120, height: 20))
        ctx.setFillColor(NSColor.green.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        return ctx.makeImage()!
    }
    func bitmap(_ data: Data) throws -> NSBitmapImageRep { try unwrap(NSBitmapImageRep(data: data)) }
    func color(_ bitmap: NSBitmapImageRep, _ x: Int, _ y: Int) throws -> NSColor { try unwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)) }
    func testPNGPreservesPixelDimensionsAndOrientation() throws {
        let doc = Document(cgImage: image())
        let png = try bitmap(Renderer.png(doc))
        expectEqual(png.pixelsWide, 120); expectEqual(png.pixelsHigh, 80)
        let top = try color(png, 60, 5), bottom = try color(png, 5, 75)
        expectGreaterThan(top.blueComponent, 0.9); expectLessThan(top.redComponent, 0.1)
        expectGreaterThan(bottom.greenComponent, 0.9); expectLessThan(bottom.blueComponent, 0.1)
    }
    func testBoxArrowAndTextFlattenWithChosenColour() throws {
        let doc = Document(cgImage: image())
        doc.add(Annotation(tool: .box, start: CGPoint(x: 30, y: 30), end: CGPoint(x: 85, y: 65), ink: .red, width: 4))
        doc.add(Annotation(tool: .arrow, start: CGPoint(x: 40, y: 45), end: CGPoint(x: 75, y: 45), ink: .black, width: 3))
        let baseline = try Renderer.png(doc)
        let png = try bitmap(baseline)
        let red = try color(png, 30, 40), black = try color(png, 55, 45)
        expectGreaterThan(red.redComponent, 0.8); expectLessThan(red.greenComponent, 0.3)
        expectLessThan(black.redComponent, 0.1)
        doc.add(Annotation(tool: .text, start: CGPoint(x: 40, y: 20), end: .zero, ink: .blue, fontSize: 18, text: "Hi"))
        expectNotEqual(baseline, try Renderer.png(doc))
        expectEqual(try bitmap(Renderer.png(doc)).pixelsWide, 120)
    }
    func testAddMoveDeleteUndoRedoUseProductionHistory() {
        let doc = Document(cgImage: image())
        let arrow = Annotation(tool: .arrow, start: CGPoint(x: 10, y: 20), end: CGPoint(x: 60, y: 50))
        doc.add(arrow); doc.update(arrow.moved(dx: 10, dy: 5)); doc.delete(arrow.id)
        expectTrue(doc.annotations.isEmpty)
        doc.history.undo(); expectEqual(doc.annotations.first?.start, CGPoint(x: 20, y: 25))
        doc.history.undo(); expectEqual(doc.annotations, [arrow])
        doc.history.undo(); expectTrue(doc.annotations.isEmpty)
        doc.history.redo(); expectEqual(doc.annotations, [arrow])
    }
    func testTextEditUndoAndRedoBranch() {
        let doc = Document(cgImage: image())
        var text = Annotation(tool: .text, start: .zero, end: .zero, text: "Before")
        doc.add(text); text.text = "After"; doc.update(text)
        doc.history.undo(); expectEqual(doc.annotations.first?.text, "Before")
        doc.add(Annotation(tool: .box, start: .zero, end: CGPoint(x: 20, y: 20)))
        expectFalse(doc.history.canRedo)
    }
    func testHitTestingReverseBoxAndDiagonalArrow() {
        let box = Annotation(tool: .box, start: CGPoint(x: 90, y: 70), end: CGPoint(x: 30, y: 20))
        expectTrue(box.hit(CGPoint(x: 30, y: 45), tolerance: 4)); expectFalse(box.hit(CGPoint(x: 60, y: 45), tolerance: 4))
        let arrow = Annotation(tool: .arrow, start: .zero, end: CGPoint(x: 100, y: 100))
        expectTrue(arrow.hit(CGPoint(x: 50, y: 50), tolerance: 4)); expectFalse(arrow.hit(CGPoint(x: 50, y: 10), tolerance: 4))
    }
    func testRealAtomicFileBoundaryAndRetryAfterFailure() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let doc = Document(cgImage: image()); doc.add(Annotation(tool: .box, start: CGPoint(x: 30, y: 30), end: CGPoint(x: 80, y: 60)))
        let expected = doc.annotations
        expectThrows(try Output.save(doc, to: dir.appendingPathComponent("missing/image.png"))) { expectEqual(($0 as? QuickshotError)?.code, .saveFailed) }
        expectEqual(doc.annotations, expected)
        let output = dir.appendingPathComponent("image.png")
        try Output.save(doc, to: output)
        let loaded = try Document(data: Data(contentsOf: output)); expectEqual(loaded.pixelSize, doc.pixelSize)
        try Output.save(doc, to: output); expectEqual(try Data(contentsOf: output), try Renderer.png(doc))
        expectEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["image.png"])
    }
    func testRealIsolatedPasteboardRoundTrip() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("quickshot-test-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let doc = Document(cgImage: image()); try Output.copy(doc, to: pasteboard)
        let data = try unwrap(pasteboard.data(forType: .png))
        expectEqual(try Document(data: data).pixelSize, doc.pixelSize)
        expectEqual(data, try Renderer.png(doc))
    }
    func testInvalidImageAndCaptureFailureContracts() throws {
        expectThrows(try Document(data: Data("bad".utf8))) { expectEqual(($0 as? QuickshotError)?.code, .imageUnreadable) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let output = dir.appendingPathComponent("capture.png")
        if case .cancelled = CaptureService.load(output: output, exitStatus: 1, interactive: true) {} else { fail("Escape must cancel") }
        if case .failed(let error) = CaptureService.load(output: output, exitStatus: 1, interactive: false) { expectEqual(error.code, .captureFailed) } else { fail() }
        try Data("bad".utf8).write(to: output)
        if case .failed(let error) = CaptureService.load(output: output, exitStatus: 0, interactive: true) { expectEqual(error.code, .imageUnreadable) } else { fail() }
        try Renderer.png(Document(cgImage: image())).write(to: output)
        if case .captured(let doc) = CaptureService.load(output: output, exitStatus: 0, interactive: true) { expectEqual(doc.pixelSize.width, 120) } else { fail() }
    }
    func testCaptureArgumentsUseFileAndExplicitMode() {
        let url = URL(fileURLWithPath: "/tmp/synthetic fixture.png")
        expectEqual(CaptureMode.region.arguments(output: url), ["-x", "-t", "png", "-i", "-s", url.path])
        expectTrue(CaptureMode.window.arguments(output: url).contains("-w"))
        expectTrue(CaptureMode.screen.arguments(output: url).contains("-m"))
    }
    func testTelemetryExpectedRejectionFailureAlertAndRecovery() {
        let d = Diagnostics()
        d.finish("capture", d.begin("capture"), outcome: .rejected, code: .capturePermission)
        expectEqual(d.consecutiveFailures, 0)
        for _ in 0..<3 { d.finish("save", d.begin("save"), outcome: .failure, code: .saveFailed) }
        expectTrue(d.needsAttention); expectEqual(d.attempts, 4)
        d.finish("save", d.begin("save"), outcome: .success)
        expectFalse(d.needsAttention); expectEqual(d.outcomes[.failure], 3); expectEqual(d.outcomes[.success], 1)
        expectFalse(d.summary.contains("/tmp"))
    }
    func testDisplayP3ProfileAndPrimariesPreserved() throws {
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(colorSpace: space, components: [1, 0, 0, 1])!); context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let doc = Document(cgImage: context.makeImage()!)
        let data = try Renderer.png(doc)
        let decoded = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(data as CFData, nil)!, 0, nil)!
        expectEqual(decoded.colorSpace?.name, space.name)
        // NSBitmapImageRep.colorAt labels returned NSColor as device RGB on this OS.
        // Validate encoded profile plus raw channels, avoiding that consumer conversion.
        let bitmap = try unwrap(NSBitmapImageRep(data: data))
        var pixel = [Int](repeating: 0, count: 4)
        bitmap.getPixel(&pixel, atX: 3, y: 3)
        expectEqual(pixel, [255, 0, 0, 255])
        let root = try privateHistoryDirectory(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try HistoryStore(directory: root)
        let record = try store.create(doc), reopened = try store.load(record.id)
        expectEqual(reopened.cgImage.colorSpace?.name, space.name)
        expectEqual(try Renderer.png(reopened), data)
    }
    func testRealProcessAdapterCleanupAndCancellation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = root.appendingPathComponent("fixture.png")
        try Renderer.png(Document(cgImage: image())).write(to: fixture)
        let script = root.appendingPathComponent("capture-fixture")
        let scriptBody = "#!/bin/sh\nfor output; do :; done\n/bin/cp '" + fixture.path + "' \"$output\"\n"
        try scriptBody.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let service = CaptureService(executableURL: script, temporaryRoot: root)
        var completed = false
        service.start(.region) { result in
            if case .captured(let doc) = result { expectEqual(doc.pixelSize.width, 120) } else { fail("Fixture process did not load") }
            completed = true
        }
        let cleanupDeadline = Date().addingTimeInterval(3)
        while try Date() < cleanupDeadline && (FileManager.default.contentsOfDirectory(atPath: root.path)).contains(where: { $0.hasPrefix("quickshot-") }) { Thread.sleep(forTimeInterval: 0.01) }
        // Main queue is deliberately blocked: cleanup must precede its completion callback.
        expectFalse(completed)
        expectTrue(try !FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix("quickshot-") })
        let deadline = Date().addingTimeInterval(3)
        while !completed && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        expectTrue(completed); expectFalse(service.isCapturing)
        expectTrue(try !FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix("quickshot-") })
        try (scriptBody + "exec /bin/sleep 10\n").write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        completed = false
        service.start(.region) { _ in completed = true }
        let captureDirectory = try unwrap(FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix("quickshot-") })
        expectEqual((try FileManager.default.attributesOfItem(atPath: captureDirectory.path)[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1)); service.cancel()
        let cancelDeadline = Date().addingTimeInterval(3)
        while !completed && Date() < cancelDeadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        expectTrue(completed); expectFalse(service.isCapturing)
        expectTrue(try !FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix("quickshot-") })
        let missing = CaptureService(executableURL: root.appendingPathComponent("missing"), temporaryRoot: root)
        var launchFailed = false
        missing.start(.region) { result in
            if case .failed(let error) = result { launchFailed = error.code == .captureLaunch }
        }
        expectTrue(launchFailed)
        expectTrue(try !FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix("quickshot-") })
    }
    func testBoxAndArrowResizeContracts() {
        let box = Annotation(tool: .box, start: CGPoint(x: 300, y: 250), end: CGPoint(x: 100, y: 80), ink: .green, width: 8)
        expectEqual(box.resizeHandles.count, 4)
        let cases: [(Annotation.Handle, CGPoint, CGRect)] = [
            (.topLeft, CGPoint(x: 40, y: 30), CGRect(x: 40, y: 30, width: 260, height: 220)),
            (.topRight, CGPoint(x: 400, y: 30), CGRect(x: 100, y: 30, width: 300, height: 220)),
            (.bottomLeft, CGPoint(x: 40, y: 350), CGRect(x: 40, y: 80, width: 260, height: 270)),
            (.bottomRight, CGPoint(x: 400, y: 350), CGRect(x: 100, y: 80, width: 300, height: 270))]
        for (handle, point, expected) in cases {
            let resized = box.resized(using: handle, to: point)
            expectEqual(resized.rect, expected); expectEqual(resized.id, box.id)
            expectEqual(resized.ink, .green); expectEqual(resized.width, 8)
        }
        expectEqual(box.resized(using: .topLeft, to: CGPoint(x: 350, y: 300)).rect, CGRect(x: 300, y: 250, width: 50, height: 50))
        expectEqual(box.resized(using: .topLeft, to: CGPoint(x: 100, y: 80)), box)
        let arrow = Annotation(tool: .arrow, start: CGPoint(x: 80, y: 200), end: CGPoint(x: 300, y: 80), ink: .blue, width: 4)
        let movedStart = arrow.resized(using: .start, to: CGPoint(x: 30, y: 40))
        expectEqual(movedStart.start, CGPoint(x: 30, y: 40)); expectEqual(movedStart.end, arrow.end)
        let movedEnd = arrow.resized(using: .end, to: CGPoint(x: 350, y: 250))
        expectEqual(movedEnd.start, arrow.start); expectEqual(movedEnd.end, CGPoint(x: 350, y: 250))
        expectEqual(movedEnd.id, arrow.id); expectEqual(movedEnd.ink, .blue); expectEqual(movedEnd.width, 4)
        expectEqual(arrow.resized(using: .end, to: CGPoint(x: CGFloat.nan, y: 20)), arrow)
    }
    func testTextResizeAnchorsAndLimits() {
        let text = Annotation(tool: .text, start: CGPoint(x: 120, y: 180), end: .zero, ink: .orange, fontSize: 28, text: "Keep this text\nSecond line")
        let corners = text.resizeHandles
        for (index, entry) in corners.enumerated() {
            let anchor = corners[3-index].point
            let target = CGPoint(x: anchor.x+(entry.point.x-anchor.x)*2, y: anchor.y+(entry.point.y-anchor.y)*2)
            let resized = text.resized(using: entry.handle, to: target)
            expectEqual(resized.fontSize, 56); expectEqual(resized.text, text.text); expectEqual(resized.ink, text.ink); expectEqual(resized.id, text.id)
            let fixed = resized.resizeHandles[3-index].point
            expectLessThan(hypot(fixed.x-anchor.x, fixed.y-anchor.y), 0.001)
            expectEqual(text.resized(using: entry.handle, to: entry.point), text)
        }
        expectEqual(text.resized(using: .bottomRight, to: text.start).fontSize, 8)
        expectEqual(text.resized(using: .bottomRight, to: CGPoint(x: 100000, y: 100000)).fontSize, 288)
    }
    func testEditedOutputAndExactHistory() throws {
        let doc = Fixture.document()
        let arrow = Annotation(tool: .arrow, start: CGPoint(x: 100, y: 220), end: CGPoint(x: 300, y: 220), ink: .red)
        doc.add(arrow); doc.history.removeAllActions()
        let originalPNG = try Renderer.png(doc)
        var edited = arrow.resized(using: .end, to: CGPoint(x: 500, y: 400)); edited.ink = .blue; edited.width = 8
        doc.update(edited)
        let editedPNG = try Renderer.png(doc)
        expectNotEqual(editedPNG, originalPNG)
        expectEqual(try Document(data: editedPNG).pixelSize, doc.pixelSize)
        doc.history.undo(); expectEqual(doc.annotations, [arrow]); expectEqual(try Renderer.png(doc), originalPNG)
        doc.history.redo(); expectEqual(doc.annotations, [edited]); expectEqual(try Renderer.png(doc), editedPNG)
        doc.update(edited); doc.history.undo(); expectEqual(doc.annotations, [arrow]); expectFalse(doc.history.canUndo)
    }
    func testSyntheticFixtureAndMeasuredRenderer() throws {
        let doc = Fixture.document()
        for i in 0..<15 { doc.add(Annotation(tool: .arrow, start: CGPoint(x: 50, y: 150+i*20), end: CGPoint(x: 450, y: 150+i*20))) }
        let start = Date()
        for _ in 0..<10 { _ = try Renderer.png(doc) }
        print("MEASUREMENT synthetic 960x600 + 15 arrows PNG mean_ms=\(Date().timeIntervalSince(start)*100)")
        expectEqual(try Document(data: Renderer.png(doc)).pixelSize, CGSize(width: 960, height: 600))
    }
}
