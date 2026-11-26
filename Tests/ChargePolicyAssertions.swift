// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

extension TestSuite {
    func assertTrue(_ value: Bool, _ message: String = "",
        file: StaticString = #filePath, line: UInt = #line) {
        expect(value, message.isEmpty ? "expected true" : message, file: file, line: line)
    }

    func assertFalse(_ value: Bool, _ message: String = "",
        file: StaticString = #filePath, line: UInt = #line) {
        expect(!value, message.isEmpty ? "expected false" : message, file: file, line: line)
    }

    func assertEqual<T: Equatable>(_ lhs: T, _ rhs: T, _ message: String = "",
        file: StaticString = #filePath, line: UInt = #line) {
        expect(lhs == rhs, message.isEmpty ? "got \(lhs), expected \(rhs)" : message, file: file, line: line)
    }

    func assertGreaterThan<T: Comparable>(_ lhs: T, _ rhs: T, _ message: String = "",
        file: StaticString = #filePath, line: UInt = #line) {
        expect(lhs > rhs, message.isEmpty ? "expected \(lhs) > \(rhs)" : message, file: file, line: line)
    }

    func assertGreaterThanOrEqual<T: Comparable>(_ lhs: T, _ rhs: T, _ message: String = "",
        file: StaticString = #filePath, line: UInt = #line) {
        expect(lhs >= rhs, message.isEmpty ? "expected \(lhs) ≥ \(rhs)" : message, file: file, line: line)
    }

    func assertLessThan<T: Comparable>(_ lhs: T, _ rhs: T, _ message: String = "",
        file: StaticString = #filePath, line: UInt = #line) {
        expect(lhs < rhs, message.isEmpty ? "expected \(lhs) < \(rhs)" : message, file: file, line: line)
    }

    func assertLessThanOrEqual<T: Comparable>(_ lhs: T, _ rhs: T, _ message: String = "",
        file: StaticString = #filePath, line: UInt = #line) {
        expect(lhs <= rhs, message.isEmpty ? "expected \(lhs) ≤ \(rhs)" : message, file: file, line: line)
    }

    func assertNil<T>(_ value: T?, _ message: String = "",
        file: StaticString = #filePath, line: UInt = #line) {
        expect(value == nil, message.isEmpty ? "expected nil" : message, file: file, line: line)
    }

    func assertNotNil<T>(_ value: T?, _ message: String = "",
        file: StaticString = #filePath, line: UInt = #line) {
        expect(value != nil, message.isEmpty ? "expected a value" : message, file: file, line: line)
    }
}
