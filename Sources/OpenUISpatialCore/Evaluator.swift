import Foundation

/// Full OpenUI Lang 1.0 evaluator implementing Sections 2, 3, 5, 6, and 8.
public final class OpenUIEvaluator {
    public typealias CustomFunctionHandler = @Sendable ([OpenUIValue]) -> OpenUIValue

    public let library: LibrarySchema
    public let limits: SpatialLimits
    public let customHandlers: [String: CustomFunctionHandler]
    public var stateOverrides: [String: OpenUIValue]
    public var queryResults: [String: OpenUIValue]

    public init(
        library: LibrarySchema = SpatialLibrary.defaultSchema,
        limits: SpatialLimits = .default,
        customHandlers: [String: CustomFunctionHandler] = [:],
        stateOverrides: [String: OpenUIValue] = [:],
        queryResults: [String: OpenUIValue] = [:]
    ) {
        self.library = library
        self.limits = limits
        self.customHandlers = customHandlers
        self.stateOverrides = stateOverrides
        self.queryResults = queryResults
    }

    /// Evaluates parsed statements into a complete `ParseResult` with drop-and-render recovery.
    public func evaluate(
        statements: [Statement],
        isStreaming: Bool,
        incomplete: Bool,
        wasTruncatedByLimits: Bool = false
    ) -> ParseResult {
        var stmtMap: [String: Statement] = [:]
        var orderedNames: [String] = []
        for stmt in statements {
            if stmtMap[stmt.name] == nil {
                orderedNames.append(stmt.name)
            }
            // Section 2.4: duplicate names — later statement wins.
            stmtMap[stmt.name] = stmt
        }

        var errors: [OpenUIError] = []
        var unresolved: Set<String> = []
        var stateDefaults: [String: OpenUIValue] = [:]

        // 1. Auto-declare all `$var` referenced anywhere as null first (Section 5.1).
        for name in orderedNames {
            guard let stmt = stmtMap[name] else { continue }
            if stmt.kind == .state {
                stateDefaults[stmt.name] = .null
            }
            for sName in collectStateRefs(in: stmt.expr) {
                if stateDefaults[sName] == nil {
                    stateDefaults[sName] = .null
                }
            }
        }

        // 2. Evaluate state declarations in declaration order (Section 5.1).
        for name in orderedNames {
            guard let stmt = stmtMap[name], stmt.kind == .state else { continue }
            var ctx = EvalContext(
                stmtMap: stmtMap,
                stateStore: stateDefaults,
                locals: [:],
                visiting: [stmt.name],
                inValuePosition: false,
                isStreaming: isStreaming,
                allowCustomFunctions: false,
                currentStatementId: stmt.name,
                depth: 0
            )
            let val = evalExpr(stmt.expr, ctx: &ctx, errors: &errors, unresolved: &unresolved)
            stateDefaults[stmt.name] = val
        }

        // Apply host/user overrides over defaults (Section 5.1).
        var liveState = stateDefaults
        for (k, v) in stateOverrides {
            liveState[k] = v
        }

        // 3. Determine entry statement (Section 2.2).
        var entryName: String? = nil
        var usedFallbackEntry = false

        if stmtMap["root"] != nil {
            entryName = "root"
        } else if let rootComp = library.rootComponent {
            for name in orderedNames {
                guard let stmt = stmtMap[name], stmt.kind == .value else { continue }
                if case .componentCall(let cName, _) = stmt.expr, cName == rootComp {
                    entryName = name
                    usedFallbackEntry = true
                    break
                }
            }
        }

        guard let resolvedEntry = entryName, let entryStmt = stmtMap[resolvedEntry] else {
            if !isStreaming {
                errors.append(OpenUIError(
                    source: .parser,
                    code: "no-root",
                    statementId: nil,
                    message: "No usable root entry statement found.",
                    severity: .error
                ))
            }
            return ParseResult(
                root: nil,
                statements: orderedNames.compactMap { stmtMap[$0] },
                stateDefaults: stateDefaults,
                errors: errors,
                unresolved: unresolved,
                orphans: [],
                incomplete: incomplete,
                wasTruncatedByLimits: wasTruncatedByLimits
            )
        }

        if usedFallbackEntry && !isStreaming {
            errors.append(OpenUIError(
                source: .parser,
                code: "no-root",
                statementId: resolvedEntry,
                message: "No explicit root statement; rendered fallback root component '\(resolvedEntry)'.",
                severity: .warning
            ))
        }

        // 4. Compute reachability for orphans (Section 2.3).
        var reachable: Set<String> = [resolvedEntry]
        var queue: [String] = [resolvedEntry]
        for (name, stmt) in stmtMap where stmt.kind == .query || stmt.kind == .mutation {
            reachable.insert(name)
            queue.append(name)
        }
        while !queue.isEmpty {
            let cur = queue.removeFirst()
            guard let s = stmtMap[cur] else { continue }
            for ref in OpenUIStreamingParser.collectReferences(in: s.expr) {
                if stmtMap[ref] != nil && !reachable.contains(ref) {
                    reachable.insert(ref)
                    queue.append(ref)
                }
            }
        }
        var orphans: Set<String> = []
        for (name, stmt) in stmtMap where stmt.kind == .value {
            if !reachable.contains(name) {
                orphans.insert(name)
            }
        }

        // 5. Evaluate entry statement.
        var rootCtx = EvalContext(
            stmtMap: stmtMap,
            stateStore: liveState,
            locals: [:],
            visiting: [resolvedEntry],
            inValuePosition: true,
            isStreaming: isStreaming,
            allowCustomFunctions: true,
            currentStatementId: resolvedEntry,
            depth: 0
        )
        let evaluatedRoot = evalExpr(entryStmt.expr, ctx: &rootCtx, errors: &errors, unresolved: &unresolved)

        let rootComponent: EvaluatedComponent?
        if case .component(let comp) = evaluatedRoot {
            rootComponent = comp
        } else {
            rootComponent = nil
            if !isStreaming {
                errors.append(OpenUIError(
                    source: .runtime,
                    code: "no-root",
                    statementId: resolvedEntry,
                    message: "Root statement '\(resolvedEntry)' did not evaluate to a component.",
                    severity: .error
                ))
            }
        }

        return ParseResult(
            root: rootComponent,
            statements: orderedNames.compactMap { stmtMap[$0] },
            stateDefaults: stateDefaults,
            errors: errors,
            unresolved: unresolved,
            orphans: orphans,
            incomplete: incomplete,
            wasTruncatedByLimits: wasTruncatedByLimits
        )
    }

