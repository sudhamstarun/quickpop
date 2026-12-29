import AppKit
import CoreServices
import Foundation
import UniformTypeIdentifiers

public struct HandlerBackup: Codable, Sendable, Equatable {
    public let version: Int
    public var updatedAt: String
    public var handlers: [String: String]

    public init(version: Int = 1, updatedAt: String = ISO8601DateFormatter().string(from: Date()), handlers: [String: String]) {
        self.version = version
        self.updatedAt = updatedAt
        self.handlers = handlers
    }
}

public enum HandlerVerificationState: Sendable, Equatable {
    case verified
    case needsConfirmation
}

public struct HandlerInstallReport: Sendable {
    public let registered: [String]
    public let verified: [String]
    public let skippedAlreadySet: [String]
    public let needsConfirmation: [(target: String, editorHandler: String?, allHandler: String?)]
    public let failed: [(target: String, error: String)]
    public let backedUpCount: Int
    public let backupPath: String
}

public struct HandlerUninstallReport: Sendable {
    public let restored: [(target: String, bundleID: String)]
    public let failed: [(target: String, bundleID: String, error: String)]
    public let backupFound: Bool
}

public struct HandlerRegistry: Sendable {
    public let runner: CommandRunning
    public let bundleID: String
    public let backupURL: URL

    /// Minimal, high-leverage core parent UTIs + commonly overridden language UTIs
    /// (default for `quickpop setup` / `quickpop install`).
    /// Keeps macOS default-handler confirmation prompts low while covering most dev files.
    public static let defaultTargets: [String] = [
        "public.plain-text",
        "public.source-code",
        "net.daringfireball.markdown",
        "public.json",
        "public.yaml",
        "public.shell-script",
        "public.swift-source",
        "public.python-script",
    ]

    /// Extended preset (`quickpop install --full`) covering language-specific UTIs and common dev extensions.
    /// Intentionally excludes public.html, images, PDFs, media, and folders.
    public static let fullTargets: [String] = [
        // Core text & code UTIs
        "public.plain-text",
        "public.utf8-plain-text",
        "public.source-code",
        "public.script",
        "public.shell-script",
        "public.json",
        "public.yaml",
        "public.xml",
        "net.daringfireball.markdown",
        "public.swift-source",
        "public.python-script",
        "public.c-source",
        "public.c-header",
        "public.c-plus-plus-source",
        "public.c-plus-plus-header",
        "public.ruby-script",
        "public.perl-script",
        // Common developer file extensions
        ".md",
        ".txt",
        ".json",
        ".yaml",
        ".yml",
        ".toml",
        ".ts",
        ".tsx",
        ".js",
        ".jsx",
        ".mjs",
        ".cjs",
        ".rs",
        ".go",
        ".lua",
        ".zig",
        ".sql",
        ".css",
        ".scss",
        ".sh",
        ".zsh",
        ".bash",
        ".env",
        ".conf",
        ".ini",
        ".nix",
        ".tf",
    ]

    public init(
        runner: CommandRunning,
        bundleID: String = QuickPopConfig.bundleIdentifier,
        backupURL: URL = QuickPopConfig.defaultBackupURL
    ) {
        self.runner = runner
        self.bundleID = bundleID
        self.backupURL = backupURL
    }

    public func dutiExecutable() -> String? {
        runner.findExecutable(named: "duti", override: nil)
    }

