import Foundation
import Testing
@testable import QuickPopCore

@Suite("Fallback and Registry")
struct FallbackAndRegistryTests {
    @Test func backupMergePreservesOriginalsAndIgnoresSelfBundleID() {
        let existing = HandlerBackup(handlers: [
            "public.plain-text": "dev.zed.Zed",
            "public.swift-source": "com.apple.dt.Xcode",
        ])
        let current = [
            "public.plain-text": "dev.quickpop.QuickPop",
            "public.swift-source": "dev.quickpop.QuickPop",
            "public.python-script": "TeXShop",
            ".rs": "dev.quickpop.QuickPop",
        ]

        let merged = HandlerRegistry.mergeBackup(
            existing: existing,
            currentHandlers: current,
            selfBundleID: "dev.quickpop.QuickPop"
        )

        #expect(merged.handlers["public.plain-text"] == "dev.zed.Zed")
        #expect(merged.handlers["public.swift-source"] == "com.apple.dt.Xcode")
        #expect(merged.handlers["public.python-script"] == "TeXShop")
        #expect(merged.handlers[".rs"] == nil)
    }

    @Test func fallbackRefusesSelfBundleIDLoop() {
        var config = QuickPopConfig()
        config.fallbackApp = "dev.quickpop.QuickPop"

        let opener = FallbackOpener(
            runner: SystemCommandRunner(),
            config: config,
            logger: QuickPopLogger(debugEnabled: false),
            selfBundleID: "dev.quickpop.QuickPop"
        )
        let target = OpenTarget(path: "/tmp/demo.md", rawInput: "/tmp/demo.md")
        let resolved = opener.resolveFallbackBundleID(for: target, backup: nil) { _ in true }
        #expect(resolved == nil)
    }

    @Test func fallbackUsesBackupBeforeDefaultProbeList() {
        let config = QuickPopConfig(fallbackApp: "auto")
        let opener = FallbackOpener(
            runner: SystemCommandRunner(),
            config: config,
            logger: QuickPopLogger(debugEnabled: false)
        )
        let backup = HandlerBackup(handlers: [
            ".swift": "com.apple.dt.Xcode",
            "public.plain-text": "dev.zed.Zed",
        ])
        let target = OpenTarget(path: "/tmp/main.swift", rawInput: "/tmp/main.swift")
        let resolved = opener.resolveFallbackBundleID(for: target, backup: backup) { id in
            id == "com.apple.dt.Xcode" || id == "dev.zed.Zed"
        }
        #expect(resolved == "com.apple.dt.Xcode")
    }

    @Test func defaultTargetsExcludeHTMLAndFolders() {
        #expect(HandlerRegistry.defaultTargets.count <= 8)
        for list in [HandlerRegistry.defaultTargets, HandlerRegistry.fullTargets] {
            #expect(!list.contains("public.html"))
            #expect(!list.contains(".html"))
            #expect(!list.contains("public.folder"))
        }
    }

    @Test func classifyInstallResultChecksBothEditorAndAllRoles() {
        #expect(HandlerRegistry.classifyInstallResult(
            editorHandler: "dev.quickpop.QuickPop",
            allHandler: "dev.quickpop.QuickPop",
            bundleID: "dev.quickpop.QuickPop"
        ) == .verified)

        #expect(HandlerRegistry.classifyInstallResult(
            editorHandler: "dev.quickpop.QuickPop",
            allHandler: nil,
            bundleID: "dev.quickpop.QuickPop"
        ) == .verified)

        #expect(HandlerRegistry.classifyInstallResult(
            editorHandler: "dev.quickpop.QuickPop",
            allHandler: "dev.zed.Zed",
            bundleID: "dev.quickpop.QuickPop"
        ) == .needsConfirmation)

        #expect(HandlerRegistry.classifyInstallResult(
            editorHandler: "dev.quickpop.QuickPop",
            allHandler: "dev.zed.Zed",
            bundleID: "dev.quickpop.QuickPop",
            resolvedOpenHandler: "dev.quickpop.QuickPop"
        ) == .verified)

        #expect(HandlerRegistry.classifyInstallResult(
            editorHandler: "com.apple.dt.Xcode",
            allHandler: "com.apple.dt.Xcode",
            bundleID: "dev.quickpop.QuickPop"
        ) == .needsConfirmation)
    }

    @Test func resolveUTIFromExtensionsAndRawUTIs() {
        let registry = HandlerRegistry(runner: SystemCommandRunner())
        #expect(registry.resolveUTI(for: "public.plain-text") == "public.plain-text")
        #expect(registry.resolveUTI(for: ".swift") == "public.swift-source")
        #expect(registry.resolveUTI(for: ".json") == "public.json")
        #expect(registry.resolveUTI(for: ".md") != nil)
        #expect(registry.resolveUTI(for: ".rs") != nil)
    }
}
