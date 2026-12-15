#if canImport(RealityKit)
import Foundation
import OpenUISpatialCore
import RealityKit

/// Generates native RealityKit `MeshResource` geometry for 3D UI primitives and extruded 3D data visualizations.
/// Zero unsafe pointer code; uses `MeshDescriptor` with `SIMD3<Float>` and `[UInt32]` triangle buffers.
@MainActor
public enum ProceduralMeshBuilder {
    public static func makeMesh(for geometry: SpatialGeometry) -> MeshResource? {
        switch geometry {
        case .group:
            return nil

        case .roundedBox(let width, let height, let depth, let cornerRadius):
            let w = max(width, 0.002)
            let h = max(height, 0.002)
            let d = max(depth, 0.002)
            let maxCorner = min(w, min(h, d)) * 0.45
            let cr = min(max(cornerRadius, 0), maxCorner)
            return MeshResource.generateBox(width: w, height: h, depth: d, cornerRadius: cr)

        case .sphere(let radius):
            return MeshResource.generateSphere(radius: max(radius, 0.002))

        case .cylinder(let height, let radius):
            return MeshResource.generateCylinder(height: max(height, 0.002), radius: max(radius, 0.002))

        case .pieWedge(let radius, let height, let startAngle, let endAngle):
            return makePieWedgeMesh(
                radius: max(radius, 0.005),
                height: max(height, 0.004),
                startAngle: startAngle,
                endAngle: endAngle
            )

        case .lineRibbon(let points, let thickness, let depth):
            return makeLineRibbonMesh(
                points: points,
                thickness: max(thickness, 0.002),
                depth: max(depth, 0.002)
            )

        case .ringArc(let innerRadius, let outerRadius, let depth, let startAngle, let endAngle):
            return makeRingArcMesh(
                innerRadius: max(innerRadius, 0.004),
                outerRadius: max(outerRadius, innerRadius + 0.004),
                depth: max(depth, 0.004),
                startAngle: startAngle,
                endAngle: endAngle
            )
        }
    }

    private static func makePieWedgeMesh(
        radius: Float,
        height: Float,
        startAngle: Float,
        endAngle: Float
    ) -> MeshResource? {
        let sweep = max(endAngle - startAngle, 0.02)
        let segments = max(6, min(48, SafeNumerics.safeInt(Double(sweep / (.pi * 2.0) * 48.0), default: 12, min: 6, max: 48)))
        let halfZ = height * 0.5

        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []

        func addTri(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, normal: SIMD3<Float>) {
            let base = UInt32(positions.count)
            positions.append(contentsOf: [a, b, c])
            normals.append(contentsOf: [normal, normal, normal])
            indices.append(contentsOf: [base, base + 1, base + 2])
        }

        let centerFront = SIMD3<Float>(0, 0, halfZ)
        let centerBack = SIMD3<Float>(0, 0, -halfZ)

        for i in 0..<segments {
            let a0 = startAngle + sweep * (Float(i) / Float(segments))
            let a1 = startAngle + sweep * (Float(i + 1) / Float(segments))

            let p0f = SIMD3<Float>(cos(a0) * radius, sin(a0) * radius, halfZ)
            let p1f = SIMD3<Float>(cos(a1) * radius, sin(a1) * radius, halfZ)
            let p0b = SIMD3<Float>(cos(a0) * radius, sin(a0) * radius, -halfZ)
            let p1b = SIMD3<Float>(cos(a1) * radius, sin(a1) * radius, -halfZ)

            addTri(centerFront, p0f, p1f, normal: SIMD3<Float>(0, 0, 1))
            addTri(centerBack, p1b, p0b, normal: SIMD3<Float>(0, 0, -1))

            let midAngle = (a0 + a1) * 0.5
            let rimNormal = SIMD3<Float>(cos(midAngle), sin(midAngle), 0)
            addTri(p0f, p0b, p1b, normal: rimNormal)
            addTri(p0f, p1b, p1f, normal: rimNormal)
        }

        let s0f = SIMD3<Float>(cos(startAngle) * radius, sin(startAngle) * radius, halfZ)
        let s0b = SIMD3<Float>(cos(startAngle) * radius, sin(startAngle) * radius, -halfZ)
        let nStart = SIMD3<Float>(sin(startAngle), -cos(startAngle), 0)
        addTri(centerFront, centerBack, s0b, normal: nStart)
        addTri(centerFront, s0b, s0f, normal: nStart)

        let e0f = SIMD3<Float>(cos(endAngle) * radius, sin(endAngle) * radius, halfZ)
        let e0b = SIMD3<Float>(cos(endAngle) * radius, sin(endAngle) * radius, -halfZ)
        let nEnd = SIMD3<Float>(-sin(endAngle), cos(endAngle), 0)
        addTri(centerFront, e0f, e0b, normal: nEnd)
        addTri(centerFront, e0b, centerBack, normal: nEnd)

        return buildDescriptorMesh(name: "PieWedge3D", positions: positions, normals: normals, indices: indices)
    }

