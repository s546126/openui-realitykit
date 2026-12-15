#if canImport(RealityKit)
import Foundation
import Observation
import OpenUISpatialCore
import RealityKit
import SwiftUI

/// Observable MainActor controller driving `OpenUISpatialView` with streaming OpenUI Lang chunks.
@Observable
@MainActor
public final class OpenUISpatialController {
    public private(set) var scene: SpatialSceneGraph = .empty
    public private(set) var latestPatch: SpatialPatch = SpatialPatch(fromRevision: 0, toRevision: 0, operations: [])
    public private(set) var lastErrors: [OpenUIError] = []
    public private(set) var isStreaming: Bool = false

    private let session: SpatialStreamingSession
    private let coordinator = SpatialEntityCoordinator()
    private var fieldTextStore: [String: String] = [:]

    public init(library: LibrarySchema = SpatialLibrary.defaultSchema, limits: SpatialLimits = .default) {
        self.session = SpatialStreamingSession(library: library, limits: limits)
    }

    public var rootEntity: Entity { coordinator.rootEntity }

    public func reset() {
        session.reset()
        fieldTextStore = [:]
        let removalPatch = SpatialSceneDiff.diff(from: scene, to: .empty)
        coordinator.apply(patch: removalPatch)
        scene = .empty
        latestPatch = removalPatch
        lastErrors = []
        isStreaming = false
    }

    public func push(chunk: String) {
        isStreaming = true
        let patch = session.push(chunk: chunk)
        apply(patch: patch)
    }

    public func finish() {
        let patch = session.finish()
        isStreaming = false
        apply(patch: patch)
    }

    public func load(source: String) {
        reset()
        push(chunk: source)
        finish()
    }

    public func textBinding(for key: String, isSensitive: Bool, defaultValue: String) -> Binding<String> {
        Binding<String>(
            get: { [weak self] in
                self?.fieldTextStore[key] ?? defaultValue
            },
            set: { [weak self] newValue in
                guard let self else { return }
                self.fieldTextStore[key] = newValue
                self.session.updateFieldValue(key: key, value: newValue, isSensitive: isSensitive)
            }
        )
    }

    #if os(visionOS)
    internal func syncAttachments(_ attachments: RealityViewAttachments) {
        coordinator.syncAttachments(attachments)
    }
    #endif

    /// Programmatically activates an interactive node (e.g. for automation, accessibility, or
    /// scripted demos). Produces the same PII-redacted `SpatialActionEvent` as a pinch or click.
    @discardableResult
    public func activate(
        nodeId: String,
        source: SpatialActionEvent.InteractionSource = .attachmentButton,
        onAction: ((SpatialActionEvent) -> Void)? = nil
    ) -> SpatialActionEvent? {
        guard let node = scene.nodes.first(where: { $0.id == nodeId }), node.isInteractive else { return nil }
        let event = session.makeActionEvent(for: node, source: source)
        onAction?(event)
        return event
    }

    internal func handleEntityTap(_ entity: Entity, onAction: ((SpatialActionEvent) -> Void)?) {
        guard let node = coordinator.resolveInteractiveNode(for: entity) else { return }
        let event = session.makeActionEvent(for: node, source: .gazePinch)
        onAction?(event)
    }

    internal func handleAttachmentButton(for node: SpatialNode, onAction: ((SpatialActionEvent) -> Void)?) {
        let event = session.makeActionEvent(for: node, source: .attachmentButton)
        onAction?(event)
    }

    internal func handleOrnamentTap(_ item: SpatialOrnamentItem, onAction: ((SpatialActionEvent) -> Void)?) {
        let event = SpatialActionEvent(
            nodeId: item.id,
            actionType: item.actionType,
            humanFriendlyMessage: item.actionPayload,
            interactionSource: .ornament,
            params: ["label": item.label]
        )
        onAction?(event)
    }

    private func apply(patch: SpatialPatch) {
        latestPatch = patch
        scene = session.currentScene
        lastErrors = session.lastParseResult?.errors ?? []
        coordinator.apply(patch: patch)
    }
}

/// Native visionOS & macOS RealityKit 3D renderer view for streaming OpenUI Lang 1.0 programs.
public struct OpenUISpatialView: View {
    @Bindable private var controller: OpenUISpatialController
    private let onAction: ((SpatialActionEvent) -> Void)?
    #if !os(visionOS)
    @State private var macStage = Entity()
    #endif

    public init(
        controller: OpenUISpatialController,
        onAction: ((SpatialActionEvent) -> Void)? = nil
    ) {
        self.controller = controller
        self.onAction = onAction
    }

    private var attachmentNodes: [SpatialNode] {
        controller.scene.nodes.filter { $0.attachment != nil }
    }

