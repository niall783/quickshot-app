import AppKit

public enum CaptureMode: String { case region, window, screen
    public func arguments(output: URL) -> [String] {
        let mode: [String]
        switch self { case .region: mode = ["-i", "-s"]; case .window: mode = ["-i", "-w", "-o"]; case .screen: mode = ["-m"] }
        return ["-x", "-t", "png"] + mode + [output.path]
    }
}
public enum CaptureResult { case captured(Document), cancelled, failed(QuickshotError) }
public final class CaptureService {
    private var process: Process?
    public var isCapturing: Bool { process != nil }
    private let executableURL: URL
    private let temporaryRoot: URL
    public init(executableURL: URL = URL(fileURLWithPath: "/usr/sbin/screencapture"), temporaryRoot: URL = FileManager.default.temporaryDirectory) {
        self.executableURL = executableURL; self.temporaryRoot = temporaryRoot
    }
    public static func load(output: URL, exitStatus: Int32, interactive: Bool) -> CaptureResult {
        if FileManager.default.fileExists(atPath: output.path) {
            return decode(data: try? Data(contentsOf: output), exists: true, exitStatus: exitStatus, interactive: interactive)
        }
        return decode(data: nil, exists: false, exitStatus: exitStatus, interactive: interactive)
    }
    private static func decode(data: Data?, exists: Bool, exitStatus: Int32, interactive: Bool) -> CaptureResult {
        if exists {
            guard exitStatus == 0 else { return .failed(QuickshotError(.captureFailed)) }
            guard let data else { return .failed(QuickshotError(.imageUnreadable)) }
            do { return .captured(try Document(data: data)) }
            catch { return .failed(QuickshotError(.imageUnreadable)) }
        }
        // Apple's selector exits with 1 on Escape. Noninteractive failures are errors.
        if interactive && (exitStatus == 0 || exitStatus == 1) { return .cancelled }
        return .failed(QuickshotError(.captureFailed))
    }
    public func start(_ mode: CaptureMode, completion: @escaping (CaptureResult) -> Void) {
        guard process == nil else { return }
        let directory = temporaryRoot.appendingPathComponent("quickshot-\(UUID().uuidString)", isDirectory: true)
        do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]) }
        catch { completion(.failed(QuickshotError(.captureLaunch))); return }
        let output = directory.appendingPathComponent("capture.png")
        let task = Process(); task.executableURL = executableURL
        task.arguments = mode.arguments(output: output)
        task.standardOutput = FileHandle.nullDevice; task.standardError = FileHandle.nullDevice
        task.terminationHandler = { [weak self] task in
            let exists = FileManager.default.fileExists(atPath: output.path)
            let data = exists ? try? Data(contentsOf: output) : nil
            // Remove capture pixels before signaling completion, including orderly quit.
            try? FileManager.default.removeItem(at: directory)
            DispatchQueue.main.async {
                let result = Self.decode(data: data, exists: exists, exitStatus: task.terminationStatus, interactive: mode != .screen)
                self?.process = nil; completion(result)
            }
        }
        process = task
        do { try task.run() }
        catch {
            process = nil; try? FileManager.default.removeItem(at: directory)
            completion(.failed(QuickshotError(.captureLaunch)))
        }
    }
    public func cancel() { process?.terminate() }
}