    // MARK: - Internal Evaluation Context

    private struct EvalContext {
        let stmtMap: [String: Statement]
        let stateStore: [String: OpenUIValue]
        var locals: [String: OpenUIValue]
        var visiting: Set<String>
        var inValuePosition: Bool
        let isStreaming: Bool
        let allowCustomFunctions: Bool
        var currentStatementId: String?
        var depth: Int
    }

    private func evalExpr(
        _ expr: Expr,
        ctx: inout EvalContext,
        errors: inout [OpenUIError],
        unresolved: inout Set<String>
    ) -> OpenUIValue {
        guard ctx.depth <= limits.maxEvaluationDepth else {
            errors.append(OpenUIError(
                source: .runtime,
                code: "runtime-error",
                statementId: ctx.currentStatementId,
                message: "Maximum evaluation depth exceeded."
            ))
            return .null
        }

        switch expr {
        case .null:
            return .null
        case .bool(let b):
            return .bool(b)
        case .number(let n):
            return .number(n.isFinite ? n : 0)
        case .string(let s):
            return .string(s)

        case .stateRef(let name):
            return ctx.stateStore[name] ?? .null

        case .bindingAssign(let name, let valExpr):
            var inner = ctx
            inner.depth += 1
            let _ = evalExpr(valExpr, ctx: &inner, errors: &errors, unresolved: &unresolved)
            return .binding(name)

        case .reference(let name):
            if let local = ctx.locals[name] {
                return local
            }
            if ctx.visiting.contains(name) {
                unresolved.insert(name)
                return .null
            }
            guard let targetStmt = ctx.stmtMap[name] else {
                unresolved.insert(name)
                return .null
            }
            switch targetStmt.kind {
            case .query:
                if let live = queryResults[name] {
                    return live
                }
                if case .componentCall(_, let args) = targetStmt.expr, args.count >= 3 {
                    var inner = ctx
                    inner.visiting.insert(name)
                    inner.currentStatementId = name
                    inner.inValuePosition = false
                    inner.depth += 1
                    return evalExpr(args[2], ctx: &inner, errors: &errors, unresolved: &unresolved)
                }
                return .null
            case .mutation:
                return .object([
                    "status": .string("idle"),
                    "data": .null,
                    "error": .null,
                ])
            case .state:
                return ctx.stateStore[name] ?? .null
            case .value:
                var inner = ctx
                inner.visiting.insert(name)
                inner.currentStatementId = name
                inner.depth += 1
                return evalExpr(targetStmt.expr, ctx: &inner, errors: &errors, unresolved: &unresolved)
            }

        case .array(let items):
            var result: [OpenUIValue] = []
            for item in items.prefix(limits.maxArrayLength) {
                if case .reference(let refName) = item,
                   ctx.locals[refName] == nil,
                   (ctx.stmtMap[refName] == nil || ctx.visiting.contains(refName)) {
                    unresolved.insert(refName)
                    continue
                }
                var inner = ctx
                inner.depth += 1
                inner.inValuePosition = true
                let val = evalExpr(item, ctx: &inner, errors: &errors, unresolved: &unresolved)
                if case .null = item {
                    result.append(.null)
                } else if case .componentCall = item, val.isNull {
                    continue
                } else if case .reference(let refName) = item, val.isNull,
                          Self.isComponentOrAlias(ctx.stmtMap[refName]?.expr) {
                    // A referenced component that was dropped (unknown type, missing required
                    // prop, or reference cycle) is removed from the array, matching inline calls.
                    continue
                } else {
                    result.append(val)
                }
            }
            return .array(result)

        case .object(let pairs):
            var dict: [String: OpenUIValue] = [:]
            for (k, vExpr) in pairs.prefix(limits.maxArrayLength) {
                var inner = ctx
                inner.depth += 1
                inner.inValuePosition = false
                dict[k] = evalExpr(vExpr, ctx: &inner, errors: &errors, unresolved: &unresolved)
            }
            return .object(dict)

        case .member(let targetExpr, let field):
            var inner = ctx
            inner.depth += 1
            inner.inValuePosition = false
            let target = evalExpr(targetExpr, ctx: &inner, errors: &errors, unresolved: &unresolved)
            return evalMemberAccess(target, field: field)

        case .index(let targetExpr, let idxExpr):
            var inner = ctx
            inner.depth += 1
            inner.inValuePosition = false
            let target = evalExpr(targetExpr, ctx: &inner, errors: &errors, unresolved: &unresolved)
            let idxVal = evalExpr(idxExpr, ctx: &inner, errors: &errors, unresolved: &unresolved)
            return evalIndexAccess(target, index: idxVal)

        case .unary(let op, let operandExpr):
            var inner = ctx
            inner.depth += 1
            inner.inValuePosition = false
            let val = evalExpr(operandExpr, ctx: &inner, errors: &errors, unresolved: &unresolved)
            switch op {
            case .not:
                return .bool(!val.toBoolean())
            case .negate:
                let n = -val.toNumber()
                return .number(n == 0 ? 0 : n)
            }

        case .binary(let op, let lhsExpr, let rhsExpr):
            var inner = ctx
            inner.depth += 1
            inner.inValuePosition = false
            if op == .and {
                let lhs = evalExpr(lhsExpr, ctx: &inner, errors: &errors, unresolved: &unresolved)
                return lhs.toBoolean() ? evalExpr(rhsExpr, ctx: &inner, errors: &errors, unresolved: &unresolved) : lhs
            }
            if op == .or {
                let lhs = evalExpr(lhsExpr, ctx: &inner, errors: &errors, unresolved: &unresolved)
                return lhs.toBoolean() ? lhs : evalExpr(rhsExpr, ctx: &inner, errors: &errors, unresolved: &unresolved)
            }
            let lhs = evalExpr(lhsExpr, ctx: &inner, errors: &errors, unresolved: &unresolved)
            let rhs = evalExpr(rhsExpr, ctx: &inner, errors: &errors, unresolved: &unresolved)
            switch op {
            case .eq:
                return .bool(OpenUIValue.isLooselyEqual(lhs, rhs))
            case .neq:
                return .bool(!OpenUIValue.isLooselyEqual(lhs, rhs))
            case .gt:
                return .bool(lhs.toNumber() > rhs.toNumber())
            case .lt:
                return .bool(lhs.toNumber() < rhs.toNumber())
            case .gte:
                return .bool(lhs.toNumber() >= rhs.toNumber())
            case .lte:
                return .bool(lhs.toNumber() <= rhs.toNumber())
            case .add:
                if case .string = lhs { return .string(lhs.toConcatString() + rhs.toConcatString()) }
                if case .string = rhs { return .string(lhs.toConcatString() + rhs.toConcatString()) }
                let sum = lhs.toNumber() + rhs.toNumber()
                return .number(sum.isFinite ? sum : 0)
            case .sub:
                let diff = lhs.toNumber() - rhs.toNumber()
                return .number(diff.isFinite ? diff : 0)
            case .mul:
                let prod = lhs.toNumber() * rhs.toNumber()
                return .number(prod.isFinite ? prod : 0)
            case .div:
                return .number(SafeNumerics.safeDivide(lhs.toNumber(), rhs.toNumber()))
            case .mod:
                return .number(SafeNumerics.safeModulo(lhs.toNumber(), rhs.toNumber()))
            case .and, .or:
                return .null
            }

        case .ternary(let condExpr, let thenExpr, let elseExpr):
            var inner = ctx
            inner.depth += 1
            inner.inValuePosition = false
            let cond = evalExpr(condExpr, ctx: &inner, errors: &errors, unresolved: &unresolved)
            var branchCtx = ctx
            branchCtx.depth += 1
            return cond.toBoolean()
                ? evalExpr(thenExpr, ctx: &branchCtx, errors: &errors, unresolved: &unresolved)
                : evalExpr(elseExpr, ctx: &branchCtx, errors: &errors, unresolved: &unresolved)

        case .componentCall(let name, let args):
            return evalComponentCall(name: name, args: args, ctx: &ctx, errors: &errors, unresolved: &unresolved)

        case .functionCall(let name, let args):
            return evalFunctionCall(name: name, args: args, ctx: &ctx, errors: &errors, unresolved: &unresolved)
        }
    }

