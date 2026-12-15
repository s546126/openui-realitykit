#if canImport(RealityKit)
import Foundation

/// Built-in streaming OpenUI Lang 1.0 spatial demos showcasing 3D RealityKit rendering on visionOS.
public struct SpatialDemoScenario: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let openUISource: String

    public init(id: String, title: String, subtitle: String, openUISource: String) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.openUISource = openUISource
    }
}

public enum SpatialDemoCatalog {
    public static let all: [SpatialDemoScenario] = [
        multiAgentCockpit,
        financialComparison3D,
        interactiveTaskForm,
    ]

    public static let multiAgentCockpit = SpatialDemoScenario(
        id: "multi-agent-cockpit",
        title: "Multi-Agent Spatial Cockpit",
        subtitle: "3D Agent Orbs + Ring Gauge + Live 3D Sparkline + Spatial Ornament",
        openUISource: """
        root = Stack([orbs, telemetry, ornament], "column")
        orbs = Stack([planner, coder, reviewer], "row")
        planner = AgentOrb3D("Planner", "active", "#388EF9")
        coder = AgentOrb3D("Builder", "thinking", "#F5AD2E")
        reviewer = AgentOrb3D("Verifier", "online", "#29C785")
        telemetry = Stack([kpiTokens, gpuGauge, latencyRibbon], "row")
        kpiTokens = StatTile3D("Tokens/s", 142, "tok/s", "#24C7E0")
        gpuGauge = Gauge3D("Metal Load", 78, 100, "#29C785")
        latencyRibbon = Sparkline3D([42, 38, 45, 31, 29, 34, 26], "#946BFA")
        ornament = OrnamentBar([ornRefresh, ornPause])
        ornRefresh = OrnamentItem("Refresh Fleet", "arrow.clockwise", "continue_conversation", "Refresh agent telemetry")
        ornPause = OrnamentItem("Focus Verifier", "eye", "continue_conversation", "Inspect Verifier logs")
        """
    )

    public static let financialComparison3D = SpatialDemoScenario(
        id: "financial-3d",
        title: "3D Financial Comparison",
        subtitle: "Extruded 3D Bar Columns + 3D Pie Wedges + Revenue Table",
        openUISource: """
        root = Stack([header, charts, summary], "column")
        header = Text("Q4 Spatial Revenue Breakdown", "heading")
        charts = Stack([barCard, pieCard], "row")
        barCard = Card("Quarterly ARR ($M)", [arrBars])
        arrBars = BarChart3D(["Q1", "Q2", "Q3", "Q4"], [12.4, 15.8, 19.2, 24.6])
        pieCard = Card("Mix by Segment", [segPie])
        segPie = PieChart3D(["Enterprise", "Mid-Market", "Self-Serve"], [54, 31, 15])
        summary = Stack([kpiArr, kpiNrr], "row")
        kpiArr = StatTile3D("Total ARR", 72, "M", "#29C785")
        kpiNrr = StatTile3D("Net Retention", 128, "%", "#388EF9")
        """
    )

    public static let interactiveTaskForm = SpatialDemoScenario(
        id: "spatial-task-form",
        title: "Interactive Spatial Task Form",
        subtitle: "Anchored SwiftUI Form + Gaze/Pinch Submit + Redacted Secret Field",
        openUISource: """
        $title = "Ship visionOS Renderer"
        $priority = "P0"
        $apiToken = ""
        root = Stack([taskForm], "column")
        taskForm = Form("dispatch_task", [heading, titleField, prioritySelect, tokenField, submitBtn])
        heading = Text("Create Spatial Agent Task", "heading")
        titleField = Input("task_title", "Task title", $title, { required: true })
        prioritySelect = Select("priority", [p0, p1, p2], $priority)
        p0 = SelectItem("P0", "P0 — Critical")
        p1 = SelectItem("P1", "P1 — High")
        p2 = SelectItem("P2", "P2 — Normal")
        tokenField = Input("api_token", "API Token (redacted from logs)", $apiToken)
        submitBtn = Button("Dispatch to Agent", @ToAssistant("Dispatch spatial task"), "primary")
        """
    )
}
#endif
