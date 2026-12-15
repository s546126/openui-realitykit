import Foundation

/// Batch and streaming OpenUI Lang 1.0 parser with statement boundary splitting,
/// implicit closing, incremental edit merging (Section 7), and serialization (Section 9.2).
public final class OpenUIStreamingParser {
    public let library: LibrarySchema
    public let limits: SpatialLimits

    private var rawBuffer: String = ""
    private var preparedPrefix: String = ""
    private var completedStatements: [Statement] = []
    private var completedNames: Set<String> = []
    private var isFinished: Bool = false
    private var truncatedByLimits: Bool = false

    public init(library: LibrarySchema = SpatialLibrary.defaultSchema, limits: SpatialLimits = .default) {
        self.library = library
        self.limits = limits
    }

    /// Resets the streaming parser for a new program.
    public func reset() {
        rawBuffer = ""
        preparedPrefix = ""
        completedStatements = []
        completedNames = []
        isFinished = false
        truncatedByLimits = false
    }

    /// Appends a streaming chunk and produces a valid evaluated `ParseResult` immediately (Section 4).
    /// Enforces `limits.maxSourceBytes` on every push to prevent unbounded memory growth.
    public func push(chunk: String) -> ParseResult {
        if isFinished {
            reset()
        }
        if !chunk.isEmpty {
            let remaining = limits.maxSourceBytes - rawBuffer.utf8.count
            if remaining <= 0 {
                truncatedByLimits = true
            } else if chunk.utf8.count > remaining {
                let clipped = String(decoding: Array(chunk.utf8.prefix(remaining)), as: UTF8.self)
                rawBuffer.append(clipped)
                truncatedByLimits = true
            } else {
                rawBuffer.append(chunk)
            }
        }
        return parseCurrentBuffer(isStreaming: true)
    }

    /// Signals end of stream (Section 4 rule 7) and finalizes any pending tail statement.
    /// Guaranteed to equal a batch `parse(_:)` of the full text.
    public func finish() -> ParseResult {
        isFinished = true
        return parseCurrentBuffer(isStreaming: false)
    }

    /// One-shot batch parse enforcing the exact same `SpatialLimits` as streaming `push()`.
    public static func parse(
        _ source: String,
        library: LibrarySchema = SpatialLibrary.defaultSchema,
        limits: SpatialLimits = .default
    ) -> ParseResult {
        let parser = OpenUIStreamingParser(library: library, limits: limits)
        _ = parser.push(chunk: source)
        return parser.finish()
    }

    private func parseCurrentBuffer(isStreaming: Bool) -> ParseResult {
        let prepared = OpenUILexer.prepareSource(rawBuffer, limits: limits)
        let wasTruncated = truncatedByLimits || prepared.truncated

        // Reconciliation (Section 4 rule 4): if prepared text no longer begins with cached prefix, reparse.
        if !prepared.text.hasPrefix(preparedPrefix) {
            preparedPrefix = ""
            completedStatements = []
            completedNames = []
        }

        let chunks = Self.splitStatements(prepared.text, isStreaming: isStreaming, limits: limits)
        var statements: [Statement] = []
        var anyIncomplete = false

        for segment in chunks {
            if statements.count >= limits.maxStatements {
                break
            }
            if segment.isPending {
                let closed = Self.implicitlyClose(segment.raw)
                if closed.didClose {
                    anyIncomplete = true
                }
                if let stmt = Self.parseStatement(closed.text, rawText: segment.raw, isPending: true, limits: limits) {
                    // Section 4 rule 3: pending statement that needed implicit closing never overwrites completed.
                    if isStreaming && closed.didClose && completedNames.contains(stmt.name) {
                        continue
                    }
                    statements.append(stmt)
                }
            } else {
                if let stmt = Self.parseStatement(segment.raw, rawText: segment.raw, isPending: false, limits: limits) {
                    statements.append(stmt)
                    completedNames.insert(stmt.name)
                }
            }
        }

        let evaluator = OpenUIEvaluator(library: library, limits: limits)
        return evaluator.evaluate(
            statements: statements,
            isStreaming: isStreaming,
            incomplete: anyIncomplete,
            wasTruncatedByLimits: wasTruncated
        )
    }

    // MARK: - Statement Boundary Splitting (Section 1.4)

    public struct StatementSegment: Sendable, Equatable {
        public let raw: String
        public let isPending: Bool
    }

