import OpenUISpatialCore
import XCTest

final class SpecConformanceTests: XCTestCase {
    private let fixtureLib = SpatialLibrary.specFixtureSchema

    func testFenceExtractionMultipleJoinedAndComments() {
        let input = """
        Here is your UI:
        ```openui
        // comment outside string
        root = Stack([t1, t2])
        ```
        ```openui-js
        console.log("ignored script")
        ```
        ```openui
        # hash comment
        t1 = Text("Hello // not a comment # still text")
        t2 = Text("Line1\\nLine2\\t\\u0041")
        ```
        """
        let res = OpenUIStreamingParser.parse(input, library: fixtureLib)
        XCTAssertEqual(res.root?.type, "Stack")
        let children = res.root?.props["children"]?.arrayValue ?? []
        XCTAssertEqual(children.count, 2)
        XCTAssertEqual(children[0].componentValue?.props["text"]?.stringValue, "Hello // not a comment # still text")
        XCTAssertEqual(children[1].componentValue?.props["text"]?.stringValue, "Line1\nLine2\tA")
    }

    func testOperatorPrecedenceAndMemberPluck() {
        let input = """
        data = [{ name: "Alpha", score: 10 }, { name: "Beta", score: 25 }]
        total = @Sum(data.score) + 2 * 3
        root = Stack([m1, m2])
        m1 = Metric("Total", total)
        m2 = Text(data[1].name)
        """
        let res = OpenUIStreamingParser.parse(input, library: fixtureLib)
        let children = res.root?.props["children"]?.arrayValue ?? []
        XCTAssertEqual(children.count, 2)
        XCTAssertEqual(children[0].componentValue?.props["value"]?.numberValue, 41)
        XCTAssertEqual(children[1].componentValue?.props["text"]?.stringValue, "Beta")
    }

    func testFallbackRootComponentProducesWarning() {
        let input = """
        title = Text("Orders")
        page = Stack([title])
        """
        let res = OpenUIStreamingParser.parse(input, library: fixtureLib)
        XCTAssertEqual(res.root?.type, "Stack")
        XCTAssertTrue(res.errors.contains { $0.code == "no-root" && $0.severity == .warning })
    }

    func testStateDeclarationNeverCountsAsFallbackEntry() {
        let input = """
        $tab = Stack([])
        """
        let res = OpenUIStreamingParser.parse(input, library: fixtureLib)
        XCTAssertNil(res.root)
        XCTAssertTrue(res.errors.contains { $0.code == "no-root" && $0.severity == .error })
    }

    func testWorkedStreamingExampleMatchesBatchParse() {
        let chunks = [
            "root = Stack([header, kpis])\nheader = Te",
            "xt(\"Tickets\", \"heading\")\nkpis = Stack([open",
            ", closed])\nopen = Metric(\"Open\", @Count(@Filter(tickets.rows, \"status\", \"==\", \"open\")))\n",
            "closed = Metric(\"Closed\", 8)\ntickets = Query(\"listTickets\", {}, { rows: [{ status: \"open\" }, { status: \"closed\" }] })\n",
        ]

        let streamer = OpenUIStreamingParser(library: fixtureLib)
        for chunk in chunks {
            let partial = streamer.push(chunk: chunk)
            XCTAssertNotNil(partial.root, "Every streamed frame must yield a valid tree")
        }
        let streamedFinal = streamer.finish()
        let batchFinal = OpenUIStreamingParser.parse(chunks.joined(), library: fixtureLib)

        XCTAssertEqual(streamedFinal.root, batchFinal.root)
        XCTAssertEqual(streamedFinal.errors, batchFinal.errors)
        XCTAssertEqual(streamedFinal.unresolved, batchFinal.unresolved)
        XCTAssertEqual(streamedFinal.orphans, batchFinal.orphans)
    }

    func testMultilineTernaryAcrossChunksAndTruncatedStringEscape() {
        let chunks = [
            "$flag = true\nroot = $flag\n",
            "  ? Text(\"Hi \\\"",
            "World\")\n  : Text(\"No\")\n",
        ]
        let streamer = OpenUIStreamingParser(library: fixtureLib)
        for c in chunks {
            _ = streamer.push(chunk: c)
        }
        let final = streamer.finish()
        let batch = OpenUIStreamingParser.parse(chunks.joined(), library: fixtureLib)
        XCTAssertEqual(final.root, batch.root)
        XCTAssertEqual(final.root?.props["text"]?.stringValue, "Hi \"World")
    }

