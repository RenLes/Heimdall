// CloudSyncManager.swift
// Heimdall — Cloud sync stub (v1: local-only, reserved for v2 AetherSync integration)

import Foundation

/// No-op stub for v1. Cloud sync via AetherSync is planned for v2.
final class CloudSyncManager: ObservableObject {

    static let shared = CloudSyncManager()

    @Published private(set) var lastExternalSyncDate: Date?
    @Published private(set) var isSyncing: Bool = false
    @Published private(set) var syncError: String?

    private init() {}

    func startObserving() {}
    func synchronize() {}
    func pushToCloud(key: String, value: Any) {}
    func removeFromCloud(key: String) {}
    func pushAllPreferences() {}
}