    public var body: some View {
        #if os(visionOS)
        RealityView { content, attachments in
            content.add(controller.rootEntity)
            controller.syncAttachments(attachments)
        } update: { _, attachments in
            controller.syncAttachments(attachments)
        } attachments: {
            ForEach(attachmentNodes, id: \.id) { node in
                if let att = node.attachment {
                    Attachment(id: att.attachmentId) {
                        SpatialAttachmentSurface(
                            node: node,
                            spec: att,
                            controller: controller,
                            onAction: onAction
                        )
                    }
                }
            }
        }
        .gesture(entityTapGesture)
        .ornament(
            visibility: controller.scene.ornaments.isEmpty ? .hidden : .visible,
            attachmentAnchor: .scene(.bottom),
            contentAlignment: .top
        ) {
            SpatialOrnamentStrip(items: controller.scene.ornaments) { item in
                controller.handleOrnamentTap(item, onAction: onAction)
            }
        }
        #else
        // macOS: `RealityViewAttachments` / `ViewAttachmentComponent` are visionOS-only in the
        // macOS 27.3 SDK, so 3D geometry renders natively in RealityKit (orbit camera) while the
        // SwiftUI attachment surfaces are hosted in a 2D side panel next to the 3D viewport.
        HStack(spacing: 0) {
            RealityView { content in
                content.camera = .virtual
                macStage.addChild(controller.rootEntity)
                content.add(macStage)
            }
            .realityViewCameraControls(.orbit)
            .gesture(entityTapGesture)
            .task { await autoFrameLoop() }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !attachmentNodes.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(attachmentNodes, id: \.id) { node in
                            if let att = node.attachment {
                                SpatialAttachmentSurface(
                                    node: node,
                                    spec: att,
                                    controller: controller,
                                    onAction: onAction
                                )
                            }
                        }
                    }
                    .padding(12)
                }
                .frame(width: 320)
                .background(Color.black.opacity(0.55))
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !controller.scene.ornaments.isEmpty {
                SpatialOrnamentStrip(items: controller.scene.ornaments) { item in
                    controller.handleOrnamentTap(item, onAction: onAction)
                }
                .padding(.bottom, 12)
            }
        }
        #endif
    }

    #if !os(visionOS)
    /// Keeps the streamed scene centred and sized in the macOS viewport while it grows,
    /// by easing a parent "stage" entity toward the root's current visual bounds.
    private func autoFrameLoop() async {
        while !Task.isCancelled {
            let bounds = controller.rootEntity.visualBounds(relativeTo: macStage)
            if !bounds.isEmpty {
                let extent = max(bounds.extents.x, bounds.extents.y * 1.25, 0.05)
                let targetScale = Self.macFramingExtent / extent
                let targetPosition = -bounds.center * targetScale
                let t: Float = 0.12
                macStage.scale += (SIMD3<Float>(repeating: targetScale) - macStage.scale) * t
                macStage.position += (targetPosition - macStage.position) * t
            }
            try? await Task.sleep(for: .milliseconds(33))
        }
    }

    private static let macFramingExtent: Float = 1.9
    #endif

    private var entityTapGesture: some Gesture {
        SpatialTapGesture()
            .targetedToAnyEntity()
            .onEnded { value in
                controller.handleEntityTap(value.entity, onAction: onAction)
            }
    }
}

private struct SpatialAttachmentSurface: View {
    let node: SpatialNode
    let spec: SpatialAttachmentSpec
    let controller: OpenUISpatialController
    let onAction: ((SpatialActionEvent) -> Void)?

    var body: some View {
        switch spec.kind {
        case .cardHeader:
            Text(spec.title)
                .font(.headline)
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)

        case .text:
            Text(spec.title)
                .font(spec.subtitle == "heading" ? .title3.bold() : .body)
                .foregroundStyle(.white)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: 320, alignment: .leading)
                .padding(8)

        case .badge:
            VStack(spacing: 2) {
                Text(spec.title)
                    .font(.caption.bold())
                    .foregroundStyle(.white)
                if let sub = spec.subtitle, !sub.isEmpty {
                    Text(sub)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: Capsule())

        case .statOverlay:
            VStack(spacing: 4) {
                Text(spec.title)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
                if let sub = spec.subtitle {
                    Text(sub)
                        .font(.title2.bold().monospacedDigit())
                        .foregroundStyle(.white)
                }
            }
            .padding(10)

        case .button:
            let button = Button {
                controller.handleAttachmentButton(for: node, onAction: onAction)
            } label: {
                Text(spec.title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            #if os(visionOS)
            button.hoverEffect()
            #else
            button
            #endif

        case .textInput:
            let key = spec.bindingStateKey ?? node.id
            let binding = controller.textBinding(for: key, isSensitive: spec.isSensitive, defaultValue: spec.subtitle ?? "")
            Group {
                if spec.isSensitive {
                    SecureField(spec.title, text: binding)
                } else {
                    TextField(spec.title, text: binding)
                }
            }
            .textFieldStyle(.roundedBorder)
            .frame(width: 240)
            .padding(6)

        case .select:
            let key = spec.bindingStateKey ?? node.id
            let first = spec.options.first ?? ""
            let binding = controller.textBinding(for: key, isSensitive: false, defaultValue: first)
            Picker(spec.title, selection: binding) {
                ForEach(spec.options, id: \.self) { opt in
                    Text(opt).tag(opt)
                }
            }
            .pickerStyle(.menu)
            .frame(width: 220)
            .padding(6)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))

        case .table:
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    ForEach(spec.tableHeaders.indices, id: \.self) { idx in
                        Text(spec.tableHeaders[idx])
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .frame(minWidth: 72, alignment: .leading)
                    }
                }
                Divider()
                ForEach(spec.tableRows.indices, id: \.self) { r in
                    HStack(spacing: 12) {
                        ForEach(spec.tableRows[r].indices, id: \.self) { c in
                            Text(spec.tableRows[r][c])
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.white.opacity(0.9))
                                .frame(minWidth: 72, alignment: .leading)
                        }
                    }
                }
            }
            .padding(12)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

private struct SpatialOrnamentStrip: View {
    let items: [SpatialOrnamentItem]
    let onTap: (SpatialOrnamentItem) -> Void

    var body: some View {
        let strip = HStack(spacing: 12) {
            ForEach(items, id: \.id) { item in
                let btn = Button {
                    onTap(item)
                } label: {
                    Label(item.label, systemImage: item.systemImage)
                        .font(.callout.weight(.medium))
                }
                .buttonStyle(.bordered)
                #if os(visionOS)
                btn.hoverEffect()
                #else
                btn
                #endif
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)

        #if os(visionOS)
        strip.glassBackgroundEffect(in: .capsule)
        #else
        strip.background(.ultraThinMaterial, in: Capsule())
        #endif
    }
}
#endif
