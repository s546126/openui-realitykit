import Foundation

/// Evaluated component instance in the OpenUI Lang 1.0 tree.
public struct EvaluatedComponent: Sendable, Equatable {
    public let type: String
    public let props: [String: OpenUIValue]
    public let statementId: String?

    public init(type: String, props: [String: OpenUIValue], statementId: String? = nil) {
        self.type = type
        self.props = props
        self.statementId = statementId
    }
}

/// A single action invocation inside an `Action([...])` plan.
public struct EvaluatedActionItem: Sendable, Equatable {
    public let action: String
    public let args: [OpenUIValue]

    public init(action: String, args: [OpenUIValue]) {
        self.action = action
        self.args = args
    }
}

/// Evaluated OpenUI action plan (`Action([...])` or single `@Action(...)`).
public struct EvaluatedActionPlan: Sendable, Equatable {
    public let actions: [EvaluatedActionItem]

    public init(actions: [EvaluatedActionItem]) {
        self.actions = actions
    }
}

/// Runtime value domain of OpenUI Lang 1.0 (Section 3.1).
public indirect enum OpenUIValue: Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([OpenUIValue])
    case object([String: OpenUIValue])
    case component(EvaluatedComponent)
    case action(EvaluatedActionPlan)
    case binding(String)

    /// ECMA-262 ToNumber semantics required by OpenUI Lang 1.0 Section 3.1.
    /// NaN never escapes; invalid strings and non-numeric types coerce to 0.
    public func toNumber() -> Double {
        switch self {
        case .number(let n):
            return n.isFinite ? n : 0
        case .bool(let b):
            return b ? 1 : 0
        case .string(let s):
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return 0 }
            if let parsed = Double(trimmed), parsed.isFinite {
                return parsed
            }
            return 0
        case .null, .array, .object, .component, .action, .binding:
            return 0
        }
    }

    /// Safe integer conversion using `SafeNumerics.safeInt`.
    public func toSafeInt(default defaultValue: Int = 0, min minValue: Int = Int.min / 2, max maxValue: Int = Int.max / 2) -> Int {
        SafeNumerics.safeInt(toNumber(), default: defaultValue, min: minValue, max: maxValue)
    }

    /// ECMA-262 ToBoolean semantics (OpenUI Lang 1.0 Section 3.1).
    /// Arrays, objects, components, actions, and bindings are truthy.
    public func toBoolean() -> Bool {
        switch self {
        case .null:
            return false
        case .bool(let b):
            return b
        case .number(let n):
            return n.isFinite && n != 0
        case .string(let s):
            return !s.isEmpty
        case .array, .object, .component, .action, .binding:
            return true
        }
    }

    /// String concatenation coercion (OpenUI Lang 1.0 Section 3.2: null becomes "").
    public func toConcatString() -> String {
        switch self {
        case .null:
            return ""
        case .bool(let b):
            return b ? "true" : "false"
        case .number(let n):
            return Self.formatNumber(n)
        case .string(let s):
            return s
        case .array(let items):
            return items.map { $0.toConcatString() }.joined(separator: ",")
        case .object:
            return "[object Object]"
        case .component(let c):
            return c.type
        case .action:
            return "[Action]"
        case .binding(let name):
            return name
        }
    }

    /// ECMAScript-style Number::toString formatting for finite numbers.
    public static func formatNumber(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        if value == 0 { return "0" }
        if value.truncatingRemainder(dividingBy: 1) == 0,
           value >= -9_007_199_254_740_992,
           value <= 9_007_199_254_740_992 {
            return String(Int64(value))
        }
        let formatted = String(value)
        if formatted.hasSuffix(".0") {
            return String(formatted.dropLast(2))
        }
        return formatted
    }

    /// ECMA-262 IsLooselyEqual (`==`) per OpenUI Lang 1.0 Section 3.1 & 3.2.
    public static func isLooselyEqual(_ lhs: OpenUIValue, _ rhs: OpenUIValue) -> Bool {
        switch (lhs, rhs) {
        case (.null, .null):
            return true
        case (.bool(let a), .bool(let b)):
            return a == b
        case (.number(let a), .number(let b)):
            return a.isFinite && b.isFinite && a == b
        case (.string(let a), .string(let b)):
            return a == b
        case (.number(let a), .string(let b)):
            guard let bn = parseStrictJSNumber(b) else { return false }
            return a.isFinite && a == bn
        case (.string(let a), .number(let b)):
            guard let an = parseStrictJSNumber(a) else { return false }
            return b.isFinite && an == b
        case (.bool(let a), .number(let b)):
            return (a ? 1.0 : 0.0) == b
        case (.number(let a), .bool(let b)):
            return a == (b ? 1.0 : 0.0)
        case (.bool(let a), .string(let b)):
            guard let bn = parseStrictJSNumber(b) else { return false }
            return (a ? 1.0 : 0.0) == bn
        case (.string(let a), .bool(let b)):
            guard let an = parseStrictJSNumber(a) else { return false }
            return an == (b ? 1.0 : 0.0)
        case (.array(let a), .array(let b)):
            return a == b
        case (.object(let a), .object(let b)):
            return a == b
        case (.component(let a), .component(let b)):
            return a == b
        case (.action(let a), .action(let b)):
            return a == b
        case (.binding(let a), .binding(let b)):
            return a == b
        default:
            return false
        }
    }

    private static func parseStrictJSNumber(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return 0 }
        guard let value = Double(trimmed), value.isFinite else { return nil }
        return value
    }

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    public var numberValue: Double? {
        if case .number(let n) = self { return n }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    public var arrayValue: [OpenUIValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    public var objectValue: [String: OpenUIValue]? {
        if case .object(let o) = self { return o }
        return nil
    }

    public var componentValue: EvaluatedComponent? {
        if case .component(let c) = self { return c }
        return nil
    }

    public var actionValue: EvaluatedActionPlan? {
        if case .action(let a) = self { return a }
        return nil
    }

    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }
}
