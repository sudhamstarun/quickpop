import Foundation

public struct OpenTarget: Sendable, Equatable {
    public let path: String
    public let line: Int?
    public let endLine: Int?
    public let column: Int?
    public let rawInput: String

    public init(
        path: String,
        line: Int? = nil,
        endLine: Int? = nil,
        column: Int? = nil,
        rawInput: String
    ) {
        self.path = path
        self.line = line
        self.endLine = endLine
        self.column = column
        self.rawInput = rawInput
    }

    public var fileURL: URL {
        URL(fileURLWithPath: path)
    }

    public var locationDescription: String {
        switch (line, column) {
        case let (l?, c?):
            return "\(path):\(l):\(c)"
        case let (l?, nil):
            return "\(path):\(l)"
        default:
            return path
        }
    }
}

public enum TargetParser {
    public typealias FileExistsCheck = @Sendable (String) -> Bool

    public static func defaultFileExists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }

    public static func parse(
        url: URL,
        fileExists: FileExistsCheck = defaultFileExists
    ) -> OpenTarget? {
        parse(raw: url.absoluteString, baseDirectory: nil, fileExists: fileExists)
    }

    public static func parse(
        raw: String,
        baseDirectory: String? = nil,
        fileExists: FileExistsCheck = defaultFileExists
    ) -> OpenTarget? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let lower = trimmed.lowercased()
        if lower.hasPrefix("quickpop://") {
            return parseQuickPopURL(trimmed, fileExists: fileExists)
        }
        if lower.hasPrefix("file://") {
            return parseFileURL(trimmed, fileExists: fileExists)
        }

        return parseRawPath(trimmed, baseDirectory: baseDirectory, fileExists: fileExists)
    }

    // MARK: - Custom quickpop:// URLs

    private static func parseQuickPopURL(
        _ raw: String,
        fileExists: FileExistsCheck
    ) -> OpenTarget? {
        guard let components = URLComponents(string: raw) else {
            return nil
        }

        var line: Int?
        var endLine: Int?
        var column: Int?

        if let queryItems = components.queryItems {
            let pathFromQuery = queryItems.first(where: { $0.name == "path" || $0.name == "file" })?.value
            if let lStr = queryItems.first(where: { $0.name == "line" || $0.name == "l" })?.value,
               let lVal = Int(lStr), lVal > 0 {
                line = lVal
            }
            if let cStr = queryItems.first(where: { $0.name == "col" || $0.name == "column" || $0.name == "c" })?.value,
               let cVal = Int(cStr), cVal > 0 {
                column = cVal
            }
            if let eStr = queryItems.first(where: { $0.name == "endLine" || $0.name == "end" })?.value,
               let eVal = Int(eStr), eVal > 0 {
                endLine = eVal
            }

            if let pathFromQuery, !pathFromQuery.isEmpty {
                let expanded = expandTilde(pathFromQuery)
                let (cleanPath, suffixLine, suffixEndLine, suffixCol) = extractLineSuffixIfNeeded(expanded, fileExists: fileExists)
                return OpenTarget(
                    path: normalizePath(cleanPath),
                    line: line ?? suffixLine,
                    endLine: endLine ?? suffixEndLine,
                    column: column ?? suffixCol,
                    rawInput: raw
                )
            }
        }

        // quickpop:///abs/path/to/file.swift#L42
        let pathComponent = components.path
        guard !pathComponent.isEmpty else { return nil }

        if let frag = components.fragment, !frag.isEmpty {
            let parsedFrag = parseFragment(frag)
            line = line ?? parsedFrag.line
            endLine = endLine ?? parsedFrag.endLine
            column = column ?? parsedFrag.column
        }

        let expanded = expandTilde(pathComponent)
        let (cleanPath, suffixLine, suffixEndLine, suffixCol) = extractLineSuffixIfNeeded(expanded, fileExists: fileExists)
        return OpenTarget(
            path: normalizePath(cleanPath),
            line: line ?? suffixLine,
            endLine: endLine ?? suffixEndLine,
            column: column ?? suffixCol,
            rawInput: raw
        )
    }

    // MARK: - Standard file:// URLs

    private static func parseFileURL(
        _ raw: String,
        fileExists: FileExistsCheck
    ) -> OpenTarget? {
        // Parse manually with URLComponents first so #fragment and ?query are preserved.
        if let components = URLComponents(string: raw),
           components.scheme?.lowercased() == "file" {
            var line: Int?
            var endLine: Int?
            var column: Int?

            if let frag = components.fragment, !frag.isEmpty {
                let parsed = parseFragment(frag)
                line = parsed.line
                endLine = parsed.endLine
                column = parsed.column
            }

            if let queryItems = components.queryItems {
                if line == nil,
                   let lStr = queryItems.first(where: { $0.name == "line" || $0.name == "l" })?.value,
                   let lVal = Int(lStr), lVal > 0 {
                    line = lVal
                }
                if column == nil,
                   let cStr = queryItems.first(where: { $0.name == "col" || $0.name == "column" || $0.name == "c" })?.value,
                   let cVal = Int(cStr), cVal > 0 {
                    column = cVal
                }
            }

            var path = components.path
            if path.isEmpty {
                return nil
            }
            path = expandTilde(path)

            if line == nil {
                let (cleanPath, suffixLine, suffixEndLine, suffixCol) = extractLineSuffixIfNeeded(path, fileExists: fileExists)
                path = cleanPath
                line = suffixLine
                endLine = endLine ?? suffixEndLine
                column = column ?? suffixCol
            }

            return OpenTarget(
                path: normalizePath(path),
                line: line,
                endLine: endLine,
                column: column,
                rawInput: raw
            )
        }

        // Fallback if raw string contains unescaped characters (e.g. spaces in file:// URLs)
        var remainder = String(raw.dropFirst("file://".count))
        if remainder.lowercased().hasPrefix("localhost/") {
            remainder = String(remainder.dropFirst("localhost".count))
        }

        var fragment: String?
        if let hashIdx = remainder.firstIndex(of: "#") {
            let candidatePath = String(remainder[..<hashIdx])
            let decodedFull = remainder.removingPercentEncoding ?? remainder
            if !fileExists(decodedFull) {
                fragment = String(remainder[remainder.index(after: hashIdx)...])
                remainder = candidatePath
            }
        }

        let decoded = remainder.removingPercentEncoding ?? remainder
        let expanded = expandTilde(decoded)
        var parsedFrag: (line: Int?, endLine: Int?, column: Int?) = (nil, nil, nil)
        if let fragment {
            parsedFrag = parseFragment(fragment)
        }

        let (cleanPath, suffixLine, suffixEndLine, suffixCol) = parsedFrag.line == nil
            ? extractLineSuffixIfNeeded(expanded, fileExists: fileExists)
            : (expanded, nil, nil, nil)

        guard !cleanPath.isEmpty else { return nil }
        return OpenTarget(
            path: normalizePath(cleanPath),
            line: parsedFrag.line ?? suffixLine,
            endLine: parsedFrag.endLine ?? suffixEndLine,
            column: parsedFrag.column ?? suffixCol,
            rawInput: raw
        )
    }

    // MARK: - Raw CLI Paths

    private static func parseRawPath(
        _ raw: String,
        baseDirectory: String?,
        fileExists: FileExistsCheck
    ) -> OpenTarget? {
        var working = raw
        var fragLine: Int?
        var fragEndLine: Int?
        var fragCol: Int?

        // Check for #L123 fragment on raw path only if literal path doesn't exist
        if let hashIdx = working.lastIndex(of: "#") {
            let candidatePath = String(working[..<hashIdx])
            let candidateFrag = String(working[working.index(after: hashIdx)...])
            let resolvedFull = resolvePath(expandTilde(working), baseDirectory: baseDirectory)
            if !fileExists(resolvedFull) {
                let parsed = parseFragment(candidateFrag)
                if parsed.line != nil {
                    working = candidatePath
                    fragLine = parsed.line
                    fragEndLine = parsed.endLine
                    fragCol = parsed.column
                }
            }
        }

        let expanded = expandTilde(working)
        let resolved = resolvePath(expanded, baseDirectory: baseDirectory)

        if fragLine != nil {
            return OpenTarget(
                path: normalizePath(resolved),
                line: fragLine,
                endLine: fragEndLine,
                column: fragCol,
                rawInput: raw
            )
        }

        let (cleanPath, suffixLine, suffixEndLine, suffixCol) = extractLineSuffixIfNeeded(resolved, fileExists: fileExists)
        return OpenTarget(
            path: normalizePath(cleanPath),
            line: suffixLine,
            endLine: suffixEndLine,
            column: suffixCol,
            rawInput: raw
        )
    }

    // MARK: - Fragment & Suffix Parsing

    /// Supports: L123, L123-L145, L123-145, L123C5, L123:5, 123, 123:5, 123-145, line=123
    public static func parseFragment(_ fragment: String) -> (line: Int?, endLine: Int?, column: Int?) {
        let trimmed = fragment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (nil, nil, nil) }

        // Pattern 1: L<line>-L<endLine> or L<line>-<endLine>
        if let match = matchRegex(#"^[Ll](\d+)-[Ll]?(\d+)$"#, in: trimmed) {
            return (Int(match[1]), Int(match[2]), nil)
        }
        // Pattern 2: L<line>C<col> or L<line>:<col>
        if let match = matchRegex(#"^[Ll](\d+)[Cc:](\d+)$"#, in: trimmed) {
            return (Int(match[1]), nil, Int(match[2]))
        }
        // Pattern 3: L<line>
        if let match = matchRegex(#"^[Ll](\d+)$"#, in: trimmed) {
            return (Int(match[1]), nil, nil)
        }
        // Pattern 4: <line>:<col>
        if let match = matchRegex(#"^(\d+):(\d+)$"#, in: trimmed) {
            return (Int(match[1]), nil, Int(match[2]))
        }
        // Pattern 5: <line>-<endLine>
        if let match = matchRegex(#"^(\d+)-(\d+)$"#, in: trimmed) {
            return (Int(match[1]), Int(match[2]), nil)
        }
        // Pattern 6: <line>
        if let match = matchRegex(#"^(\d+)$"#, in: trimmed) {
            return (Int(match[1]), nil, nil)
        }
        // Pattern 7: line=<line>(&col=<col>)?
        if let match = matchRegex(#"^(?:line|l)=(\d+)(?:&(?:col|column|c)=(\d+))?$"#, in: trimmed.lowercased()) {
            let line = Int(match[1])
            let col = match.count > 2 ? Int(match[2]) : nil
            return (line, nil, col)
        }

        return (nil, nil, nil)
    }

    /// Extracts trailing `:line:col`, `:line-endLine`, or `:line` ONLY when the literal path does not exist
    /// and the stripped base path exists (or neither exists, so CLI dry-runs still parse `:line`).
    private static func extractLineSuffixIfNeeded(
        _ path: String,
        fileExists: FileExistsCheck
    ) -> (path: String, line: Int?, endLine: Int?, column: Int?) {
        // Never strip if the exact literal filename exists on disk!
        if fileExists(path) {
            return (path, nil, nil, nil)
        }

        // Try :line:col
        if let match = matchRegex(#"^(.+):(\d+):(\d+)$"#, in: path),
           let line = Int(match[2]), line > 0,
           let col = Int(match[3]), col > 0 {
            let base = match[1]
            if fileExists(base) || !fileExists(path) {
                return (base, line, nil, col)
            }
        }

        // Try :line-endLine
        if let match = matchRegex(#"^(.+):(\d+)-(\d+)$"#, in: path),
           let line = Int(match[2]), line > 0,
           let endLine = Int(match[3]), endLine >= line {
            let base = match[1]
            if fileExists(base) || !fileExists(path) {
                return (base, line, endLine, nil)
            }
        }

        // Try :line
        if let match = matchRegex(#"^(.+):(\d+)$"#, in: path),
           let line = Int(match[2]), line > 0 {
            let base = match[1]
            if fileExists(base) || !fileExists(path) {
                return (base, line, nil, nil)
            }
        }

        return (path, nil, nil, nil)
    }

    private static func expandTilde(_ path: String) -> String {
        if path == "~" {
            return FileManager.default.homeDirectoryForCurrentUser.path
        }
        if path.hasPrefix("~/") {
            return FileManager.default.homeDirectoryForCurrentUser.path + String(path.dropFirst())
        }
        return path
    }

    private static func resolvePath(_ path: String, baseDirectory: String?) -> String {
        if path.hasPrefix("/") {
            return path
        }
        let base = baseDirectory ?? FileManager.default.currentDirectoryPath
        return URL(fileURLWithPath: base).appendingPathComponent(path).path
    }

    private static func normalizePath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path
    }

    private static func matchRegex(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let result = regex.firstMatch(in: text, range: range) else { return nil }

        var groups: [String] = []
        for idx in 0..<result.numberOfRanges {
            let r = result.range(at: idx)
            if r.location != NSNotFound, let swiftRange = Range(r, in: text) {
                groups.append(String(text[swiftRange]))
            }
        }
        return groups
    }
}
