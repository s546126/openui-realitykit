import Foundation

/// Built-in OpenUI 1.0 + Spatial Computing component schemas and high-level streaming session controller.
public enum SpatialLibrary {
    /// Exact schema matching `thesysdev/openui/spec/fixtures/1.0/library.json` for conformance testing.
    public static let specFixtureSchema = LibrarySchema(
        id: "fixtures",
        rootComponent: "Stack",
        components: [
            ComponentSchema(name: "Stack", props: [
                PropSchema(name: "children", kind: .array(componentOnly: true), required: true),
                PropSchema(name: "direction", kind: .string(enumValues: ["row", "column"])),
            ]),
            ComponentSchema(name: "Card", props: [
                PropSchema(name: "title", kind: .string(enumValues: nil), required: true),
                PropSchema(name: "children", kind: .array(componentOnly: true)),
            ]),
            ComponentSchema(name: "Text", props: [
                PropSchema(name: "text", kind: .string(enumValues: nil), required: true),
                PropSchema(name: "variant", kind: .string(enumValues: ["body", "heading"])),
            ]),
            ComponentSchema(name: "Tag", props: [
                PropSchema(name: "text", kind: .string(enumValues: nil), required: true),
                PropSchema(name: "color", kind: .string(enumValues: ["gray", "green", "red"])),
            ]),
            ComponentSchema(name: "Metric", props: [
                PropSchema(name: "label", kind: .string(enumValues: nil), required: true),
                PropSchema(name: "value", kind: .number, required: true),
            ]),
            ComponentSchema(name: "Button", props: [
                PropSchema(name: "label", kind: .string(enumValues: nil), required: true),
                PropSchema(name: "action", kind: .action),
                PropSchema(name: "variant", kind: .string(enumValues: ["primary", "secondary"])),
                PropSchema(name: "share", kind: .action),
            ]),
            ComponentSchema(name: "Form", props: [
                PropSchema(name: "name", kind: .string(enumValues: nil), required: true),
                PropSchema(name: "children", kind: .array(componentOnly: true), required: true),
            ]),
            ComponentSchema(name: "Input", props: [
                PropSchema(name: "name", kind: .string(enumValues: nil), required: true),
                PropSchema(name: "placeholder", kind: .string(enumValues: nil)),
                PropSchema(name: "value", kind: .string(enumValues: nil), isBindable: true),
                PropSchema(name: "rules", kind: .object),
            ]),
            ComponentSchema(name: "Select", props: [
                PropSchema(name: "name", kind: .string(enumValues: nil), required: true),
                PropSchema(name: "items", kind: .array(componentOnly: true), required: true),
                PropSchema(name: "value", kind: .string(enumValues: nil), isBindable: true),
            ]),
            ComponentSchema(name: "SelectItem", props: [
                PropSchema(name: "value", kind: .string(enumValues: nil), required: true),
                PropSchema(name: "label", kind: .string(enumValues: nil), required: true),
            ]),
            ComponentSchema(name: "Table", props: [
                PropSchema(name: "columns", kind: .array(componentOnly: true), required: true),
            ]),
            ComponentSchema(name: "Col", props: [
                PropSchema(name: "label", kind: .string(enumValues: nil), required: true),
                PropSchema(name: "data", kind: .array(componentOnly: false)),
            ]),
        ],
        customFunctions: [
            "Upper": [PropSchema(name: "text", kind: .string(enumValues: nil), required: true)],
        ],
        customActions: [
            "CopyToClipboard": [PropSchema(name: "text", kind: .string(enumValues: nil), required: true)],
        ]
    )

