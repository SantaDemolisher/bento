// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

struct FocusHardBlockRequest: Codable {
    let domains: [String]
    let minutes: Int

    static func decode(_ data: Data) -> Self? {
        guard data.count <= 40_000, let request = try? JSONDecoder().decode(Self.self, from: data),
              (1...180).contains(request.minutes), (1...128).contains(request.domains.count),
              Set(request.domains).count == request.domains.count,
              request.domains.allSatisfy(FocusDomain.isCanonical) else { return nil }
        return request
    }
}

struct FocusHardBlockLease: Equatable {
    let expiresAt: Date
    let bootID: String
    let continuousDeadline: UInt64

    func remaining(at now: Date, bootID: String, continuousTime: UInt64) -> TimeInterval {
        if self.bootID == bootID, !bootID.isEmpty {
            guard continuousDeadline > continuousTime else { return 0 }
            return Double(continuousDeadline - continuousTime) / 1_000_000_000
        }
        return max(0, expiresAt.timeIntervalSince(now))
    }
}

struct FocusHardBlockReply: Codable {
    let remaining: TimeInterval
    let error: Failure?

    enum Failure: String, Codable {
        case invalidRequest, alreadyRunning, hostsConflict, hostsUnavailable, serviceUpdating
    }

    init(remaining: TimeInterval = 0, error: Failure? = nil) {
        self.remaining = remaining
        self.error = error
    }

    /// A failed status read cannot confirm that a previously held lease ended.
    static func refreshDelay(for reply: Self?, previouslyLocked: Bool) -> TimeInterval? {
        if let reply, reply.remaining > 0 { return reply.remaining + 0.5 }
        if previouslyLocked && (reply == nil || reply?.error == .hostsUnavailable) { return 30 }
        return nil
    }

    var data: Data { (try? JSONEncoder().encode(self)) ?? Data() }
}

/// One namespaced block. Preserve every byte outside it, including a missing
/// newline at the end of an administrator's original hosts file.
struct FocusHostsDocument {
    enum Failure: Error { case damaged, conflict }

    let cleanText: String
    let lease: FocusHardBlockLease?

    init(text: String, namespace: String) throws {
        let begin = "\n# BEGIN BENTO FOCUS \(namespace) "
        let endMarker = "\n# END BENTO FOCUS \(namespace)"
        // Editors may strip the final line break without changing the marker.
        let text = text.hasSuffix(endMarker) ? text + "\n" : text
        let end = endMarker + "\n"
        guard let start = text.range(of: begin) else {
            guard !text.contains(end) else { throw Failure.damaged }
            cleanText = text
            lease = nil
            return
        }
        guard let headerEnd = text[start.upperBound...].firstIndex(of: "\n"),
              let stop = text.range(of: end, range: headerEnd..<text.endIndex) else {
            throw Failure.damaged
        }
        let fields = text[start.upperBound..<headerEnd].split(separator: " ")
        guard fields.count == 3, let epoch = TimeInterval(fields[0]), epoch.isFinite,
              let deadline = UInt64(fields[2]), !text[stop.upperBound...].contains(begin),
              !text[stop.upperBound...].contains(end) else { throw Failure.damaged }
        lease = FocusHardBlockLease(expiresAt: Date(timeIntervalSince1970: epoch),
                                    bootID: String(fields[1]), continuousDeadline: deadline)
        let before = text[..<start.lowerBound]
        let after = text[stop.upperBound...]
        // An administrator may have appended a line after our closing marker.
        let needsNewline = before.last?.isNewline == false && after.first?.isNewline == false
        cleanText = before + (needsNewline ? "\n" : "") + after
    }

    func installing(_ lease: FocusHardBlockLease, domains: [String], namespace: String) throws -> String {
        let names = Set(domains)
        for line in cleanText.split(whereSeparator: { $0.isNewline }) {
            let content = line.prefix(while: { $0 != "#" }).split(whereSeparator: { $0.isWhitespace })
            if content.dropFirst().contains(where: { name in
                let host = name.lowercased()
                return names.contains(host.hasSuffix(".") ? String(host.dropLast()) : host)
            }) { throw Failure.conflict }
        }
        let entries = domains.map { "0.0.0.0 \($0)\n:: \($0)" }.joined(separator: "\n")
        return cleanText + "\n# BEGIN BENTO FOCUS \(namespace) \(lease.expiresAt.timeIntervalSince1970) "
            + "\(lease.bootID) \(lease.continuousDeadline)\n\(entries)\n# END BENTO FOCUS \(namespace)\n"
    }
}
