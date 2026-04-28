// HeimdallApp.swift
// Heimdall — The All-Seeing File Guardian
// Named for the Norse gatekeeper who watches over Bifrost.
// macOS 26+ · Apple Intelligence · Local-first archival

import SwiftUI

@main
@available(macOS 26.0, *)
struct HeimdallApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var showOnboarding = false

    var body: some Scene {
        Settings {
            SettingsView()
                .environmentObject(appDelegate.preferences)
        }

        Window("Welcome to Heimdall", id: "onboarding") {
            OnboardingView()
                .environmentObject(appDelegate.preferences)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
    }
}
