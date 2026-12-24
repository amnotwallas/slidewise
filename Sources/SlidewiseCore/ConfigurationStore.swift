import Foundation

public enum ConfigurationError: Error, Equatable {
    case newerVersion(Int)
    case notAProfile
}

/// Reads and writes versioned JSON files.
public struct ConfigurationStore: Sendable {
    public enum LoadResult: Equatable, Sendable {
        case loaded(Configuration)
        case firstLaunch(Configuration)
        /// The file could not be used. It was kept at `backup`, if possible.
        case recovered(Configuration, backup: URL?)
    }

    public let fileURL: URL

    public init(directory: URL) {
        fileURL = directory.appending(path: "configuration.json")
    }

    public static var standard: ConfigurationStore {
        ConfigurationStore(directory: .applicationSupportDirectory.appending(path: "Slidewise"))
    }

    public func load() -> LoadResult {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return .firstLaunch(.standard)
        }
        do {
            return .loaded(try Self.decode(Data(contentsOf: fileURL)))
        } catch {
            let stamp = Int(Date().timeIntervalSince1970)
            let backup = fileURL.deletingLastPathComponent()
                .appending(path: "configuration.backup-\(stamp).json")
            let copied = (try? FileManager.default.copyItem(at: fileURL, to: backup)) != nil
            return .recovered(.standard, backup: copied ? backup : nil)
        }
    }

    public func save(_ configuration: Configuration) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encoder.encode(configuration).write(to: fileURL, options: .atomic)
    }

    static func decode(_ data: Data) throws -> Configuration {
        try checkVersion(data)
        return try JSONDecoder().decode(Configuration.self, from: data).sanitized
    }

    // MARK: Profile files

    private struct ProfileFile: Codable {
        static let format = "slidewise-profile"
        var format = Self.format
        var schemaVersion = Configuration.currentVersion
        var profile: Profile
    }

    public static func export(_ profile: Profile) throws -> Data {
        try encoder.encode(ProfileFile(profile: profile))
    }

    public static func importProfile(_ data: Data) throws -> Profile {
        try checkVersion(data)
        guard let file = try? JSONDecoder().decode(ProfileFile.self, from: data),
            file.format == ProfileFile.format
        else { throw ConfigurationError.notAProfile }
        return file.profile.sanitized.withNewIdentifiers
    }

    // MARK: Helpers

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    /// Checked first, because a newer file may not decode with today's types.
    private static func checkVersion(_ data: Data) throws {
        struct Header: Decodable { var schemaVersion: Int }
        guard let header = try? JSONDecoder().decode(Header.self, from: data) else {
            throw ConfigurationError.notAProfile
        }
        if header.schemaVersion > Configuration.currentVersion {
            throw ConfigurationError.newerVersion(header.schemaVersion)
        }
    }
}
