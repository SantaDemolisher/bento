// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Carbon.HIToolbox
import Foundation

enum SuperKeySource: String, CaseIterable, Identifiable {
    case capsLock, rightCommand, rightOption, rightControl, rightShift

    var id: String { rawValue }

    static func sanitized(_ raw: String?) -> SuperKeySource {
        raw.flatMap(SuperKeySource.init(rawValue:)) ?? .capsLock
    }

    var usage: UInt64 {
        switch self {
        case .capsLock: 0x700000039
        case .rightControl: 0x7000000E4
        case .rightShift: 0x7000000E5
        case .rightOption: 0x7000000E6
        case .rightCommand: 0x7000000E7
        }
    }

    var systemImage: String {
        switch self {
        case .capsLock: "capslock"
        case .rightCommand: "command"
        case .rightOption: "option"
        case .rightControl: "control"
        case .rightShift: "shift"
        }
    }

    var keyCode: Int64 {
        switch self {
        case .capsLock: Int64(kVK_CapsLock)
        case .rightCommand: Int64(kVK_RightCommand)
        case .rightOption: Int64(kVK_RightOption)
        case .rightControl: Int64(kVK_RightControl)
        case .rightShift: Int64(kVK_RightShift)
        }
    }

    var symbol: String? {
        switch self {
        case .capsLock: nil
        case .rightCommand: "⌘"
        case .rightOption: "⌥"
        case .rightControl: "⌃"
        case .rightShift: "⇧"
        }
    }
}

/// What a tap of the super key on its own does, when no other key was pressed
/// while it was held.
enum SuperKeySoloAction: String, CaseIterable, Identifiable {
    case none, capsLock, inputSource, escape

    var id: String { rawValue }

    static func sanitized(_ raw: String?) -> SuperKeySoloAction {
        guard let raw, let action = SuperKeySoloAction(rawValue: raw) else { return .none }
        return action
    }
}

/// One key mapping table entry, as HID usage values.
struct SuperKeyMapping: Equatable {
    let source: UInt64
    let destination: UInt64
}

/// Why the key mapping could not be applied, shown in Settings.
enum SuperKeyMappingFailure: Equatable, CaseIterable {
    case foreignMapping
    /// hidutil refused the read, the write, or the readback.
    case systemRefused
    case keyboardTapRefused
}

/// The pure half of the super key: the mapping table and the per-event state
/// machine. Caps Lock is a lock above the driver, so it must be remapped to an
/// ordinary key before it can be held at all.
enum SuperKeySupport {
    static let defaultModifiers: GlobalShortcutModifiers = .validMask

    static var defaultModifierStorageValue: String {
        storageValue(for: defaultModifiers)
    }

    static func modifiers(from storedValue: String?) -> GlobalShortcutModifiers {
        guard let storedValue else { return defaultModifiers }
        var modifiers: GlobalShortcutModifiers = []
        for token in storedValue.split(separator: "+", omittingEmptySubsequences: false) {
            switch token {
            case "control": modifiers.insert(.control)
            case "option": modifiers.insert(.option)
            case "shift": modifiers.insert(.shift)
            case "command": modifiers.insert(.command)
            default: return defaultModifiers
            }
        }
        return modifiers.hasPrimaryModifier ? modifiers : defaultModifiers
    }

    static func storageValue(for modifiers: GlobalShortcutModifiers) -> String {
        let sanitized = modifiers.intersection(.validMask)
        return (sanitized.hasPrimaryModifier ? sanitized : defaultModifiers)
            .storageTokens.joined(separator: "+")
    }

    /// F18: a standard key no portable keyboard carries.
    static let triggerUsage: UInt64 = 0x70000006D
    static let userMappingProperty = "UserKeyMapping"

    static let triggerKeyCode: Int64 = 79

    enum HeldKeyWatchdogOutcome {
        case reArm
        case forget
    }

    /// A hold survives its deadline only if the key is physically down, the
    /// state still thinks it is held, and the tap is alive.
    static func heldKeyWatchdogOutcome(physicalKeyDown: Bool,
                                       stateThinksHeld: Bool,
                                       tapAlive: Bool) -> HeldKeyWatchdogOutcome {
        (physicalKeyDown && stateThinksHeld && tapAlive) ? .reArm : .forget
    }

    // MARK: - Key mapping table

    /// The table to write; only this feature's own entries are ever removed.
    static func mappings(enablingSuperKey enabled: Bool,
                         existing: [SuperKeyMapping],
                         source: SuperKeySource = .capsLock,
                         ownedSource: SuperKeySource? = nil) -> [SuperKeyMapping] {
        guard enabled || ownedSource != nil else { return existing }
        let others = existing.filter { !isOwnedMapping($0, source: ownedSource) }
        guard enabled else { return others }
        guard !hasMappingConflict(in: existing, source: source, ownedSource: ownedSource)
        else { return existing }
        return [SuperKeyMapping(source: source.usage, destination: triggerUsage)] + others
    }

