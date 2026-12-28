// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct DiskImageInstallerStrings {
    let title = "Disk image installer"
    let hubDescription = "Install the single app inside a disk image and clean up the download"
    let useUserApplications = "Install in the Applications folder inside your home folder"
    let applicationsFolder = "the Applications folder"
    let userApplicationsFolder = "the Applications folder inside your home folder"
    let promptTitle = "Install this app?"
    let promptBodyFormat = "%@ will be copied to %@ and the disk image ejected."
    let installButton = "Install"
    let installedTitle = "App installed"
    let installedBodyFormat = "%@ is ready in %@. The disk image was ejected and its download moved to Trash."
    let installedKeepingMountBodyFormat = "%@ is installed in %@, but the disk image could not be ejected. Its download was kept."
    let installedKeepingDownloadBodyFormat = "%@ is installed in %@ and the disk image was ejected, but its download could not be moved to Trash."
    let failedTitle = "Could not install"
    let failedBody = "Nothing was changed. You can still drag the app to Applications."
    let verificationFailedBody = "This Mac could not verify the app, so nothing was installed."
    let alreadyInstalledBodyFormat = "%@ is already in Applications."
    let trashDownloadOption = "Move the download to Trash"
    let revealAppOption = "Show the installed app in Finder"
    let installedKeptDownloadBodyFormat = "%@ is ready in %@. The disk image was ejected and its download kept."
    let installingFormat = "Installing %@…"
}

extension FeatureStrings {
    static func diskImageInstaller(_ language: AppLanguage) -> DiskImageInstallerStrings { .enUS }
}

extension DiskImageInstallerStrings {
    static let enUS = DiskImageInstallerStrings()
}
