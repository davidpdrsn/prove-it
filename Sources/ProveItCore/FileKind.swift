import Foundation

/// Picks an `ItemKind` for a file from its extension, falling back to sniffing for text.
public enum FileKind {
    public static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "tiff", "tif", "bmp",
    ]

    /// Formats AVFoundation can play.
    public static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]

    public static let textExtensions: Set<String> = ["txt", "text", "md", "markdown", "log", "csv"]

    /// Maps file extensions to a language name for code items.
    public static let codeLanguages: [String: String] = [
        "swift": "swift", "rs": "rust", "go": "go", "py": "python", "rb": "ruby",
        "js": "javascript", "mjs": "javascript", "cjs": "javascript", "jsx": "jsx",
        "ts": "typescript", "tsx": "tsx", "java": "java", "kt": "kotlin", "scala": "scala",
        "c": "c", "h": "c", "cc": "cpp", "cpp": "cpp", "hpp": "cpp", "m": "objc", "mm": "objc",
        "cs": "csharp", "sh": "shell", "bash": "shell", "zsh": "shell", "fish": "fish",
        "nix": "nix", "toml": "toml", "yaml": "yaml", "yml": "yaml", "json": "json",
        "html": "html", "css": "css", "scss": "scss", "sql": "sql", "lua": "lua",
        "ex": "elixir", "exs": "elixir", "erl": "erlang", "hs": "haskell", "ml": "ocaml",
        "zig": "zig", "dart": "dart", "php": "php", "xml": "xml", "graphql": "graphql",
        "proto": "protobuf", "diff": "diff", "patch": "diff", "dockerfile": "dockerfile",
    ]

    public struct Detected: Equatable, Sendable {
        public var kind: ItemKind
        public var language: String?
    }

    /// Detects the kind from the file name alone. Returns nil when the extension is unknown.
    public static func detect(fileName: String) -> Detected? {
        let url = URL(fileURLWithPath: fileName)
        let ext = url.pathExtension.lowercased()
        let base = url.lastPathComponent.lowercased()

        if imageExtensions.contains(ext) { return Detected(kind: .image) }
        if videoExtensions.contains(ext) { return Detected(kind: .video) }
        if ext == "svg" { return Detected(kind: .svg) }
        if textExtensions.contains(ext) { return Detected(kind: .text) }
        if let language = codeLanguages[ext] { return Detected(kind: .code, language: language) }
        if base == "dockerfile" { return Detected(kind: .code, language: "dockerfile") }
        if base == "justfile" || base == "makefile" { return Detected(kind: .code, language: "make") }
        return nil
    }

    /// Detects the kind of a file on disk. Unknown extensions count as text when the
    /// first 8 KiB has no NUL bytes. Returns nil for binary files.
    public static func detect(url: URL) -> Detected? {
        if let detected = detect(fileName: url.lastPathComponent) { return detected }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let prefix = (try? handle.read(upToCount: 8192)) ?? Data()
        return prefix.contains(0) ? nil : Detected(kind: .text)
    }
}
