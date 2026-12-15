import OpenUISpatialCore
import XCTest

final class SecurityAndBoundsTests: XCTestCase {
    func testDualEntrypointMaxSourceBytesEnforced() {
        let tinyLimits = SpatialLimits(maxSourceBytes: 64, maxStatements: 10, maxNodes: 20, maxSeriesLength: 8)
        let oversized = "root = Stack([t])\nt = Text(\"" + String(repeating: "A", count: 500) + "\")"

        let batchResult = OpenUIStreamingParser.parse(oversized, limits: tinyLimits)
        XCTAssertTrue(batchResult.wasTruncatedByLimits)

        let streamer = OpenUIStreamingParser(limits: tinyLimits)
        _ = streamer.push(chunk: String(oversized.prefix(40)))
        _ = streamer.push(chunk: String(oversized.dropFirst(40)))
        let streamResult = streamer.finish()
        XCTAssertTrue(streamResult.wasTruncatedByLimits)
    }

    func testMaxSeriesLengthAndMaxNodesPreventSparseOOM() {
        let tightLimits = SpatialLimits(maxNodes: 10, maxSeriesLength: 4)
        let values = (0..<200).map(String.init).joined(separator: ", ")
        let labels = (0..<200).map { "\"B\($0)\"" }.joined(separator: ", ")
        let source = """
        root = Stack([chart])
        chart = BarChart3D([\(labels)], [\(values)])
        """
        let parsed = OpenUIStreamingParser.parse(source, limits: tightLimits)
        let scene = SpatialLayoutSolver(limits: tightLimits).solve(root: parsed.root, revision: 1)

        let bars = scene.nodes.filter { $0.componentType == "BarChart3D.Bar" }
        XCTAssertLessThanOrEqual(bars.count, tightLimits.maxSeriesLength)
        XCTAssertLessThanOrEqual(scene.nodes.count, tightLimits.maxNodes)
    }

    func testSafeDoubleToIntNeverTrapsOnNonFiniteOrOverflow() {
        XCTAssertEqual(SafeNumerics.safeInt(.nan, default: 7), 7)
        XCTAssertEqual(SafeNumerics.safeInt(.infinity, default: -1), -1)
        XCTAssertEqual(SafeNumerics.safeInt(-.infinity, default: -1), -1)
        XCTAssertEqual(SafeNumerics.safeInt(1e308, min: 0, max: 100), 100)
        XCTAssertEqual(SafeNumerics.safeInt(-1e308, min: 0, max: 100), 0)
        XCTAssertEqual(SafeNumerics.safeInt(42.9, min: 0, max: 100), 42)
    }

    func testSensitiveInputValuesNeverLeakIntoActionEvents() {
        let session = SpatialStreamingSession()
        let source = """
        $title = "Deploy"
        $password = ""
        root = Form("auth", [f1, f2, btn])
        f1 = Input("title", "Title", $title)
        f2 = Input("password", "Password", $password)
        btn = Button("Submit", @ToAssistant("Submit"))
        """
        _ = session.push(chunk: source)
        _ = session.finish()

        session.updateFieldValue(key: "$title", value: "Deploy VisionOS")
        session.updateFieldValue(key: "$password", value: "super-secret-123", isSensitive: true)
        session.updateFieldValue(key: "api_token", value: "tok_live_999")

        guard let btnNode = session.currentScene.nodes.first(where: { $0.componentType == "Button" }) else {
            XCTFail("Expected Button node")
            return
        }

        let event = session.makeActionEvent(for: btnNode, source: .gazePinch)
        XCTAssertEqual(event.sanitizedFormState["$title"], "Deploy VisionOS")
        XCTAssertNil(event.sanitizedFormState["$password"])
        XCTAssertNil(event.sanitizedFormState["api_token"])
        XCTAssertFalse(event.sanitizedFormState.values.contains("super-secret-123"))
        XCTAssertFalse(event.sanitizedFormState.values.contains("tok_live_999"))
    }

    func testColorValidatorStrictHexAndNamedTokens() {
        XCTAssertNotNil(ColorValidator.parse("#388EF9"))
        XCTAssertNotNil(ColorValidator.parse("#0F8"))
        XCTAssertNotNil(ColorValidator.parse("#388EF9CC"))
        XCTAssertNotNil(ColorValidator.parse("emerald"))
        XCTAssertNil(ColorValidator.parse("#GGGGGG"))
        XCTAssertNil(ColorValidator.parse("javascript:alert(1)"))
        XCTAssertNil(ColorValidator.parse(""))
    }
}
