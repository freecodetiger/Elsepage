import Foundation
import LibraryCore

/// Lightweight atomic JSON persistence for the user's physical multi-tier bookcase
/// arrangement (`Library/Application Support/bookcase-layout.json`).
/// Decoupled from `readloop.sqlite` so organizing shelves never risks reading data.
@MainActor
final class BookcaseLayoutStore {
    private let fileURL: URL

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            self.fileURL = support.appendingPathComponent("bookcase-layout.json", isDirectory: false)
        }
    }

    func load() -> BookcaseLayout? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(BookcaseLayout.self, from: data)
    }

    func save(_ layout: BookcaseLayout) {
        let directory = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(layout) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
