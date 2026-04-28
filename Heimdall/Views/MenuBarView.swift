// MenuBarView.swift
// Heimdall — Menu bar popover UI
//
// The primary interface for Heimdall: a compact popover anchored to the
// menu bar that shows real-time status, quick stats, and one-tap actions.

import SwiftUI
import Combine

// MARK: - Notification Names

extension Notification.Name {
    /// Posted when the user taps the "Scan Now" button in the menu bar popover.
    static let heimdallScanNow = Notification.Name("heimdallScanNow")
}

// MARK: - Menu Bar View

struct MenuBarView: View {
    @StateObject private var statsVM = StatsViewModel()
    @State private var isScanning = false
    @State private var showingAllStats = false

    var body: some View {
        VStack(spacing: 0) {
            // Header
            headerSection

            Divider()
                .padding(.horizontal, 12)

            // Status
            statusSection

            Divider()
                .padding(.horizontal, 12)

            // Quick Stats
            quickStatsSection

            // Weekly inline
            WeeklyStatsInlineView(viewModel: statsVM)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

            Divider()
                .padding(.horizontal, 12)

            // Feature pills
            featurePillsSection

            Divider()
                .padding(.horizontal, 12)

            // Actions
            actionsSection
        }
        .frame(width: 320)
        .background(.ultraThinMaterial)
        .sheet(isPresented: $showingAllStats) {
            ArchiveHistoryView()
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack {
            Image(systemName: "eye.trianglebadge.exclamationmark")
                .font(.title2)
                .foregroundStyle(.orange)
            Text("Heimdall")
                .font(.headline)
            Spacer()
            TrialBadgeView()
            Button {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            } label: {
                Image(systemName: "gear")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - Status

    private var statusSection: some View {
        HStack {
            Circle()
                .fill(isScanning ? Color.blue : Color.green)
                .frame(width: 8, height: 8)
            Text(isScanning ? "Scanning..." : "Watching all realms")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    // MARK: - Quick Stats

    private var quickStatsSection: some View {
        HStack(spacing: 12) {
            MiniStat(
                icon: "archivebox.fill",
                value: "\(statsVM.archivedToday)",
                label: "Today"
            )
            MiniStat(
                icon: "arrow.triangle.2.circlepath",
                value: statsVM.spaceSaved,
                label: "Saved"
            )
            MiniStat(
                icon: "folder.fill",
                value: "\(statsVM.watchedFolders)",
                label: "Watched"
            )
            MiniStat(
                icon: "brain.head.profile",
                value: "\(statsVM.learnedPatterns)",
                label: "Patterns"
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - Feature Pills

    private var featurePillsSection: some View {
        HStack(spacing: 6) {
            FeaturePill(title: "Auto-Archive", isActive: true)
            FeaturePill(title: "Smart Rules", isActive: true)
            FeaturePill(title: "Local", isActive: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    // MARK: - Actions

    private var actionsSection: some View {
        HStack(spacing: 12) {
            Button {
                isScanning = true
                NotificationCenter.default.post(name: .heimdallScanNow, object: nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    isScanning = false
                }
            } label: {
                Label("Scan Now", systemImage: "magnifyingglass")
                    .font(.subheadline.weight(.medium))
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .disabled(isScanning)

            Button {
                showingAllStats.toggle()
            } label: {
                Label("Full Stats", systemImage: "chart.bar.fill")
                    .font(.subheadline)
            }
            .buttonStyle(.bordered)

            Spacer()

            Button {
                NSApp.terminate(nil)
            } label: {
                Image(systemName: "power")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Quit Heimdall")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

// MARK: - Feature Pill

/// A small capsule badge indicating whether a Heimdall feature is enabled.
struct FeaturePill: View {
    let title: String
    let isActive: Bool

    var body: some View {
        Text(title)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(isActive ? Color.green.opacity(0.15) : Color.gray.opacity(0.1))
            .foregroundStyle(isActive ? .green : .secondary)
            .clipShape(Capsule())
    }
}

// MARK: - Mini Stat

/// A compact stat cell for the menu bar quick-stats row.
struct MiniStat: View {
    let icon: String
    let value: String
    let label: String

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(.orange)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Stats View Model

/// Drives the menu bar stats display. Aggregates data from Heimdall's
/// archival engine and learning store.
class StatsViewModel: ObservableObject {
    @Published var archivedToday: Int = 0
    @Published var spaceSaved: String = "0 MB"
    @Published var watchedFolders: Int = 0
    @Published var learnedPatterns: Int = 0
    @Published var weeklyData: [DayStat] = []

    private let archiver = ArchiveService()

    init() {
        loadStats()
    }

    func loadStats() {
        Task { @MainActor in
            let archived = await archiver.listArchivedFiles()
            let today = Calendar.current.startOfDay(for: Date())
            let todayStr = {
                let f = DateFormatter()
                f.dateFormat = "yyyy-MM-dd"
                return f.string(from: today)
            }()

            // Count files archived today by checking archive path for today's date directory
            archivedToday = archived.filter { $0.archivePath.contains(todayStr) }.count

            // Calculate total space saved from all archived files
            let totalBytes = archived.reduce(Int64(0)) { sum, item in
                let attrs = try? FileManager.default.attributesOfItem(atPath: item.archivePath)
                return sum + ((attrs?[.size] as? Int64) ?? 0)
            }
            spaceSaved = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)

            // Watched folders from preferences
            watchedFolders = UserPreferences.shared.watchedFolders.count

            // Learned patterns from store
            let stats = await LearningStore.shared.allWeeklyStats()
            learnedPatterns = stats.count

            // Weekly data from actual stats
            weeklyData = (0..<7).map { offset in
                let date = Calendar.current.date(byAdding: .day, value: -6 + offset, to: Date()) ?? Date()
                let dayStr = {
                    let f = DateFormatter()
                    f.dateFormat = "yyyy-MM-dd"
                    return f.string(from: date)
                }()
                let count = archived.filter { $0.archivePath.contains(dayStr) }.count
                return DayStat(date: date, count: count)
            }
        }
    }

    func refresh() {
        loadStats()
    }
}

/// A single day's archival count for the weekly sparkline.
struct DayStat: Identifiable {
    let id = UUID()
    let date: Date
    let count: Int
}

// MARK: - Weekly Stats Inline View

/// A compact inline bar chart showing the last 7 days of archival activity.
struct WeeklyStatsInlineView: View {
    @ObservedObject var viewModel: StatsViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("This Week")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            HStack(alignment: .bottom, spacing: 4) {
                ForEach(viewModel.weeklyData) { day in
                    VStack(spacing: 2) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.orange.opacity(0.7))
                            .frame(width: 28, height: CGFloat(day.count) * 2)
                        Text(dayLabel(day.date))
                            .font(.system(size: 8))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func dayLabel(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE"
        return String(formatter.string(from: date).prefix(2))
    }
}

// MARK: - Preview

#Preview {
    MenuBarView()
        .frame(width: 320, height: 500)
}
