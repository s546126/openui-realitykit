import Foundation

/// Computes minimal incremental `SpatialPatch` diffs between consecutive `SpatialSceneGraph` revisions
/// so RealityKit updates entities in place without full-scene rebuild flicker while LLM tokens stream.
public enum SpatialSceneDiff {
    public static func diff(from previous: SpatialSceneGraph, to next: SpatialSceneGraph) -> SpatialPatch {
        var prevById: [String: SpatialNode] = [:]
        prevById.reserveCapacity(previous.nodes.count)
        for node in previous.nodes {
            prevById[node.id] = node
        }

        var nextIds: Set<String> = []
        nextIds.reserveCapacity(next.nodes.count)
        var ops: [SpatialPatchOp] = []

        for node in next.nodes {
            nextIds.insert(node.id)
            if let existing = prevById[node.id] {
                if existing != node {
                    ops.append(.update(node))
                }
            } else {
                ops.append(.add(node))
            }
        }

        for node in previous.nodes.reversed() where !nextIds.contains(node.id) {
            ops.append(.remove(nodeId: node.id))
        }

        return SpatialPatch(
            fromRevision: previous.revision,
            toRevision: next.revision,
            operations: ops
        )
    }
}
