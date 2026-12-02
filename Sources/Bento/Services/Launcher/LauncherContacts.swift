// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Contacts

/// People from Contacts, once access is granted. Without it the provider
/// offers one row that asks, and nothing else; it never prompts on its own.
final class LauncherContactsProvider: LauncherProvider {
    let source = CommandBarSource.contacts
    private(set) var searchableEntries: [CommandBarEntry] = []
    var minimumQueryLength: Int { 2 }
    private var lastRead: Date?
    private var reading = false

    static var status: CNAuthorizationStatus { CNContactStore.authorizationStatus(for: .contacts) }

    func launcherWillOpen() {
        // Asking macOS about access can hold up the opening bar.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let status = Self.status
            DispatchQueue.main.async { self?.refresh(status: status) }
        }
    }

    private func refresh(status: CNAuthorizationStatus) {
        let text = FeatureStrings.launcher(L10n.shared.language)
        switch status {
        case .authorized:
            break
        case .notDetermined:
            lastRead = nil
            let alreadyAsks = searchableEntries.first?.id == "contact.allow"
            searchableEntries = [CommandBarEntry(
                id: "contact.allow", title: "Allow Bento to Search Contacts",
                subtitle: text.sourceContacts, keywords: "contacts people permission",
                icon: .symbol("person.crop.circle.badge.questionmark"), trouble: .needsPermission,
                countsUsage: false,
                run: { [weak self] _ in
                    CNContactStore().requestAccess(for: .contacts) { _, _ in
                        DispatchQueue.main.async {
                            self?.lastRead = nil
                            self?.searchableEntries = []
                            LauncherRegistry.shared.providerDidChange()
                        }
                    }
                })]
            if !alreadyAsks { LauncherRegistry.shared.providerDidChange() }
            return
        default:
            lastRead = nil
            guard !searchableEntries.isEmpty else { return }
            searchableEntries = []
            LauncherRegistry.shared.providerDidChange()
            return
        }
        if let lastRead, Date().timeIntervalSince(lastRead) < 600 { return }
        guard !reading else { return }
        reading = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let rows = Self.readRows()
            DispatchQueue.main.async {
                guard let self else { return }
                self.reading = false
                let authorized = Self.status == .authorized
                self.lastRead = authorized ? Date() : nil
                self.searchableEntries = authorized ? rows : []
                LauncherRegistry.shared.providerDidChange()
            }
        }
    }

    private static func readRows() -> [CommandBarEntry] {
        let text = FeatureStrings.launcher(L10n.shared.language)
        let keys: [CNKeyDescriptor] = [
            CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
            CNContactEmailAddressesKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor,
            CNContactOrganizationNameKey as CNKeyDescriptor,
            CNContactNicknameKey as CNKeyDescriptor,
            CNContactIdentifierKey as CNKeyDescriptor,
        ]
        let request = CNContactFetchRequest(keysToFetch: keys)
        var rows: [CommandBarEntry] = []
        try? CNContactStore().enumerateContacts(with: request) { contact, stop in
            let name = CNContactFormatter.string(from: contact, style: .fullName) ?? contact.organizationName
            guard !name.isEmpty else { return }
            let email = contact.emailAddresses.first.map { String($0.value) }
            let phone = contact.phoneNumbers.first?.value.stringValue
            let detail = [email, phone, contact.organizationName].compactMap { $0 }.filter { !$0.isEmpty }
            let copy = email ?? phone ?? name
            var row = CommandBarEntry(
                id: "contact.\(contact.identifier)", title: name,
                subtitle: detail.first ?? text.contactCaption,
                keywords: ([contact.nickname, contact.organizationName] + detail).joined(separator: " "),
                icon: .symbol("person.crop.circle"),
                run: { _ in
                    if let url = URL(string: "addressbook://\(contact.identifier)") {
                        NSWorkspace.shared.open(url)
                    }
                })
            row.launcher = LauncherRowDetail(primaryActionTitle: "Open in Contacts",
                                             accessory: contact.organizationName.isEmpty ? nil : contact.organizationName,
                                             copyText: copy)
            rows.append(row)
            if rows.count >= 5000 { stop.pointee = true }
        }
        return rows
    }
}