    // MARK: - Component Calls & Validation (Section 8)

    private func evalComponentCall(
        name: String,
        args: [Expr],
        ctx: inout EvalContext,
        errors: inout [OpenUIError],
        unresolved: inout Set<String>
    ) -> OpenUIValue {
        if name == "Query" || name == "Mutation" {
            if ctx.inValuePosition {
                errors.append(OpenUIError(
                    source: .parser,
                    code: "inline-reserved",
                    statementId: ctx.currentStatementId,
                    component: name,
                    message: "\(name) is only valid as a top-level statement."
                ))
            }
            return .null
        }

        if name == "Action" {
            return evalActionContainer(args: args, ctx: &ctx, errors: &errors, unresolved: &unresolved)
        }

        guard let schema = library.components[name] else {
            errors.append(OpenUIError(
                source: .parser,
                code: "unknown-component",
                statementId: ctx.currentStatementId,
                component: name,
                message: "Unknown component '\(name)'."
            ))
            return .null
        }

        if args.count > schema.props.count {
            errors.append(OpenUIError(
                source: .parser,
                code: "excess-args",
                statementId: ctx.currentStatementId,
                component: name,
                message: "\(name) received \(args.count) arguments, expected at most \(schema.props.count).",
                hint: schema.signatureHint
            ))
        }

        var props: [String: OpenUIValue] = [:]
        for (idx, propSchema) in schema.props.enumerated() {
            let argExpr: Expr? = idx < args.count ? args[idx] : nil

            if propSchema.isBindable, let expr = argExpr, case .stateRef(let stateName) = expr {
                props[propSchema.name] = .binding(stateName)
                continue
            }

            guard let expr = argExpr else {
                if propSchema.required {
                    if let def = propSchema.defaultValue {
                        props[propSchema.name] = def
                    } else if !ctx.isStreaming {
                        errors.append(OpenUIError(
                            source: .parser,
                            code: "missing-required",
                            statementId: ctx.currentStatementId,
                            component: name,
                            path: "/\(propSchema.name)",
                            message: "missing required field \"/\(propSchema.name)\"",
                            hint: schema.signatureHint
                        ))
                        return .null
                    }
                } else if let def = propSchema.defaultValue {
                    props[propSchema.name] = def
                }
                continue
            }

            if case .null = expr {
                if propSchema.required {
                    if let def = propSchema.defaultValue {
                        props[propSchema.name] = def
                    } else if !ctx.isStreaming {
                        errors.append(OpenUIError(
                            source: .parser,
                            code: "null-required",
                            statementId: ctx.currentStatementId,
                            component: name,
                            path: "/\(propSchema.name)",
                            message: "required field \"/\(propSchema.name)\" cannot be null",
                            hint: schema.signatureHint
                        ))
                        return .null
                    }
                }
                continue
            }

            var inner = ctx
            inner.depth += 1
            inner.inValuePosition = true
            let evaluated = evalExpr(expr, ctx: &inner, errors: &errors, unresolved: &unresolved)

            if evaluated.isNull {
                if propSchema.required && !ctx.isStreaming {
                    let isUnresolvedRef: Bool
                    if case .reference(let r) = expr, ctx.stmtMap[r] == nil {
                        isUnresolvedRef = true
                    } else {
                        isUnresolvedRef = false
                    }
                    if !isUnresolvedRef {
                        errors.append(OpenUIError(
                            source: .parser,
                            code: "null-required",
                            statementId: ctx.currentStatementId,
                            component: name,
                            path: "/\(propSchema.name)",
                            message: "required field \"/\(propSchema.name)\" evaluated to null",
                            hint: schema.signatureHint
                        ))
                        return .null
                    }
                }
                continue
            }

            if let validated = validatePropValue(
                evaluated,
                against: propSchema,
                componentName: name,
                schema: schema,
                isStreaming: ctx.isStreaming,
                statementId: ctx.currentStatementId,
                errors: &errors
            ) {
                props[propSchema.name] = validated
            } else if propSchema.required {
                return .null
            }
        }

        return .component(EvaluatedComponent(type: name, props: props, statementId: ctx.currentStatementId))
    }

