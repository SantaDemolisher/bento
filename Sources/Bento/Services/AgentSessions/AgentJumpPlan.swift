// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// The apps a session can run in, by the bundle identifier macOS gives them.
enum AgentSessionHost: Equatable {
    case iTerm, terminal, vsCode(String), cursor, zed, t3Code, claude, other(String)

    static let iTermID = "com.googlecode.iterm2"
    static let terminalID = "com.apple.Terminal"
    static let cursorID = "com.todesktop.230313mzl4w4u92"
    static let zedID = "dev.zed.Zed"
    static let t3ID = "com.t3tools.t3code"
    static let claudeID = "com.anthropic.claudefordesktop"

    init(bundleID: String) {
        switch bundleID {
        case Self.iTermID: self = .iTerm
        case Self.terminalID: self = .terminal
        case "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.vscodium": self = .vsCode(bundleID)
        case Self.cursorID: self = .cursor
        case Self.zedID, "dev.zed.Zed-Preview": self = .zed
        case Self.t3ID: self = .t3Code
        case Self.claudeID: self = .claude
        default: self = .other(bundleID)
        }
    }

    /// From the terminal's own name when no bundle identifier came along.
    init?(termProgram: String?) {
        switch termProgram {
        case "iTerm.app": self = .iTerm
        case "Apple_Terminal": self = .terminal
        case "vscode": self = .vsCode("com.microsoft.VSCode")
        default: return nil
        }
    }

    var bundleID: String {
        switch self {
        case .iTerm: return Self.iTermID
        case .terminal: return Self.terminalID
        case .vsCode(let id): return id
        case .cursor: return Self.cursorID
        case .zed: return Self.zedID
        case .t3Code: return Self.t3ID
        case .claude: return Self.claudeID
        case .other(let id): return id
        }
    }

    /// Editors bring the window holding a folder forward when asked to open it.
    var opensFolders: Bool {
        switch self {
        case .vsCode, .cursor, .zed: return true
        default: return false
        }
    }
}

/// One thing to do to bring a session back.
enum AgentJumpStep: Equatable {
    /// Select the tmux pane the session runs in, through its server's socket.
    case tmux(socket: String?, pane: String)
    /// Select the iTerm2 session on this terminal device, or with this id.
    case iTermSession(tty: String?, id: String?)
    case terminalTab(tty: String)
    case openFolder(path: String, bundleID: String)
    /// Bring an app forward: by bundle identifier, else by its bundle's path.
    case activate(bundleID: String?, appPath: String?)
    case revealInFinder(path: String)
}

enum AgentJumpPlan {
    /// The steps for a session, most exact first. Each later step still runs
    /// when an earlier one cannot, so the person always lands somewhere.
    static func steps(context: AgentHookContext, cwd: String?) -> [AgentJumpStep] {
        let env = context.env
        let appPath = context.hostAppPath
        var host = context.bundleID.map(AgentSessionHost.init(bundleID:)) ?? AgentSessionHost(termProgram: env["TERM_PROGRAM"])
        // VS Code and Cursor both call their terminal "vscode"; the app above
        // the session says which one it is.
        if case .vsCode = host, let appPath, appPath.contains("Cursor") { host = .cursor }
        var steps: [AgentJumpStep] = []

        if let pane = env["TMUX_PANE"], !pane.isEmpty {
            let socket = env["TMUX"]?.split(separator: ",").first.map(String.init)
            steps.append(.tmux(socket: socket, pane: pane))
        }
        let folder = context.git?.root ?? cwd ?? context.cwd
        switch host {
        case .iTerm?:
            let id = env["ITERM_SESSION_ID"]?.split(separator: ":").last.map(String.init)
            steps.append(.iTermSession(tty: context.tty.map { "/dev/" + $0 }, id: id))
        case .terminal?:
            if let tty = context.tty { steps.append(.terminalTab(tty: "/dev/" + tty)) }
        case let editor? where editor.opensFolders:
            if let folder { steps.append(.openFolder(path: folder, bundleID: editor.bundleID)) }
        default:
            break
        }
        if host != nil || appPath != nil {
            steps.append(.activate(bundleID: host?.bundleID, appPath: appPath))
        } else if let folder {
            steps.append(.revealInFinder(path: folder))
        }
        return steps
    }

    // MARK: Scripts

    /// A value inside an AppleScript string.
    static func literal(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func iTermScript(tty: String?, id: String?) -> String {
        var tests: [String] = []
        if let tty { tests.append("tty of s is \(literal(tty))") }
        if let id { tests.append("unique id of s is \(literal(id))") }
        let test = tests.isEmpty ? "false" : tests.joined(separator: " or ")
        return """
        tell application id "\(AgentSessionHost.iTermID)"
            repeat with w in windows
                repeat with t in tabs of w
                    repeat with s in sessions of t
                        if \(test) then
                            select w
                            tell t to select
                            tell s to select
                            activate
                            return "found"
                        end if
                    end repeat
                end repeat
            end repeat
        end tell
        return "missing"
        """
    }

    static func terminalScript(tty: String) -> String {
        """
        tell application id "\(AgentSessionHost.terminalID)"
            repeat with w in windows
                repeat with t in tabs of w
                    if tty of t is \(literal(tty)) then
                        set selected of t to true
                        set index of w to 1
                        activate
                        return "found"
                    end if
                end repeat
            end repeat
        end tell
        return "missing"
        """
    }

    /// tmux's arguments to show a pane in whichever client is attached.
    static func tmuxCommands(socket: String?, pane: String) -> [[String]] {
        let prefix = socket.map { ["-S", $0] } ?? []
        return [prefix + ["switch-client", "-t", pane], prefix + ["select-window", "-t", pane],
                prefix + ["select-pane", "-t", pane]]
    }
}