    /// Splits prepared source into statement segments following Section 1.4 rules byte-for-byte,
    /// including unclosed brackets, multi-line strings, and multi-line ternaries.
    public static func splitStatements(
        _ prepared: String,
        isStreaming: Bool,
        limits: SpatialLimits = .default
    ) -> [StatementSegment] {
        guard !prepared.isEmpty else { return [] }
        let lines = prepared.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var segments: [StatementSegment] = []
        var currentLines: [String] = []
        var bracketDepth = 0
        var openQuote: Character? = nil
        var escaped = false
        var openTernaries = 0
        var waitingForColonBranchValue = false

        func scanLine(_ line: String) {
            let chars = Array(line)
            var i = 0
            while i < chars.count {
                let ch = chars[i]
                if let q = openQuote {
                    if escaped {
                        escaped = false
                    } else if ch == "\\" {
                        escaped = true
                    } else if ch == q {
                        openQuote = nil
                    }
                    i += 1
                    continue
                }
                if ch == "\"" || ch == "'" {
                    openQuote = ch
                    if waitingForColonBranchValue { waitingForColonBranchValue = false }
                    i += 1
                    continue
                }
                switch ch {
                case "(", "[", "{":
                    bracketDepth += 1
                    if waitingForColonBranchValue { waitingForColonBranchValue = false }
                case ")", "]", "}":
                    if bracketDepth > 0 { bracketDepth -= 1 }
                case "?":
                    if bracketDepth == 0 {
                        openTernaries += 1
                    }
                case ":":
                    if bracketDepth == 0 && openTernaries > 0 {
                        openTernaries -= 1
                        waitingForColonBranchValue = true
                    }
                case " ", "\t", "\r":
                    break
                default:
                    if waitingForColonBranchValue {
                        waitingForColonBranchValue = false
                    }
                }
                i += 1
            }
        }

        func nextNonEmptyFirstNonSpace(after index: Int) -> Character? {
            var j = index + 1
            while j < lines.count {
                let trimmed = lines[j].trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty {
                    return trimmed.first
                }
                j += 1
            }
            return nil
        }

        for idx in 0..<lines.count {
            let line = lines[idx]
            if currentLines.isEmpty && line.trimmingCharacters(in: .whitespaces).isEmpty {
                continue
            }
            currentLines.append(line)
            scanLine(line)

            let isLastLine = (idx == lines.count - 1)
            let nextChar = nextNonEmptyFirstNonSpace(after: idx)
            let continuesByTernary = (openTernaries > 0) || waitingForColonBranchValue || (nextChar == "?") || (nextChar == ":")
            let continues = (bracketDepth > 0) || (openQuote != nil) || continuesByTernary

            if !continues {
                let joined = currentLines.joined(separator: "\n")
                let pending = isStreaming && isLastLine
                segments.append(StatementSegment(raw: joined, isPending: pending))
                currentLines = []
                if segments.count >= limits.maxStatements {
                    break
                }
            }
        }

        if !currentLines.isEmpty && segments.count < limits.maxStatements {
            let joined = currentLines.joined(separator: "\n")
            segments.append(StatementSegment(raw: joined, isPending: true))
        }
        return segments
    }

    /// Implicitly closes unterminated strings and unclosed brackets in reverse order (Section 4 rule 2).
    public static func implicitlyClose(_ text: String) -> (text: String, didClose: Bool) {
        var out = text
        var didClose = false
        var stack: [Character] = []
        var openQuote: Character? = nil
        var escaped = false

        for ch in text {
            if let q = openQuote {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == q {
                    openQuote = nil
                }
                continue
            }
            if ch == "\"" || ch == "'" {
                openQuote = ch
                continue
            }
            switch ch {
            case "(": stack.append(")")
            case "[": stack.append("]")
            case "{": stack.append("}")
            case ")", "]", "}":
                if stack.last == ch {
                    stack.removeLast()
                }
            default:
                break
            }
        }

        if let q = openQuote {
            if escaped {
                out.append("\\")
            }
            out.append(q)
            didClose = true
        }
        if !stack.isEmpty {
            for closer in stack.reversed() {
                out.append(closer)
            }
            didClose = true
        }
        return (out, didClose)
    }

    // MARK: - Single Statement & Expression Recursive Descent Parser