    public func currentEditorHandler(for target: String) -> String? {
        if let uti = resolveUTI(for: target),
           let handler = queryLSRoleHandler(uti: uti, role: .editor),
           !handler.isEmpty {
            return handler
        }

        // Fallback to duti query
        guard let duti = dutiExecutable() else { return nil }
        if target.hasPrefix(".") {
            let ext = String(target.dropFirst())
            let res = runner.run(executable: duti, arguments: ["-x", ext])
            if res.succeeded {
                let lines = res.stdout.split(whereSeparator: \.isNewline).map {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if lines.count >= 3, !lines[2].isEmpty {
                    return lines[2]
                }
            }
        } else {
            let res = runner.run(executable: duti, arguments: ["-d", target])
            if res.succeeded {
                let id = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                if !id.isEmpty {
                    return id
                }
            }
        }

        return nil
    }

    public func currentAllHandler(for target: String) -> String? {
        guard let uti = resolveUTI(for: target) else { return nil }
        return queryLSRoleHandler(uti: uti, role: .all)
    }

    /// Returns the bundle identifier of the app `NSWorkspace` actually launches for `target`.
    /// This matches how macOS terminals (e.g. Ghostty) resolve `file://` URLs.
    public func resolvedOpenBundleID(for target: String) -> String? {
        guard let uti = resolveUTI(for: target),
              let utType = UTType(uti),
              let appURL = NSWorkspace.shared.urlForApplication(toOpen: utType),
              let bundle = Bundle(url: appURL) else {
            return nil
        }
        return bundle.bundleIdentifier
    }

    public static func classifyInstallResult(
        editorHandler: String?,
        allHandler: String?,
        bundleID: String,
        resolvedOpenHandler: String? = nil
    ) -> HandlerVerificationState {
        let editorMatches = editorHandler?.caseInsensitiveCompare(bundleID) == .orderedSame
        let allMatchesOrUnset = (allHandler == nil || allHandler!.isEmpty) ||
            allHandler?.caseInsensitiveCompare(bundleID) == .orderedSame
        if editorMatches && allMatchesOrUnset {
            return .verified
        }
        // When `LSCopyDefaultRoleHandlerForContentType(..., .all)` still displays a stale app
        // even though macOS actually opens the UTI with `bundleID`, treat it as verified.
        if editorMatches && resolvedOpenHandler?.caseInsensitiveCompare(bundleID) == .orderedSame {
            return .verified
        }
        return .needsConfirmation
    }

    public func install(targets: [String] = HandlerRegistry.defaultTargets, dryRun: Bool = false) throws -> HandlerInstallReport {
        var currentHandlers: [String: String] = [:]
        for target in targets {
            if let current = currentEditorHandler(for: target) {
                currentHandlers[target] = current
            }
        }

        let existingBackup = Self.loadBackup(from: backupURL)
        let merged = Self.mergeBackup(
            existing: existingBackup,
            currentHandlers: currentHandlers,
            selfBundleID: bundleID
        )

        if !dryRun {
            try Self.saveBackup(merged, to: backupURL)
        }

        var registered: [String] = []
        var verified: [String] = []
        var skippedAlreadySet: [String] = []
        var needsConfirmation: [(target: String, editorHandler: String?, allHandler: String?)] = []
        var failed: [(target: String, error: String)] = []

        for target in targets {
            let preEditor = currentEditorHandler(for: target)
            let preAll = currentAllHandler(for: target)
            let preOpen = resolvedOpenBundleID(for: target)
            if Self.classifyInstallResult(
                editorHandler: preEditor,
                allHandler: preAll,
                bundleID: bundleID,
                resolvedOpenHandler: preOpen
            ) == .verified {
                skippedAlreadySet.append(target)
                continue
            }

            if dryRun {
                registered.append(target)
                continue
            }
            if let error = setEditorHandler(bundleID: bundleID, for: target) {
                failed.append((target, error))
            } else {
                registered.append(target)
                let postEditor = currentEditorHandler(for: target)
                let postAll = currentAllHandler(for: target)
                let postOpen = resolvedOpenBundleID(for: target)
                if Self.classifyInstallResult(
                    editorHandler: postEditor,
                    allHandler: postAll,
                    bundleID: bundleID,
                    resolvedOpenHandler: postOpen
                ) == .verified {
                    verified.append(target)
                } else {
                    needsConfirmation.append((target: target, editorHandler: postEditor, allHandler: postAll))
                }
            }
        }

        return HandlerInstallReport(
            registered: registered,
            verified: verified,
            skippedAlreadySet: skippedAlreadySet,
            needsConfirmation: needsConfirmation,
            failed: failed,
            backedUpCount: merged.handlers.count,
            backupPath: backupURL.path
        )
    }

    public func uninstall(dryRun: Bool = false) throws -> HandlerUninstallReport {
        guard let backup = Self.loadBackup(from: backupURL) else {
            return HandlerUninstallReport(restored: [], failed: [], backupFound: false)
        }

        var restored: [(target: String, bundleID: String)] = []
        var failed: [(target: String, bundleID: String, error: String)] = []

        for target in backup.handlers.keys.sorted() {
            guard let originalBundleID = backup.handlers[target],
                  !originalBundleID.isEmpty,
                  originalBundleID.caseInsensitiveCompare(bundleID) != .orderedSame else {
                continue
            }

            if dryRun {
                restored.append((target, originalBundleID))
                continue
            }

            if let error = setEditorHandler(bundleID: originalBundleID, for: target) {
                failed.append((target, originalBundleID, error))
            } else {
                restored.append((target, originalBundleID))
            }
        }

        return HandlerUninstallReport(restored: restored, failed: failed, backupFound: true)
    }

    /// Sets the LaunchServices `editor` and `all` role handlers natively via CoreServices
    /// (with zero external dependency). Setting `all` in addition to `editor` ensures
    /// `file://` URL clicks resolved via `LSRolesMask.all` don't fall back to another app
    /// (e.g., Zed still holding `viewer`/`all` on `public.shell-script` or `public.plain-text`).
    private func setEditorHandler(bundleID: String, for target: String) -> String? {
        if let uti = resolveUTI(for: target) {
            let editorStatus = LSSetDefaultRoleHandlerForContentType(
                uti as CFString,
                .editor,
                bundleID as CFString
            )
            let allStatus = LSSetDefaultRoleHandlerForContentType(
                uti as CFString,
                .all,
                bundleID as CFString
            )

            let postEditor = queryLSRoleHandler(uti: uti, role: .editor)
            let postAll = queryLSRoleHandler(uti: uti, role: .all)
            if Self.classifyInstallResult(editorHandler: postEditor, allHandler: postAll, bundleID: bundleID) == .verified {
                return nil
            }

            // On macOS 12+, NSWorkspace.setDefaultApplication updates the LaunchServices
            // handler cleanly for UTIs where another app still holds the `all` role (e.g. Zed).
            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
               let utType = UTType(uti) {
                let sema = DispatchSemaphore(value: 0)
                nonisolated(unsafe) var nsError: Error?
                NSWorkspace.shared.setDefaultApplication(at: appURL, toOpen: utType) { error in
                    nsError = error
                    sema.signal()
                }
                _ = sema.wait(timeout: .now() + 15)
                let afterEditor = queryLSRoleHandler(uti: uti, role: .editor)
                let afterAll = queryLSRoleHandler(uti: uti, role: .all)
                if nsError == nil &&
                    Self.classifyInstallResult(editorHandler: afterEditor, allHandler: afterAll, bundleID: bundleID) == .verified {
                    return nil
                }
            }

            if editorStatus == noErr && allStatus == noErr {
                return nil
            }
            // Fallback to duti if installed and CoreServices returned an error
            if let duti = dutiExecutable() {
                let resEditor = runner.run(executable: duti, arguments: ["-s", bundleID, target, "editor"])
                let resAll = runner.run(executable: duti, arguments: ["-s", bundleID, target, "all"])
                if resEditor.succeeded && resAll.succeeded {
                    return nil
                }
            }
            if editorStatus != noErr {
                return "LSSetDefaultRoleHandlerForContentType(editor) failed (OSStatus \(editorStatus))"
            }
            return "LSSetDefaultRoleHandlerForContentType(all) failed (OSStatus \(allStatus))"
        }

        if let duti = dutiExecutable() {
            let resEditor = runner.run(executable: duti, arguments: ["-s", bundleID, target, "editor"])
            let resAll = runner.run(executable: duti, arguments: ["-s", bundleID, target, "all"])
            if resEditor.succeeded || resAll.succeeded {
                return nil
            }
            let errMsg = resEditor.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return errMsg.isEmpty ? "duti exit code \(resEditor.exitCode)" : errMsg
        }

        return "Could not resolve UTI for '\(target)'"
    }

    // MARK: - Pure Backup Merge & Persistence

    /// Merges newly discovered handlers into existing backup without ever clobbering
    /// original handlers or recording `selfBundleID` as a prior handler.
    public static func mergeBackup(
        existing: HandlerBackup?,
        currentHandlers: [String: String],
        selfBundleID: String
    ) -> HandlerBackup {
        var merged = existing?.handlers ?? [:]
        for (target, handler) in currentHandlers {
            guard !handler.isEmpty,
                  handler.caseInsensitiveCompare(selfBundleID) != .orderedSame else {
                continue
            }
            if merged[target] == nil {
                merged[target] = handler
            }
        }
        return HandlerBackup(
            version: 1,
            updatedAt: ISO8601DateFormatter().string(from: Date()),
            handlers: merged
        )
    }

    public static func loadBackup(from url: URL) -> HandlerBackup? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(HandlerBackup.self, from: data)
    }

    public static func saveBackup(_ backup: HandlerBackup, to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(backup)
        try data.write(to: url, options: .atomic)
    }

    public func resolveUTI(for target: String) -> String? {
        if target.hasPrefix(".") {
            let ext = String(target.dropFirst())
            return UTType(filenameExtension: ext)?.identifier
        }
        return target
    }

    private func queryLSRoleHandler(uti: String, role: LSRolesMask) -> String? {
        guard let cfHandler = LSCopyDefaultRoleHandlerForContentType(uti as CFString, role) else {
            return nil
        }
        return cfHandler.takeRetainedValue() as String
    }
}