    private func validatePropValue(
        _ value: OpenUIValue,
        against prop: PropSchema,
        componentName: String,
        schema: ComponentSchema,
        isStreaming: Bool,
        statementId: String?,
        errors: inout [OpenUIError]
    ) -> OpenUIValue? {
        switch prop.kind {
        case .any:
            return value
        case .string(let enumValues):
            guard case .string(let s) = value else {
                errors.append(OpenUIError(
                    source: .parser,
                    code: "type-mismatch",
                    statementId: statementId,
                    component: componentName,
                    path: "/\(prop.name)",
                    message: "Expected string for '/\(prop.name)'.",
                    hint: schema.signatureHint
                ))
                return prop.defaultValue
            }
            if let allowed = enumValues, !isStreaming, !allowed.contains(s) {
                errors.append(OpenUIError(
                    source: .parser,
                    code: "type-mismatch",
                    statementId: statementId,
                    component: componentName,
                    path: "/\(prop.name)",
                    message: "Value '\(s)' is not in enum \(allowed).",
                    hint: schema.signatureHint
                ))
                return prop.defaultValue
            }
            return value
        case .number:
            guard case .number = value else {
                errors.append(OpenUIError(
                    source: .parser,
                    code: "type-mismatch",
                    statementId: statementId,
                    component: componentName,
                    path: "/\(prop.name)",
                    message: "Expected number for '/\(prop.name)'.",
                    hint: schema.signatureHint
                ))
                return prop.defaultValue
            }
            return value
        case .boolean:
            guard case .bool = value else {
                errors.append(OpenUIError(
                    source: .parser,
                    code: "type-mismatch",
                    statementId: statementId,
                    component: componentName,
                    path: "/\(prop.name)",
                    message: "Expected boolean for '/\(prop.name)'.",
                    hint: schema.signatureHint
                ))
                return prop.defaultValue
            }
            return value
        case .array(let componentOnly):
            guard case .array(let items) = value else {
                errors.append(OpenUIError(
                    source: .parser,
                    code: "type-mismatch",
                    statementId: statementId,
                    component: componentName,
                    path: "/\(prop.name)",
                    message: "Expected array for '/\(prop.name)'.",
                    hint: schema.signatureHint
                ))
                return prop.defaultValue
            }
            if !componentOnly { return value }
            var filtered: [OpenUIValue] = []
            for item in items {
                switch item {
                case .component, .null:
                    filtered.append(item)
                default:
                    errors.append(OpenUIError(
                        source: .parser,
                        code: "type-mismatch",
                        statementId: statementId,
                        component: componentName,
                        path: "/\(prop.name)",
                        message: "Component slot '/\(prop.name)' rejected non-component data.",
                        hint: schema.signatureHint
                    ))
                }
            }
            return .array(filtered)
        case .object:
            guard case .object = value else {
                errors.append(OpenUIError(
                    source: .parser,
                    code: "type-mismatch",
                    statementId: statementId,
                    component: componentName,
                    path: "/\(prop.name)",
                    message: "Expected object for '/\(prop.name)'.",
                    hint: schema.signatureHint
                ))
                return prop.defaultValue
            }
            return value
        case .component:
            guard case .component = value else {
                errors.append(OpenUIError(
                    source: .parser,
                    code: "type-mismatch",
                    statementId: statementId,
                    component: componentName,
                    path: "/\(prop.name)",
                    message: "Expected component for '/\(prop.name)'.",
                    hint: schema.signatureHint
                ))
                return prop.defaultValue
            }
            return value
        case .action:
            return value
        }
    }

