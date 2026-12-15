import Foundation

/// Lexical token kinds for OpenUI Lang 1.0 (Section 1.3).
public enum TokenKind: Sendable, Equatable {
    case identifier(String)       // lowercase or _ start
    case componentName(String)    // uppercase start
    case stateName(String)        // $identifier
    case functionName(String)     // @identifier
    case string(String)
    case number(Double, raw: String)
    case bool(Bool)
    case null
    case assign                   // =
    case eq                       // ==
    case neq                      // !=
    case gt                       // >
    case lt                       // <
    case gte                      // >=
    case lte                      // <=
    case plus                     // +
    case minus                    // -
    case star                     // *
    case slash                    // /
    case percent                  // %
    case and                      // && or &
    case or                       // || or |
    case bang                     // !
    case question                 // ?
    case colon                    // :
    case dot                      // .
    case comma                    // ,
    case lParen                   // (
    case rParen                   // )
    case lBracket                 // [
    case rBracket                 // ]
    case lBrace                   // {
    case rBrace                   // }
    case newline
    case eof
}

public struct Token: Sendable, Equatable {
    public let kind: TokenKind
    public let line: Int
    public let column: Int

    public init(kind: TokenKind, line: Int, column: Int) {
        self.kind = kind
        self.line = line
        self.column = column
    }
}

public enum BinaryOp: String, Sendable, Equatable {
    case or = "||"
    case and = "&&"
    case eq = "=="
    case neq = "!="
    case gt = ">"
    case lt = "<"
    case gte = ">="
    case lte = "<="
    case add = "+"
    case sub = "-"
    case mul = "*"
    case div = "/"
    case mod = "%"
}

public enum UnaryOp: String, Sendable, Equatable {
    case not = "!"
    case negate = "-"
}

/// Abstract Syntax Tree for OpenUI Lang 1.0 expressions.
public indirect enum Expr: Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case reference(String)
    case stateRef(String)
    case array([Expr])
    case object([(key: String, value: Expr)])
    case componentCall(name: String, args: [Expr])
    case functionCall(name: String, args: [Expr])
    case member(target: Expr, field: String)
    case index(target: Expr, index: Expr)
    case unary(op: UnaryOp, operand: Expr)
    case binary(op: BinaryOp, lhs: Expr, rhs: Expr)
    case ternary(condition: Expr, thenExpr: Expr, elseExpr: Expr)
    case bindingAssign(stateName: String, value: Expr)

    public static func == (lhs: Expr, rhs: Expr) -> Bool {
        switch (lhs, rhs) {
        case (.null, .null): return true
        case (.bool(let a), .bool(let b)): return a == b
        case (.number(let a), .number(let b)): return a == b
        case (.string(let a), .string(let b)): return a == b
        case (.reference(let a), .reference(let b)): return a == b
        case (.stateRef(let a), .stateRef(let b)): return a == b
        case (.array(let a), .array(let b)): return a == b
        case (.object(let a), .object(let b)):
            guard a.count == b.count else { return false }
            return zip(a, b).allSatisfy { $0.key == $1.key && $0.value == $1.value }
        case (.componentCall(let an, let aa), .componentCall(let bn, let ba)):
            return an == bn && aa == ba
        case (.functionCall(let an, let aa), .functionCall(let bn, let ba)):
            return an == bn && aa == ba
        case (.member(let at, let af), .member(let bt, let bf)):
            return at == bt && af == bf
        case (.index(let at, let ai), .index(let bt, let bi)):
            return at == bt && ai == bi
        case (.unary(let ao, let ax), .unary(let bo, let bx)):
            return ao == bo && ax == bx
        case (.binary(let ao, let al, let ar), .binary(let bo, let bl, let br)):
            return ao == bo && al == bl && ar == br
        case (.ternary(let ac, let at, let ae), .ternary(let bc, let bt, let be)):
            return ac == bc && at == bt && ae == be
        case (.bindingAssign(let an, let av), .bindingAssign(let bn, let bv)):
            return an == bn && av == bv
        default:
            return false
        }
    }
}

/// Statement classification order defined in OpenUI Lang 1.0 Section 2.1.
public enum StatementKind: String, Sendable, Equatable {
    case query
    case mutation
    case state
    case value
}