    func testReferenceCycleAndDuplicateLaterWins() {
        let input = """
        a = b
        b = a
        title = Text("Old")
        title = Text("New")
        root = Stack([title, a])
        """
        let res = OpenUIStreamingParser.parse(input, library: fixtureLib)
        let children = res.root?.props["children"]?.arrayValue ?? []
        XCTAssertEqual(children.count, 1)
        XCTAssertEqual(children[0].componentValue?.props["text"]?.stringValue, "New")
        XCTAssertTrue(res.unresolved.contains("a") || res.unresolved.contains("b"))
    }

    func testBuiltinsSortFilterEachAndCustomUpper() {
        let input = """
        items = [{ n: "b", v: 2 }, { n: "a", v: 10 }, { n: "c", v: 5 }]
        sorted = @Sort(items, "v", "desc")
        top = @First(sorted)
        root = Stack([t1, m1])
        t1 = Text(@Upper(top.n))
        m1 = Metric("Avg", @Round(@Avg(items.v), 1))
        """
        let res = OpenUIStreamingParser.parse(input, library: fixtureLib)
        let children = res.root?.props["children"]?.arrayValue ?? []
        XCTAssertEqual(children[0].componentValue?.props["text"]?.stringValue, "A")
        XCTAssertEqual(children[1].componentValue?.props["value"]?.numberValue, 5.7)
    }

    func testSingleAndMultipleActions() {
        let input = """
        $saved = false
        root = Stack([b1, b2])
        b1 = Button("One", @ToAssistant("Hi", { id: 42 }))
        b2 = Button("Many", Action([@Set($saved, true), @ToAssistant("Saved")]))
        """
        let res = OpenUIStreamingParser.parse(input, library: fixtureLib)
        let children = res.root?.props["children"]?.arrayValue ?? []
        XCTAssertEqual(children[0].componentValue?.props["action"]?.actionValue?.actions.count, 1)
        XCTAssertEqual(children[1].componentValue?.props["action"]?.actionValue?.actions.count, 2)
    }

    func testIncrementalEditMergeAndReachabilityGC() {
        let base = """
        root = Stack([a, b])
        a = Text("Keep")
        b = Text("DropMe")
        """
        let patch = """
        root = Stack([a])
        """
        let merged = OpenUIStreamingParser.mergePatch(base: base, patch: patch)
        XCTAssertTrue(merged.contains("a = Text(\"Keep\")"))
        XCTAssertFalse(merged.contains("DropMe"))
    }

    func testErrorRecoveryDropsOnlyInvalidComponent() {
        let input = """
        root = Stack([good, badUnknown, badMissing])
        good = Text("Still Renders")
        badUnknown = NonExistentWidget("x")
        badMissing = Metric("NoValue")
        """
        let res = OpenUIStreamingParser.parse(input, library: fixtureLib)
        let children = res.root?.props["children"]?.arrayValue ?? []
        XCTAssertEqual(children.count, 1)
        XCTAssertEqual(children[0].componentValue?.props["text"]?.stringValue, "Still Renders")
        XCTAssertTrue(res.errors.contains { $0.code == "unknown-component" })
        XCTAssertTrue(res.errors.contains { $0.code == "missing-required" })
    }

    func testFieldValidationRules() {
        XCTAssertTrue(OpenUIEvaluator.validateFieldValue(.string("user@example.com"), rules: ["required": .bool(true), "email": .bool(true)]))
        XCTAssertFalse(OpenUIEvaluator.validateFieldValue(.string("not-an-email"), rules: ["email": .bool(true)]))
        XCTAssertTrue(OpenUIEvaluator.validateFieldValue(.string(""), rules: ["email": .bool(true)]))
        XCTAssertTrue(OpenUIEvaluator.validateFieldValue(.string("12abc"), rules: ["numeric": .bool(true)]))
        XCTAssertTrue(OpenUIEvaluator.validateFieldValue(.string("https://example.org/path"), rules: ["url": .bool(true)]))
    }
    func testDroppedReferencedComponentRemovedButNullDataValueKept() {
        let input = """
        empty = null
        data = [empty, 1, 2]
        root = Stack([t1, ghost])
        ghost = NonExistentWidget("x")
        t1 = Metric("Len", @Count(data))
        """
        let res = OpenUIStreamingParser.parse(input, library: fixtureLib)
        let children = res.root?.props["children"]?.arrayValue ?? []
        XCTAssertEqual(children.count, 1)
        XCTAssertEqual(children[0].componentValue?.props["value"]?.numberValue, 3)
    }
}
