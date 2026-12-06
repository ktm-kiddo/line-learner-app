import Foundation

/// Greenroom's own files, as sent between devices and castmates.
///
/// Both kinds are saved as `.greenroom`: a script on its own (JSON) and a script with its audio (a
/// zip). Which one a file is comes from its first bytes, so they can share the extension. Files
/// from earlier versions, `.linelearner` and `.linelearnerpack`, still open.
public enum SharedFile {
    public enum Kind: Sendable, Equatable { case script, package }

    public static let fileExtension = "greenroom"
    /// The script's own extension before Greenroom (still the library's storage format).
    public static let legacyScriptExtension = "linelearner"
    public static let legacyPackageExtension = "linelearnerpack"
    /// Every extension Greenroom opens as one of its own files.
    public static let extensions: Set<String> = [fileExtension, legacyScriptExtension, legacyPackageExtension]

    /// Whether the file is one of Greenroom's own, by its name alone.
    public static func isShared(_ url: URL) -> Bool {
        extensions.contains(url.pathExtension.lowercased())
    }

    /// What kind of Greenroom file this is, or nil when it isn't one. A `.greenroom` file is read
    /// (only its first bytes) to tell a package from a plain script.
    public static func kind(of url: URL) -> Kind? {
        switch url.pathExtension.lowercased() {
        case legacyScriptExtension: return .script
        case legacyPackageExtension: return .package
        case fileExtension:
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            guard let handle = try? FileHandle(forReadingFrom: url) else { return .script }
            defer { try? handle.close() }
            return kind(ofContents: (try? handle.read(upToCount: 4)) ?? Data())
        default: return nil
        }
    }

    /// A zip (every package) starts "PK"; a script is JSON.
    public static func kind(ofContents prefix: Data) -> Kind {
        prefix.starts(with: [0x50, 0x4B]) ? .package : .script
    }
}
