import Foundation
import os

public enum Outcome: String { case success, cancelled, rejected, failure }
public final class Diagnostics {
    public static let shared = Diagnostics()
    private let logger = Logger(subsystem: "com.quickshot.app", category: "workflow")
    public private(set) var attempts = 0
    public private(set) var outcomes: [Outcome: Int] = [:]
    private var failuresByOperation: [String: Int] = [:]
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.3.0"
    public var consecutiveFailures: Int { failuresByOperation.values.max() ?? 0 }
    public var needsAttention: Bool { consecutiveFailures >= 3 }
    public var onChange: (() -> Void)?
    public init() {}
    public func begin(_ operation: String) -> (UUID, Date) {
        attempts += 1
        let id = UUID()
        logger.info("operation=\(operation, privacy: .public) stage=attempt request=\(id.uuidString, privacy: .public) version=\(self.version, privacy: .public)")
        onChange?(); return (id, Date())
    }
    public func finish(_ operation: String, _ attempt: (UUID, Date), outcome: Outcome, code: ErrorCode? = nil, stage: String? = nil) {
        outcomes[outcome, default: 0] += 1
        if outcome == .failure { failuresByOperation[operation, default: 0] += 1 }
        else if outcome == .success { failuresByOperation[operation] = 0 }
        let ms = Int(Date().timeIntervalSince(attempt.1)*1000)
        let code = code?.rawValue ?? "NONE"
        let record = "operation=\(operation) stage=\(stage ?? (outcome == .failure ? code : "completed")) outcome=\(outcome.rawValue) code=\(code) request=\(attempt.0.uuidString) duration_ms=\(ms) version=\(version)"
        if outcome == .failure { logger.error("\(record, privacy: .public)") }
        else { logger.info("\(record, privacy: .public)") }
        onChange?()
    }
    public var summary: String {
        "This session\n\nAttempts: \(attempts)\nSucceeded: \(outcomes[.success, default: 0])\nCancelled: \(outcomes[.cancelled, default: 0])\nNot allowed or busy: \(outcomes[.rejected, default: 0])\nUnexpected problems: \(outcomes[.failure, default: 0])\n\n" + (needsAttention ? "Several actions couldn’t finish. Check Screen Recording access, screenshot history or your save location, then try again.\n\n" : "") + "Diagnostics contain no images, annotation text or file paths. For support, inspect com.quickshot.app in Console."
    }
}