    // MARK: - Built-ins, Custom Functions, and Actions (Sections 3.4, 3.5, 3.6, 6.3)

    private func evalActionContainer(
        args: [Expr],
        ctx: inout EvalContext,
        errors: inout [OpenUIError],
        unresolved: inout Set<String>
    ) -> OpenUIValue {
        guard let first = args.first else { return .action(EvaluatedActionPlan(actions: [])) }
        var inner = ctx
        inner.depth += 1
        inner.inValuePosition = false
        let val = evalExpr(first, ctx: &inner, errors: &errors, unresolved: &unresolved)
        var collected: [EvaluatedActionItem] = []
        if case .array(let list) = val {
            for elem in list {
                if case .action(let sub) = elem {
                    collected.append(contentsOf: sub.actions)
                }
            }
        } else if case .action(let single) = val {
            collected.append(contentsOf: single.actions)
        }
        return .action(EvaluatedActionPlan(actions: collected))
    }

    private func evalFunctionCall(
        name: String,
        args: [Expr],
        ctx: inout EvalContext,
        errors: inout [OpenUIError],
        unresolved: inout Set<String>
    ) -> OpenUIValue {
        if name == "Action" {
            return evalActionContainer(args: args, ctx: &ctx, errors: &errors, unresolved: &unresolved)
        }

        switch name {
        case "Set":
            guard args.count >= 2 else { return .action(EvaluatedActionPlan(actions: [])) }
            let target = extractTargetName(args[0])
            var inner = ctx
            inner.depth += 1
            inner.inValuePosition = false
            let val = evalExpr(args[1], ctx: &inner, errors: &errors, unresolved: &unresolved)
            return .action(EvaluatedActionPlan(actions: [EvaluatedActionItem(action: "Set", args: [.string(target), val])]))

        case "Reset":
            let targets = args.map { OpenUIValue.string(extractTargetName($0)) }
            return .action(EvaluatedActionPlan(actions: [EvaluatedActionItem(action: "Reset", args: targets)]))

        case "Run":
            let targets = args.map { OpenUIValue.string(extractTargetName($0)) }
            return .action(EvaluatedActionPlan(actions: [EvaluatedActionItem(action: "Run", args: targets)]))

        case "ToAssistant":
            var evaluatedArgs: [OpenUIValue] = []
            for arg in args.prefix(2) {
                var inner = ctx
                inner.depth += 1
                inner.inValuePosition = false
                evaluatedArgs.append(evalExpr(arg, ctx: &inner, errors: &errors, unresolved: &unresolved))
            }
            return .action(EvaluatedActionPlan(actions: [EvaluatedActionItem(action: "ToAssistant", args: evaluatedArgs)]))

        case "OpenUrl":
            var evaluatedArgs: [OpenUIValue] = []
            if let first = args.first {
                var inner = ctx
                inner.depth += 1
                inner.inValuePosition = false
                evaluatedArgs.append(evalExpr(first, ctx: &inner, errors: &errors, unresolved: &unresolved))
            }
            return .action(EvaluatedActionPlan(actions: [EvaluatedActionItem(action: "OpenUrl", args: evaluatedArgs)]))

        case "Each":
            guard args.count >= 3 else { return .array([]) }
            var inner = ctx
            inner.depth += 1
            inner.inValuePosition = false
            let arrVal = evalExpr(args[0], ctx: &inner, errors: &errors, unresolved: &unresolved)
            let varNameVal = evalExpr(args[1], ctx: &inner, errors: &errors, unresolved: &unresolved)
            guard case .array(let elements) = arrVal,
                  case .string(let varName) = varNameVal,
                  !varName.isEmpty else {
                return .array([])
            }
            var out: [OpenUIValue] = []
            for elem in elements.prefix(limits.maxArrayLength) {
                var loopCtx = ctx
                loopCtx.depth += 1
                loopCtx.locals[varName] = elem
                out.append(evalExpr(args[2], ctx: &loopCtx, errors: &errors, unresolved: &unresolved))
            }
            return .array(out)

        default:
            break
        }

        var evaluatedArgs: [OpenUIValue] = []
        for arg in args {
            var inner = ctx
            inner.depth += 1
            inner.inValuePosition = false
            evaluatedArgs.append(evalExpr(arg, ctx: &inner, errors: &errors, unresolved: &unresolved))
        }

        switch name {
        case "Count":
            if let arr = evaluatedArgs.first?.arrayValue { return .number(Double(arr.count)) }
            return .number(0)
        case "First":
            return evaluatedArgs.first?.arrayValue?.first ?? .null
        case "Last":
            return evaluatedArgs.first?.arrayValue?.last ?? .null
        case "Sum":
            guard let arr = evaluatedArgs.first?.arrayValue else { return .number(0) }
            let total = arr.reduce(0.0) { $0 + $1.toNumber() }
            return .number(total.isFinite ? total : 0)
        case "Avg":
            guard let arr = evaluatedArgs.first?.arrayValue, !arr.isEmpty else { return .number(0) }
            let total = arr.reduce(0.0) { $0 + $1.toNumber() }
            return .number(SafeNumerics.safeDivide(total, Double(arr.count)))
        case "Min":
            guard let arr = evaluatedArgs.first?.arrayValue, !arr.isEmpty else { return .number(0) }
            let m = arr.map { $0.toNumber() }.min() ?? 0
            return .number(m.isFinite ? m : 0)
        case "Max":
            guard let arr = evaluatedArgs.first?.arrayValue, !arr.isEmpty else { return .number(0) }
            let m = arr.map { $0.toNumber() }.max() ?? 0
            return .number(m.isFinite ? m : 0)
        case "Round":
            guard let first = evaluatedArgs.first else { return .number(0) }
            let decimals = evaluatedArgs.count > 1 ? evaluatedArgs[1].toSafeInt(default: 0, min: 0, max: 12) : 0
            return mapNumericRecursive(first) { jsRound($0, decimals: decimals) }
        case "Abs":
            guard let first = evaluatedArgs.first else { return .number(0) }
            return mapNumericRecursive(first) { abs($0) }
        case "Floor":
            guard let first = evaluatedArgs.first else { return .number(0) }
            return mapNumericRecursive(first) { floor($0) }
        case "Ceil":
            guard let first = evaluatedArgs.first else { return .number(0) }
            return mapNumericRecursive(first) { ceil($0) }
        case "Filter":
            return evalFilter(evaluatedArgs)
        case "Sort":
            return evalSort(evaluatedArgs)
        default:
            break
        }

        if let actionParams = library.customActions[name] {
            let trimmed = Array(evaluatedArgs.prefix(actionParams.count))
            return .action(EvaluatedActionPlan(actions: [EvaluatedActionItem(action: name, args: trimmed)]))
        }

        if let fnParams = library.customFunctions[name] {
            if !ctx.allowCustomFunctions {
                return .null
            }
            if evaluatedArgs.count > fnParams.count {
                errors.append(OpenUIError(
                    source: .parser,
                    code: "excess-args",
                    statementId: ctx.currentStatementId,
                    message: "@\(name) received \(evaluatedArgs.count) args, expected at most \(fnParams.count)."
                ))
            }
            for (idx, p) in fnParams.enumerated() {
                if idx >= evaluatedArgs.count || evaluatedArgs[idx].isNull {
                    if p.required && p.defaultValue == nil {
                        return .null
                    }
                }
            }
            if let handler = customHandlers[name] {
                return handler(Array(evaluatedArgs.prefix(fnParams.count)))
            }
            if name == "Upper", let s = evaluatedArgs.first?.stringValue {
                return .string(s.uppercased())
            }
            return .null
        }

        errors.append(OpenUIError(
            source: .parser,
            code: "unknown-function",
            statementId: ctx.currentStatementId,
            message: "Unknown function '@\(name)'."
        ))
        return .null
    }