    public static func parseStatement(
        _ text: String,
        rawText: String,
        isPending: Bool,
        limits: SpatialLimits
    ) -> Statement? {
        let (tokens, _) = OpenUILexer.tokenize(text, limits: limits)
        var cursor = TokenCursor(tokens: tokens)
        cursor.skipNewlines()

        let stmtName: String
        switch cursor.peek().kind {
        case .identifier(let n), .componentName(let n), .stateName(let n):
            stmtName = n
            cursor.advance()
        default:
            return nil
        }

        guard case .assign = cursor.peek().kind else {
            return nil
        }
        cursor.advance()
        cursor.skipNewlines()

        guard let expr = parseExpression(&cursor, depth: 0, limits: limits) else {
            return nil
        }

        let kind = classifyStatement(name: stmtName, expr: expr)
        return Statement(name: stmtName, kind: kind, expr: expr, rawText: rawText, isPending: isPending)
    }

    private static func classifyStatement(name: String, expr: Expr) -> StatementKind {
        // Section 2.1 exact order: Query -> Mutation -> $state -> value
        if case .componentCall(let fn, _) = expr, fn == "Query" {
            return .query
        }
        if case .componentCall(let fn, _) = expr, fn == "Mutation" {
            return .mutation
        }
        if name.hasPrefix("$") {
            return .state
        }
        return .value
    }

    private struct TokenCursor {
        let tokens: [Token]
        var index: Int = 0

        func peek(_ offset: Int = 0) -> Token {
            let target = index + offset
            guard target < tokens.count else {
                return Token(kind: .eof, line: 0, column: 0)
            }
            return tokens[target]
        }

        mutating func advance() {
            if index < tokens.count {
                index += 1
            }
        }

        mutating func skipNewlines() {
            while case .newline = peek().kind {
                advance()
            }
        }
    }

    private static func parseExpression(_ c: inout TokenCursor, depth: Int, limits: SpatialLimits) -> Expr? {
        guard depth <= limits.maxEvaluationDepth else { return nil }
        return parseTernary(&c, depth: depth + 1, limits: limits)
    }

    private static func parseTernary(_ c: inout TokenCursor, depth: Int, limits: SpatialLimits) -> Expr? {
        guard let cond = parseOr(&c, depth: depth, limits: limits) else { return nil }
        let saved = c.index
        c.skipNewlines()
        if case .question = c.peek().kind {
            c.advance()
            c.skipNewlines()
            guard let thenExpr = parseTernary(&c, depth: depth + 1, limits: limits) else {
                return cond
            }
            c.skipNewlines()
            guard case .colon = c.peek().kind else {
                return cond
            }
            c.advance()
            c.skipNewlines()
            guard let elseExpr = parseTernary(&c, depth: depth + 1, limits: limits) else {
                return cond
            }
            return .ternary(condition: cond, thenExpr: thenExpr, elseExpr: elseExpr)
        }
        c.index = saved
        return cond
    }

    private static func parseOr(_ c: inout TokenCursor, depth: Int, limits: SpatialLimits) -> Expr? {
        guard var lhs = parseAnd(&c, depth: depth, limits: limits) else { return nil }
        while case .or = c.peek().kind {
            c.advance()
            c.skipNewlines()
            guard let rhs = parseAnd(&c, depth: depth, limits: limits) else { break }
            lhs = .binary(op: .or, lhs: lhs, rhs: rhs)
        }
        return lhs
    }

    private static func parseAnd(_ c: inout TokenCursor, depth: Int, limits: SpatialLimits) -> Expr? {
        guard var lhs = parseEquality(&c, depth: depth, limits: limits) else { return nil }
        while case .and = c.peek().kind {
            c.advance()
            c.skipNewlines()
            guard let rhs = parseEquality(&c, depth: depth, limits: limits) else { break }
            lhs = .binary(op: .and, lhs: lhs, rhs: rhs)
        }
        return lhs
    }

    private static func parseEquality(_ c: inout TokenCursor, depth: Int, limits: SpatialLimits) -> Expr? {
        guard var lhs = parseComparison(&c, depth: depth, limits: limits) else { return nil }
        while true {
            let op: BinaryOp
            switch c.peek().kind {
            case .eq: op = .eq
            case .neq: op = .neq
            default: return lhs
            }
            c.advance()
            c.skipNewlines()
            guard let rhs = parseComparison(&c, depth: depth, limits: limits) else { break }
            lhs = .binary(op: op, lhs: lhs, rhs: rhs)
        }
        return lhs
    }

