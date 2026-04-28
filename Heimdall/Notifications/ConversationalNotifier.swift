// ConversationalNotifier.swift
// Heimdall — Natural-language notification system
//
// Delivers friendly, conversational macOS notifications with actionable
// buttons. Each notification category maps to a Heimdall archival event
// and provides contextual actions the user can take without opening the app.

import Foundation
import UserNotifications

// MARK: - Notification Names

extension Notification.Name {
    /// Posted when the user confirms archiving a single item via notification action.
    static let heimdallArchiveRequested = Notification.Name("heimdallArchiveRequested")

    /// Posted when the user confirms archiving an entire cluster via notification action.
    static let heimdallClusterArchiveRequested = Notification.Name("heimdallClusterArchiveRequested")

    /// Posted when the user requests pulling an archived item back to local storage.
    static let heimdallPullRequested = Notification.Name("heimdallPullRequested")

    /// Posted when the user taps Undo on a recent archive notification.
    static let heimdallUndoRequested = Notification.Name("heimdallUndoRequested")
}

// MARK: - Category & Action Identifiers

/// Heimdall notification category identifiers. Prefixed with "HM_" to avoid
/// collisions with other AetherSync ecosystem apps.
enum HMNotificationCategory: String {
    case singleArchive      = "HM_SINGLE_ARCHIVE"
    case clusterArchive     = "HM_CLUSTER_ARCHIVE"
    case smartSuggestion    = "HM_SMART_SUGGESTION"
    case weeklyDigest       = "HM_WEEKLY_DIGEST"
    case undoConfirmation   = "HM_UNDO_CONFIRMATION"
    case storageAlert       = "HM_STORAGE_ALERT"
}

/// Heimdall notification action identifiers.
enum HMNotificationAction: String {
    case archiveNow         = "HM_ARCHIVE_NOW"
    case archiveAll         = "HM_ARCHIVE_ALL"
    case dismiss            = "HM_DISMISS"
    case undo               = "HM_UNDO"
    case viewDetails        = "HM_VIEW_DETAILS"
    case pullBack           = "HM_PULL_BACK"
    case openSettings       = "HM_OPEN_SETTINGS"
    case snooze             = "HM_SNOOZE"
}

// MARK: - Conversational Notifier

/// Manages all user-facing notifications for Heimdall, using natural-language
/// phrasing and contextual actions to keep the experience friendly and
/// non-intrusive.
@MainActor
final class ConversationalNotifier: NSObject, ObservableObject, UNUserNotificationCenterDelegate {

    static let shared = ConversationalNotifier()

    @Published private(set) var isAuthorized: Bool = false
    @Published var notificationHistory: [NotificationRecord] = []

    private let center = UNUserNotificationCenter.current()

    // MARK: Lifecycle

    private override init() {
        super.init()
        center.delegate = self
        registerCategories()
        checkAuthorization()
    }

    // MARK: - Authorization

