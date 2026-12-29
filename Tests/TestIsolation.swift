// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Gives every test process saved settings of its own. macOS files them under
/// the program's name or a suite's, so two runs at once would otherwise change
/// each other's. The process number goes into both.
enum TestIsolation {
    static let prefixes = ["com.sachinmitra.bento.tests.", "vorss.tests."]

    static func start() {
        AudioPort.current = SoundServer.silent.port
        Sudoers.isOffLimits = true
        takeOwnName()
        for name in ["initWithSuiteName:", "persistentDomainForName:", "removePersistentDomainForName:"] { replace(name) }
        replaceSetDomain()
    }

    static func own(_ name: String) -> String {
        guard let prefix = prefixes.first(where: name.hasPrefix) else { return name }
        // Clearing a domain opens it by the name it was given, already its own.
        let owned = "\(prefix)\(getpid())."
        return name.hasPrefix(owned) ? name : owned + name.dropFirst(prefix.count)
    }

    /// The program's own settings go by the name it was started with, so it
    /// starts again through a link of its own, as the same process.
    private static func takeOwnName() {
        let path = CommandLine.arguments[0], suffix = ".\(getpid())"
        if path.hasSuffix(suffix) {
            unlink(path)
        } else if link(path, path + suffix) == 0 {
            var arguments = ([path + suffix] + CommandLine.arguments.dropFirst()).map { strdup($0) } + [nil]
            execv(path + suffix, &arguments)
            unlink(path + suffix)
        }
    }

    /// Unmanaged throughout: an initializer passes ownership along in ways a
    /// Swift replacement would get wrong.
    private static func replace(_ selector: String) {
        typealias Original = @convention(c) (Unmanaged<AnyObject>, Selector, NSString?) -> Unmanaged<AnyObject>?
        let selector = NSSelectorFromString(selector)
        guard let method = class_getInstanceMethod(UserDefaults.self, selector) else { return }
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let replacement: @convention(block) (Unmanaged<AnyObject>, NSString?) -> Unmanaged<AnyObject>? = {
            original($0, selector, $1.map { own($0 as String) as NSString })
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
    }

    private static func replaceSetDomain() {
        typealias Original = @convention(c) (Unmanaged<AnyObject>, Selector, NSDictionary, NSString) -> Void
        let selector = #selector(UserDefaults.setPersistentDomain(_:forName:))
        guard let method = class_getInstanceMethod(UserDefaults.self, selector) else { return }
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let replacement: @convention(block) (Unmanaged<AnyObject>, NSDictionary, NSString) -> Void = {
            original($0, selector, $1, own($2 as String) as NSString)
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
    }
}
