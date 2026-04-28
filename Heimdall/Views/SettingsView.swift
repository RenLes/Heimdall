// SettingsView.swift
// Heimdall — 6-tab settings window
//
// Comprehensive settings interface for Heimdall. Six tabs cover every
// aspect of the app's behavior: general preferences, watched folders,
// smart rules, notification style, cloud sync, and privacy.

import SwiftUI

// MARK: - Settings View

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsTab()
                .tabItem {
                    Label("General", systemImage: "gear")
                }

            FoldersSettingsTab()
                .tabItem {
                    Label("Folders", systemImage: "folder.badge.gearshape")
                }

            RulesSettingsTab()
                .tabItem {
                    Label("Rules", systemImage: "list.bullet.rectangle")
                }

            NotificationsSettingsTab()
                .tabItem {
                    Label("Notifications", systemImage: "bell.badge")
                }

            CloudSettingsTab()
                .tabItem {
                    Label("Cloud", systemImage: "icloud")
                }

            PrivacySettingsTab()
                .tabItem {
                    Label("Privacy", systemImage: "lock.shield")
                }
        }
        .frame(width: 560, height: 440)
    }
}

// MARK: - General Settings

struct GeneralSettingsTab: View {
    @AppStorage("heimdall_launchAtLogin") private var launchAtLogin = true
    @AppStorage("heimdall_scanInterval") private var scanInterval = 30
    @AppStorage("heimdall_personality") private var personality = "balanced"
    @AppStorage("heimdall_showDockIcon") private var showDockIcon = false

    private let personalities = [
        ("minimal", "Minimal — Heimdall watches silently, rarely speaks up."),
        ("balanced", "Balanced — Heimdall offers suggestions at a comfortable pace."),
        ("proactive", "Proactive — Heimdall actively hunts for things to archive.")
    ]

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Launch Heimdall at login", isOn: $launchAtLogin)
                Toggle("Show Heimdall in Dock", isOn: $showDockIcon)
            }

            Section("Scanning") {
                Picker("Scan interval", selection: $scanInterval) {
                    Text("Every 15 minutes").tag(15)
                    Text("Every 30 minutes").tag(30)
                    Text("Every hour").tag(60)
                    Text("Every 2 hours").tag(120)
                    Text("Manual only").tag(0)
                }
            }

            Section("Personality") {
                Picker("Heimdall personality", selection: $personality) {
                    ForEach(personalities, id: \.0) { key, _ in
                        Text(key.capitalized).tag(key)
                    }
                }
                .pickerStyle(.segmented)

                // Personality preview
                if let match = personalities.first(where: { $0.0 == personality }) {
                    Text(match.1)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                }
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}

// MARK: - Folders Settings

struct FoldersSettingsTab: View {
    @State private var watchedPaths: [String] = [
        NSHomeDirectory() + "/Desktop",
        NSHomeDirectory() + "/Downloads",
        NSHomeDirectory() + "/Documents"
    ]
    @State private var showFolderPicker = false

