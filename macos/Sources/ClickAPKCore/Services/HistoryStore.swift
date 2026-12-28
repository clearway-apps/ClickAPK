import Foundation

public enum HistoryStore {
    private static let maxEntries = 100

    private static var historyFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("ClickAPK", isDirectory: true)
            .appendingPathComponent("history.json")
    }

    public static func load() -> [InstallHistoryEntry] {
        let url = historyFileURL
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([InstallHistoryEntry].self, from: data)) ?? []
    }

    public static func save(_ entries: [InstallHistoryEntry]) {
        let trimmed = Array(entries.prefix(maxEntries))
        let url = historyFileURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted]
        if let data = try? encoder.encode(trimmed) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
