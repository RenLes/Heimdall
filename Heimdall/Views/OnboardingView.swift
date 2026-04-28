// OnboardingView.swift
// Heimdall — First-run welcome and setup flow

import SwiftUI

struct OnboardingView: View {
    @EnvironmentObject var preferences: UserPreferences
    @State private var currentStep = 0
    @State private var selectedFolders: Set<String> = []
    @State private var selectedPersonality = "balanced"
    @Environment(\.dismiss) private var dismiss

    private let defaultFolders: [(String, String, String)] = [
        ("Desktop", NSHomeDirectory() + "/Desktop", "desktopcomputer"),
        ("Downloads", NSHomeDirectory() + "/Downloads", "arrow.down.circle.fill"),
        ("Documents", NSHomeDirectory() + "/Documents", "doc.fill"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            // Progress indicator
            HStack(spacing: 8) {
                ForEach(0..<3) { step in
                    Capsule()
                        .fill(step <= currentStep ? Color.orange : Color.gray.opacity(0.3))
                        .frame(height: 4)
                }
            }
            .padding(.horizontal, 40)
            .padding(.top, 20)

            Spacer()

            // Step content
            switch currentStep {
            case 0: welcomeStep
            case 1: folderStep
            case 2: personalityStep
            default: EmptyView()
            }

            Spacer()

            // Navigation
            HStack {
                if currentStep > 0 {
                    Button("Back") {
                        withAnimation { currentStep -= 1 }
                    }
                    .buttonStyle(.bordered)
                }

                Spacer()

                if currentStep < 2 {
                    Button("Next") {
                        withAnimation { currentStep += 1 }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                } else {
                    Button("Start Watching") {
                        completeOnboarding()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                }
            }
            .padding(.horizontal, 40)
            .padding(.bottom, 30)
        }
        .frame(width: 500, height: 420)
    }

    // MARK: - Step 1: Welcome

    private var welcomeStep: some View {
        VStack(spacing: 16) {
            Image(systemName: "eye.trianglebadge.exclamationmark")
                .font(.system(size: 56))
                .foregroundStyle(.orange)

            Text("Welcome to Heimdall")
                .font(.title.bold())

            Text("The all-seeing file guardian for your Mac.")
                .font(.title3)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 10) {
                featureRow(icon: "magnifyingglass", text: "Watches your files and learns what matters")
                featureRow(icon: "archivebox.fill", text: "Quietly archives what you don't need")
                featureRow(icon: "brain.head.profile", text: "Uses on-device AI to make smart decisions")
                featureRow(icon: "lock.shield.fill", text: "Everything stays on your Mac, always")
            }
            .padding(.top, 8)
        }
        .padding(.horizontal, 40)
    }

    private func featureRow(icon: String, text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(.orange)
                .frame(width: 24)
            Text(text)
                .font(.body)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Step 2: Folder Selection

    private var folderStep: some View {
        VStack(spacing: 16) {
            Image(systemName: "folder.badge.gearshape")
                .font(.system(size: 40))
                .foregroundStyle(.orange)

            Text("Choose folders to watch")
                .font(.title2.bold())

            Text("Heimdall will monitor these folders for files that can be archived.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            VStack(spacing: 8) {
                ForEach(defaultFolders, id: \.1) { name, path, icon in
                    Button {
                        if selectedFolders.contains(path) {
                            selectedFolders.remove(path)
                        } else {
                            selectedFolders.insert(path)
                        }
                    } label: {
                        HStack {
                            Image(systemName: icon)
                                .foregroundStyle(.orange)
                                .frame(width: 24)
                            Text(name)
                                .font(.body)
                            Spacer()
                            Image(systemName: selectedFolders.contains(path) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selectedFolders.contains(path) ? .orange : .secondary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.quaternary)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
        }
        .padding(.horizontal, 40)
        .onAppear {
            // Default to Desktop and Downloads
            selectedFolders = Set(defaultFolders.prefix(2).map(\.1))
        }
    }

    // MARK: - Step 3: Personality

    private var personalityStep: some View {
        VStack(spacing: 16) {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 40))
                .foregroundStyle(.orange)

            Text("How should Heimdall behave?")
                .font(.title2.bold())

            VStack(spacing: 8) {
                personalityOption(
                    key: "minimal",
                    title: "Minimal",
                    description: "Watches silently, rarely speaks up. You scan manually.",
                    icon: "moon.fill"
                )
                personalityOption(
                    key: "balanced",
                    title: "Balanced",
                    description: "Offers suggestions at a comfortable pace. Recommended.",
                    icon: "equal.circle.fill"
                )
                personalityOption(
                    key: "proactive",
                    title: "Proactive",
                    description: "Actively hunts for things to archive. More notifications.",
                    icon: "bolt.fill"
                )
            }
            .padding(.horizontal, 20)
        }
        .padding(.horizontal, 40)
    }

    private func personalityOption(key: String, title: String, description: String, icon: String) -> some View {
        Button {
            selectedPersonality = key
        } label: {
            HStack {
                Image(systemName: icon)
                    .foregroundStyle(.orange)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.medium))
                    Text(description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: selectedPersonality == key ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selectedPersonality == key ? .orange : .secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.quaternary)
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Complete

    private func completeOnboarding() {
        preferences.watchedFolders = Array(selectedFolders)
        UserDefaults.standard.set(selectedPersonality, forKey: "heimdall_personality")
        preferences.onboardingCompleted = true
        dismiss()
    }
}