    private static func makeLineRibbonMesh(
        points: [SpatialVec3],
        thickness: Float,
        depth: Float
    ) -> MeshResource? {
        guard points.count >= 2 else {
            return MeshResource.generateBox(width: 0.1, height: thickness, depth: depth)
        }

        let halfT = thickness * 0.5
        let halfD = depth * 0.5
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []

        func addQuad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>, normal: SIMD3<Float>) {
            let base = UInt32(positions.count)
            positions.append(contentsOf: [a, b, c, d])
            normals.append(contentsOf: [normal, normal, normal, normal])
            indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
        }

        for i in 0..<(points.count - 1) {
            let p0 = SIMD3<Float>(points[i].x, points[i].y, points[i].z)
            let p1 = SIMD3<Float>(points[i + 1].x, points[i + 1].y, points[i + 1].z)
            let dir = p1 - p0
            let len2D = max(hypot(dir.x, dir.y), 0.0001)
            let perp = SIMD3<Float>(-dir.y / len2D, dir.x / len2D, 0) * halfT
            let zOff = SIMD3<Float>(0, 0, halfD)

            let aF = p0 + perp + zOff
            let bF = p1 + perp + zOff
            let cF = p1 - perp + zOff
            let dF = p0 - perp + zOff

            let aB = p0 + perp - zOff
            let bB = p1 + perp - zOff
            let cB = p1 - perp - zOff
            let dB = p0 - perp - zOff

            addQuad(aF, bF, cF, dF, normal: SIMD3<Float>(0, 0, 1))
            addQuad(bB, aB, dB, cB, normal: SIMD3<Float>(0, 0, -1))
            addQuad(aB, bB, bF, aF, normal: normalize(perp))
            addQuad(dF, cF, cB, dB, normal: -normalize(perp))
        }

        return buildDescriptorMesh(name: "LineRibbon3D", positions: positions, normals: normals, indices: indices)
    }

    private static func makeRingArcMesh(
        innerRadius: Float,
        outerRadius: Float,
        depth: Float,
        startAngle: Float,
        endAngle: Float
    ) -> MeshResource? {
        let sweep = max(endAngle - startAngle, 0.04)
        let segments = max(8, min(64, SafeNumerics.safeInt(Double(sweep / (.pi * 2.0) * 64.0), default: 24, min: 8, max: 64)))
        let halfZ = depth * 0.5

        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []

        func addQuad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>, normal: SIMD3<Float>) {
            let base = UInt32(positions.count)
            positions.append(contentsOf: [a, b, c, d])
            normals.append(contentsOf: [normal, normal, normal, normal])
            indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
        }

        for i in 0..<segments {
            let a0 = startAngle + sweep * (Float(i) / Float(segments))
            let a1 = startAngle + sweep * (Float(i + 1) / Float(segments))
            let mid = (a0 + a1) * 0.5

            let in0F = SIMD3<Float>(cos(a0) * innerRadius, sin(a0) * innerRadius, halfZ)
            let out0F = SIMD3<Float>(cos(a0) * outerRadius, sin(a0) * outerRadius, halfZ)
            let out1F = SIMD3<Float>(cos(a1) * outerRadius, sin(a1) * outerRadius, halfZ)
            let in1F = SIMD3<Float>(cos(a1) * innerRadius, sin(a1) * innerRadius, halfZ)

            let in0B = SIMD3<Float>(cos(a0) * innerRadius, sin(a0) * innerRadius, -halfZ)
            let out0B = SIMD3<Float>(cos(a0) * outerRadius, sin(a0) * outerRadius, -halfZ)
            let out1B = SIMD3<Float>(cos(a1) * outerRadius, sin(a1) * outerRadius, -halfZ)
            let in1B = SIMD3<Float>(cos(a1) * innerRadius, sin(a1) * innerRadius, -halfZ)

            addQuad(in0F, out0F, out1F, in1F, normal: SIMD3<Float>(0, 0, 1))
            addQuad(out0B, in0B, in1B, out1B, normal: SIMD3<Float>(0, 0, -1))
            let outNormal = SIMD3<Float>(cos(mid), sin(mid), 0)
            addQuad(out0F, out0B, out1B, out1F, normal: outNormal)
            addQuad(in0B, in0F, in1F, in1B, normal: -outNormal)
        }

        return buildDescriptorMesh(name: "RingArc3D", positions: positions, normals: normals, indices: indices)
    }

    private static func buildDescriptorMesh(
        name: String,
        positions: [SIMD3<Float>],
        normals: [SIMD3<Float>],
        indices: [UInt32]
    ) -> MeshResource? {
        guard !positions.isEmpty, !indices.isEmpty else { return nil }
        var descriptor = MeshDescriptor(name: name)
        descriptor.positions = MeshBuffer(positions)
        descriptor.normals = MeshBuffer(normals)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }
}
#endif
