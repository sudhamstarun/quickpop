import Foundation

public final class PaneOpenLogger: @unchecked Sendable {
    public let logFileURL: URL
    public let debugEnabled: Bool
    private let lock = NSLock()

    public static var defaultLogFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/paneopen.log")
    }

    public init(logFileURL: URL = PaneOpenLogger.defaultLogFileURL, debugEnabled: Bool = false) {
        self.logFileURL = logFileURL
        self.debugEnabled = debugEnabled
    }

    public func debug(_ message: String) {
        guard debugEnabled else { return }
        write(level: "DEBUG", message: message)
    }

    public func info(_ message: String) {
        guard debugEnabled else { return }
        write(level: "INFO", message: message)
    }

    public func error(_ message: String) {
        write(level: "ERROR", message: message)
    }

    private func write(level: String, message: String) {
        lock.lock()
        defer { lock.unlock() }

        let timestamp = ISO8601DateFormatter().string(from: Date())
        let line = "[\(timestamp)] [\(level)] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }

        let fm = FileManager.default
        let dir = logFileURL.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        if !fm.fileExists(atPath: logFileURL.path) {
            fm.createFile(atPath: logFileURL.path, contents: data)
            return
        }

        if let handle = try? FileHandle(forWritingTo: logFileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        }
    }

    public static func readRecentLines(count: Int = 50, from url: URL = defaultLogFileURL) -> String? {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
        let tail = lines.suffix(count)
        return tail.joined(separator: "\n")
    }
}