    private func extractTargetName(_ expr: Expr) -> String {
        switch expr {
        case .stateRef(let s): return s
        case .reference(let r): return r
        case .string(let s): return s
        default: return ""
        }
    }

    private func mapNumericRecursive(_ value: OpenUIValue, transform: (Double) -> Double) -> OpenUIValue {
        if case .array(let items) = value {
            return .array(items.map { mapNumericRecursive($0, transform: transform) })
        }
        let result = transform(value.toNumber())
        return .number(result.isFinite ? (result == 0 ? 0 : result) : 0)
    }

    private func jsRound(_ value: Double, decimals: Int) -> Double {
        guard value.isFinite else { return 0 }
        let factor = pow(10.0, Double(decimals))
        guard factor.isFinite && factor > 0 else { return value }
        let scaled = floor(value * factor + 0.5)
        let res = scaled / factor
        return res.isFinite ? (res == 0 ? 0 : res) : 0
    }

    private func readDotPath(_ value: OpenUIValue, path: String) -> OpenUIValue {
        guard !path.isEmpty else { return value }
        var current = value
        for segment in path.split(separator: ".").map(String.init) {
            current = evalMemberAccess(current, field: segment)
        }
        return current
    }

    private func evalFilter(_ args: [OpenUIValue]) -> OpenUIValue {
        guard let arr = args.first?.arrayValue else { return .array([]) }
        let field = args.count > 1 ? (args[1].stringValue ?? "") : ""
        let op = args.count > 2 ? (args[2].stringValue ?? "==") : "=="
        let target = args.count > 3 ? args[3] : .null

        let filtered = arr.filter { elem in
            let v = readDotPath(elem, path: field)
            switch op {
            case "==": return OpenUIValue.isLooselyEqual(v, target)
            case "!=": return !OpenUIValue.isLooselyEqual(v, target)
            case ">": return v.toNumber() > target.toNumber()
            case "<": return v.toNumber() < target.toNumber()
            case ">=": return v.toNumber() >= target.toNumber()
            case "<=": return v.toNumber() <= target.toNumber()
            case "contains":
                return v.toConcatString().contains(target.toConcatString())
            default:
                return false
            }
        }
        return .array(filtered)
    }