    private static func parseComparison(_ c: inout TokenCursor, depth: Int, limits: SpatialLimits) -> Expr? {
        guard var lhs = parseAdditive(&c, depth: depth, limits: limits) else { return nil }
        while true {
            let op: BinaryOp
            switch c.peek().kind {
            case .gt: op = .gt
            case .lt: op = .lt
            case .gte: op = .gte
            case .lte: op = .lte
            default: return lhs
            }
            c.advance()
            c.skipNewlines()
            guard let rhs = parseAdditive(&c, depth: depth, limits: limits) else { break }
            lhs = .binary(op: op, lhs: lhs, rhs: rhs)
        }
        return lhs
    }

    private static func parseAdditive(_ c: inout TokenCursor, depth: Int, limits: SpatialLimits) -> Expr? {
        guard var lhs = parseMultiplicative(&c, depth: depth, limits: limits) else { return nil }
        while true {
            let op: BinaryOp
            switch c.peek().kind {
            case .plus: op = .add
            case .minus: op = .sub
            default: return lhs
            }
            c.advance()
            c.skipNewlines()
            guard let rhs = parseMultiplicative(&c, depth: depth, limits: limits) else { break }
            lhs = .binary(op: op, lhs: lhs, rhs: rhs)
        }
        return lhs
    }

    private static func parseMultiplicative(_ c: inout TokenCursor, depth: Int, limits: SpatialLimits) -> Expr? {
        guard var lhs = parseUnary(&c, depth: depth, limits: limits) else { return nil }
        while true {
            let op: BinaryOp
            switch c.peek().kind {
            case .star: op = .mul
            case .slash: op = .div
            case .percent: op = .mod
            default: return lhs
            }
            c.advance()
            c.skipNewlines()
            guard let rhs = parseUnary(&c, depth: depth, limits: limits) else { break }
            lhs = .binary(op: op, lhs: lhs, rhs: rhs)
        }
        return lhs
    }

    private static func parseUnary(_ c: inout TokenCursor, depth: Int, limits: SpatialLimits) -> Expr? {
        switch c.peek().kind {
        case .bang:
            c.advance()
            guard let operand = parseUnary(&c, depth: depth + 1, limits: limits) else { return nil }
            return .unary(op: .not, operand: operand)
        case .minus:
            c.advance()
            guard let operand = parseUnary(&c, depth: depth + 1, limits: limits) else { return nil }
            return .unary(op: .negate, operand: operand)
        default:
            return parsePostfix(&c, depth: depth, limits: limits)
        }
    }

    private static func parsePostfix(_ c: inout TokenCursor, depth: Int, limits: SpatialLimits) -> Expr? {
        guard var target = parsePrimary(&c, depth: depth, limits: limits) else { return nil }
        while true {
            switch c.peek().kind {
            case .dot:
                c.advance()
                let field = readKeyToken(&c)
                target = .member(target: target, field: field)
            case .lBracket:
                c.advance()
                c.skipNewlines()
                guard let idx = parseExpression(&c, depth: depth + 1, limits: limits) else { return target }
                c.skipNewlines()
                if case .rBracket = c.peek().kind { c.advance() }
                target = .index(target: target, index: idx)
            default:
                return target
            }
        }
    }

    private static func parsePrimary(_ c: inout TokenCursor, depth: Int, limits: SpatialLimits) -> Expr? {
        switch c.peek().kind {
        case .null:
            c.advance()
            return .null
        case .bool(let b):
            c.advance()
            return .bool(b)
        case .number(let n, _):
            c.advance()
            return .number(n)
        case .string(let s):
            c.advance()
            return .string(s)
        case .stateName(let s):
            c.advance()
            if case .assign = c.peek().kind {
                c.advance()
                guard let val = parseExpression(&c, depth: depth + 1, limits: limits) else {
                    return .stateRef(s)
                }
                return .bindingAssign(stateName: s, value: val)
            }
            return .stateRef(s)
        case .functionName(let fn):
            c.advance()
            if case .lParen = c.peek().kind {
                let args = parseArgumentList(&c, closing: .rParen, depth: depth + 1, limits: limits)
                return .functionCall(name: fn, args: args)
            }
            return .reference("@" + fn)
        case .componentName(let name):
            c.advance()
            if case .lParen = c.peek().kind {
                let args = parseArgumentList(&c, closing: .rParen, depth: depth + 1, limits: limits)
                return .componentCall(name: name, args: args)
            }
            return .reference(name)
        case .identifier(let name):
            c.advance()
            return .reference(name)
        case .lParen:
            c.advance()
            c.skipNewlines()
            let inner = parseExpression(&c, depth: depth + 1, limits: limits)
            c.skipNewlines()
            if case .rParen = c.peek().kind { c.advance() }
            return inner
        case .lBracket:
            let items = parseArgumentList(&c, closing: .rBracket, depth: depth + 1, limits: limits)
            return .array(items)
        case .lBrace:
            return parseObject(&c, depth: depth + 1, limits: limits)
        default:
            return nil
        }
    }

