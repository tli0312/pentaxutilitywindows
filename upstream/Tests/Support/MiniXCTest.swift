import Foundation

// A tiny stand-in for the parts of XCTest these tests use, so they run with
// only the Xcode Command Line Tools (which have no XCTest): `swift run RunTests`.
// The test files are written as XCTest tests, so they can move back to
// XCTest or Swift Testing later with no changes beyond the import.

class XCTestCase {
    required init() {}
}

/// Collects failures from every check.
final class TestLog: @unchecked Sendable {
    static let shared = TestLog()
    private let lock = NSLock()
    private var failures: [String] = []
    private var current = ""
    private var started = 0

    func begin(_ name: String) {
        lock.lock(); current = name; started += 1; lock.unlock()
    }

    /// How many tests have been run.
    var testCount: Int {
        lock.lock(); defer { lock.unlock() }
        return started
    }

    func fail(_ text: String, file: StaticString, line: UInt) {
        lock.lock()
        let entry = "\(file):\(line): error: \(current): \(text)"
        failures.append(entry)
        lock.unlock()
        print(entry)
    }

    var failureCount: Int {
        lock.lock(); defer { lock.unlock() }
        return failures.count
    }
}

private func note(_ message: String) -> String { message.isEmpty ? "" : " - \(message)" }

func XCTFail(_ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    TestLog.shared.fail("failed\(note(message))", file: file, line: line)
}

func XCTAssertEqual<T: Equatable>(_ expression1: @autoclosure () throws -> T,
                                  _ expression2: @autoclosure () throws -> T,
                                  _ message: @autoclosure () -> String = "",
                                  file: StaticString = #filePath, line: UInt = #line) {
    do {
        let a = try expression1()
        let b = try expression2()
        if a != b {
            TestLog.shared.fail("(\(String(describing: a))) is not equal to (\(String(describing: b)))\(note(message()))", file: file, line: line)
        }
    } catch {
        TestLog.shared.fail("threw \(error)\(note(message()))", file: file, line: line)
    }
}

func XCTAssertTrue(_ expression: @autoclosure () throws -> Bool,
                   _ message: @autoclosure () -> String = "",
                   file: StaticString = #filePath, line: UInt = #line) {
    do {
        if try !expression() { TestLog.shared.fail("is not true\(note(message()))", file: file, line: line) }
    } catch {
        TestLog.shared.fail("threw \(error)\(note(message()))", file: file, line: line)
    }
}

func XCTAssertFalse(_ expression: @autoclosure () throws -> Bool,
                    _ message: @autoclosure () -> String = "",
                    file: StaticString = #filePath, line: UInt = #line) {
    do {
        if try expression() { TestLog.shared.fail("is not false\(note(message()))", file: file, line: line) }
    } catch {
        TestLog.shared.fail("threw \(error)\(note(message()))", file: file, line: line)
    }
}

func XCTAssertNil(_ expression: @autoclosure () throws -> Any?,
                  _ message: @autoclosure () -> String = "",
                  file: StaticString = #filePath, line: UInt = #line) {
    do {
        if let value = try expression() {
            TestLog.shared.fail("(\(String(describing: value))) is not nil\(note(message()))", file: file, line: line)
        }
    } catch {
        TestLog.shared.fail("threw \(error)\(note(message()))", file: file, line: line)
    }
}

func XCTAssertThrowsError<T>(_ expression: @autoclosure () throws -> T,
                             _ message: @autoclosure () -> String = "",
                             file: StaticString = #filePath, line: UInt = #line,
                             _ errorHandler: (Error) -> Void = { _ in }) {
    do {
        _ = try expression()
        TestLog.shared.fail("did not throw\(note(message()))", file: file, line: line)
    } catch {
        errorHandler(error)
    }
}

/// Runs one test and reports it.
func runTest(_ name: String, _ body: () async throws -> Void) async {
    TestLog.shared.begin(name)
    let before = TestLog.shared.failureCount
    let start = Date()
    do {
        try await body()
    } catch {
        TestLog.shared.fail("threw \(error)", file: #filePath, line: #line)
    }
    let ms = Int(Date().timeIntervalSince(start) * 1000)
    print("\(TestLog.shared.failureCount == before ? "passed" : "FAILED") \(name) (\(ms) ms)")
}