    var body: some View {
        Form {
            Section("Watched Folders") {
                List {
                    ForEach(watchedPaths, id: \.self) { path in
                        HStack {
                            Image(systemName: "folder.fill")
                                .foregroundStyle(.orange)
                            Text(path)
                                .font(.system(.body, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button(role: .destructive) {
                                watchedPaths.removeAll { $0 == path }
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(minHeight: 120)

                HStack {
                    Spacer()
                    Button {
                        showFolderPicker = true
                    } label: {
                        Label("Add Folder", systemImage: "plus")
                    }
                }
            }

            Section("Exclusions") {
                Text("Heimdall automatically ignores hidden files, system directories, and items in .gitignore.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}

// MARK: - Rules Settings

struct RulesSettingsTab: View {
    @AppStorage("heimdall_archiveAfterDays") private var archiveAfterDays = 30
    @AppStorage("heimdall_minFileSizeMB") private var minFileSizeMB = 10
    @AppStorage("heimdall_autoLearn") private var autoLearn = true

    var body: some View {
        Form {
            Section("Age Threshold") {
                Picker("Archive files untouched for", selection: $archiveAfterDays) {
                    Text("7 days").tag(7)
                    Text("14 days").tag(14)
                    Text("30 days").tag(30)
                    Text("60 days").tag(60)
                    Text("90 days").tag(90)
                }
                Text("Heimdall will suggest archiving files that haven't been opened or modified within this period.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Size Filter") {
                Picker("Only consider files larger than", selection: $minFileSizeMB) {
                    Text("No minimum").tag(0)
                    Text("1 MB").tag(1)
                    Text("10 MB").tag(10)
                    Text("50 MB").tag(50)
                    Text("100 MB").tag(100)
                }
            }

            Section("Machine Learning") {
                Toggle("Auto-learn from my decisions", isOn: $autoLearn)
                Text("When enabled, Heimdall learns from the files you choose to archive or keep, improving future suggestions.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}

// MARK: - Notifications Settings

struct NotificationsSettingsTab: View {
    @AppStorage("heimdall_notificationsEnabled") private var notificationsEnabled = true
    @AppStorage("heimdall_notificationStyle") private var notificationStyle = "conversational"
    @AppStorage("heimdall_quietHoursStart") private var quietHoursStart = 22
    @AppStorage("heimdall_quietHoursEnd") private var quietHoursEnd = 8
    @AppStorage("heimdall_weeklyDigest") private var weeklyDigest = true

    var body: some View {
        Form {
            Section("Notifications") {
                Toggle("Enable Heimdall notifications", isOn: $notificationsEnabled)

                Picker("Style", selection: $notificationStyle) {
                    Text("Conversational").tag("conversational")
                    Text("Compact").tag("compact")
                    Text("Silent (badge only)").tag("silent")
                }
            }

            Section("Quiet Hours") {
                HStack {
                    Picker("From", selection: $quietHoursStart) {
                        ForEach(0..<24) { hour in
                            Text("\(hour):00").tag(hour)
                        }
                    }
                    Picker("To", selection: $quietHoursEnd) {
                        ForEach(0..<24) { hour in
                            Text("\(hour):00").tag(hour)
                        }
                    }
                }
                Text("Heimdall won't disturb you during quiet hours.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Digest") {
                Toggle("Send weekly digest", isOn: $weeklyDigest)
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}

// MARK: - Cloud Settings

struct CloudSettingsTab: View {
    var body: some View {
        Form {
            Section("Cloud Sync") {
                HStack {
                    Image(systemName: "icloud.slash")
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Cloud sync coming in v2")
                            .font(.body.weight(.medium))
                        Text("AetherSync integration is planned for a future release. Heimdall currently operates in local-only mode.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("Local Storage") {
                HStack {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("All data is stored locally on this Mac")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Text("Archive location:")
                    Text("~/Library/Application Support/Heimdall/Archive/")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}

// MARK: - Privacy Settings

struct PrivacySettingsTab: View {
    @AppStorage("heimdall_analyticsEnabled") private var analyticsEnabled = false
    @AppStorage("heimdall_localMLOnly") private var localMLOnly = true
    @AppStorage("heimdall_excludeHidden") private var excludeHidden = true
    @State private var showClearConfirmation = false
    @State private var exportMessage: String?

    var body: some View {
        Form {
            Section("Privacy") {
                Toggle("Keep all ML processing on-device", isOn: $localMLOnly)
                Toggle("Exclude hidden files and folders", isOn: $excludeHidden)
                Toggle("Share anonymous usage analytics", isOn: $analyticsEnabled)
            }

            Section("Data") {
                Button("Export Heimdall Learned Patterns") {
                    exportLearnedData()
                }
                if let msg = exportMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button("Clear All Learned Data", role: .destructive) {
                    showClearConfirmation = true
                }
                .alert("Clear All Data?", isPresented: $showClearConfirmation) {
                    Button("Cancel", role: .cancel) { }
                    Button("Clear Everything", role: .destructive) {
                        Task {
                            await LearningStore.shared.resetAll()
                            exportMessage = "All learned data has been cleared."
                        }
                    }
                } message: {
                    Text("This will permanently delete all learned patterns, pull history, and feedback. This cannot be undone.")
                }
            }

            Section {
                WrappingHStack(alignment: .leading, spacing: 4) {
                    Image(systemName: "lock.shield.fill")
                        .foregroundStyle(.orange)
                    Text("Heimdall sees all but tells no one.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("All file analysis happens locally. No file contents ever leave your Mac.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    private func exportLearnedData() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "heimdall-patterns-export.json"
        panel.title = "Export Heimdall Learned Patterns"

        guard panel.runModal() == .OK, let url = panel.url else { return }

        Task {
            let feedback = await LearningStore.shared.allFeedback()
            let stats = await LearningStore.shared.allWeeklyStats()

            let exportData: [String: Any] = [
                "exportDate": ISO8601DateFormatter().string(from: Date()),
                "feedbackCount": feedback.count,
                "weeklyStatsCount": stats.count
            ]

            if let jsonData = try? JSONSerialization.data(withJSONObject: exportData, options: .prettyPrinted) {
                try? jsonData.write(to: url)
                await MainActor.run {
                    exportMessage = "Exported to \(url.lastPathComponent)"
                }
            }
        }
    }
}

// MARK: - WrappingHStack

/// A horizontal stack that wraps its children to the next line when
/// the available width is exceeded. Used in Heimdall's settings for
/// flowing tag-like layouts and multi-line captions.
struct WrappingHStack: Layout {
    var alignment: VerticalAlignment = .center
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = arrange(proposal: proposal, subviews: subviews)
        return result.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(proposal: proposal, subviews: subviews)
        for (index, position) in result.positions.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + position.x, y: bounds.minY + position.y),
                proposal: .unspecified
            )
        }
    }

    private struct ArrangeResult {
        var size: CGSize
        var positions: [CGPoint]
    }

    private func arrange(proposal: ProposedViewSize, subviews: Subviews) -> ArrangeResult {
        let maxWidth = proposal.width ?? .infinity
        var positions: [CGPoint] = []
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0
        var totalHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)

            if currentX + size.width > maxWidth, currentX > 0 {
                currentX = 0
                currentY += lineHeight + spacing
                lineHeight = 0
            }

            positions.append(CGPoint(x: currentX, y: currentY))
            currentX += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            totalWidth = max(totalWidth, currentX - spacing)
            totalHeight = currentY + lineHeight
        }

        return ArrangeResult(
            size: CGSize(width: totalWidth, height: totalHeight),
            positions: positions
        )
    }
}

// MARK: - Preview

#Preview {
    SettingsView()
}
