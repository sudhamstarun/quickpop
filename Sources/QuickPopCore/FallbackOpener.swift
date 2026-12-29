import AppKit
import Foundation
import UniformTypeIdentifiers

public struct FallbackOpener: Sendable {
    public let runner: CommandRunning
    public let config: QuickPopConfig
    public let logger: QuickPopLogger
    public let backupURL: URL
    public let selfBundleID: String

    public static let defaultProbeBundleIDs: [String] = [
        "dev.zed.Zed",
        "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92", // Cursor
        "com.sublimetext.4",
        "com.apple.TextEdit",
    ]

    public init(
        runner: CommandRunning,
        config: QuickPopConfig,
        logger: QuickPopLogger,
        backupURL: URL = QuickPopConfig.defaultBackupURL,
        selfBundleID: String = QuickPopConfig.bundleIdentifier
    ) {
        self.runner = runner
        self.config = config
        self.logger = logger
        self.backupURL = backupURL
        self.selfBundleID = selfBundleID
    }

    public func resolveFallbackBundleID(
        for target: OpenTarget,
        backup: HandlerBackup? = nil,
        isAppInstalled: (String) -> Bool = FallbackOpener.defaultIsAppInstalled
    ) -> String? {
        let configured = config.fallbackApp.trimmingCharacters(in: .whitespacesAndNewlines)
        if configured.lowercased() == "none" {
            return nil
        }

        // 1. Explicit user-configured fallback bundle ID (guarding against recursion)
        if !configured.isEmpty && configured.lowercased() != "auto" {
            guard configured.caseInsensitiveCompare(selfBundleID) != .orderedSame else {
                logger.error("Refusing to fallback to self bundle ID (\(selfBundleID)) to prevent loop")
                return nil
            }
            if isAppInstalled(configured) {
                return configured
            }
            logger.debug("Configured fallback_app '\(configured)' not found; falling back to auto")
        }

        // 2. Prior UTI handler recorded in backup-handlers.json
        let loadedBackup = backup ?? HandlerRegistry.loadBackup(from: backupURL)
        if let loadedBackup {
            let ext = URL(fileURLWithPath: target.path).pathExtension.lowercased()
            var candidateKeys: [String] = []
            if !ext.isEmpty {
                candidateKeys.append(".\(ext)")
                if let uti = UTType(filenameExtension: ext)?.identifier {
                    candidateKeys.append(uti)
                }
            }
            candidateKeys.append("public.plain-text")

            for key in candidateKeys {
                if let prior = loadedBackup.handlers[key],
                   !prior.isEmpty,
                   prior.caseInsensitiveCompare(selfBundleID) != .orderedSame,
                   isAppInstalled(prior) {
                    return prior
                }
            }
        }

        // 3. Installed GUI editor probe list
        for candidate in Self.defaultProbeBundleIDs {
            if candidate.caseInsensitiveCompare(selfBundleID) != .orderedSame && isAppInstalled(candidate) {
                return candidate
            }
        }

        return nil
    }

    public func open(_ target: OpenTarget) -> (succeeded: Bool, appName: String?) {
        guard let bundleID = resolveFallbackBundleID(for: target) else {
            logger.debug("No eligible fallback app resolved for \(target.path)")
            return (false, nil)
        }

        // Preserve line/column numbers when falling back to Zed or VS Code CLI
        if let line = target.line {
            let loc = target.column.map { "\(target.path):\(line):\($0)" } ?? "\(target.path):\(line)"
            if bundleID == "dev.zed.Zed", let zed = runner.findExecutable(named: "zed", override: nil) {
                let res = runner.run(executable: zed, arguments: [loc])
                if res.succeeded {
                    return (true, bundleID)
                }
            } else if bundleID == "com.microsoft.VSCode", let code = runner.findExecutable(named: "code", override: nil) {
                let res = runner.run(executable: code, arguments: ["-g", loc])
                if res.succeeded {
                    return (true, bundleID)
                }
            }
        }

        // Use /usr/bin/open -b <bundleID> -- <path> so both CLI and .app work reliably without recursion
        let res = runner.run(executable: "/usr/bin/open", arguments: ["-b", bundleID, target.path])
        if !res.succeeded {
            logger.error("Fallback open -b \(bundleID) failed: \(res.stderr)")
        }
        return (res.succeeded, bundleID)
    }

    public static func defaultIsAppInstalled(_ bundleID: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }
}
