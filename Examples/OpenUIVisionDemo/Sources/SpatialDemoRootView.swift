import OpenUIRealityKit
import OpenUISpatialCore
import RealityKit
import SwiftUI

@MainActor
struct SpatialDemoRootView: View {
    @State private var controller = OpenUISpatialController()
    @State private var selectedScenario: SpatialDemoScenario = SpatialDemoCatalog.multiAgentCockpit
    @State private var eventLog: [String] = []
    @State private var streamingTask: Task<Void, Never>?
    @State private var latestEvent: SpatialActionEvent?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let stage = OpenUISpatialView(controller: controller) { event in
            let summary = "[\(event.interactionSource.rawValue)] \(event.humanFriendlyMessage) (fields: \(event.sanitizedFormState.count))"
            eventLog.insert(summary, at: 0)
            if eventLog.count > 8 { eventLog.removeLast() }
            latestEvent = event
        }
        .task {
            #if os(macOS)
            if MacDemoCapture.shared.isEnabled || AutoDemo.isRequested {
                await runAutoDemo()
                return
            }
            #endif
            startStreaming(selectedScenario)
        }

        #if os(visionOS)
        stage
            .ornament(attachmentAnchor: .scene(.top), contentAlignment: .bottom) {
                demoControlBar
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassBackgroundEffect(in: .capsule)
            }
        #else
        stage
            .safeAreaInset(edge: .top) {
                demoControlBar
                    .padding(12)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 8)
            }
            .overlay(alignment: .bottomTrailing) {
                if let event = latestEvent {
                    MacEventLogCard(event: event)
                        .padding(16)
                }
            }
            .background(Color(red: 0.06, green: 0.07, blue: 0.10))
            .frame(minWidth: 1280, minHeight: 800)
        #endif
    }

    private var demoControlBar: some View {
        HStack(spacing: 12) {
            ForEach(SpatialDemoCatalog.all) { scenario in
                Button(scenario.title) {
                    selectedScenario = scenario
                    startStreaming(scenario)
                }
                .buttonStyle(.bordered)
                .tint(selectedScenario.id == scenario.id ? .blue : .secondary)
            }

            Button {
                startStreaming(selectedScenario)
            } label: {
                Label("Stream", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)

            if let latest = eventLog.first {
                Button {
                    openWindow(id: "event-inspector", value: latest)
                } label: {
                    Label("Log", systemImage: "list.bullet.rectangle")
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func startStreaming(_ scenario: SpatialDemoScenario, chunkDelayMs: Int = 25) {
        streamingTask?.cancel()
        controller.reset()
        latestEvent = nil
        let source = scenario.openUISource
        streamingTask = Task {
            let chunkSize = 14
            var idx = source.startIndex
            while idx < source.endIndex {
                if Task.isCancelled { return }
                let nextIdx = source.index(idx, offsetBy: chunkSize, limitedBy: source.endIndex) ?? source.endIndex
                controller.push(chunk: String(source[idx..<nextIdx]))
                idx = nextIdx
                try? await Task.sleep(for: .milliseconds(chunkDelayMs))
            }
            if !Task.isCancelled {
                controller.finish()
            }
        }
    }

    #if os(macOS)
    /// Scripted, unattended walkthrough of all three scenarios (macOS only, opt-in via
    /// `-auto-demo` or `-capture-dir`). Drives the same public controller APIs a user would.
    private func runAutoDemo() async {
        let capture = MacDemoCapture.shared
        try? await Task.sleep(for: .seconds(2))
        await capture.startRecording()
        let turntable = Task { @MainActor in
            var angle: Float = -0.35
            while !Task.isCancelled {
                angle += 0.004
                if angle > 0.35 { angle = -0.35 }
                controller.rootEntity.orientation = simd_quatf(angle: sin(angle * 4) * 0.35, axis: SIMD3<Float>(0, 1, 0))
                try? await Task.sleep(for: .milliseconds(33))
            }
        }

        // 1. Multi-agent cockpit
        await streamAndWait(SpatialDemoCatalog.multiAgentCockpit)
        try? await Task.sleep(for: .seconds(4))
        await capture.screenshot(named: "01-multi-agent-cockpit")
        activateFirst { $0.componentType.contains("AgentOrb") }
        try? await Task.sleep(for: .seconds(6))

        // 2. 3D financial comparison
        await streamAndWait(SpatialDemoCatalog.financialComparison3D)
        try? await Task.sleep(for: .seconds(4))
        await capture.screenshot(named: "02-financial-3d")
        activateFirst { $0.componentType.contains("Bar") }
        try? await Task.sleep(for: .seconds(6))

        // 3. Interactive spatial task form with secret redaction
        await streamAndWait(SpatialDemoCatalog.interactiveTaskForm)
        try? await Task.sleep(for: .seconds(2))
        for node in controller.scene.nodes {
            guard let att = node.attachment, att.kind == .textInput else { continue }
            let key = att.bindingStateKey ?? node.id
            let binding = controller.textBinding(for: key, isSensitive: att.isSensitive, defaultValue: att.subtitle ?? "")
            let text = att.isSensitive ? AutoDemo.demoSecret : "Ship visionOS Renderer v1"
            binding.wrappedValue = ""
            for ch in text {
                binding.wrappedValue.append(ch)
                try? await Task.sleep(for: .milliseconds(70))
            }
            try? await Task.sleep(for: .milliseconds(400))
        }
        try? await Task.sleep(for: .seconds(1))
        activateFirst { $0.attachment?.kind == .button }
        try? await Task.sleep(for: .seconds(2))
        await capture.screenshot(named: "03-task-form-redaction")
        try? await Task.sleep(for: .seconds(11))

        turntable.cancel()
        await capture.stopRecording()
        if capture.isEnabled {
            try? await Task.sleep(for: .seconds(1))
            NSApplication.shared.terminate(nil)
        }
    }

    private func streamAndWait(_ scenario: SpatialDemoScenario) async {
        selectedScenario = scenario
        startStreaming(scenario, chunkDelayMs: 70)
        await streamingTask?.value
    }

    private func activateFirst(where predicate: (SpatialNode) -> Bool) {
        guard let node = controller.scene.nodes.first(where: { $0.isInteractive && predicate($0) }) else { return }
        controller.activate(nodeId: node.id, source: node.attachment?.kind == .button ? .attachmentButton : .gazePinch) { event in
            let summary = "[\(event.interactionSource.rawValue)] \(event.humanFriendlyMessage) (fields: \(event.sanitizedFormState.count))"
            eventLog.insert(summary, at: 0)
            latestEvent = event
        }
    }
    #endif
}

#if os(macOS)
enum AutoDemo {
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains("-auto-demo") }
    /// Obviously fake value typed into the SecureField during the scripted demo.
    static let demoSecret = "demo-token-not-a-real-secret"
}

/// Shows the most recent host-side `SpatialActionEvent`, including its redacted form state.
private struct MacEventLogCard: View {
    let event: SpatialActionEvent

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("SpatialActionEvent → host", systemImage: "bolt.horizontal.circle")
                .font(.headline)
            Text("source: \(event.interactionSource.rawValue)   node: \(event.nodeId)")
                .font(.caption.monospaced())
            Text("message: \(event.humanFriendlyMessage)")
                .font(.caption.monospaced())
            ForEach(event.sanitizedFormState.keys.sorted(), id: \.self) { key in
                Text("form.\(key) = \(event.sanitizedFormState[key] ?? "")")
                    .font(.caption.monospaced())
            }
            if event.formName != nil {
                let leaked = String(describing: event).contains(AutoDemo.demoSecret)
                Label(
                    leaked ? "typed API token FOUND in event payload" : "typed API token in event payload: none (SecureField value stripped)",
                    systemImage: leaked ? "exclamationmark.triangle.fill" : "lock.shield.fill"
                )
                .font(.caption.monospaced().bold())
                .foregroundStyle(leaked ? .red : .green)
            }
        }
        .foregroundStyle(.white)
        .padding(14)
        .frame(maxWidth: 460, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
#endif
