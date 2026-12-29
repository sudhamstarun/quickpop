import Foundation

public struct CommandResult: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public var succeeded: Bool {
        exitCode == 0
    }

    public init(exitCode: Int32, stdout: String = "", stderr: String = "") {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

public protocol CommandRunning: Sendable {
    func run(executable: String, arguments: [String], environment: [String: String]?) -> CommandResult
    func findExecutable(named: String, override: String?) -> String?
}

public extension CommandRunning {
    func run(executable: String, arguments: [String]) -> CommandResult {
        run(executable: executable, arguments: arguments, environment: nil)
    }
}

public final class SystemCommandRunner: CommandRunning, Sendable {
    public static let standardSearchPaths: [String] = [
        "/opt/homebrew/bin",
        "/usr/local/bin",
        "\(NSHomeDirectory())/.local/bin",
        "/run/current-system/sw/bin",
        "/usr/bin",
        "/bin",
        "/usr/sbin",
        "/sbin",
    ]

    public init() {}

    public func run(
        executable: String,
        arguments: [String],
        environment: [String: String]? = nil
    ) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        var env = ProcessInfo.processInfo.environment
        let existingPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let combinedPaths = (Self.standardSearchPaths + existingPath.split(separator: ":").map(String.init))
        var seen = Set<String>()
        let uniquePaths = combinedPaths.filter { seen.insert($0).inserted }
        env["PATH"] = uniquePaths.joined(separator: ":")

        if let environment {
            for (k, v) in environment {
                env[k] = v
            }
        }
        process.environment = env

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return CommandResult(exitCode: -1, stdout: "", stderr: error.localizedDescription)
        }

        // Read both pipes concurrently to prevent pipe-buffer deadlocks.
        let group = DispatchGroup()
        final class DataBox: @unchecked Sendable {
            var data = Data()
        }
        let outBox = DataBox()
        let errBox = DataBox()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outBox.data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errBox.data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        process.waitUntilExit()
        group.wait()

        let stdout = String(data: outBox.data, encoding: .utf8) ?? ""
        let stderr = String(data: errBox.data, encoding: .utf8) ?? ""
        return CommandResult(exitCode: process.terminationStatus, stdout: stdout, stderr: stderr)
    }

    public func findExecutable(named: String, override: String? = nil) -> String? {
        let fm = FileManager.default

        if let override, !override.isEmpty {
            let expanded = expandTilde(override)
            if expanded.contains("/") {
                return fm.isExecutableFile(atPath: expanded) ? expanded : nil
            }
            if let found = findExecutable(named: expanded, override: nil) {
                return found
            }
        }

        if named.contains("/") {
            let expanded = expandTilde(named)
            return fm.isExecutableFile(atPath: expanded) ? expanded : nil
        }

        let envPaths = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init)

        var seen = Set<String>()
        for dir in (Self.standardSearchPaths + envPaths) where seen.insert(dir).inserted {
            let candidate = URL(fileURLWithPath: dir).appendingPathComponent(named).path
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }

        return nil
    }

    private func expandTilde(_ path: String) -> String {
        if path.hasPrefix("~/") {
            return NSHomeDirectory() + String(path.dropFirst())
        }
        return path
    }
}
