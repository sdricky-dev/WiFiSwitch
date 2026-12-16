import Foundation

// The command-line tools installation on some Macs does not ship XCTest. These tests use a
// tiny XCTest-style harness so they can run anywhere Swift can build this package.

protocol SelfTestCase: AnyObject {
    init()
    func setUp() throws
    func tearDown() throws
}

extension SelfTestCase {
    func setUp() throws {}
    func tearDown() throws {}
}

struct SelfTestFailure: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}

private(set) var selfTestFailures: [String] = []
private(set) var selfTestPassed = 0
private var selfTestCurrent = "<none>"

private func describe(_ file: StaticString, _ line: UInt) -> String {
    let name = URL(fileURLWithPath: "\(file)").lastPathComponent
    return "\(name):\(line)"
}

private func recordFailure(_ message: String, file: StaticString, line: UInt) {
    selfTestFailures.append("[\(describe(file, line))] \(selfTestCurrent): \(message)")
}

func runSelfTest<C: SelfTestCase>(_ type: C.Type, _ name: String, _ body: (C) throws -> Void) {
    let test = C()
    selfTestCurrent = name
    do {
        try test.setUp()
        try body(test)
        try test.tearDown()
        selfTestPassed += 1
        print("✓ \(name)")
    } catch {
        try? test.tearDown()
        recordFailure("抛出未处理错误：\(error)", file: #filePath, line: #line)
        print("✗ \(name) — \(error)")
    }
}

func XCTAssertTrue(
    _ expression: @autoclosure () throws -> Bool,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        if try !expression() {
            recordFailure("XCTAssertTrue 失败。\(message())", file: file, line: line)
        }
    } catch {
        recordFailure("XCTAssertTrue 表达式抛出错误：\(error)。\(message())", file: file, line: line)
    }
}

func XCTAssertFalse(
    _ expression: @autoclosure () throws -> Bool,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        if try expression() {
            recordFailure("XCTAssertFalse 失败。\(message())", file: file, line: line)
        }
    } catch {
        recordFailure("XCTAssertFalse 表达式抛出错误：\(error)。\(message())", file: file, line: line)
    }
}

func XCTAssertEqual<T: Equatable>(
    _ expression1: @autoclosure () throws -> T,
    _ expression2: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        let lhs = try expression1()
        let rhs = try expression2()
        if lhs != rhs {
            recordFailure("XCTAssertEqual 失败：实际 \(lhs)，期望 \(rhs)。\(message())", file: file, line: line)
        }
    } catch {
        recordFailure("XCTAssertEqual 表达式抛出错误：\(error)。\(message())", file: file, line: line)
    }
}

func XCTAssertNil<T>(
    _ expression: @autoclosure () throws -> T?,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        if try expression() != nil {
            recordFailure("XCTAssertNil 失败：值不为 nil。\(message())", file: file, line: line)
        }
    } catch {
        recordFailure("XCTAssertNil 表达式抛出错误：\(error)。\(message())", file: file, line: line)
    }
}

func XCTAssertNotNil<T>(
    _ expression: @autoclosure () throws -> T?,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        if try expression() == nil {
            recordFailure("XCTAssertNotNil 失败：值为 nil。\(message())", file: file, line: line)
        }
    } catch {
        recordFailure("XCTAssertNotNil 表达式抛出错误：\(error)。\(message())", file: file, line: line)
    }
}

func XCTFail(
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    recordFailure("XCTFail：\(message())", file: file, line: line)
}

func XCTUnwrap<T>(
    _ expression: @autoclosure () throws -> T?,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) throws -> T {
    do {
        if let value = try expression() {
            return value
        }
    } catch {
        recordFailure("XCTUnwrap 表达式抛出错误：\(error)。\(message())", file: file, line: line)
        throw error
    }
    recordFailure("XCTUnwrap 得到 nil。\(message())", file: file, line: line)
    throw SelfTestFailure(message: "XCTUnwrap 得到 nil。\(message())")
}

func XCTAssertThrowsError<T>(
    _ expression: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line,
    _ errorHandler: (Error) -> Void = { _ in }
) {
    do {
        _ = try expression()
        recordFailure("XCTAssertThrowsError 失败：表达式没有抛出错误。\(message())", file: file, line: line)
    } catch {
        errorHandler(error)
    }
}

func XCTAssertNoThrow<T>(
    _ expression: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        _ = try expression()
    } catch {
        recordFailure("XCTAssertNoThrow 失败：抛出错误 \(error)。\(message())", file: file, line: line)
    }
}
