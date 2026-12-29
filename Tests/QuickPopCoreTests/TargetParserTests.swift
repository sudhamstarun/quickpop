import Foundation
import Testing
@testable import QuickPopCore

@Suite("TargetParser")
struct TargetParserTests {
    @Test func fileURLWithLineFragment() {
        let target = TargetParser.parse(raw: "file:///Users/dev/project/main.swift#L123") { _ in false }
        #expect(target?.path == "/Users/dev/project/main.swift")
        #expect(target?.line == 123)
        #expect(target?.endLine == nil)
        #expect(target?.column == nil)
    }

    @Test func fileURLWithLineRangeFragment() {
        let target = TargetParser.parse(raw: "file:///Users/dev/project/main.swift#L123-L145") { _ in false }
        #expect(target?.path == "/Users/dev/project/main.swift")
        #expect(target?.line == 123)
        #expect(target?.endLine == 145)
    }

    @Test func fileURLWithLineAndColumnFragments() {
        let a = TargetParser.parse(raw: "file:///tmp/app.ts#L42C9") { _ in false }
        #expect(a?.line == 42)
        #expect(a?.column == 9)

        let b = TargetParser.parse(raw: "file:///tmp/app.ts#42:9") { _ in false }
        #expect(b?.line == 42)
        #expect(b?.column == 9)

        let c = TargetParser.parse(raw: "file:///tmp/app.ts#L42:9") { _ in false }
        #expect(c?.line == 42)
        #expect(c?.column == 9)
    }

    @Test func fileURLWithPercentEncodedSpaces() {
        let target = TargetParser.parse(raw: "file:///Users/dev/My%20Project/hello%20world.md#L7") { _ in false }
        #expect(target?.path == "/Users/dev/My Project/hello world.md")
        #expect(target?.line == 7)
    }

    @Test func fileURLWithColonLineColumnSuffix() {
        let existing: Set<String> = ["/Users/dev/src/lib.rs"]
        let target = TargetParser.parse(raw: "file:///Users/dev/src/lib.rs:88:12") { existing.contains($0) }
        #expect(target?.path == "/Users/dev/src/lib.rs")
        #expect(target?.line == 88)
        #expect(target?.column == 12)
    }

    @Test func colonLineRangeSuffix() {
        let existing: Set<String> = ["/Users/dev/nvim/lua/config/keymaps.lua"]
        let target = TargetParser.parse(raw: "/Users/dev/nvim/lua/config/keymaps.lua:29-32") { existing.contains($0) }
        #expect(target?.path == "/Users/dev/nvim/lua/config/keymaps.lua")
        #expect(target?.line == 29)
        #expect(target?.endLine == 32)
        #expect(target?.column == nil)
    }

    @Test func literalColonInExistingFilenameIsNotStripped() {
        let existing: Set<String> = ["/tmp/archive:2026"]
        let target = TargetParser.parse(raw: "/tmp/archive:2026") { existing.contains($0) }
        #expect(target?.path == "/tmp/archive:2026")
        #expect(target?.line == nil)
        #expect(target?.column == nil)
    }

    @Test func customQuickPopURLWithQueryAndFragment() {
        let q = TargetParser.parse(raw: "quickpop://open?path=/tmp/foo.py&line=55&col=3") { _ in false }
        #expect(q?.path == "/tmp/foo.py")
        #expect(q?.line == 55)
        #expect(q?.column == 3)

        let f = TargetParser.parse(raw: "quickpop:///tmp/foo.py#L99-L120") { _ in false }
        #expect(f?.path == "/tmp/foo.py")
        #expect(f?.line == 99)
        #expect(f?.endLine == 120)
    }

    @Test func rawRelativePathWithBaseDirectory() {
        let target = TargetParser.parse(
            raw: "src/index.ts:14:2",
            baseDirectory: "/Users/dev/repo",
            fileExists: { $0 == "/Users/dev/repo/src/index.ts" }
        )
        #expect(target?.path == "/Users/dev/repo/src/index.ts")
        #expect(target?.line == 14)
        #expect(target?.column == 2)
    }
}
