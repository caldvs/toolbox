import Foundation

struct Dictation: Codable, Identifiable, Hashable {
    var id = UUID()
    var date: Date
    var text: String
    var duration: TimeInterval
    var app: String?
    var words: Int { TextCleanup.wordCount(text) }
}

struct Replacement: Codable, Identifiable, Hashable {
    var id = UUID()
    var from: String
    var to: String
}

/// Tiny JSON persistence in ~/Library/Application Support/Toolbox/Murmur.
enum MurmurStore {
    static var folder: URL {
        let url = DataFolders.murmur
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func load<T: Decodable>(_ name: String, as: T.Type) -> T? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(T.self, from: data)
    }

    static func save<T: Encodable>(_ value: T, _ name: String) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(value) else { return }
        try? data.write(to: folder.appendingPathComponent(name), options: .atomic)
    }
}
