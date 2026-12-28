// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct NotchMascotStrings {
    let title = "Companion"
    let hint = "A little friend who lives in the Dynamic Island. It rests there when nothing else is showing, and comes out over music and activities to say hello and react to what happens."
    let visits = "Appear now and then"
    let visitsHint = "Every few minutes it passes through the island with a short animation."
    let style = "Style"
    let minimal = "Minimal"
    let robot = "Robot"
    let shape = "Shape"
    let ball = "Ball"
    let egg = "Egg"
    let squircle = "Rounded square"
    let pill = "Pill"
    let color = "Color"
    let pearl = "Pearl"
    let mint = "Mint"
    let peach = "Peach"
    let lilac = "Lilac"
    let lemon = "Lemon"
    let rose = "Rose"
    let commandBar = "Command Bar in the island"
    let commandBarHint = "With the shortcut, the Command Bar comes out of the island with the companion as its face. It reacts while you search."
    let opensAs = "Opens as"
    let droplet = "Drop"
    let openIsland = "Open island"
    /// The Settings preview, for VoiceOver, and what clicking it does.
    let preview = "Companion preview"
    let previewHint = "Click to see it react."
    /// Which side of the camera it rests on.
    let side = "Side of the camera"
    let left = "Left"
    let right = "Right"
    /// How often it strolls through the island.
    let frequency = "How often"
    let rare = "Rarely"
    let normal = "Sometimes"
    let frequent = "Often"
    let sky = "Sky"
    /// One line for the Features page.
    let hubDescription = "A little friend in the Dynamic Island who says hello now and then and reacts to what happens on your Mac."
    let appearance = "Appearance"
    let behavior = "Behavior"
    /// Whether it comes out to react to what happens.
    let reactions = "React to what happens"
    let reactionsHint = "It comes out to react to music, timers, downloads, screenshots, the microphone, Keep awake and more."
    /// Whether it hides in the island once nothing happens for a while.
    let hidesWhenIdle = "Hide when idle"
    let hidesWhenIdleHint = "After half a minute with nothing going on, it hops into the island and the island goes back to its usual size. Visits and reactions still bring it out."
    /// The Settings button that has it say hello in the island now.
    let sayHi = "Say Hi"
    let sayHiHint = "Plays a visit in the Dynamic Island now."
    /// The moments the Settings preview can act out.
    let momentsTitle = "See how it reacts"
    let visitMoment = "A visit"
    let timerStarted = "Timer started"
    let downloadFailed = "Download failed"
    let unlocked = "Mac unlocked"
    /// How to pet it, and that it dozes off.
    let petTip = "Rest the pointer on it to pet it. Left alone, it dozes off until you come back."
    /// Said on its page while the Dynamic Island is off.
    let livesInIsland = "The companion lives in the Dynamic Island."
    /// More words a search finds its page by.
    let keywords = "mascot pet buddy character"

    func style(_ style: NotchMascotStyle) -> String {
        style == .robot ? robot : minimal
    }

    func shape(_ shape: NotchMascotShape) -> String {
        switch shape {
        case .ball: return ball
        case .egg: return egg
        case .squircle: return squircle
        case .pill: return pill
        }
    }

    func palette(_ palette: NotchMascotPalette) -> String {
        switch palette {
        case .pearl: return pearl
        case .mint: return mint
        case .peach: return peach
        case .lilac: return lilac
        case .lemon: return lemon
        case .rose: return rose
        case .sky: return sky
        }
    }

    func commandBarStyle(_ style: NotchCommandBarStyle) -> String {
        style == .island ? openIsland : droplet
    }

    func side(_ side: NotchMascotSide) -> String {
        side == .right ? right : left
    }

    /// A moment's name. Those the island already names elsewhere say it the
    /// same way here.
    func moment(_ moment: NotchMascotMoment, language: AppLanguage) -> String {
        switch moment {
        case .visit: return visitMoment
        case .timerStarted: return timerStarted
        case .timeIsUp: return FeatureStrings.notchActivities(language).finished
        case .music: return FeatureStrings.radialMenu(language).mediaNowPlaying
        case .agents: return FeatureStrings.notchAgents(language).title
        case .eventStarts: return FeatureStrings.notchCalendar(language).ongoing
        case .downloadFinished: return FeatureStrings.notchFiles(language).completed
        case .downloadFailed: return downloadFailed
        case .screenshot: return FeatureStrings.screenshot(language).pageTitle
        case .micMuted: return Strings.localized(language).micMutedHUD
        case .keepAwake: return Strings.localized(language).keepAwakeTitle
        case .charging: return FeatureStrings.notch(language).charging
        case .lowBattery: return FeatureStrings.notch(language).lowBattery
        case .unlocked: return unlocked
        }
    }

    /// What a search finds its page by, besides its name.
    var searchKeywords: [String] {
        [hint, visits, reactions, hidesWhenIdle, appearance, style, robot, color, behavior,
         commandBar, keywords]
    }

    func frequency(_ frequency: NotchMascotVisitFrequency) -> String {
        switch frequency {
        case .rare: return rare
        case .normal: return normal
        case .frequent: return frequent
        }
    }
}

extension FeatureStrings {
    static func notchMascot(_ language: AppLanguage) -> NotchMascotStrings { NotchMascotStrings() }
}
