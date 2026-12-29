import AppKit
import Carbon
import Foundation
import QuickPopCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var idleTimer: Timer?
    private var inFlightCount = 0
    private var recentEvents: [String: Date] = [:]
    private let idleTimeoutSeconds: TimeInterval = 3.0

    func applicationWillFinishLaunching(_ notification: Notification) {
        let manager = NSAppleEventManager.shared()
        manager.setEventHandler(
            self,
            andSelector: #selector(handleGetURLEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
        manager.setEventHandler(
            self,
            andSelector: #selector(handleOpenDocumentsEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kCoreEventClass),
            andEventID: AEEventID(kAEOpenDocuments)
        )
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        scheduleIdleExit()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let rawStrings = urls.map(\.absoluteString)
        processIncoming(rawStrings: rawStrings, source: "application(_:open:)")
    }

    @objc
    private func handleGetURLEvent(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        guard let direct = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)) else {
            return
        }
        let strings = extractURLStrings(from: direct, preferFileURLCoercion: false)
        processIncoming(rawStrings: strings, source: "AppleEvent(GURL)")
    }

    @objc
    private func handleOpenDocumentsEvent(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        guard let direct = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)) else {
            return
        }
        let strings = extractURLStrings(from: direct, preferFileURLCoercion: true)
        processIncoming(rawStrings: strings, source: "AppleEvent(odoc)")
    }

    private func extractURLStrings(
        from descriptor: NSAppleEventDescriptor,
        preferFileURLCoercion: Bool
    ) -> [String] {
        var items: [NSAppleEventDescriptor] = []
        if descriptor.descriptorType == typeAEList {
            let count = descriptor.numberOfItems
            if count > 0 {
                for index in 1...count {
                    if let item = descriptor.atIndex(index) {
                        items.append(item)
                    }
                }
            }
        } else {
            items.append(descriptor)
        }

        var results: [String] = []
        for item in items {
            if preferFileURLCoercion {
                // For odoc (file descriptors/bookmarks), coerce to typeFileURL first.
                if let fileURLDesc = item.coerce(toDescriptorType: typeFileURL),
                   let rawString = String(data: fileURLDesc.data, encoding: .utf8),
                   !rawString.isEmpty {
                    results.append(rawString)
                    continue
                }
            }
            if let utf8Desc = item.coerce(toDescriptorType: typeUTF8Text),
               let rawString = String(data: utf8Desc.data, encoding: .utf8),
               !rawString.isEmpty {
                results.append(rawString)
                continue
            }
            if let str = item.stringValue, !str.isEmpty {
                results.append(str)
            }
        }
        return results
    }

    private func processIncoming(rawStrings: [String], source: String) {
        let config = QuickPopConfig.load()
        let logger = QuickPopLogger(debugEnabled: config.debugLog)

        guard !rawStrings.isEmpty else {
            logger.debug("Received empty open event from \(source)")
            scheduleIdleExit()
            return
        }

        let now = Date()
        recentEvents = recentEvents.filter { now.timeIntervalSince($0.value) < 0.75 }

        let freshInputs = rawStrings.filter { raw in
            if let previous = recentEvents[raw], now.timeIntervalSince(previous) < 0.5 {
                logger.debug("Skipping duplicate event within 0.5s from \(source): \(raw)")
                return false
            }
            recentEvents[raw] = now
            return true
        }

        guard !freshInputs.isEmpty else {
            scheduleIdleExit()
            return
        }

        for raw in freshInputs {
            logger.info("Incoming via \(source): \(raw)")
        }

        cancelIdleExit()
        inFlightCount += 1

        DispatchQueue.global(qos: .userInitiated).async {
            let router = Router(config: config, logger: logger)
            var terminalToFocus: TerminalTarget?

            for raw in freshInputs {
                guard let target = TargetParser.parse(raw: raw) else {
                    logger.error("Could not parse incoming target: \(raw)")
                    continue
                }
                let outcome = router.route(target: target)
                logger.info("Outcome: \(outcome.summary)")
                if let term = outcome.terminalToFocus {
                    terminalToFocus = term
                }
            }

            let finalTerminal = terminalToFocus
            DispatchQueue.main.async {
                if let terminal = finalTerminal {
                    _ = TerminalResolver.activate(terminal)
                }
                self.inFlightCount = max(0, self.inFlightCount - 1)
                if self.inFlightCount == 0 {
                    self.scheduleIdleExit()
                }
            }
        }
    }

    private func cancelIdleExit() {
        idleTimer?.invalidate()
        idleTimer = nil
    }

    private func scheduleIdleExit() {
        cancelIdleExit()
        idleTimer = Timer.scheduledTimer(withTimeInterval: idleTimeoutSeconds, repeats: false) { _ in
            Task { @MainActor in
                if self.inFlightCount == 0 {
                    NSApp.terminate(nil)
                }
            }
        }
    }
}
