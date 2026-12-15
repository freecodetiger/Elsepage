import Foundation
import LibraryCore

/// Lightweight atomic JSON persistence for per-book custom spine appearance overrides
/// (`Library/Application Support/bookcase-appearances.json`).
@MainActor
final class BookSpineAppearanceStore {
    private let fileURL: URL

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            self.fileURL = support.appendingPathComponent("bookcase-appearances.json", isDirectory: false)
        }
    }

    func load() -> [BookID: BookSpineAppearance] {
        guard let data = try? Data(contentsOf: fileURL),
              let raw = try? JSONDecoder().decode([String: BookSpineAppearance].self, from: data)
        else { return [:] }
        var result: [BookID: BookSpineAppearance] = [:]
        for (key, value) in raw where !value.isDefault {
            if let uuid = UUID(uuidString: key) {
                result[BookID(rawValue: uuid)] = value
            }
        }
        return result
    }

    func save(_ map: [BookID: BookSpineAppearance]) {
        let directory = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var raw: [String: BookSpineAppearance] = [:]
        for (id, appearance) in map where !appearance.isDefault {
            raw[id.rawValue.uuidString] = appearance
        }
        guard let data = try? JSONEncoder().encode(raw) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

/// Lightweight atomic JSON cache of cover-derived `BookSpineColorPreset` mappings
/// (`Library/Application Support/bookcase-cover-colors.json`) so subsequent launches
/// render every book's exact cover-matched heritage swatch on frame 1 with zero flicker.
@MainActor
final class BookCoverColorCacheStore {
    private let fileURL: URL

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            self.fileURL = support.appendingPathComponent("bookcase-cover-colors.json", isDirectory: false)
        }
    }

    func load() -> [BookID: BookSpineColorPreset] {
        guard let data = try? Data(contentsOf: fileURL),
              let raw = try? JSONDecoder().decode([String: BookSpineColorPreset].self, from: data)
        else { return [:] }
        var result: [BookID: BookSpineColorPreset] = [:]
        for (key, value) in raw where value != .automatic {
            if let uuid = UUID(uuidString: key) {
                result[BookID(rawValue: uuid)] = value
            }
        }
        return result
    }

    func save(_ map: [BookID: BookSpineColorPreset]) {
        let directory = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var raw: [String: BookSpineColorPreset] = [:]
        for (id, preset) in map where preset != .automatic {
            raw[id.rawValue.uuidString] = preset
        }
        guard let data = try? JSONEncoder().encode(raw) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
