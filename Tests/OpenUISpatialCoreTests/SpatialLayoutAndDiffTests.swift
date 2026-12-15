import OpenUISpatialCore
import XCTest

final class SpatialLayoutAndDiffTests: XCTestCase {
    func test3DChartsGenerateDistinctProceduralGeometries() {
        let source = """
        root = Stack([bars, pie, line, gauge, tile, orb], "column")
        bars = BarChart3D(["Q1", "Q2", "Q3"], [10, 20, 30])
        pie = PieChart3D(["A", "B"], [60, 40])
        line = LineChart3D([1, 4, 2, 8], "#24C7E0")
        gauge = Gauge3D("Load", 75, 100, "#29C785")
        tile = StatTile3D("ARR", 72, "M", "#388EF9")
        orb = AgentOrb3D("Planner", "active", "#388EF9")
        """
        let parsed = OpenUIStreamingParser.parse(source)
        let solver = SpatialLayoutSolver()
        let scene = solver.solve(root: parsed.root, revision: 1)

        XCTAssertTrue(scene.nodes.contains { $0.componentType == "BarChart3D.Bar" })
        XCTAssertTrue(scene.nodes.contains {
            if case .pieWedge = $0.geometry { return true }
            return false
        })
        XCTAssertTrue(scene.nodes.contains {
            if case .lineRibbon = $0.geometry { return true }
            return false
        })
        XCTAssertTrue(scene.nodes.contains {
            if case .ringArc = $0.geometry { return true }
            return false
        })
        XCTAssertTrue(scene.nodes.contains {
            if case .sphere = $0.geometry { return true }
            return false
        })
    }

    func testZDepthLayerOrderingAndNonOverlappingRowSiblings() {
        let source = """
        root = Stack([c1, c2, c3], "row")
        c1 = StatTile3D("A", 10)
        c2 = StatTile3D("B", 20)
        c3 = StatTile3D("C", 30)
        """
        let parsed = OpenUIStreamingParser.parse(source)
        let scene = SpatialLayoutSolver().solve(root: parsed.root, revision: 1)

        let tiles = scene.nodes.filter { $0.componentType == "StatTile3D" }
        XCTAssertEqual(tiles.count, 3)
        XCTAssertFalse(tiles[0].bounds.intersects(tiles[1].bounds))
        XCTAssertFalse(tiles[1].bounds.intersects(tiles[2].bounds))

        XCTAssertLessThan(SpatialDepthLayer.glassPanel.defaultZOffsetMeters, SpatialDepthLayer.floatingCard.defaultZOffsetMeters)
        XCTAssertLessThan(SpatialDepthLayer.floatingCard.defaultZOffsetMeters, SpatialDepthLayer.dataVolume.defaultZOffsetMeters)
        XCTAssertLessThan(SpatialDepthLayer.dataVolume.defaultZOffsetMeters, SpatialDepthLayer.interactiveAttachment.defaultZOffsetMeters)
    }

    func testIncrementalDiffEmitsMinimalPatchDuringStreaming() {
        let session = SpatialStreamingSession()
        let p1 = session.push(chunk: "root = Stack([a, b])\na = StatTile3D(\"CPU\", 42)\n")
        XCTAssertFalse(p1.isEmpty)
        let countAfterFirst = session.currentScene.nodes.count

        let pNoop = session.push(chunk: "\n")
        XCTAssertTrue(pNoop.isEmpty, "Unchanged scene must emit zero RealityKit patch ops")

        let p2 = session.push(chunk: "b = StatTile3D(\"GPU\", 88)\n")
        let removedIds = p2.operations.compactMap { op -> String? in
            if case .remove(let id) = op { return id }
            return nil
        }
        XCTAssertFalse(removedIds.contains("a"), "Existing entity `a` must stay mounted in place without flicker")
        XCTAssertGreaterThan(session.currentScene.nodes.count, countAfterFirst)
    }
}