    private static func parseArgumentList(
        _ c: inout TokenCursor,
        closing: TokenKind,
        depth: Int,
        limits: SpatialLimits
    ) -> [Expr] {
        c.advance() // consume `(` or `[`
        var items: [Expr] = []
        while items.count < limits.maxArrayLength {
            c.skipNewlines()
            if c.peek().kind == closing || c.peek().kind == .eof {
                break
            }
            if case .comma = c.peek().kind {
                c.advance()
                continue
            }
            let before = c.index
            if let expr = parseExpression(&c, depth: depth + 1, limits: limits) {
                items.append(expr)
            }
            if c.index == before {
                c.advance() // avoid infinite loop on unexpected token
            }
            c.skipNewlines()
            if case .comma = c.peek().kind {
                c.advance()
            }
        }
        if c.peek().kind == closing {
            c.advance()
        }
        return items
    }

    private static func parseObject(_ c: inout TokenCursor, depth: Int, limits: SpatialLimits) -> Expr {
        c.advance() // consume `{`
        var entries: [(key: String, value: Expr)] = []
        while entries.count < limits.maxArrayLength {
            c.skipNewlines()
            if case .rBrace = c.peek().kind { break }
            if case .eof = c.peek().kind { break }
            if case .comma = c.peek().kind {
                c.advance()
                continue
            }
            let key = readKeyToken(&c)
            c.skipNewlines()
            if case .colon = c.peek().kind {
                c.advance()
                c.skipNewlines()
            }
            let val = parseExpression(&c, depth: depth + 1, limits: limits) ?? .null
            entries.append((key: key, value: val))
            c.skipNewlines()
            if case .comma = c.peek().kind {
                c.advance()
            }
        }
        if case .rBrace = c.peek().kind {
            c.advance()
        }
        return .object(entries)
    }

    /// Reads an object key or member field per Section 1.5.
    private static func readKeyToken(_ c: inout TokenCursor) -> String {
        let tok = c.peek()
        c.advance()
        switch tok.kind {
        case .identifier(let s), .componentName(let s), .string(let s):
            return s
        case .stateName(let s):
            return String(s.dropFirst()) // `$` is dropped per Section 1.5
        case .number(_, let raw):
            return raw
        case .bool(let b):
            return b ? "true" : "false"
        case .null:
            return "null"
        default:
            return "?"
        }
    }

    // MARK: - Incremental Editing Merge (Section 7)

    /// Merges a patch into an existing OpenUI Lang program per Section 7 (replace, append, `name = null` delete, reachability GC).
    public static func mergePatch(
        base baseSource: String,
        patch patchSource: String,
        limits: SpatialLimits = .default
    ) -> String {
        let basePrepared = OpenUILexer.prepareSource(baseSource, limits: limits).text
        let patchPrepared = OpenUILexer.prepareSource(patchSource, limits: limits).text

        let baseSegments = splitStatements(basePrepared, isStreaming: false, limits: limits)
        let patchSegments = splitStatements(patchPrepared, isStreaming: false, limits: limits)

        var order: [String] = []
        var map: [String: Statement] = [:]

        for seg in baseSegments {
            if let stmt = parseStatement(seg.raw, rawText: seg.raw, isPending: false, limits: limits) {
                if map[stmt.name] == nil { order.append(stmt.name) }
                map[stmt.name] = stmt
            }
        }

        for seg in patchSegments {
            if let stmt = parseStatement(seg.raw, rawText: seg.raw, isPending: false, limits: limits) {
                if case .null = stmt.expr {
                    map.removeValue(forKey: stmt.name)
                    order.removeAll { $0 == stmt.name }
                } else {
                    if map[stmt.name] == nil { order.append(stmt.name) }
                    map[stmt.name] = stmt
                }
            }
        }

        // Reachability GC when `root` statement exists (Section 7).
        if map["root"] != nil {
            var reachable: Set<String> = ["root"]
            var queue: [String] = ["root"]

            // Queries, mutations, and state declarations are always kept; query/mutation args keep their refs alive.
            for (name, stmt) in map where stmt.kind == .query || stmt.kind == .mutation || stmt.kind == .state {
                reachable.insert(name)
                if stmt.kind == .query || stmt.kind == .mutation {
                    queue.append(name)
                }
            }

            while !queue.isEmpty {
                let current = queue.removeFirst()
                guard let stmt = map[current] else { continue }
                for ref in collectReferences(in: stmt.expr) {
                    if map[ref] != nil && !reachable.contains(ref) {
                        reachable.insert(ref)
                        queue.append(ref)
                    }
                }
            }

            order = order.filter { reachable.contains($0) }
        }

        return order.compactMap { map[$0]?.rawText }.joined(separator: "\n")
    }

