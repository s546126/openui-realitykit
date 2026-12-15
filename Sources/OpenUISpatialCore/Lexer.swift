import Foundation

/// Preprocessor and lexer for OpenUI Lang 1.0 (Sections 1.2 and 1.3).
/// Lexing never throws or fails: unknown characters are skipped per Section 1.3.
public enum OpenUILexer {
    /// Strips host `]]>openui:` markers, extracts markdown fences, strips `//` and `#` comments, and trims.
    public static func prepareSource(_ rawInput: String, limits: SpatialLimits = .default) -> (text: String, truncated: Bool) {
        var truncated = false
        let boundedInput: String
        if rawInput.utf8.count > limits.maxSourceBytes {
            truncated = true
            let prefixBytes = Array(rawInput.utf8.prefix(limits.maxSourceBytes))
            boundedInput = String(decoding: prefixBytes, as: UTF8.self)
        } else {
            boundedInput = rawInput
        }

        // Remove host `]]>openui:` marker lines (Section 1.2).
        let normalized = boundedInput.replacingOccurrences(of: "\r\n", with: "\n")
        let filteredLines = normalized.split(separator: "\n", omittingEmptySubsequences: false).filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return !trimmed.hasPrefix("]]>openui:")
        }
        let withoutMarkers = filteredLines.joined(separator: "\n")

