// HeimdallIntents.swift
// Heimdall — Siri Shortcuts integration
//
// Exposes four App Intents so users can trigger Heimdall actions from
// Siri, Shortcuts.app, or the system-wide Spotlight search.

import AppIntents
import Foundation

// MARK: - Clean Desktop Intent

/// Tells Heimdall to scan the Desktop and archive everything that meets
/// the current rule set.
struct CleanDesktopIntent: AppIntent {
    static var title: LocalizedStringResource = "Clean Desktop with Heimdall"
    static var description = IntentDescription("Asks Heimdall to scan your Desktop and archive old or large files based on your rules.")

    static var openAppWhenRun: Bool = false

    @Parameter(title: "Dry Run", description: "Preview what Heimdall would archive without actually moving anything.", default: false)
    var dryRun: Bool

    func perform() async throws -> some IntentResult & ProvidesDialog {
        // Post a notification so the main Heimdall process picks up the request.
        NotificationCenter.default.post(name: .heimdallScanNow, object: nil, userInfo: [
            "scope": "desktop",
            "dryRun": dryRun
        ])

        if dryRun {
            return .result(dialog: "Heimdall is previewing what it would archive on your Desktop. Check the menu bar for results.")
        }
        return .result(dialog: "Heimdall is scanning your Desktop now. I'll notify you when it's done.")
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Clean Desktop with Heimdall") {
            \.$dryRun
        }
    }
}

// MARK: - Show Learned Patterns Intent

/// Displays a summary of what Heimdall has learned from your archival
/// decisions over time.
struct ShowLearnedPatternsIntent: AppIntent {
    static var title: LocalizedStringResource = "Show Heimdall Learned Patterns"
    static var description = IntentDescription("Shows what Heimdall has learned about your file organization habits.")

    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let feedback = await LearningStore.shared.allFeedback()
        let stats = await LearningStore.shared.allWeeklyStats()
        let patternCount = feedback.count + stats.count
        return .result(dialog: "Heimdall has learned \(patternCount) patterns from your decisions. Opening the detail view now.")
    }
}

// MARK: - Toggle Heimdall Intent

/// Enables or disables Heimdall's background scanning.
struct ToggleHeimdallIntent: AppIntent {
    static var title: LocalizedStringResource = "Toggle Heimdall"
    static var description = IntentDescription("Enables or disables Heimdall's background file watching and archival engine.")

    static var openAppWhenRun: Bool = false

    @Parameter(title: "Enable", description: "Set to true to enable Heimdall, false to pause it.")
    var enable: Bool

    func perform() async throws -> some IntentResult & ProvidesDialog {
        UserPreferences.shared.isEnabled = enable

        if enable {
            return .result(dialog: "Heimdall is now watching all realms. I'll keep an eye on your files.")
        } else {
            return .result(dialog: "Heimdall is paused. Your files won't be auto-archived until you re-enable me.")
        }
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Set Heimdall to \(\.$enable)")
    }
}

// MARK: - Show Archived Intent

/// Lists recently archived items so the user can review or restore them.
struct ShowArchivedIntent: AppIntent {
    static var title: LocalizedStringResource = "Show Heimdall Archived Files"
    static var description = IntentDescription("Lists files that Heimdall has recently archived, with options to restore them.")

    static var openAppWhenRun: Bool = true

    @Parameter(title: "Days", description: "Show items archived within this many days.", default: 7)
    var days: Int

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let archiver = ArchiveService()
        let archived = await archiver.listArchivedFiles()
        let count = archived.count
        return .result(dialog: "Heimdall has \(count) archived files. Opening the archive view for the last \(days) days.")
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Show files Heimdall archived in the last \(\.$days) days")
    }
}

// MARK: - Shortcuts Provider

/// Registers all Heimdall intents with the system Shortcuts framework.
struct HeimdallShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CleanDesktopIntent(),
            phrases: [
                "Clean my desktop with \(.applicationName)",
                "Have \(.applicationName) clean my desktop",
                "Ask \(.applicationName) to tidy up",
                "\(.applicationName) clean desktop"
            ],
            shortTitle: "Clean Desktop",
            systemImageName: "desktopcomputer"
        )

        AppShortcut(
            intent: ShowLearnedPatternsIntent(),
            phrases: [
                "Show what \(.applicationName) has learned",
                "What has \(.applicationName) learned",
                "\(.applicationName) learned patterns",
                "Show \(.applicationName) patterns"
            ],
            shortTitle: "Learned Patterns",
            systemImageName: "brain.head.profile"
        )

        AppShortcut(
            intent: ToggleHeimdallIntent(),
            phrases: [
                "Toggle \(.applicationName)",
                "Pause \(.applicationName)",
                "Enable \(.applicationName)",
                "Turn on \(.applicationName)",
                "Turn off \(.applicationName)"
            ],
            shortTitle: "Toggle Heimdall",
            systemImageName: "power"
        )

        AppShortcut(
            intent: ShowArchivedIntent(),
            phrases: [
                "Show \(.applicationName) archived files",
                "What did \(.applicationName) archive",
                "\(.applicationName) recent archives",
                "Show \(.applicationName) archive"
            ],
            shortTitle: "Show Archived",
            systemImageName: "archivebox"
        )
    }
}