    public static func collectReferences(in expr: Expr) -> Set<String> {
        var refs: Set<String> = []
        func walk(_ e: Expr) {
            switch e {
            case .reference(let name):
                refs.insert(name)
            case .array(let items):
                items.forEach(walk)
            case .object(let pairs):
                pairs.forEach { walk($0.value) }
            case .componentCall(_, let args), .functionCall(_, let args):
                args.forEach(walk)
            case .member(let target, _):
                walk(target)
            case .index(let target, let idx):
                walk(target); walk(idx)
            case .unary(_, let operand):
                walk(operand)
            case .binary(_, let lhs, let rhs):
                walk(lhs); walk(rhs)
            case .ternary(let c, let t, let f):
                walk(c); walk(t); walk(f)
            case .bindingAssign(_, let v):
                walk(v)
            case .null, .bool, .number, .string, .stateRef:
                break
            }
        }
        walk(expr)
        return refs
    }

    // MARK: - Tree Serialization (Section 9.2)

    /// Serializes a rendered component tree back to OpenUI Lang source text.
    public static func serialize(
        root: EvaluatedComponent,
        library: LibrarySchema = SpatialLibrary.defaultSchema,
        state: [String: OpenUIValue] = [:]
    ) -> String {
        var lines: [String] = []
        var counter = 0

        func formatValue(_ value: OpenUIValue) -> String {
            switch value {
            case .null:
                return "null"
            case .bool(let b):
                return b ? "true" : "false"
            case .number(let n):
                return OpenUIValue.formatNumber(n)
            case .string(let s):
                let escaped = s
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "\"", with: "\\\"")
                    .replacingOccurrences(of: "\n", with: "\\n")
                    .replacingOccurrences(of: "\t", with: "\\t")
                return "\"\(escaped)\""
            case .array(let items):
                return "[\(items.map(formatValue).joined(separator: ", "))]"
            case .object(let dict):
                let pairs = dict.keys.sorted().map { k in "\(k): \(formatValue(dict[k] ?? .null))" }
                return "{\(pairs.joined(separator: ", "))}"
            case .binding(let name):
                return name
            case .action(let plan):
                let parts = plan.actions.map { item -> String in
                    let args = item.args.map(formatValue).joined(separator: ", ")
                    return "@\(item.action)(\(args))"
                }
                if parts.count == 1 { return parts[0] }
                return "Action([\(parts.joined(separator: ", "))])"
            case .component(let child):
                counter += 1
                let ref = "n\(counter)"
                let rendered = renderComponent(child)
                lines.append("\(ref) = \(rendered)")
                return ref
            }
        }

        func renderComponent(_ comp: EvaluatedComponent) -> String {
            if let schema = library.components[comp.type] {
                var positional = schema.props.map { prop -> String in
                    if let val = comp.props[prop.name] {
                        return formatValue(val)
                    }
                    return "null"
                }
                while positional.last == "null" {
                    positional.removeLast()
                }
                return "\(comp.type)(\(positional.joined(separator: ", ")))"
            } else {
                let args = comp.props.keys.sorted().map { formatValue(comp.props[$0] ?? .null) }
                return "\(comp.type)(\(args.joined(separator: ", ")))"
            }
        }

        let rootCall = renderComponent(root)
        var result = ["root = \(rootCall)"] + lines
        for key in state.keys.sorted() {
            result.append("\(key) = \(formatValue(state[key] ?? .null))")
        }
        return result.joined(separator: "\n")
    }
}