    /// A mapping shaped like ours is owned only when the persistent marker
    /// says we wrote it; otherwise it is someone else's and activation refuses.
    static func hasMappingConflict(in mappings: [SuperKeyMapping],
                                   source: SuperKeySource = .capsLock,
                                   ownedSource: SuperKeySource? = nil) -> Bool {
        mappings.contains {
            $0.source == source.usage
                && ($0.destination != triggerUsage || source != ownedSource)
        }
    }

    static func mappingsMatch(_ lhs: [SuperKeyMapping], _ rhs: [SuperKeyMapping]) -> Bool {
        lhs.count == rhs.count && lhs.allSatisfy(rhs.contains)
    }

    enum MappingRead: Equatable {
        /// Transient: a keyboard that connects later recovers on its own.
        case noKeyboard
        /// Every matched keyboard carries the same external mappings.
        case consistent([SuperKeyMapping])
        /// Keyboards carry different external mappings.
        case foreignMapping
        case unreadable
    }

    static func reportsNoKeyboard(_ report: String) -> Bool {
        let fields = report.split(whereSeparator: \.isWhitespace)
        return fields.isEmpty || fields == ["RegistryID", "Key", "Value"]
    }

    static func readMappings(_ report: String,
                             property: String,
                             ownedSource: SuperKeySource? = nil) -> MappingRead {
        let tables = mappingTables(report, property: property).map { mappings in
            mappings.filter { !isOwnedMapping($0, source: ownedSource) }
        }
        guard let first = tables.first else {
            return reportsNoKeyboard(report) ? .noKeyboard : .unreadable
        }
        guard tables.dropFirst().allSatisfy({ mappingsMatch($0, first) }) else {
            return .foreignMapping
        }
        return .consistent(first)
    }

    /// One table only when every keyboard has the same external mappings,
    /// ignoring this feature's own entries.
    static func consistentMappings(_ report: String,
                                   property: String,
                                   ownedSource: SuperKeySource? = nil) -> [SuperKeyMapping]? {
        guard case .consistent(let mappings) = readMappings(
            report, property: property, ownedSource: ownedSource
        ) else { return nil }
        return mappings
    }