public struct Statement: Sendable, Equatable {
    public let name: String
    public let kind: StatementKind
    public let expr: Expr
    public let rawText: String
    public let isPending: Bool

    public init(name: String, kind: StatementKind, expr: Expr, rawText: String, isPending: Bool = false) {
        self.name = name
        self.kind = kind
        self.expr = expr
        self.rawText = rawText
        self.isPending = isPending
    }
}

public enum OpenUIErrorSource: String, Sendable, Equatable {
    case parser
    case runtime
    case query
    case mutation
}

public enum OpenUIErrorSeverity: String, Sendable, Equatable {
    case error
    case warning
}

/// Wire-compatible OpenUI 1.0 diagnostic error (Section 8.3).
public struct OpenUIError: Sendable, Equatable {
    public let source: OpenUIErrorSource
    public let code: String
    public let statementId: String?
    public let component: String?
    public let path: String?
    public let message: String
    public let hint: String?
    public let severity: OpenUIErrorSeverity

    public init(
        source: OpenUIErrorSource,
        code: String,
        statementId: String? = nil,
        component: String? = nil,
        path: String? = nil,
        message: String,
        hint: String? = nil,
        severity: OpenUIErrorSeverity = .error
    ) {
        self.source = source
        self.code = code
        self.statementId = statementId
        self.component = component
        self.path = path
        self.message = message
        self.hint = hint
        self.severity = severity
    }
}

/// Prop type descriptor used for positional schema mapping and validation.
public enum PropTypeKind: Sendable, Equatable {
    case any
    case string(enumValues: [String]?)
    case number
    case boolean
    case array(componentOnly: Bool)
    case object
    case component
    case action
}

public struct PropSchema: Sendable, Equatable {
    public let name: String
    public let kind: PropTypeKind
    public let required: Bool
    public let isBindable: Bool
    public let defaultValue: OpenUIValue?

    public init(
        name: String,
        kind: PropTypeKind = .any,
        required: Bool = false,
        isBindable: Bool = false,
        defaultValue: OpenUIValue? = nil
    ) {
        self.name = name
        self.kind = kind
        self.required = required
        self.isBindable = isBindable
        self.defaultValue = defaultValue
    }
}

public struct ComponentSchema: Sendable, Equatable {
    public let name: String
    public let props: [PropSchema]

    public init(name: String, props: [PropSchema]) {
        self.name = name
        self.props = props
    }

    public var signatureHint: String {
        let params = props.map { $0.required ? "\($0.name)*" : $0.name }.joined(separator: ", ")
        return "Signature: \(name)(\(params)). * marks required"
    }
}

public struct LibrarySchema: Sendable, Equatable {
    public let id: String
    public let rootComponent: String?
    public let components: [String: ComponentSchema]
    public let customFunctions: [String: [PropSchema]]
    public let customActions: [String: [PropSchema]]

    public init(
        id: String,
        rootComponent: String?,
        components: [ComponentSchema],
        customFunctions: [String: [PropSchema]] = [:],
        customActions: [String: [PropSchema]] = [:]
    ) {
        self.id = id
        self.rootComponent = rootComponent
        var map: [String: ComponentSchema] = [:]
        for c in components { map[c.name] = c }
        self.components = map
        self.customFunctions = customFunctions
        self.customActions = customActions
    }
}

/// Complete parse + evaluation result for one frame of an OpenUI Lang program.
public struct ParseResult: Sendable, Equatable {
    public let root: EvaluatedComponent?
    public let statements: [Statement]
    public let stateDefaults: [String: OpenUIValue]
    public let errors: [OpenUIError]
    public let unresolved: Set<String>
    public let orphans: Set<String>
    public let incomplete: Bool
    public let wasTruncatedByLimits: Bool

    public init(
        root: EvaluatedComponent?,
        statements: [Statement],
        stateDefaults: [String: OpenUIValue],
        errors: [OpenUIError],
        unresolved: Set<String>,
        orphans: Set<String>,
        incomplete: Bool,
        wasTruncatedByLimits: Bool = false
    ) {
        self.root = root
        self.statements = statements
        self.stateDefaults = stateDefaults
        self.errors = errors
        self.unresolved = unresolved
        self.orphans = orphans
        self.incomplete = incomplete
        self.wasTruncatedByLimits = wasTruncatedByLimits
    }
}
