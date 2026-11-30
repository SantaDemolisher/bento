// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

enum SudoersSupport {
    /// True when a `pmset -g` report lists lid sleep as disabled.
    static func sleepDisabled(inPmsetOutput output: String) -> Bool {
        output.range(of: #"SleepDisabled\s+1"#, options: .regularExpression) != nil
    }

    /// The closed-lid NOPASSWD rule, granted by uid (`#uid` user spec). A
    /// username would have to be sanitized against sudoers *and* shell
    /// metacharacters — short names on SSO-enrolled Macs can be full email
    /// addresses (#915) — while a uid interpolates as bare digits, which
    /// neither interpreter can read as anything else.
    static func clamshellRule(uid: uid_t) -> String {
        "#\(uid) ALL=(root) NOPASSWD: /usr/bin/pmset disablesleep 1, /usr/bin/pmset disablesleep 0"
    }

    static let ruleFolder = "/etc/sudoers.d"
    static let ruleName = "bento-clamshell"
    /// Bento 3.5.0 saved its rule under this name, and so does Vorssaint, a
    /// separate app. The contents are the same too, so the file alone can't
    /// tell whose it is.
    static let earlierRuleName = "vorssaint-clamshell"

    /// Whether Vorssaint is on this Mac. A wrong "yes" only leaves a file
    /// behind, so any sign of it counts.
    static func vorssaintIsInstalled(hasApp: (String) -> Bool,
                                     fileExists: (String) -> Bool,
                                     home: String) -> Bool {
        if ["com.vorssaint.utils", "com.vorssaint.utils.dev"].contains(where: hasApp) { return true }
        let names = ["Vorssaint", "Vorssaint (Developer)", "Vorssaint Utils", "Vorss"]
        return ["/Applications", home + "/Applications"].contains { folder in
            names.contains { fileExists("\(folder)/\($0).app") }
        }
    }

    /// The rule files Bento may remove: its own, plus the earlier name only
    /// while Vorssaint isn't installed. Vorssaint's older names were never
    /// Bento's, so they always stay.
    static func removableRulePaths(vorssaintInstalled: Bool, folder: String = ruleFolder) -> [String] {
        (vorssaintInstalled ? [ruleName] : [ruleName, earlierRuleName]).map { "\(folder)/\($0)" }
    }

    /// Whether there's a rule of Bento's to remove. A working rule proves
    /// nothing by itself, because it may be Vorssaint's. It only counts when
    /// this user can't look inside the folder to check.
    static func hasRemovableRule(vorssaintInstalled: Bool,
                                 fileExists: (String) -> Bool,
                                 canLookInFolder: Bool,
                                 isConfigured: () -> Bool) -> Bool {
        removableRulePaths(vorssaintInstalled: vorssaintInstalled).contains(where: fileExists)
            || (!canLookInFolder && isConfigured())
    }

    /// Writes and checks the new rule, and rolls it back if the check fails.
    /// The earlier one goes only after that, so closed-lid mode never loses a
    /// working rule partway. Running it again changes nothing.
    static func installCommand(uid: uid_t, vorssaintInstalled: Bool,
                               folder: String = ruleFolder,
                               visudo: String = "/usr/sbin/visudo") -> String {
        let path = "\(folder)/\(ruleName)"
        let earlier = removableRulePaths(vorssaintInstalled: vorssaintInstalled, folder: folder)
            .filter { $0 != path }
        let install = "mkdir -p \(folder) && chmod 0755 \(folder) && echo '\(clamshellRule(uid: uid))' > \(path) && chmod 0440 \(path) && \(visudo) -c -f \(path) || { rm -f \(path); exit 1; }"
        return earlier.isEmpty ? install : "\(install); rm -f \(earlier.joined(separator: " ")) || true"
    }
}
