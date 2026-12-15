#if canImport(RealityKit)
import Foundation
import OpenUISpatialCore
import RealityKit
import SwiftUI

/// Applies incremental `SpatialPatch` diffs to a live RealityKit `Entity` hierarchy
/// without full-scene teardown or streaming flicker.
@MainActor
public final class SpatialEntityCoordinator {
    public let rootEntity: Entity
    private var entitiesById: [String: Entity] = [:]
    private var nodesById: [String: SpatialNode] = [:]
    private var lastAppliedRevision: Int = 0

    public init() {
        let root = Entity()
        root.name = "openui_spatial_root"
        self.rootEntity = root
    }

    public func apply(patch: SpatialPatch) {
        guard patch.toRevision != lastAppliedRevision || !patch.operations.isEmpty else { return }
        lastAppliedRevision = patch.toRevision

        for op in patch.operations {
            switch op {
            case .add(let node):
                let entity = buildEntity(for: node)
                let parent = node.parentId.flatMap { entitiesById[$0] } ?? rootEntity
                parent.addChild(entity)

                entity.scale = SIMD3<Float>(repeating: 0.05)
                let targetTransform = Transform(
                    scale: SIMD3<Float>(node.scale.x, node.scale.y, node.scale.z),
                    rotation: simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)),
                    translation: SIMD3<Float>(node.position.x, node.position.y, node.position.z)
                )
                entity.move(to: targetTransform, relativeTo: parent, duration: 0.22, timingFunction: .easeInOut)

                entitiesById[node.id] = entity
                nodesById[node.id] = node

            case .update(let node):
                guard let existing = entitiesById[node.id], let previous = nodesById[node.id] else {
                    let entity = buildEntity(for: node)
                    let parent = node.parentId.flatMap { entitiesById[$0] } ?? rootEntity
                    parent.addChild(entity)
                    entitiesById[node.id] = entity
                    nodesById[node.id] = node
                    continue
                }

                if previous.parentId != node.parentId {
                    let newParent = node.parentId.flatMap { entitiesById[$0] } ?? rootEntity
                    newParent.addChild(existing)
                }

                if previous.geometry != node.geometry || previous.material != node.material {
                    if let modelEntity = existing as? ModelEntity,
                       let mesh = ProceduralMeshBuilder.makeMesh(for: node.geometry) {
                        let mat = node.material.map(SpatialMaterialFactory.makeMaterial) ?? PhysicallyBasedMaterial()
                        modelEntity.model = ModelComponent(mesh: mesh, materials: [mat])
                    }
                }

                if previous.position != node.position || previous.scale != node.scale {
                    let targetTransform = Transform(
                        scale: SIMD3<Float>(node.scale.x, node.scale.y, node.scale.z),
                        rotation: existing.orientation,
                        translation: SIMD3<Float>(node.position.x, node.position.y, node.position.z)
                    )
                    existing.move(to: targetTransform, relativeTo: existing.parent, duration: 0.18, timingFunction: .easeInOut)
                }

                nodesById[node.id] = node

            case .remove(let nodeId):
                if let entity = entitiesById.removeValue(forKey: nodeId) {
                    entity.removeFromParent()
                }
                nodesById.removeValue(forKey: nodeId)
            }
        }
    }

    #if os(visionOS)
    public func syncAttachments(_ attachments: RealityViewAttachments) {
        for (nodeId, node) in nodesById {
            guard let attSpec = node.attachment,
                  let parentEntity = entitiesById[nodeId],
                  let attEntity = attachments.entity(for: attSpec.attachmentId) else {
                continue
            }
            if attEntity.parent !== parentEntity {
                parentEntity.addChild(attEntity)
            }
            let frontZ: Float = {
                switch attSpec.kind {
                case .cardHeader:
                    return node.bounds.size.z * 0.5 + 0.012
                default:
                    return max(node.bounds.size.z * 0.5 + 0.014, 0.016)
                }
            }()
            let yOffset: Float = (attSpec.kind == .cardHeader) ? (node.bounds.size.y * 0.5 - 0.032) : 0
            attEntity.position = SIMD3<Float>(0, yOffset, frontZ)
        }
    }
    #endif

    public func resolveInteractiveNode(for entity: Entity) -> SpatialNode? {
        var current: Entity? = entity
        while let e = current {
            if let node = nodesById[e.name], node.isInteractive {
                return node
            }
            current = e.parent
        }
        return nil
    }

    private func buildEntity(for node: SpatialNode) -> Entity {
        let entity: Entity
        if let mesh = ProceduralMeshBuilder.makeMesh(for: node.geometry) {
            let mat = node.material.map(SpatialMaterialFactory.makeMaterial) ?? PhysicallyBasedMaterial()
            entity = ModelEntity(mesh: mesh, materials: [mat])
        } else {
            entity = Entity()
        }

        entity.name = node.id
        entity.position = SIMD3<Float>(node.position.x, node.position.y, node.position.z)

        if node.isInteractive {
            let size = SIMD3<Float>(
                max(node.bounds.size.x, 0.04),
                max(node.bounds.size.y, 0.04),
                max(node.bounds.size.z, 0.02)
            )
            entity.components.set(CollisionComponent(shapes: [.generateBox(size: size)]))
            entity.components.set(InputTargetComponent())
            #if os(visionOS)
            entity.components.set(HoverEffectComponent())
            #endif
        }

        return entity
    }
}
#endif