        // 1. Fence extraction (Section 1.2)
        let extracted = extractFences(withoutMarkers)
        // 2. Comment stripping (Section 1.2)
        let uncommented = stripComments(extracted)
        // 3. Trimming
        return (uncommented.trimmingCharacters(in: .whitespacesAndNewlines), truncated)
    }

    private static func isStatementStartLine(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        var idx = trimmed.startIndex
        if trimmed[idx] == "$" {
            idx = trimmed.index(after: idx)
            guard idx < trimmed.endIndex else { return false }
        }
        let first = trimmed[idx]
        guard first.isLetter || first == "_" else { return false }
        idx = trimmed.index(after: idx)
        while idx < trimmed.endIndex && (trimmed[idx].isLetter || trimmed[idx].isNumber || trimmed[idx] == "_") {
            idx = trimmed.index(after: idx)
        }
        while idx < trimmed.endIndex && (trimmed[idx] == " " || trimmed[idx] == "\t") {
            idx = trimmed.index(after: idx)
        }
        guard idx < trimmed.endIndex, trimmed[idx] == "=" else { return false }
        let next = trimmed.index(after: idx)
        if next < trimmed.endIndex && trimmed[next] == "=" {
            return false // `==` is comparison, not assignment
        }
        return true
    }

    private static func isCommentOnlyLine(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty || trimmed.hasPrefix("//") || trimmed.hasPrefix("#")
    }

    private static func extractFences(_ text: String) -> String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var inBlock = false
        var currentTag = ""
        var currentBlockLines: [String] = []
        var blocks: [(tag: String, lines: [String])] = []
        var outsideLines: [String] = []
        var inDoubleString = false

        func updateDoubleStringState(_ line: String, allowOpen: Bool) {
            var escaped = false
            for ch in line {
                if inDoubleString {
                    if escaped {
                        escaped = false
                    } else if ch == "\\" {
                        escaped = true
                    } else if ch == "\"" {
                        inDoubleString = false
                    }
                } else if allowOpen && ch == "\"" {
                    inDoubleString = true
                }
            }
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !inDoubleString, trimmed.hasPrefix("```") {
                let afterTicks = String(trimmed.dropFirst(3))
                // Inline code on same line (` ```code``` `) is not a fence.
                if afterTicks.contains("```") {
                    if inBlock {
                        currentBlockLines.append(line)
                    } else {
                        outsideLines.append(line)
                    }
                    updateDoubleStringState(line, allowOpen: inBlock || isStatementStartLine(line))
                    continue
                }
                if !inBlock {
                    inBlock = true
                    let parts = afterTicks.trimmingCharacters(in: .whitespaces)
                    if let spaceIdx = parts.firstIndex(where: { $0 == " " || $0 == "\t" }) {
                        currentTag = String(parts[..<spaceIdx]).lowercased()
                        let inlineCode = String(parts[spaceIdx...]).trimmingCharacters(in: .whitespaces)
                        currentBlockLines = inlineCode.isEmpty ? [] : [inlineCode]
                        if !inlineCode.isEmpty {
                            updateDoubleStringState(inlineCode, allowOpen: true)
                        }
                    } else {
                        currentTag = parts.lowercased()
                        currentBlockLines = []
                    }
                } else {
                    blocks.append((tag: currentTag, lines: currentBlockLines))
                    inBlock = false
                    currentTag = ""
                    currentBlockLines = []
                }
                continue
            }

            if inBlock {
                currentBlockLines.append(line)
                updateDoubleStringState(line, allowOpen: true)
            } else {
                outsideLines.append(line)
                updateDoubleStringState(line, allowOpen: isStatementStartLine(line))
            }
        }

        if inBlock {
            blocks.append((tag: currentTag, lines: currentBlockLines))
        }

        // Filter out `openui-js` script blocks.
        let candidateBlocks = blocks.filter { $0.tag != "openui-js" }
        let validProgramBlocks = candidateBlocks.filter { block in
            if let firstCode = block.lines.first(where: { !isCommentOnlyLine($0) }) {
                return isStatementStartLine(firstCode)
            }
            return false
        }

        if !validProgramBlocks.isEmpty {
            return validProgramBlocks.map { $0.lines.joined(separator: "\n") }.joined(separator: "\n")
        }

        let outsideHasStatement = outsideLines.contains(where: { isStatementStartLine($0) })
        if outsideHasStatement {
            return outsideLines.joined(separator: "\n")
        }

        if !candidateBlocks.isEmpty {
            return candidateBlocks.map { $0.lines.joined(separator: "\n") }.joined(separator: "\n")
        }

        return text
    }

    /// Strips `//` and `#` comments outside single- and double-quoted strings (Section 1.2).
    public static func stripComments(_ text: String) -> String {
        let chars = Array(text)
        var out = ""
        out.reserveCapacity(text.count)
        var i = 0
        var quote: Character? = nil
        var escaped = false

        while i < chars.count {
            let ch = chars[i]
            if let q = quote {
                out.append(ch)
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == q {
                    quote = nil
                }
                i += 1
                continue
            }

            if ch == "\"" || ch == "'" {
                quote = ch
                out.append(ch)
                i += 1
                continue
            }

            if ch == "#" {
                while i < chars.count && chars[i] != "\n" {
                    i += 1
                }
                continue
            }

            if ch == "/" && i + 1 < chars.count && chars[i + 1] == "/" {
                while i < chars.count && chars[i] != "\n" {
                    i += 1
                }
                continue
            }

            out.append(ch)
            i += 1
        }
        return out
    }

    /// Tokenizes prepared OpenUI Lang 1.0 text. Never throws.
    public static func tokenize(_ text: String, limits: SpatialLimits = .default) -> (tokens: [Token], incomplete: Bool) {
        let chars = Array(text)
        var tokens: [Token] = []
        var i = 0
        var line = 1
        var col = 1
        var incomplete = false

        func previousTokenIsValue() -> Bool {
            guard let last = tokens.last else { return false }
            switch last.kind {
            case .identifier, .componentName, .stateName, .functionName,
                 .string, .number, .bool, .null, .rParen, .rBracket:
                return true
            default:
                return false
            }
        }

        while i < chars.count {
            let ch = chars[i]
            let startLine = line
            let startCol = col

            // Spaces & tabs
            if ch == " " || ch == "\t" || ch == "\r" {
                i += 1
                col += 1
                continue
            }

            // Newline
            if ch == "\n" {
                tokens.append(Token(kind: .newline, line: startLine, column: startCol))
                i += 1
                line += 1
                col = 1
                continue
            }

            // Strings (double-quoted or single-quoted)
            if ch == "\"" || ch == "'" {
                let quote = ch
                i += 1
                col += 1
                var value = ""
                var closed = false
                while i < chars.count {
                    let c = chars[i]
                    if c == quote {
                        closed = true
                        i += 1
                        col += 1
                        break
                    }
                    if c == "\\" {
                        i += 1
                        col += 1
                        if i >= chars.count {
                            // Truncated escape at end of stream
                            incomplete = true
                            break
                        }
                        let esc = chars[i]
                        if quote == "\"" {
                            switch esc {
                            case "n": value.append("\n")
                            case "t": value.append("\t")
                            case "r": value.append("\r")
                            case "\"": value.append("\"")
                            case "\\": value.append("\\")
                            case "/": value.append("/")
                            case "b": value.append("\u{0008}")
                            case "f": value.append("\u{000C}")
                            case "u":
                                if i + 4 < chars.count {
                                    let hexStr = String(chars[(i + 1)...(i + 4)])
                                    if let code = UInt32(hexStr, radix: 16), let scalar = UnicodeScalar(code) {
                                        value.append(Character(scalar))
                                        i += 4
                                        col += 4
                                    } else {
                                        value.append("u")
                                    }
                                } else {
                                    incomplete = true
                                    i = chars.count
                                    break
                                }
                            default:
                                value.append(esc)
                            }
                        } else {
                            switch esc {
                            case "'": value.append("'")
                            case "\\": value.append("\\")
                            case "n": value.append("\n")
                            case "t": value.append("\t")
                            default: value.append(esc)
                            }
                        }
                        i += 1
                        col += 1
                    } else {
                        value.append(c)
                        if c == "\n" {
                            line += 1
                            col = 1
                        } else {
                            col += 1
                        }
                        i += 1
                    }
                }
                if !closed {
                    incomplete = true
                }
                let bounded = ColorValidator.sanitizeStringLiteral(value, maxBytes: limits.maxStringLength)
                tokens.append(Token(kind: .string(bounded), line: startLine, column: startCol))
                continue
            }

            // Numbers (including leading '-' only when digit follows and prev token is not a value)
            let isNegativeNumberStart = (ch == "-") &&
                (i + 1 < chars.count && chars[i + 1].isASCII && chars[i + 1].isNumber) &&
                !previousTokenIsValue()
            if (ch.isASCII && ch.isNumber) || isNegativeNumberStart {
                var raw = ""
                if ch == "-" {
                    raw.append(ch)
                    i += 1
                    col += 1
                }
                while i < chars.count && chars[i].isASCII && chars[i].isNumber {
                    raw.append(chars[i])
                    i += 1
                    col += 1
                }
                // Dot is part of number ONLY when followed by a digit (Section 1.3)
                if i + 1 < chars.count && chars[i] == "." && chars[i + 1].isASCII && chars[i + 1].isNumber {
                    raw.append(".")
                    i += 1
                    col += 1
                    while i < chars.count && chars[i].isASCII && chars[i].isNumber {
                        raw.append(chars[i])
                        i += 1
                        col += 1
                    }
                }
                // Exponent marker e/E
                if i < chars.count && (chars[i] == "e" || chars[i] == "E") {
                    raw.append(chars[i])
                    i += 1
                    col += 1
                    if i < chars.count && (chars[i] == "+" || chars[i] == "-") {
                        raw.append(chars[i])
                        i += 1
                        col += 1
                    }
                    while i < chars.count && chars[i].isASCII && chars[i].isNumber {
                        raw.append(chars[i])
                        i += 1
                        col += 1
                    }
                }
                let parsed = Double(raw)
                let numericValue = (parsed?.isFinite == true) ? (parsed ?? 0) : 0
                tokens.append(Token(kind: .number(numericValue, raw: raw), line: startLine, column: startCol))
                continue
            }

            // State name `$identifier`
            if ch == "$" {
                if i + 1 < chars.count && isIdentStart(chars[i + 1]) {
                    var name = "$"
                    i += 1
                    col += 1
                    while i < chars.count && isIdentPart(chars[i]) {
                        name.append(chars[i])
                        i += 1
                        col += 1
                    }
                    tokens.append(Token(kind: .stateName(name), line: startLine, column: startCol))
                    continue
                }
                i += 1
                col += 1
                continue
            }

            // Function/action name `@identifier`
            if ch == "@" {
                if i + 1 < chars.count && isIdentStart(chars[i + 1]) {
                    var name = ""
                    i += 1
                    col += 1
                    while i < chars.count && isIdentPart(chars[i]) {
                        name.append(chars[i])
                        i += 1
                        col += 1
                    }
                    tokens.append(Token(kind: .functionName(name), line: startLine, column: startCol))
                    continue
                }
                i += 1
                col += 1
                continue
            }

            // Identifiers, component names, keywords
            if isIdentStart(ch) {
                var ident = ""
                while i < chars.count && isIdentPart(chars[i]) {
                    ident.append(chars[i])
                    i += 1
                    col += 1
                }
                if ident == "true" {
                    tokens.append(Token(kind: .bool(true), line: startLine, column: startCol))
                } else if ident == "false" {
                    tokens.append(Token(kind: .bool(false), line: startLine, column: startCol))
                } else if ident == "null" {
                    tokens.append(Token(kind: .null, line: startLine, column: startCol))
                } else if let first = ident.first, first.isUppercase {
                    tokens.append(Token(kind: .componentName(ident), line: startLine, column: startCol))
                } else {
                    tokens.append(Token(kind: .identifier(ident), line: startLine, column: startCol))
                }
                continue
            }

            // Two-character operators
            let next: Character? = (i + 1 < chars.count) ? chars[i + 1] : nil
            switch (ch, next) {
            case ("=", "="):
                tokens.append(Token(kind: .eq, line: startLine, column: startCol))
                i += 2; col += 2; continue
            case ("!", "="):
                tokens.append(Token(kind: .neq, line: startLine, column: startCol))
                i += 2; col += 2; continue
            case (">", "="):
                tokens.append(Token(kind: .gte, line: startLine, column: startCol))
                i += 2; col += 2; continue
            case ("<", "="):
                tokens.append(Token(kind: .lte, line: startLine, column: startCol))
                i += 2; col += 2; continue
            case ("&", "&"):
                tokens.append(Token(kind: .and, line: startLine, column: startCol))
                i += 2; col += 2; continue
            case ("|", "|"):
                tokens.append(Token(kind: .or, line: startLine, column: startCol))
                i += 2; col += 2; continue
            default:
                break
            }

            // Single-character operators and punctuation
            switch ch {
            case "=": tokens.append(Token(kind: .assign, line: startLine, column: startCol))
            case ">": tokens.append(Token(kind: .gt, line: startLine, column: startCol))
            case "<": tokens.append(Token(kind: .lt, line: startLine, column: startCol))
            case "+": tokens.append(Token(kind: .plus, line: startLine, column: startCol))
            case "-": tokens.append(Token(kind: .minus, line: startLine, column: startCol))
            case "*": tokens.append(Token(kind: .star, line: startLine, column: startCol))
            case "/": tokens.append(Token(kind: .slash, line: startLine, column: startCol))
            case "%": tokens.append(Token(kind: .percent, line: startLine, column: startCol))
            case "&": tokens.append(Token(kind: .and, line: startLine, column: startCol))
            case "|": tokens.append(Token(kind: .or, line: startLine, column: startCol))
            case "!": tokens.append(Token(kind: .bang, line: startLine, column: startCol))
            case "?": tokens.append(Token(kind: .question, line: startLine, column: startCol))
            case ":": tokens.append(Token(kind: .colon, line: startLine, column: startCol))
            case ".": tokens.append(Token(kind: .dot, line: startLine, column: startCol))
            case ",": tokens.append(Token(kind: .comma, line: startLine, column: startCol))
            case "(": tokens.append(Token(kind: .lParen, line: startLine, column: startCol))
            case ")": tokens.append(Token(kind: .rParen, line: startLine, column: startCol))
            case "[": tokens.append(Token(kind: .lBracket, line: startLine, column: startCol))
            case "]": tokens.append(Token(kind: .rBracket, line: startLine, column: startCol))
            case "{": tokens.append(Token(kind: .lBrace, line: startLine, column: startCol))
            case "}": tokens.append(Token(kind: .rBrace, line: startLine, column: startCol))
            default:
                // Unknown characters are skipped silently (Section 1.3).
                break
            }
            i += 1
            col += 1
        }

        tokens.append(Token(kind: .eof, line: line, column: col))
        return (tokens, incomplete)
    }

    private static func isIdentStart(_ ch: Character) -> Bool {
        ch.isASCII && (ch.isLetter || ch == "_")
    }

    private static func isIdentPart(_ ch: Character) -> Bool {
        ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_")
    }
}
