// ArchiveHistoryView.swift
// Heimdall — Archive browsing and restore UI

import SwiftUI

struct ArchivedFileItem: Identifiable {
    let id = UUID()
    let archivePath: String
    let originalPath: String
    let fileName: String
    let fileSize: Int64
    let archiveDate: String

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }
}

struct ArchiveHistoryView: View {
    @State private var items: [ArchivedFileItem] = []
    @State private var searchText = ""
    @State private var isLoading = true
    @State private var restoreError: String?

    private let archiver = ArchiveService()

    var filteredItems: [ArchivedFileItem] {
        if searchText.isEmpty { return items }
        return items.filter {
            $0.fileName.localizedCaseInsensitiveContains(searchText) ||
            $0.originalPath.localizedCaseInsensitiveContains(searchText)
        }
    }

    var groupedItems: [(String, [ArchivedFileItem])] {
        let grouped = Dictionary(grouping: filteredItems, by: \.archiveDate)
        return grouped.sorted { $0.key > $1.key }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Image(systemName: "archivebox.fill")
                    .foregroundStyle(.orange)
                    .font(.title2)
                Text("Archive History")
                    .font(.headline)
                Spacer()
                Text("\(items.count) files")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding()

            // Search
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search archived files...", text: $searchText)
                    .textFieldStyle(.plain)
            }
            .padding(8)
            .background(.quaternary)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal)

            Divider()
                .padding(.top, 8)

            if isLoading {
                Spacer()
                ProgressView("Loading archive...")
                Spacer()
            } else if filteredItems.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "archivebox")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text(searchText.isEmpty ? "No archived files yet" : "No matches found")
                        .foregroundStyle(.secondary)
                }
                Spacer()
            } else {
                List {
                    ForEach(groupedItems, id: \.0) { date, dateItems in
                        Section(header: Text(date)) {
                            ForEach(dateItems) { item in
                                ArchivedFileRow(item: item) {
                                    restoreFile(item)
                                }
                            }
                        }
                    }
                }
                .listStyle(.inset)
            }

            if let error = restoreError {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Dismiss") { restoreError = nil }
                        .font(.caption)
                }
                .padding(8)
                .background(.red.opacity(0.1))
            }
        }
        .frame(minWidth: 480, minHeight: 400)
        .task {
            await loadArchive()
        }
    }

    private func loadArchive() async {
        let archived = await archiver.listArchivedFiles()
        let fm = FileManager.default

        let loaded = archived.compactMap { (archivePath, originalPath) -> ArchivedFileItem? in
            let url = URL(fileURLWithPath: archivePath)
            let attrs = try? fm.attributesOfItem(atPath: archivePath)
            let size = (attrs?[.size] as? Int64) ?? 0

            // Extract date from path (archive dirs are yyyy-MM-dd)
            let components = archivePath.components(separatedBy: "/")
            let dateDir = components.first(where: { $0.count == 10 && $0.contains("-") }) ?? "Unknown"

            return ArchivedFileItem(
                archivePath: archivePath,
                originalPath: originalPath,
                fileName: url.lastPathComponent,
                fileSize: size,
                archiveDate: dateDir
            )
        }

        await MainActor.run {
            items = loaded
            isLoading = false
        }
    }

    private func restoreFile(_ item: ArchivedFileItem) {
        Task {
            do {
                try await archiver.restoreFile(
                    originalPath: item.originalPath,
                    archivePath: item.archivePath
                )
                await loadArchive()
            } catch {
                await MainActor.run {
                    restoreError = error.localizedDescription
                }
            }
        }
    }
}

struct ArchivedFileRow: View {
    let item: ArchivedFileItem
    let onRestore: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: iconForExtension(item.fileName))
                .foregroundStyle(.orange)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.fileName)
                    .font(.body)
                    .lineLimit(1)
                Text(item.originalPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            Text(item.formattedSize)
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()

            Button("Restore") {
                onRestore()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.vertical, 2)
    }

    private func iconForExtension(_ fileName: String) -> String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        switch ext {
        case "pdf": return "doc.fill"
        case "jpg", "jpeg", "png", "heic", "gif": return "photo.fill"
        case "mp4", "mov": return "film.fill"
        case "mp3", "wav", "aac": return "music.note"
        case "zip", "tar", "gz": return "doc.zipper"
        case "swift", "py", "js", "ts": return "chevron.left.forwardslash.chevron.right"
        case "dmg", "pkg": return "externaldrive.fill"
        default: return "doc.fill"
        }
    }
}