    /// Full RealityKit 3D Spatial Computing component schema (superset of OpenUI 1.0 core + 3D spatial primitives).
    public static let defaultSchema = LibrarySchema(
        id: "openui-realitykit",
        rootComponent: "Stack",
        components: specFixtureSchema.components.values.sorted(by: { $0.name < $1.name }) + [
            ComponentSchema(name: "BarChart3D", props: [
                PropSchema(name: "labels", kind: .array(componentOnly: false), required: true),
                PropSchema(name: "values", kind: .array(componentOnly: false), required: true),
                PropSchema(name: "title", kind: .string(enumValues: nil)),
            ]),
            ComponentSchema(name: "PieChart3D", props: [
                PropSchema(name: "labels", kind: .array(componentOnly: false), required: true),
                PropSchema(name: "values", kind: .array(componentOnly: false), required: true),
            ]),
            ComponentSchema(name: "LineChart3D", props: [
                PropSchema(name: "values", kind: .array(componentOnly: false), required: true),
                PropSchema(name: "color", kind: .string(enumValues: nil)),
            ]),
            ComponentSchema(name: "Sparkline3D", props: [
                PropSchema(name: "values", kind: .array(componentOnly: false), required: true),
                PropSchema(name: "color", kind: .string(enumValues: nil)),
            ]),
            ComponentSchema(name: "Gauge3D", props: [
                PropSchema(name: "label", kind: .string(enumValues: nil), required: true),
                PropSchema(name: "value", kind: .number, required: true),
                PropSchema(name: "max", kind: .number),
                PropSchema(name: "color", kind: .string(enumValues: nil)),
            ]),
            ComponentSchema(name: "StatTile3D", props: [
                PropSchema(name: "label", kind: .string(enumValues: nil), required: true),
                PropSchema(name: "value", kind: .number, required: true),
                PropSchema(name: "unit", kind: .string(enumValues: nil)),
                PropSchema(name: "color", kind: .string(enumValues: nil)),
            ]),
            ComponentSchema(name: "AgentOrb3D", props: [
                PropSchema(name: "name", kind: .string(enumValues: nil), required: true),
                PropSchema(name: "status", kind: .string(enumValues: nil)),
                PropSchema(name: "color", kind: .string(enumValues: nil)),
            ]),
            ComponentSchema(name: "OrnamentBar", props: [
                PropSchema(name: "items", kind: .array(componentOnly: true), required: true),
            ]),
            ComponentSchema(name: "OrnamentItem", props: [
                PropSchema(name: "label", kind: .string(enumValues: nil), required: true),
                PropSchema(name: "icon", kind: .string(enumValues: nil)),
                PropSchema(name: "actionType", kind: .string(enumValues: nil)),
                PropSchema(name: "payload", kind: .string(enumValues: nil)),
            ]),
        ],
        customFunctions: specFixtureSchema.customFunctions,
        customActions: specFixtureSchema.customActions
    )
}

/// Stateful streaming controller bridging `OpenUIStreamingParser`, `SpatialLayoutSolver`, and `SpatialSceneDiff`.
public final class SpatialStreamingSession {
    public let parser: OpenUIStreamingParser
    public let solver: SpatialLayoutSolver
    public private(set) var currentScene: SpatialSceneGraph = .empty
    public private(set) var lastParseResult: ParseResult?
    public private(set) var revision: Int = 0
    private var fieldValues: [String: String] = [:]
    private var sensitiveKeys: Set<String> = []

    public init(library: LibrarySchema = SpatialLibrary.defaultSchema, limits: SpatialLimits = .default) {
        self.parser = OpenUIStreamingParser(library: library, limits: limits)
        self.solver = SpatialLayoutSolver(limits: limits)
    }

    public func reset() {
        parser.reset()
        currentScene = .empty
        lastParseResult = nil
        revision = 0
        fieldValues = [:]
        sensitiveKeys = []
    }

    public func push(chunk: String) -> SpatialPatch {
        let result = parser.push(chunk: chunk)
        return applyParseResult(result)
    }

    public func finish() -> SpatialPatch {
        let result = parser.finish()
        return applyParseResult(result)
    }

    public func updateFieldValue(key: String, value: String, isSensitive: Bool = false) {
        if isSensitive || SensitiveFieldPolicy.isSensitive(fieldName: key) {
            sensitiveKeys.insert(key)
        }
        fieldValues[key] = value
    }

    public func makeActionEvent(
        for node: SpatialNode,
        source: SpatialActionEvent.InteractionSource
    ) -> SpatialActionEvent {
        SpatialActionEvent(
            nodeId: node.id,
            actionType: "continue_conversation",
            humanFriendlyMessage: node.actionSummary ?? node.attachment?.title ?? node.componentType,
            interactionSource: source,
            formName: node.formName,
            rawFormState: fieldValues,
            sensitiveKeys: sensitiveKeys,
            params: ["componentType": node.componentType]
        )
    }

    private func applyParseResult(_ result: ParseResult) -> SpatialPatch {
        lastParseResult = result
        revision += 1
        let nextScene = solver.solve(root: result.root, revision: revision, state: result.stateDefaults)
        for node in nextScene.nodes {
            if let att = node.attachment, att.isSensitive, let key = att.bindingStateKey {
                sensitiveKeys.insert(key)
            }
        }
        let patch = SpatialSceneDiff.diff(from: currentScene, to: nextScene)
        currentScene = nextScene
        return patch
    }
}