    func requestAuthorization() {
        center.requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] granted, error in
            DispatchQueue.main.async {
                self?.isAuthorized = granted
            }
            if let error {
                print("[Heimdall] Notification authorization error: \(error.localizedDescription)")
            }
        }
    }

    private func checkAuthorization() {
        center.getNotificationSettings { [weak self] settings in
            DispatchQueue.main.async {
                self?.isAuthorized = settings.authorizationStatus == .authorized
            }
        }
    }

    // MARK: - Category Registration

    /// Registers all Heimdall notification categories with their associated
    /// action buttons.
    private func registerCategories() {
        let archiveAction = UNNotificationAction(
            identifier: HMNotificationAction.archiveNow.rawValue,
            title: "Archive It",
            options: []
        )
        let archiveAllAction = UNNotificationAction(
            identifier: HMNotificationAction.archiveAll.rawValue,
            title: "Archive All",
            options: []
        )
        let dismissAction = UNNotificationAction(
            identifier: HMNotificationAction.dismiss.rawValue,
            title: "Not Now",
            options: []
        )
        let undoAction = UNNotificationAction(
            identifier: HMNotificationAction.undo.rawValue,
            title: "Undo",
            options: [.destructive]
        )
        let viewDetailsAction = UNNotificationAction(
            identifier: HMNotificationAction.viewDetails.rawValue,
            title: "View Details",
            options: [.foreground]
        )
        let pullBackAction = UNNotificationAction(
            identifier: HMNotificationAction.pullBack.rawValue,
            title: "Pull Back",
            options: [.foreground]
        )
        let openSettingsAction = UNNotificationAction(
            identifier: HMNotificationAction.openSettings.rawValue,
            title: "Open Settings",
            options: [.foreground]
        )
        let snoozeAction = UNNotificationAction(
            identifier: HMNotificationAction.snooze.rawValue,
            title: "Remind Later",
            options: []
        )

        let singleArchive = UNNotificationCategory(
            identifier: HMNotificationCategory.singleArchive.rawValue,
            actions: [archiveAction, dismissAction],
            intentIdentifiers: []
        )
        let clusterArchive = UNNotificationCategory(
            identifier: HMNotificationCategory.clusterArchive.rawValue,
            actions: [archiveAllAction, viewDetailsAction, dismissAction],
            intentIdentifiers: []
        )
        let smartSuggestion = UNNotificationCategory(
            identifier: HMNotificationCategory.smartSuggestion.rawValue,
            actions: [archiveAction, snoozeAction, dismissAction],
            intentIdentifiers: []
        )
        let weeklyDigest = UNNotificationCategory(
            identifier: HMNotificationCategory.weeklyDigest.rawValue,
            actions: [viewDetailsAction, dismissAction],
            intentIdentifiers: []
        )
        let undoConfirmation = UNNotificationCategory(
            identifier: HMNotificationCategory.undoConfirmation.rawValue,
            actions: [undoAction, dismissAction],
            intentIdentifiers: []
        )
        let storageAlert = UNNotificationCategory(
            identifier: HMNotificationCategory.storageAlert.rawValue,
            actions: [openSettingsAction, dismissAction],
            intentIdentifiers: []
        )

        center.setNotificationCategories([
            singleArchive,
            clusterArchive,
            smartSuggestion,
            weeklyDigest,
            undoConfirmation,
            storageAlert
        ])
    }

    // MARK: - Notification Delivery

    /// Suggest archiving a single file with a conversational message.
    func suggestArchive(fileName: String, reason: String, itemPath: String) {
        let content = UNMutableNotificationContent()
        content.title = "Heimdall noticed something"
        content.body = "\u{201C}\(fileName)\u{201D} hasn\u{2019}t been touched in a while. \(reason) Want me to archive it?"
        content.categoryIdentifier = HMNotificationCategory.singleArchive.rawValue
        content.userInfo = ["itemPath": itemPath, "fileName": fileName]
        content.sound = .default

        deliver(content: content, identifier: "heimdall-single-\(UUID().uuidString)")
    }

    /// Suggest archiving a cluster of related files.
    func suggestClusterArchive(clusterName: String, fileCount: Int, totalSize: String) {
        let content = UNMutableNotificationContent()
        content.title = "Heimdall found a group"
        content.body = "There are \(fileCount) files in "\(clusterName)" (\(totalSize)) that look dormant. Archive the whole set?"
        content.categoryIdentifier = HMNotificationCategory.clusterArchive.rawValue
        content.userInfo = ["clusterName": clusterName, "fileCount": fileCount]
        content.sound = .default

        deliver(content: content, identifier: "heimdall-cluster-\(UUID().uuidString)")
    }

    /// Deliver a smart suggestion based on learned patterns.
    func deliverSmartSuggestion(message: String, itemPath: String) {
        let content = UNMutableNotificationContent()
        content.title = "Heimdall has a suggestion"
        content.body = message
        content.categoryIdentifier = HMNotificationCategory.smartSuggestion.rawValue
        content.userInfo = ["itemPath": itemPath]
        content.sound = .default

        deliver(content: content, identifier: "heimdall-smart-\(UUID().uuidString)")
    }

    /// Send the weekly digest summary.
    func deliverWeeklyDigest(archivedCount: Int, savedSpace: String, topCategory: String) {
        let content = UNMutableNotificationContent()
        content.title = "Heimdall Weekly Report"
        content.body = "This week: \(archivedCount) files archived, \(savedSpace) reclaimed. Top category: \(topCategory)."
        content.categoryIdentifier = HMNotificationCategory.weeklyDigest.rawValue
        content.sound = .default

        deliver(content: content, identifier: "heimdall-digest-\(UUID().uuidString)")
    }

    /// Confirm a recent archive with an undo option.
    func confirmArchive(fileName: String, itemPath: String) {
        let content = UNMutableNotificationContent()
        content.title = "Heimdall archived a file"
        content.body = "\u{201C}\(fileName)\u{201D} has been safely archived. Tap Undo if that was a mistake."
        content.categoryIdentifier = HMNotificationCategory.undoConfirmation.rawValue
        content.userInfo = ["itemPath": itemPath, "fileName": fileName]
        content.sound = nil  // Silent — confirmations shouldn't be noisy.

        deliver(content: content, identifier: "heimdall-undo-\(UUID().uuidString)")
    }

    /// Alert when storage thresholds are crossed.
    func deliverStorageAlert(usedPercent: Int, suggestion: String) {
        let content = UNMutableNotificationContent()
        content.title = "Heimdall Storage Alert"
        content.body = "Your disk is \(usedPercent)% full. \(suggestion)"
        content.categoryIdentifier = HMNotificationCategory.storageAlert.rawValue
        content.sound = .defaultCritical

        deliver(content: content, identifier: "heimdall-storage-\(UUID().uuidString)")
    }

    // MARK: - Delivery Helper

    private func deliver(content: UNMutableNotificationContent, identifier: String) {
        let request = UNNotificationRequest(
            identifier: identifier,
            content: content,
            trigger: nil  // Deliver immediately.
        )
        center.add(request) { error in
            if let error {
                print("[Heimdall] Failed to deliver notification: \(error.localizedDescription)")
            }
        }

        let record = NotificationRecord(
            id: identifier,
            title: content.title,
            body: content.body,
            date: Date(),
            category: content.categoryIdentifier
        )
        DispatchQueue.main.async {
            self.notificationHistory.insert(record, at: 0)
            if self.notificationHistory.count > 50 {
                self.notificationHistory = Array(self.notificationHistory.prefix(50))
            }
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo

        switch response.actionIdentifier {
        case HMNotificationAction.archiveNow.rawValue:
            NotificationCenter.default.post(
                name: .heimdallArchiveRequested,
                object: nil,
                userInfo: userInfo
            )

        case HMNotificationAction.archiveAll.rawValue:
            NotificationCenter.default.post(
                name: .heimdallClusterArchiveRequested,
                object: nil,
                userInfo: userInfo
            )

        case HMNotificationAction.pullBack.rawValue:
            NotificationCenter.default.post(
                name: .heimdallPullRequested,
                object: nil,
                userInfo: userInfo
            )

        case HMNotificationAction.undo.rawValue:
            NotificationCenter.default.post(
                name: .heimdallUndoRequested,
                object: nil,
                userInfo: userInfo
            )

        case HMNotificationAction.viewDetails.rawValue:
            // Handled by the main app delegate — brings the window forward.
            break

        case HMNotificationAction.openSettings.rawValue:
            // Handled by the main app delegate — opens the settings pane.
            break

        case HMNotificationAction.snooze.rawValue:
            // Re-deliver in 2 hours.
            if let path = userInfo["itemPath"] as? String {
                let content = response.notification.request.content.mutableCopy() as! UNMutableNotificationContent
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 7200, repeats: false)
                let request = UNNotificationRequest(
                    identifier: "heimdall-snooze-\(UUID().uuidString)",
                    content: content,
                    trigger: trigger
                )
                self.center.add(request, withCompletionHandler: nil)
                _ = path  // Suppress unused warning.
            }

        default:
            break
        }

        completionHandler()
    }

    /// Show notifications even when the app is in the foreground.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}

// MARK: - Notification Record

/// Lightweight record of a delivered notification for history display.
struct NotificationRecord: Identifiable, Codable {
    let id: String
    let title: String
    let body: String
    let date: Date
    let category: String
}