    private func evalSort(_ args: [OpenUIValue]) -> OpenUIValue {
        guard let first = args.first else { return .null }
        guard case .array(let arr) = first else { return first }
        let field = args.count > 1 ? (args[1].stringValue ?? "") : ""
        let desc = (args.count > 2 ? args[2].stringValue : nil) == "desc"

        let indexed = arr.enumerated().map { ($0.offset, $0.element) }
        let sorted = indexed.sorted { a, b in
            let va = readDotPath(a.1, path: field)
            let vb = readDotPath(b.1, path: field)
            let cmp = compareSortValues(va, vb)
            if cmp == .orderedSame {
                return a.0 < b.0
            }
            return desc ? (cmp == .orderedDescending) : (cmp == .orderedAscending)
        }
        return .array(sorted.map(\.1))
    }

    private func compareSortValues(_ a: OpenUIValue, _ b: OpenUIValue) -> ComparisonResult {
        if let na = numericSortValue(a), let nb = numericSortValue(b) {
            if na < nb { return .orderedAscending }
            if na > nb { return .orderedDescending }
            return .orderedSame
        }
        let sa = a.isNull ? "" : a.toConcatString()
        let sb = b.isNull ? "" : b.toConcatString()
        return sa.localizedStandardCompare(sb)
    }

