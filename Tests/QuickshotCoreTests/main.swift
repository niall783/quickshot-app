import Foundation
import SQLite3
import Darwin

// Deliberately terminate a disposable SQLite writer before COMMIT. The parent
// verifies the production store recovers the journal on the next launch.
if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--interrupt-history" {
    var database: OpaquePointer?
    guard sqlite3_open(CommandLine.arguments[2], &database) == SQLITE_OK,
          sqlite3_exec(database, "PRAGMA cache_size=1; BEGIN IMMEDIATE; UPDATE screenshots SET original_png=zeroblob(131072)", nil, nil, nil) == SQLITE_OK else { exit(10) }
    _exit(9)
}

private var failures = 0
private var assertions = 0
struct CheckFailure: Error {}
func fail(_ message: String = "Check failed", file: StaticString = #filePath, line: UInt = #line) { failures += 1; print("FAIL \(file):\(line) \(message)") }
func expectTrue(_ value: @autoclosure () throws -> Bool, file: StaticString = #filePath, line: UInt = #line) {
    assertions += 1
    do { if try !value() { fail(file: file, line: line) } } catch { fail("Unexpected thrown error", file: file, line: line) }
}
func expectFalse(_ value: @autoclosure () -> Bool, file: StaticString = #filePath, line: UInt = #line) { expectTrue(!value(), file: file, line: line) }
func expectEqual<T: Equatable>(_ a: @autoclosure () throws -> T, _ b: @autoclosure () throws -> T, file: StaticString = #filePath, line: UInt = #line) { expectTrue(try a() == b(), file: file, line: line) }
func expectNotEqual<T: Equatable>(_ a: @autoclosure () throws -> T, _ b: @autoclosure () throws -> T, file: StaticString = #filePath, line: UInt = #line) { expectTrue(try a() != b(), file: file, line: line) }
func expectGreaterThan<T: Comparable>(_ a: T, _ b: T, file: StaticString = #filePath, line: UInt = #line) { expectTrue(a > b, file: file, line: line) }
func expectLessThan<T: Comparable>(_ a: T, _ b: T, file: StaticString = #filePath, line: UInt = #line) { expectTrue(a < b, file: file, line: line) }
func expectThrows(_ body: @autoclosure () throws -> Any, file: StaticString = #filePath, line: UInt = #line, check: (Error) -> Void) {
    assertions += 1
    do { _ = try body(); fail("Expected error", file: file, line: line) } catch { check(error) }
}
func unwrap<T>(_ value: T?) throws -> T { guard let value else { fail("Missing value"); throw CheckFailure() }; return value }
let suite = QuickshotCoreTests()
let tests: [(String, () throws -> Void)] = [
    ("PDF paper/layout/validation", suite.testPDFPaperLayoutAndValidation),
    ("PDF actual pages/text/order/snapshot", suite.testPDFActualPagesTextOrderAndSnapshots),
    ("PDF actual save/failure/retry", suite.testPDFActualFileFailureAndRetry),
    ("PDF rendered fixture artifacts", suite.testPDFRenderFixtures),
    ("History contract/private storage/restart", suite.testHistoryPersistenceContractAndRestart),
    ("History rollback/retry/delete", suite.testHistoryRollbackRetryAndDeleteBoundary),
    ("History corruption/schema/link rejection", suite.testHistoryCorruptionAndUnknownSchema),
    ("History interrupted writer/recovery", suite.testHistoryInterruptedTransactionRecovers),
    ("PNG dimensions/orientation", suite.testPNGPreservesPixelDimensionsAndOrientation),
    ("Box/arrow/text colours", suite.testBoxArrowAndTextFlattenWithChosenColour),
    ("Add/move/delete undo/redo", suite.testAddMoveDeleteUndoRedoUseProductionHistory),
    ("Text edit and history branch", suite.testTextEditUndoAndRedoBranch),
    ("Hit testing", suite.testHitTestingReverseBoxAndDiagonalArrow),
    ("Box and arrow resize contracts", suite.testBoxAndArrowResizeContracts),
    ("Text resize anchors and limits", suite.testTextResizeAnchorsAndLimits),
    ("Edited output and exact history", suite.testEditedOutputAndExactHistory),
    ("Atomic file boundary/recovery", suite.testRealAtomicFileBoundaryAndRetryAfterFailure),
    ("Isolated pasteboard", suite.testRealIsolatedPasteboardRoundTrip),
    ("Capture/image contracts", suite.testInvalidImageAndCaptureFailureContracts),
    ("Capture process arguments", suite.testCaptureArgumentsUseFileAndExplicitMode),
    ("Telemetry alert/recovery", suite.testTelemetryExpectedRejectionFailureAlertAndRecovery),
    ("Display P3 profile/primaries", suite.testDisplayP3ProfileAndPrimariesPreserved),
    ("Real process cleanup/cancellation", suite.testRealProcessAdapterCleanupAndCancellation),
    ("Measured renderer", suite.testSyntheticFixtureAndMeasuredRenderer)
]
for (name, test) in tests {
    let before = failures
    do { try test() } catch { fail("\(name): unexpected error") }
    print("\(before == failures ? "PASS" : "FAIL") \(name)")
}
print("\(tests.count) production-path tests, \(assertions) assertions, \(failures) failures")
exit(failures == 0 ? 0 : 1)