    static func mappingTables(_ report: String,
                              property: String) -> [[SuperKeyMapping]] {
        var tables: [[SuperKeyMapping]] = []
        var currentBlock = ""
        for line in report.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let fields = trimmed.split(whereSeparator: \.isWhitespace)
            let startsKeyboardBlock = fields.count >= 2 && fields[1] == property
            if startsKeyboardBlock {
                if !currentBlock.isEmpty { tables.append(parseMappings(currentBlock)) }
                currentBlock = line
            } else if !currentBlock.isEmpty {
                currentBlock += "\n" + line
            }
        }
        if !currentBlock.isEmpty { tables.append(parseMappings(currentBlock)) }
        return tables
    }

    /// Every keyboard's own table must match, not just the merged set.
    static func mappingReportConfirms(_ report: String,
                                      expected: [SuperKeyMapping]) -> Bool {
        let tables = mappingTables(report, property: userMappingProperty)
        return !tables.isEmpty && tables.allSatisfy { mappingsMatch($0, expected) }
    }

    /// An unconfirmed clear keeps the marker, so it is retried.
    static func mappingMarkerAfterClear(previous: Bool,
                                        readbackConfirmed: Bool) -> Bool {
        readbackConfirmed ? false : previous
    }

    static func mappingRequestIsAuthorized(requestGeneration: UInt,
                                           currentGeneration: UInt,
                                           tapIsCurrent: Bool,
                                           stopping: Bool) -> Bool {
        requestGeneration == currentGeneration && tapIsCurrent && !stopping
    }

    /// The mapping table as the command line takes it.
    static func mappingArgument(_ mappings: [SuperKeyMapping]) -> String {
        let entries = mappings.map {
            "{\"HIDKeyboardModifierMappingSrc\":\($0.source),\"HIDKeyboardModifierMappingDst\":\($0.destination)}"
        }
        return "{\"UserKeyMapping\":[\(entries.joined(separator: ","))]}"
    }

    /// Entries repeated across keyboards are kept once.
    static func parseMappings(_ report: String) -> [SuperKeyMapping] {
        var result: [SuperKeyMapping] = []
        for block in report.components(separatedBy: "{").dropFirst() {
            let body = block.components(separatedBy: "}").first ?? ""
            guard let source = number(after: "HIDKeyboardModifierMappingSrc", in: body),
                  let destination = number(after: "HIDKeyboardModifierMappingDst", in: body)
            else { continue }
            let mapping = SuperKeyMapping(source: source, destination: destination)
            if !result.contains(mapping) { result.append(mapping) }
        }
        return result
    }

    private static func isOwnedMapping(_ mapping: SuperKeyMapping,
                                       source: SuperKeySource?) -> Bool {
        guard let source else { return false }
        return mapping.source == source.usage && mapping.destination == triggerUsage
    }

    private static func number(after field: String, in body: String) -> UInt64? {
        guard let range = body.range(of: field) else { return nil }
        let rest = body[range.upperBound...].drop {
            $0 == " " || $0 == "=" || $0 == "\""
        }
        let token = rest.prefix { $0.isNumber || $0 == "-" }
        if let value = UInt64(token) { return value }
        guard let value = Int64(token) else { return nil }
        return UInt64(bitPattern: value)
    }

    static func soloEffect(action: SuperKeySoloAction,
                           longHold: Bool,
                           repeated: Bool) -> SuperKeySoloAction {
        switch action {
        case .none:
            return .none
        case .escape:
            return repeated ? .none : .escape
        case .capsLock:
            return repeated ? .none : .capsLock
        case .inputSource:
            return longHold ? .capsLock : .inputSource
        }
    }

    /// A missing table means native Caps Lock; an unreadable one is left alone.
    static func hasNativeCapsLock(in mapping: Any?) -> Bool {
        guard let mapping else { return true }
        guard let entries = mapping as? [[String: Any]] else { return false }
        return entries.allSatisfy { entry in
            guard let source = entry["HIDKeyboardModifierMappingSrc"] as? NSNumber else { return false }
            return source.uint64Value != SuperKeySource.capsLock.usage
        }
    }

    static func nextInputSourceID(currentID: String?, enabledIDs: [String]) -> String? {
        guard enabledIDs.count > 1 else { return nil }
        guard let currentID, let index = enabledIDs.firstIndex(of: currentID) else {
            return enabledIDs.first
        }
        return enabledIDs[(index + 1) % enabledIDs.count]
    }

    // MARK: - What each event means

    enum Event: Equatable {
        /// F18, pressed or repeating.
        case triggerDown(isRepeat: Bool, hasPrimaryModifiers: Bool, timestamp: UInt64)
        case triggerUp(timestamp: UInt64)
        case otherKey
        /// The raw source key: that keyboard is not mapped yet.
        case sourceKey
        case otherModifier
    }

    enum Decision: Equatable {
        case swallow
        case addModifiers
        case pass
        case soloTap(repeated: Bool)
        case soloHold(repeated: Bool)
        /// Keep a raw source key out while its keyboard is remapped.
        case interceptAndRemap
    }

    struct State: Equatable {
        static let soloHoldThresholdNanoseconds: UInt64 = 500_000_000

        private(set) var isHeld = false
        private(set) var isAlone = false
        private var triggerDownTimestamp: UInt64?
        private var didRepeat = false
        private var forwardedTriggerDown = false

        /// A press forwarded before the mapping was armed keeps going to its
        /// recipient until release.
        mutating func shouldCapture(_ event: Event, enabled: Bool) -> Bool {
            switch event {
            case .triggerDown(let isRepeat, _, _):
                if !enabled || !isRepeat { forwardedTriggerDown = !enabled }
                return enabled && !forwardedTriggerDown
            case .triggerUp:
                let capture = enabled && !forwardedTriggerDown
                forwardedTriggerDown = false
                return capture
            case .otherKey, .sourceKey, .otherModifier:
                return enabled
            }
        }

        mutating func decide(_ event: Event) -> Decision {
            switch event {
            case .triggerDown(let isRepeat, let hasPrimaryModifiers, let timestamp):
                guard isHeld || !isRepeat else { return .swallow }
                if !isHeld {
                    isAlone = !hasPrimaryModifiers
                    triggerDownTimestamp = hasPrimaryModifiers ? nil : timestamp
                    didRepeat = false
                } else if isRepeat {
                    didRepeat = true
                }
                isHeld = true
                return .swallow
            case .triggerUp(let timestamp):
                let wasAlone = isHeld && isAlone
                let wasLong = wasAlone && triggerDownTimestamp.map {
                    timestamp >= $0
                        && timestamp - $0 >= Self.soloHoldThresholdNanoseconds
                } == true
                let repeated = didRepeat
                isHeld = false
                isAlone = false
                triggerDownTimestamp = nil
                didRepeat = false
                if wasLong { return .soloHold(repeated: repeated) }
                return wasAlone ? .soloTap(repeated: repeated) : .swallow
            case .otherKey:
                guard isHeld else { return .pass }
                isAlone = false
                triggerDownTimestamp = nil
                didRepeat = false
                return .addModifiers
            case .otherModifier:
                if isHeld {
                    isAlone = false
                    triggerDownTimestamp = nil
                    didRepeat = false
                }
                return .pass
            case .sourceKey:
                return .interceptAndRemap
            }
        }

        /// Keeps `forwardedTriggerDown`: that press belongs to its recipient.
        mutating func reset() {
            isHeld = false
            isAlone = false
            triggerDownTimestamp = nil
            didRepeat = false
        }
    }
}
