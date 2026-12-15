import Foundation

/// 3D vector value type without requiring RealityKit/simd on Linux.
public struct SpatialVec3: Sendable, Equatable, Hashable, Codable {
    public var x: Float
    public var y: Float
    public var z: Float

    public init(_ x: Float = 0, _ y: Float = 0, _ z: Float = 0) {
        self.x = x.isFinite ? x : 0
        self.y = y.isFinite ? y : 0
        self.z = z.isFinite ? z : 0
    }

    public static let zero = SpatialVec3(0, 0, 0)
    public static let one = SpatialVec3(1, 1, 1)
}

/// Axis-Aligned Bounding Box (AABB) in meters for anti-overlap spatial solving.
public struct SpatialBounds: Sendable, Equatable, Hashable, Codable {
    public var min: SpatialVec3
    public var max: SpatialVec3

    public init(center: SpatialVec3, size: SpatialVec3) {
        let hx = Swift.max(0, size.x * 0.5)
        let hy = Swift.max(0, size.y * 0.5)
        let hz = Swift.max(0, size.z * 0.5)
        self.min = SpatialVec3(center.x - hx, center.y - hy, center.z - hz)
        self.max = SpatialVec3(center.x + hx, center.y + hy, center.z + hz)
    }

    public var size: SpatialVec3 {
        SpatialVec3(max.x - min.x, max.y - min.y, max.z - min.z)
    }

    public var center: SpatialVec3 {
        SpatialVec3((min.x + max.x) * 0.5, (min.y + max.y) * 0.5, (min.z + max.z) * 0.5)
    }

    public func intersects(_ other: SpatialBounds, epsilon: Float = 0.001) -> Bool {
        (min.x + epsilon < other.max.x) && (max.x - epsilon > other.min.x) &&
        (min.y + epsilon < other.max.y) && (max.y - epsilon > other.min.y) &&
        (min.z + epsilon < other.max.z) && (max.z - epsilon > other.min.z)
    }
}

/// Z-depth strata for visionOS spatial computing legibility.
public enum SpatialDepthLayer: Int, Sendable, Equatable, Hashable, Codable {
    /// Background architectural glass stage (`z = 0.00 m`).
    case glassPanel = 0
    /// Floating elevated cards & containers (`z = +0.035 m`).
    case floatingCard = 1
    /// 3D extruded data visualization volumes (`z = +0.075 m`).
    case dataVolume = 2
    /// Foreground interactive SwiftUI attachment anchors (`z = +0.105 m`).
    case interactiveAttachment = 3
    /// Spatial ornament utility strip (`z = +0.045 m`, anchored below volume).
    case ornament = 4

    public var defaultZOffsetMeters: Float {
        switch self {
        case .glassPanel: return 0.000
        case .floatingCard: return 0.035
        case .dataVolume: return 0.075
        case .interactiveAttachment: return 0.105
        case .ornament: return 0.045
        }
    }
}

/// Physically based material specification consumed by `OpenUIRealityKit`.
public struct SpatialMaterialSpec: Sendable, Equatable, Hashable, Codable {
    public let baseColor: SpatialRGBA
    public let roughness: Float
    public let metallic: Float
    public let emissiveColor: SpatialRGBA?
    public let emissiveIntensity: Float
    public let opacity: Float

    public init(
        baseColor: SpatialRGBA,
        roughness: Float = 0.28,
        metallic: Float = 0.08,
        emissiveColor: SpatialRGBA? = nil,
        emissiveIntensity: Float = 0.0,
        opacity: Float = 1.0
    ) {
        self.baseColor = baseColor
        self.roughness = min(max(roughness.isFinite ? roughness : 0.28, 0), 1)
        self.metallic = min(max(metallic.isFinite ? metallic : 0.08, 0), 1)
        self.emissiveColor = emissiveColor
        self.emissiveIntensity = max(emissiveIntensity.isFinite ? emissiveIntensity : 0, 0)
        self.opacity = min(max(opacity.isFinite ? opacity : 1, 0), 1)
    }
}

/// Procedural 3D geometry primitive or data-visualization mesh descriptor.
public enum SpatialGeometry: Sendable, Equatable, Hashable, Codable {
    case group
    case roundedBox(width: Float, height: Float, depth: Float, cornerRadius: Float)
    case sphere(radius: Float)
    case cylinder(height: Float, radius: Float)
    case pieWedge(radius: Float, height: Float, startAngle: Float, endAngle: Float)
    case lineRibbon(points: [SpatialVec3], thickness: Float, depth: Float)
    case ringArc(innerRadius: Float, outerRadius: Float, depth: Float, startAngle: Float, endAngle: Float)
}

/// Interactive SwiftUI attachment payload anchored to a 3D node via `RealityViewAttachments`.
public struct SpatialAttachmentSpec: Sendable, Equatable, Hashable, Codable {
    public enum Kind: String, Sendable, Equatable, Hashable, Codable {
        case text
        case badge
        case button
        case textInput
        case select
        case table
        case statOverlay
        case cardHeader
    }

    public let attachmentId: String
    public let kind: Kind
    public let title: String
    public let subtitle: String?
    public let bindingStateKey: String?
    public let isSensitive: Bool
    public let options: [String]
    public let tableHeaders: [String]
    public let tableRows: [[String]]
    public let accentColor: SpatialRGBA?

    public init(
        attachmentId: String,
        kind: Kind,
        title: String,
        subtitle: String? = nil,
        bindingStateKey: String? = nil,
        isSensitive: Bool = false,
        options: [String] = [],
        tableHeaders: [String] = [],
        tableRows: [[String]] = [],
        accentColor: SpatialRGBA? = nil
    ) {
        self.attachmentId = attachmentId
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.bindingStateKey = bindingStateKey
        self.isSensitive = isSensitive
        self.options = options
        self.tableHeaders = tableHeaders
        self.tableRows = tableRows
        self.accentColor = accentColor
    }
}

