import Foundation

/// Compiles an evaluated OpenUI component tree into a layered 3D `SpatialSceneGraph`
/// with procedural 3D chart geometry and AABB anti-overlap layout solving.
public struct SpatialLayoutSolver: Sendable {
    public let limits: SpatialLimits

    public init(limits: SpatialLimits = .default) {
        self.limits = limits
    }

    public func solve(
        root: EvaluatedComponent?,
        revision: Int,
        state: [String: OpenUIValue] = [:]
    ) -> SpatialSceneGraph {
        guard let root else {
            return SpatialSceneGraph(revision: revision, nodes: [])
        }

        var nodes: [SpatialNode] = []
        var ornaments: [SpatialOrnamentItem] = []
        var truncated = false
        var counter = 0

        func nextId(prefix: String, stmtId: String?) -> String {
            counter += 1
            if let s = stmtId, !s.isEmpty {
                return "\(s)_\(prefix)_\(counter)"
            }
            return "\(prefix)_\(counter)"
        }

        func canAddNode() -> Bool {
            if nodes.count >= limits.maxNodes {
                truncated = true
                return false
            }
            return true
        }

        func solveComponent(
            _ comp: EvaluatedComponent,
            parentId: String?,
            origin: SpatialVec3,
            depth: Int,
            enclosingForm: String?
        ) -> SpatialBounds {
            guard depth <= limits.maxEvaluationDepth, canAddNode() else {
                return SpatialBounds(center: origin, size: .zero)
            }

            let baseId = comp.statementId ?? nextId(prefix: comp.type.lowercased(), stmtId: nil)

            switch comp.type {
            case "Stack":
                return solveStack(comp, id: baseId, parentId: parentId, origin: origin, depth: depth, enclosingForm: enclosingForm)
            case "Card":
                return solveCard(comp, id: baseId, parentId: parentId, origin: origin, depth: depth, enclosingForm: enclosingForm)
            case "Form":
                let formName = comp.props["name"]?.stringValue ?? "form"
                return solveCard(comp, id: baseId, parentId: parentId, origin: origin, depth: depth, enclosingForm: formName)
            case "BarChart3D", "BarChart":
                return solveBarChart3D(comp, id: baseId, parentId: parentId, origin: origin)
            case "PieChart3D", "PieChart":
                return solvePieChart3D(comp, id: baseId, parentId: parentId, origin: origin)
            case "LineChart3D", "Sparkline3D", "LineChart":
                return solveLineChart3D(comp, id: baseId, parentId: parentId, origin: origin)
            case "Gauge3D", "Gauge":
                return solveGauge3D(comp, id: baseId, parentId: parentId, origin: origin)
            case "StatTile3D", "Metric":
                return solveStatTile3D(comp, id: baseId, parentId: parentId, origin: origin)
            case "AgentOrb3D":
                return solveAgentOrb3D(comp, id: baseId, parentId: parentId, origin: origin)
            case "OrnamentBar":
                if let items = comp.props["items"]?.arrayValue {
                    for (idx, item) in items.prefix(8).enumerated() {
                        if let c = item.componentValue {
                            let label = c.props["label"]?.stringValue ?? "Action \(idx + 1)"
                            let icon = c.props["icon"]?.stringValue ?? "sparkles"
                            let actType = c.props["actionType"]?.stringValue ?? "continue_conversation"
                            let payload = c.props["payload"]?.stringValue ?? label
                            ornaments.append(SpatialOrnamentItem(
                                id: "\(baseId)_orn_\(idx)",
                                label: label,
                                systemImage: icon,
                                actionType: actType,
                                actionPayload: payload
                            ))
                        }
                    }
                }
                return SpatialBounds(center: origin, size: .zero)
            case "Button":
                return solveButton(comp, id: baseId, parentId: parentId, origin: origin, enclosingForm: enclosingForm)
            case "Input":
                return solveInput(comp, id: baseId, parentId: parentId, origin: origin, enclosingForm: enclosingForm)
            case "Select":
                return solveSelect(comp, id: baseId, parentId: parentId, origin: origin, enclosingForm: enclosingForm)
            case "Table":
                return solveTable(comp, id: baseId, parentId: parentId, origin: origin)
            case "Tag":
                return solveTag(comp, id: baseId, parentId: parentId, origin: origin)
            default:
                return solveText(comp, id: baseId, parentId: parentId, origin: origin)
            }
        }

        func solveStack(
            _ comp: EvaluatedComponent,
            id: String,
            parentId: String?,
            origin: SpatialVec3,
            depth: Int,
            enclosingForm: String?
        ) -> SpatialBounds {
            let direction = comp.props["direction"]?.stringValue ?? "column"
            let isRow = (direction == "row")
            let gap: Float = 0.045
            let children = (comp.props["children"]?.arrayValue ?? []).compactMap(\.componentValue)

            let groupPos = SpatialVec3(origin.x, origin.y, origin.z)
            let groupIndex = nodes.count
            nodes.append(SpatialNode(
                id: id,
                parentId: parentId,
                componentType: "Stack",
                depthLayer: depth == 0 ? .glassPanel : .floatingCard,
                position: groupPos,
                bounds: SpatialBounds(center: groupPos, size: SpatialVec3(0.1, 0.1, 0.02)),
                geometry: .group
            ))

            var childBoundsList: [SpatialBounds] = []
            var cursor: Float = 0

            for (idx, child) in children.enumerated() {
                guard canAddNode() else { break }
                let childOrigin = isRow
                    ? SpatialVec3(cursor, 0, 0)
                    : SpatialVec3(0, -cursor, 0)
                let b = solveComponent(child, parentId: id, origin: childOrigin, depth: depth + 1, enclosingForm: enclosingForm)
                childBoundsList.append(b)
                let advance = isRow ? max(b.size.x, 0.16) : max(b.size.y, 0.08)
                cursor += advance + gap

                if idx > 0 {
                    let prev = childBoundsList[idx - 1]
                    if b.intersects(prev) {
                        let shift: Float = isRow
                            ? (prev.max.x - b.min.x + gap)
                            : (b.max.y - prev.min.y + gap)
                        if shift > 0 {
                            cursor += shift
                        }
                    }
                }
            }

            let unionBounds = computeUnionBounds(childBoundsList, fallbackCenter: groupPos)
            if depth == 0 {
                let backdropSize = SpatialVec3(
                    max(unionBounds.size.x + 0.12, 0.68),
                    max(unionBounds.size.y + 0.12, 0.44),
                    0.012
                )
                let updatedRoot = SpatialNode(
                    id: id,
                    parentId: parentId,
                    componentType: "Stack",
                    depthLayer: .glassPanel,
                    position: groupPos,
                    bounds: SpatialBounds(center: unionBounds.center, size: backdropSize),
                    geometry: .roundedBox(width: backdropSize.x, height: backdropSize.y, depth: backdropSize.z, cornerRadius: 0.024),
                    material: SpatialMaterialSpec(baseColor: .glassPanel, roughness: 0.18, metallic: 0.05, opacity: 0.62)
                )
                nodes[groupIndex] = updatedRoot
                return updatedRoot.bounds
            } else {
                nodes[groupIndex].bounds = unionBounds
                return unionBounds
            }
        }

        func solveCard(
            _ comp: EvaluatedComponent,
            id: String,
            parentId: String?,
            origin: SpatialVec3,
            depth: Int,
            enclosingForm: String?
        ) -> SpatialBounds {
            let title = comp.props["title"]?.stringValue ?? comp.props["name"]?.stringValue ?? "Panel"
            let children = (comp.props["children"]?.arrayValue ?? []).compactMap(\.componentValue)
            let z = SpatialDepthLayer.floatingCard.defaultZOffsetMeters

            let cardIndex = nodes.count
            let cardPos = SpatialVec3(origin.x, origin.y, origin.z + z)
            nodes.append(SpatialNode(
                id: id,
                parentId: parentId,
                componentType: comp.type,
                depthLayer: .floatingCard,
                position: cardPos,
                bounds: SpatialBounds(center: cardPos, size: SpatialVec3(0.42, 0.28, 0.018)),
                geometry: .roundedBox(width: 0.42, height: 0.28, depth: 0.018, cornerRadius: 0.016),
                material: SpatialMaterialSpec(baseColor: .cardSurface, roughness: 0.22, metallic: 0.08, opacity: 0.88),
                attachment: SpatialAttachmentSpec(
                    attachmentId: "\(id)_header",
                    kind: .cardHeader,
                    title: title
                ),
                formName: enclosingForm
            ))

            var cursorY: Float = -0.075
            var maxW: Float = 0.40
            for child in children {
                guard canAddNode() else { break }
                let b = solveComponent(
                    child,
                    parentId: id,
                    origin: SpatialVec3(0, cursorY, 0.025),
                    depth: depth + 1,
                    enclosingForm: enclosingForm
                )
                maxW = max(maxW, b.size.x + 0.06)
                cursorY -= (max(b.size.y, 0.065) + 0.032)
            }

            let totalH = max(abs(cursorY) + 0.06, 0.22)
            let finalBounds = SpatialBounds(center: cardPos, size: SpatialVec3(maxW, totalH, 0.020))
            nodes[cardIndex] = SpatialNode(
                id: id,
                parentId: parentId,
                componentType: comp.type,
                depthLayer: .floatingCard,
                position: cardPos,
                bounds: finalBounds,
                geometry: .roundedBox(width: maxW, height: totalH, depth: 0.018, cornerRadius: 0.016),
                material: SpatialMaterialSpec(baseColor: .cardSurface, roughness: 0.22, metallic: 0.08, opacity: 0.88),
                attachment: SpatialAttachmentSpec(
                    attachmentId: "\(id)_header",
                    kind: .cardHeader,
                    title: title
                ),
                formName: enclosingForm
            )
            return finalBounds
        }

        func solveBarChart3D(_ comp: EvaluatedComponent, id: String, parentId: String?, origin: SpatialVec3) -> SpatialBounds {
            let labels = (comp.props["labels"]?.arrayValue ?? []).prefix(limits.maxSeriesLength).map { $0.toConcatString() }
            let rawValues = (comp.props["values"]?.arrayValue ?? comp.props["series"]?.arrayValue ?? [])
                .prefix(limits.maxSeriesLength)
                .map { SafeNumerics.safeFloat($0.toNumber(), default: 0, min: 0, max: 1_000_000) }
            let count = min(max(labels.count, rawValues.count), limits.maxSeriesLength)
            let maxVal = max(rawValues.max() ?? 1, 0.001)

            let barWidth: Float = 0.038
            let barGap: Float = 0.022
            let maxBarHeight: Float = 0.22
            let totalWidth = max(Float(max(count, 1)) * (barWidth + barGap) + 0.04, 0.24)
            let basePos = SpatialVec3(origin.x, origin.y, origin.z + SpatialDepthLayer.dataVolume.defaultZOffsetMeters)

            let baseBounds = SpatialBounds(center: basePos, size: SpatialVec3(totalWidth, maxBarHeight + 0.04, 0.09))
            nodes.append(SpatialNode(
                id: id,
                parentId: parentId,
                componentType: "BarChart3D",
                depthLayer: .dataVolume,
                position: basePos,
                bounds: baseBounds,
                geometry: .roundedBox(width: totalWidth, height: 0.012, depth: 0.08, cornerRadius: 0.004),
                material: SpatialMaterialSpec(baseColor: .glassPanel, roughness: 0.25, metallic: 0.15, opacity: 0.85)
            ))

            let startX = -totalWidth * 0.5 + 0.04
            for i in 0..<count {
                guard canAddNode() else { break }
                let val = i < rawValues.count ? rawValues[i] : 0
                let normalized = min(max(val / maxVal, 0.04), 1.0)
                let h = normalized * maxBarHeight
                let x = startX + Float(i) * (barWidth + barGap)
                let barPos = SpatialVec3(x, h * 0.5 + 0.008, 0)
                let color = SpatialRGBA.chartPalette[i % SpatialRGBA.chartPalette.count]
                let label = i < labels.count ? labels[i] : "#\(i + 1)"

                nodes.append(SpatialNode(
                    id: "\(id)_bar_\(i)",
                    parentId: id,
                    componentType: "BarChart3D.Bar",
                    depthLayer: .dataVolume,
                    position: barPos,
                    bounds: SpatialBounds(center: barPos, size: SpatialVec3(barWidth, h, 0.038)),
                    geometry: .roundedBox(width: barWidth, height: h, depth: 0.038, cornerRadius: 0.005),
                    material: SpatialMaterialSpec(baseColor: color, roughness: 0.24, metallic: 0.18, emissiveColor: color, emissiveIntensity: 0.12),
                    isInteractive: true,
                    actionId: "\(id)_bar_\(i)",
                    actionSummary: "Inspect \(label): \(OpenUIValue.formatNumber(Double(val)))"
                ))
            }
            return baseBounds
        }

        func solvePieChart3D(_ comp: EvaluatedComponent, id: String, parentId: String?, origin: SpatialVec3) -> SpatialBounds {
            let labels = (comp.props["labels"]?.arrayValue ?? []).prefix(limits.maxSeriesLength).map { $0.toConcatString() }
            let values = (comp.props["values"]?.arrayValue ?? [])
                .prefix(limits.maxSeriesLength)
                .map { SafeNumerics.safeFloat($0.toNumber(), default: 0, min: 0, max: 1_000_000) }
            let sum = max(values.reduce(0, +), 0.001)
            let radius: Float = 0.115
            let height: Float = 0.032
            let center = SpatialVec3(origin.x, origin.y, origin.z + SpatialDepthLayer.dataVolume.defaultZOffsetMeters)
            let bounds = SpatialBounds(center: center, size: SpatialVec3(radius * 2.2, radius * 2.2, height + 0.02))

            nodes.append(SpatialNode(
                id: id,
                parentId: parentId,
                componentType: "PieChart3D",
                depthLayer: .dataVolume,
                position: center,
                bounds: bounds,
                geometry: .group
            ))

            var angle: Float = 0
            let twoPi: Float = .pi * 2.0
            for (i, val) in values.enumerated() {
                guard canAddNode() else { break }
                let sweep = max((val / sum) * twoPi, 0.05)
                let endAngle = min(angle + sweep, twoPi)
                let color = SpatialRGBA.chartPalette[i % SpatialRGBA.chartPalette.count]
                let label = i < labels.count ? labels[i] : "Slice \(i + 1)"

                nodes.append(SpatialNode(
                    id: "\(id)_slice_\(i)",
                    parentId: id,
                    componentType: "PieChart3D.Slice",
                    depthLayer: .dataVolume,
                    position: .zero,
                    bounds: SpatialBounds(center: .zero, size: SpatialVec3(radius * 2, radius * 2, height)),
                    geometry: .pieWedge(radius: radius, height: height, startAngle: angle, endAngle: endAngle),
                    material: SpatialMaterialSpec(baseColor: color, roughness: 0.22, metallic: 0.15, emissiveColor: color, emissiveIntensity: 0.1),
                    isInteractive: true,
                    actionId: "\(id)_slice_\(i)",
                    actionSummary: "Inspect \(label): \(OpenUIValue.formatNumber(Double(val)))"
                ))
                angle = endAngle
            }
            return bounds
        }

        func solveLineChart3D(_ comp: EvaluatedComponent, id: String, parentId: String?, origin: SpatialVec3) -> SpatialBounds {
            let values = (comp.props["values"]?.arrayValue ?? [])
                .prefix(limits.maxSeriesLength)
                .map { SafeNumerics.safeFloat($0.toNumber(), default: 0, min: -1_000_000, max: 1_000_000) }
            let width: Float = 0.34
            let height: Float = 0.14
            let minV = values.min() ?? 0
            let maxV = values.max() ?? 1
            let span = max(maxV - minV, 0.001)

            var points: [SpatialVec3] = []
            if values.count >= 2 {
                for (i, v) in values.enumerated() {
                    let t = Float(i) / Float(values.count - 1)
                    let x = -width * 0.5 + t * width
                    let y = -height * 0.5 + ((v - minV) / span) * height
                    let z = sin(t * .pi) * 0.018
                    points.append(SpatialVec3(x, y, z))
                }
            } else {
                points = [SpatialVec3(-width * 0.5, 0, 0), SpatialVec3(width * 0.5, 0, 0)]
            }

            let pos = SpatialVec3(origin.x, origin.y, origin.z + SpatialDepthLayer.dataVolume.defaultZOffsetMeters)
            let color = comp.props["color"]?.stringValue.flatMap(ColorValidator.parse) ?? .cyan
            let bounds = SpatialBounds(center: pos, size: SpatialVec3(width, height, 0.04))

            nodes.append(SpatialNode(
                id: id,
                parentId: parentId,
                componentType: comp.type,
                depthLayer: .dataVolume,
                position: pos,
                bounds: bounds,
                geometry: .lineRibbon(points: points, thickness: 0.010, depth: 0.016),
                material: SpatialMaterialSpec(baseColor: color, roughness: 0.2, metallic: 0.25, emissiveColor: color, emissiveIntensity: 0.28)
            ))
            return bounds
        }

        func solveGauge3D(_ comp: EvaluatedComponent, id: String, parentId: String?, origin: SpatialVec3) -> SpatialBounds {
            let label = comp.props["label"]?.stringValue ?? "Gauge"
            let rawVal = SafeNumerics.safeFloat(comp.props["value"]?.toNumber() ?? 0, default: 0, min: 0, max: 1_000_000)
            let maxVal = max(SafeNumerics.safeFloat(comp.props["max"]?.toNumber() ?? 100, default: 100, min: 0.001, max: 1_000_000), 0.001)
            let fraction = min(max(rawVal / maxVal, 0.02), 1.0)
            let sweep = fraction * Float.pi * 2.0
            let color = comp.props["color"]?.stringValue.flatMap(ColorValidator.parse) ?? .emerald
            let pos = SpatialVec3(origin.x, origin.y, origin.z + SpatialDepthLayer.dataVolume.defaultZOffsetMeters)
            let bounds = SpatialBounds(center: pos, size: SpatialVec3(0.20, 0.20, 0.04))

            nodes.append(SpatialNode(
                id: id,
                parentId: parentId,
                componentType: "Gauge3D",
                depthLayer: .dataVolume,
                position: pos,
                bounds: bounds,
                geometry: .ringArc(innerRadius: 0.068, outerRadius: 0.095, depth: 0.022, startAngle: 0, endAngle: sweep),
                material: SpatialMaterialSpec(baseColor: color, roughness: 0.2, metallic: 0.2, emissiveColor: color, emissiveIntensity: 0.22),
                attachment: SpatialAttachmentSpec(
                    attachmentId: "\(id)_att",
                    kind: .statOverlay,
                    title: label,
                    subtitle: "\(Int((fraction * 100).rounded()))%",
                    accentColor: color
                ),
                isInteractive: true,
                actionId: id,
                actionSummary: "Inspect \(label)"
            ))
            return bounds
        }

        func solveStatTile3D(_ comp: EvaluatedComponent, id: String, parentId: String?, origin: SpatialVec3) -> SpatialBounds {
            let label = comp.props["label"]?.stringValue ?? "Metric"
            let valueNum = comp.props["value"]?.toNumber() ?? 0
            let formatted = comp.props["unit"]?.stringValue.map { "\(OpenUIValue.formatNumber(valueNum)) \($0)" }
                ?? OpenUIValue.formatNumber(valueNum)
            let color = comp.props["color"]?.stringValue.flatMap(ColorValidator.parse) ?? .accentBlue
            let pos = SpatialVec3(origin.x, origin.y, origin.z + SpatialDepthLayer.floatingCard.defaultZOffsetMeters)
            let bounds = SpatialBounds(center: pos, size: SpatialVec3(0.20, 0.11, 0.028))

            nodes.append(SpatialNode(
                id: id,
                parentId: parentId,
                componentType: "StatTile3D",
                depthLayer: .floatingCard,
                position: pos,
                bounds: bounds,
                geometry: .roundedBox(width: 0.20, height: 0.11, depth: 0.024, cornerRadius: 0.012),
                material: SpatialMaterialSpec(baseColor: .cardSurface, roughness: 0.22, metallic: 0.12, emissiveColor: color, emissiveIntensity: 0.10),
                attachment: SpatialAttachmentSpec(
                    attachmentId: "\(id)_att",
                    kind: .statOverlay,
                    title: label,
                    subtitle: formatted,
                    accentColor: color
                ),
                isInteractive: true,
                actionId: id,
                actionSummary: "\(label): \(formatted)"
            ))
            return bounds
        }

        func solveAgentOrb3D(_ comp: EvaluatedComponent, id: String, parentId: String?, origin: SpatialVec3) -> SpatialBounds {
            let name = comp.props["name"]?.stringValue ?? "Agent"
            let status = comp.props["status"]?.stringValue ?? "active"
            let color: SpatialRGBA = {
                if let custom = comp.props["color"]?.stringValue.flatMap(ColorValidator.parse) { return custom }
                switch status.lowercased() {
                case "running", "active", "online": return .emerald
                case "thinking", "busy", "warning": return .amber
                case "error", "blocked": return .coralRed
                default: return .accentBlue
                }
            }()
            let radius: Float = 0.055
            let pos = SpatialVec3(origin.x, origin.y, origin.z + SpatialDepthLayer.dataVolume.defaultZOffsetMeters)
            let bounds = SpatialBounds(center: pos, size: SpatialVec3(radius * 2.4, radius * 2.4, radius * 2.4))

            nodes.append(SpatialNode(
                id: id,
                parentId: parentId,
                componentType: "AgentOrb3D",
                depthLayer: .dataVolume,
                position: pos,
                bounds: bounds,
                geometry: .sphere(radius: radius),
                material: SpatialMaterialSpec(baseColor: color, roughness: 0.14, metallic: 0.35, emissiveColor: color, emissiveIntensity: 0.45),
                attachment: SpatialAttachmentSpec(
                    attachmentId: "\(id)_att",
                    kind: .badge,
                    title: name,
                    subtitle: status.uppercased(),
                    accentColor: color
                ),
                isInteractive: true,
                actionId: id,
                actionSummary: "Focus Agent \(name) (\(status))"
            ))
            return bounds
        }

        func solveButton(_ comp: EvaluatedComponent, id: String, parentId: String?, origin: SpatialVec3, enclosingForm: String?) -> SpatialBounds {
            let label = comp.props["label"]?.stringValue ?? "Action"
            let variant = comp.props["variant"]?.stringValue ?? "primary"
            let color: SpatialRGBA = (variant == "secondary") ? .slateNeutral : .accentBlue
            let pos = SpatialVec3(origin.x, origin.y, origin.z + SpatialDepthLayer.interactiveAttachment.defaultZOffsetMeters)
            let bounds = SpatialBounds(center: pos, size: SpatialVec3(0.20, 0.056, 0.016))

            nodes.append(SpatialNode(
                id: id,
                parentId: parentId,
                componentType: "Button",
                depthLayer: .interactiveAttachment,
                position: pos,
                bounds: bounds,
                geometry: .roundedBox(width: 0.20, height: 0.052, depth: 0.012, cornerRadius: 0.024),
                material: SpatialMaterialSpec(baseColor: color, roughness: 0.2, metallic: 0.1),
                attachment: SpatialAttachmentSpec(
                    attachmentId: "\(id)_att",
                    kind: .button,
                    title: label,
                    accentColor: color
                ),
                isInteractive: true,
                actionId: id,
                actionSummary: label,
                formName: enclosingForm
            ))
            return bounds
        }

        func solveInput(_ comp: EvaluatedComponent, id: String, parentId: String?, origin: SpatialVec3, enclosingForm: String?) -> SpatialBounds {
            let name = comp.props["name"]?.stringValue ?? id
            let placeholder = comp.props["placeholder"]?.stringValue ?? name
            let inputType = comp.props["type"]?.stringValue
            let bindingKey: String? = {
                if case .binding(let k) = comp.props["value"] { return k }
                return nil
            }()
            let isSensitive = SensitiveFieldPolicy.isSensitive(fieldName: name, inputType: inputType)
                || (bindingKey.map { SensitiveFieldPolicy.isSensitive(fieldName: $0, inputType: inputType) } ?? false)
            let currentVal: String = {
                if isSensitive { return "" }
                if let k = bindingKey, let v = state[k] { return v.toConcatString() }
                return comp.props["value"]?.stringValue ?? ""
            }()

            let pos = SpatialVec3(origin.x, origin.y, origin.z + SpatialDepthLayer.interactiveAttachment.defaultZOffsetMeters)
            let bounds = SpatialBounds(center: pos, size: SpatialVec3(0.32, 0.062, 0.014))

            nodes.append(SpatialNode(
                id: id,
                parentId: parentId,
                componentType: "Input",
                depthLayer: .interactiveAttachment,
                position: pos,
                bounds: bounds,
                geometry: .roundedBox(width: 0.32, height: 0.058, depth: 0.010, cornerRadius: 0.010),
                material: SpatialMaterialSpec(baseColor: .glassPanel, roughness: 0.25, metallic: 0.05, opacity: 0.8),
                attachment: SpatialAttachmentSpec(
                    attachmentId: "\(id)_att",
                    kind: .textInput,
                    title: placeholder,
                    subtitle: currentVal,
                    bindingStateKey: bindingKey ?? name,
                    isSensitive: isSensitive
                ),
                isInteractive: true,
                actionId: id,
                formName: enclosingForm
            ))
            return bounds
        }

        func solveSelect(_ comp: EvaluatedComponent, id: String, parentId: String?, origin: SpatialVec3, enclosingForm: String?) -> SpatialBounds {
            let name = comp.props["name"]?.stringValue ?? id
            let items = (comp.props["items"]?.arrayValue ?? []).compactMap { val -> String? in
                if let c = val.componentValue {
                    return c.props["label"]?.stringValue ?? c.props["value"]?.stringValue
                }
                return val.stringValue
            }
            let bindingKey: String? = {
                if case .binding(let k) = comp.props["value"] { return k }
                return nil
            }()
            let pos = SpatialVec3(origin.x, origin.y, origin.z + SpatialDepthLayer.interactiveAttachment.defaultZOffsetMeters)
            let bounds = SpatialBounds(center: pos, size: SpatialVec3(0.30, 0.062, 0.014))

            nodes.append(SpatialNode(
                id: id,
                parentId: parentId,
                componentType: "Select",
                depthLayer: .interactiveAttachment,
                position: pos,
                bounds: bounds,
                geometry: .roundedBox(width: 0.30, height: 0.058, depth: 0.010, cornerRadius: 0.010),
                material: SpatialMaterialSpec(baseColor: .glassPanel, roughness: 0.25, metallic: 0.05, opacity: 0.8),
                attachment: SpatialAttachmentSpec(
                    attachmentId: "\(id)_att",
                    kind: .select,
                    title: name,
                    bindingStateKey: bindingKey ?? name,
                    options: items
                ),
                isInteractive: true,
                actionId: id,
                formName: enclosingForm
            ))
            return bounds
        }

        func solveTable(_ comp: EvaluatedComponent, id: String, parentId: String?, origin: SpatialVec3) -> SpatialBounds {
            let cols = (comp.props["columns"]?.arrayValue ?? []).compactMap(\.componentValue)
            let headers = cols.map { $0.props["label"]?.stringValue ?? "" }
            let colData = cols.map { ($0.props["data"]?.arrayValue ?? []).prefix(limits.maxSeriesLength).map { $0.toConcatString() } }
            let rowCount = colData.map(\.count).max() ?? 0
            var rows: [[String]] = []
            for r in 0..<min(rowCount, limits.maxSeriesLength) {
                rows.append(colData.map { r < $0.count ? $0[r] : "" })
            }

            let h = min(max(Float(rows.count + 1) * 0.036 + 0.04, 0.14), 0.42)
            let w: Float = 0.46
            let pos = SpatialVec3(origin.x, origin.y, origin.z + SpatialDepthLayer.interactiveAttachment.defaultZOffsetMeters)
            let bounds = SpatialBounds(center: pos, size: SpatialVec3(w, h, 0.014))

            nodes.append(SpatialNode(
                id: id,
                parentId: parentId,
                componentType: "Table",
                depthLayer: .interactiveAttachment,
                position: pos,
                bounds: bounds,
                geometry: .roundedBox(width: w, height: h, depth: 0.010, cornerRadius: 0.012),
                material: SpatialMaterialSpec(baseColor: .cardSurface, roughness: 0.25, metallic: 0.05, opacity: 0.85),
                attachment: SpatialAttachmentSpec(
                    attachmentId: "\(id)_att",
                    kind: .table,
                    title: "Table",
                    tableHeaders: headers,
                    tableRows: rows
                )
            ))
            return bounds
        }

        func solveTag(_ comp: EvaluatedComponent, id: String, parentId: String?, origin: SpatialVec3) -> SpatialBounds {
            let text = comp.props["text"]?.stringValue ?? ""
            let color = comp.props["color"]?.stringValue.flatMap(ColorValidator.parse) ?? .slateNeutral
            let pos = SpatialVec3(origin.x, origin.y, origin.z + SpatialDepthLayer.interactiveAttachment.defaultZOffsetMeters)
            let bounds = SpatialBounds(center: pos, size: SpatialVec3(0.14, 0.042, 0.012))

            nodes.append(SpatialNode(
                id: id,
                parentId: parentId,
                componentType: "Tag",
                depthLayer: .interactiveAttachment,
                position: pos,
                bounds: bounds,
                geometry: .roundedBox(width: 0.14, height: 0.038, depth: 0.008, cornerRadius: 0.018),
                material: SpatialMaterialSpec(baseColor: color, roughness: 0.3, metallic: 0.05, opacity: 0.9),
                attachment: SpatialAttachmentSpec(attachmentId: "\(id)_att", kind: .badge, title: text, accentColor: color)
            ))
            return bounds
        }

        func solveText(_ comp: EvaluatedComponent, id: String, parentId: String?, origin: SpatialVec3) -> SpatialBounds {
            let text = comp.props["text"]?.stringValue ?? comp.type
            let variant = comp.props["variant"]?.stringValue
            let pos = SpatialVec3(origin.x, origin.y, origin.z + SpatialDepthLayer.interactiveAttachment.defaultZOffsetMeters)
            let bounds = SpatialBounds(center: pos, size: SpatialVec3(0.36, 0.055, 0.010))

            nodes.append(SpatialNode(
                id: id,
                parentId: parentId,
                componentType: comp.type,
                depthLayer: .interactiveAttachment,
                position: pos,
                bounds: bounds,
                geometry: .group,
                attachment: SpatialAttachmentSpec(
                    attachmentId: "\(id)_att",
                    kind: .text,
                    title: text,
                    subtitle: variant
                )
            ))
            return bounds
        }

        let total = solveComponent(root, parentId: nil, origin: .zero, depth: 0, enclosingForm: nil)
        return SpatialSceneGraph(
            revision: revision,
            nodes: nodes,
            ornaments: ornaments,
            totalBounds: total,
            truncatedByLimits: truncated
        )
    }

    private func computeUnionBounds(_ boundsList: [SpatialBounds], fallbackCenter: SpatialVec3) -> SpatialBounds {
        guard let first = boundsList.first else {
            return SpatialBounds(center: fallbackCenter, size: SpatialVec3(0.24, 0.16, 0.02))
        }
        var minX = first.min.x, minY = first.min.y, minZ = first.min.z
        var maxX = first.max.x, maxY = first.max.y, maxZ = first.max.z
        for b in boundsList.dropFirst() {
            minX = min(minX, b.min.x)
            minY = min(minY, b.min.y)
            minZ = min(minZ, b.min.z)
            maxX = max(maxX, b.max.x)
            maxY = max(maxY, b.max.y)
            maxZ = max(maxZ, b.max.z)
        }
        let center = SpatialVec3((minX + maxX) * 0.5, (minY + maxY) * 0.5, (minZ + maxZ) * 0.5)
        let size = SpatialVec3(maxX - minX, maxY - minY, maxZ - minZ)
        return SpatialBounds(center: center, size: size)
    }
}