    private func numericSortValue(_ v: OpenUIValue) -> Double? {
        switch v {
        case .number(let n) where n.isFinite:
            return n
        case .string(let s):
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let parsed = Double(trimmed), parsed.isFinite else { return nil }
            return parsed
        default:
            return nil
        }
    }

    private func evalMemberAccess(_ target: OpenUIValue, field: String) -> OpenUIValue {
        switch target {
        case .object(let dict):
            return dict[field] ?? .null
        case .array(let items):
            if field == "length" {
                return .number(Double(items.count))
            }
            return .array(items.map { elem in
                if case .object(let d) = elem {
                    return d[field] ?? .null
                }
                return .null
            })
        default:
            return .null
        }
    }

    private func evalIndexAccess(_ target: OpenUIValue, index: OpenUIValue) -> OpenUIValue {
        switch target {
        case .array(let items):
            let idx = index.toSafeInt(default: -1, min: -1, max: items.count)
            guard idx >= 0 && idx < items.count else { return .null }
            return items[idx]
        case .object(let dict):
            let key = index.toConcatString()
            return dict[key] ?? .null
        default:
            return .null
        }
    }

    private func collectStateRefs(in expr: Expr) -> Set<String> {
        var refs: Set<String> = []
        func walk(_ e: Expr) {
            switch e {
            case .stateRef(let s): refs.insert(s)
            case .bindingAssign(let s, let v): refs.insert(s); walk(v)
            case .array(let items): items.forEach(walk)
            case .object(let pairs): pairs.forEach { walk($0.value) }
            case .componentCall(_, let args), .functionCall(_, let args): args.forEach(walk)
            case .member(let t, _): walk(t)
            case .index(let t, let i): walk(t); walk(i)
            case .unary(_, let o): walk(o)
            case .binary(_, let l, let r): walk(l); walk(r)
            case .ternary(let c, let t, let f): walk(c); walk(t); walk(f)
            case .null, .bool, .number, .string, .reference: break
            }
        }
        walk(expr)
        return refs
    }

    // MARK: - Form Field Validation Rules (Section 5.4)

    public static func validateFieldValue(_ value: OpenUIValue, rules: [String: OpenUIValue]) -> Bool {
        let isEmpty: Bool = {
            switch value {
            case .null: return true
            case .string(let s): return s.isEmpty
            case .array(let a): return a.isEmpty
            case .object(let o): return o.isEmpty
            default: return false
            }
        }()

        if let req = rules["required"], req.toBoolean(), isEmpty {
            return false
        }
        if isEmpty { return true }

        if let emailRule = rules["email"], emailRule.toBoolean() {
            let s = value.toConcatString()
            let pattern = #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#
            if s.range(of: pattern, options: .regularExpression) == nil { return false }
        }
        if let urlRule = rules["url"], urlRule.toBoolean() {
            let s = value.toConcatString()
            guard let url = URL(string: s), let scheme = url.scheme, !scheme.isEmpty,
                  let host = url.host, !host.isEmpty else {
                return false
            }
        }
        if let numericRule = rules["numeric"], numericRule.toBoolean() {
            switch value {
            case .number(let n):
                if !n.isFinite { return false }
            case .string(let s):
                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { return false }
                let prefixPattern = #"^[+-]?(\d+(\.\d*)?|\.\d+)([eE][+-]?\d+)?"#
                if trimmed.range(of: prefixPattern, options: .regularExpression) == nil {
                    return false
                }
            default:
                return false
            }
        }
        if let minLen = rules["minLength"]?.numberValue {
            let limit = SafeNumerics.safeInt(minLen, default: 0, min: 0, max: 1_000_000)
            if value.toConcatString().count < limit { return false }
        }
        if let maxLen = rules["maxLength"]?.numberValue {
            let limit = SafeNumerics.safeInt(maxLen, default: 0, min: 0, max: 1_000_000)
            if value.toConcatString().count > limit { return false }
        }
        if let minVal = rules["min"]?.numberValue, minVal.isFinite {
            if value.toNumber() < minVal { return false }
        }
        if let maxVal = rules["max"]?.numberValue, maxVal.isFinite {
            if value.toNumber() > maxVal { return false }
        }
        if let pattern = rules["pattern"]?.stringValue {
            let s = value.toConcatString()
            if s.range(of: pattern, options: .regularExpression) == nil { return false }
        }
        return true
    }
}

extension OpenUIEvaluator {
    /// True when a statement expression is a component call or an alias to another statement,
    /// i.e. a value that renders as a component (or would, if it resolved).
    static func isComponentOrAlias(_ expr: Expr?) -> Bool {
        switch expr {
        case .componentCall?, .reference?: return true
        default: return false
        }
    }
}