/// Bottom spatial ornament action item.
public struct SpatialOrnamentItem: Sendable, Equatable, Hashable, Codable {
    public let id: String
    public let label: String
    public let systemImage: String
    public let actionType: String
    public let actionPayload: String

    public init(id: String, label: String, systemImage: String, actionType: String, actionPayload: String) {
        self.id = id
        self.label = label
        self.systemImage = systemImage
        self.actionType = actionType
        self.actionPayload = actionPayload
    }
}

/// Single node in the deterministic 3D `SpatialSceneGraph`.
public struct SpatialNode: Sendable, Equatable, Hashable, Codable {
    public let id: String
    public let parentId: String?
    public let componentType: String
    public let depthLayer: SpatialDepthLayer
    public var position: SpatialVec3
    public var scale: SpatialVec3
    public var bounds: SpatialBounds
    public let geometry: SpatialGeometry
    public let material: SpatialMaterialSpec?
    public let attachment: SpatialAttachmentSpec?
    public let isInteractive: Bool
    public let actionId: String?
    public let actionSummary: String?
    public let formName: String?

    public init(
        id: String,
        parentId: String?,
        componentType: String,
        depthLayer: SpatialDepthLayer,
        position: SpatialVec3,
        scale: SpatialVec3 = .one,
        bounds: SpatialBounds,
        geometry: SpatialGeometry,
        material: SpatialMaterialSpec? = nil,
        attachment: SpatialAttachmentSpec? = nil,
        isInteractive: Bool = false,
        actionId: String? = nil,
        actionSummary: String? = nil,
        formName: String? = nil
    ) {
        self.id = id
        self.parentId = parentId
        self.componentType = componentType
        self.depthLayer = depthLayer
        self.position = position
        self.scale = scale
        self.bounds = bounds
        self.geometry = geometry
        self.material = material
        self.attachment = attachment
        self.isInteractive = isInteractive
        self.actionId = actionId
        self.actionSummary = actionSummary
        self.formName = formName
    }
}

/// Complete 3D spatial scene graph IR produced by `SpatialLayoutSolver`.
public struct SpatialSceneGraph: Sendable, Equatable {
    public let revision: Int
    public let nodes: [SpatialNode]
    public let ornaments: [SpatialOrnamentItem]
    public let totalBounds: SpatialBounds
    public let truncatedByLimits: Bool

    public init(
        revision: Int,
        nodes: [SpatialNode],
        ornaments: [SpatialOrnamentItem] = [],
        totalBounds: SpatialBounds = SpatialBounds(center: .zero, size: .zero),
        truncatedByLimits: Bool = false
    ) {
        self.revision = revision
        self.nodes = nodes
        self.ornaments = ornaments
        self.totalBounds = totalBounds
        self.truncatedByLimits = truncatedByLimits
    }

    public static let empty = SpatialSceneGraph(revision: 0, nodes: [])
}

/// Incremental RealityKit entity patch operation — avoids full scene rebuild flicker during token streaming.
public enum SpatialPatchOp: Sendable, Equatable {
    case add(SpatialNode)
    case update(SpatialNode)
    case remove(nodeId: String)
}

public struct SpatialPatch: Sendable, Equatable {
    public let fromRevision: Int
    public let toRevision: Int
    public let operations: [SpatialPatchOp]

    public init(fromRevision: Int, toRevision: Int, operations: [SpatialPatchOp]) {
        self.fromRevision = fromRevision
        self.toRevision = toRevision
        self.operations = operations
    }

    public var isEmpty: Bool { operations.isEmpty }
}

/// Gaze + Pinch spatial interaction event returned from `OpenUIRealityKit` to the host / LLM loop.
/// Automatically strips/redacts sensitive input fields (passwords, tokens, secrets) from all snapshots.
public struct SpatialActionEvent: Sendable, Equatable {
    public enum InteractionSource: String, Sendable, Equatable {
        case gazePinch = "gaze_pinch"
        case attachmentButton = "attachment_button"
        case ornament = "ornament"
        case formInput = "form_input"
    }

    public let nodeId: String
    public let actionType: String
    public let humanFriendlyMessage: String
    public let interactionSource: InteractionSource
    public let formName: String?
    /// Sanitized form/state snapshot guaranteed free of sensitive input values.
    public let sanitizedFormState: [String: String]
    public let params: [String: String]

    public init(
        nodeId: String,
        actionType: String,
        humanFriendlyMessage: String,
        interactionSource: InteractionSource,
        formName: String? = nil,
        rawFormState: [String: String] = [:],
        sensitiveKeys: Set<String> = [],
        params: [String: String] = [:]
    ) {
        self.nodeId = nodeId
        self.actionType = actionType
        self.humanFriendlyMessage = humanFriendlyMessage
        self.interactionSource = interactionSource
        self.formName = formName

        var cleanedState: [String: String] = [:]
        for (key, value) in rawFormState {
            if sensitiveKeys.contains(key) || SensitiveFieldPolicy.isSensitive(fieldName: key) {
                continue
            }
            cleanedState[key] = value
        }
        self.sanitizedFormState = cleanedState

        var cleanedParams: [String: String] = [:]
        for (key, value) in params {
            if sensitiveKeys.contains(key) || SensitiveFieldPolicy.isSensitive(fieldName: key) {
                cleanedParams[key] = SensitiveFieldPolicy.redactedPlaceholder
            } else {
                cleanedParams[key] = value
            }
        }
        self.params = cleanedParams
    }
}
