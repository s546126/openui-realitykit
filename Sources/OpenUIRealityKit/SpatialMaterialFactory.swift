#if canImport(RealityKit)
import Foundation
import OpenUISpatialCore
import RealityKit

#if canImport(UIKit)
import UIKit
public typealias SpatialNativeColor = UIColor
#elseif canImport(AppKit)
import AppKit
public typealias SpatialNativeColor = NSColor
#endif

/// Converts platform-agnostic `SpatialMaterialSpec` descriptors into native RealityKit `PhysicallyBasedMaterial`.
public enum SpatialMaterialFactory {
    public static func nativeColor(from rgba: SpatialRGBA) -> SpatialNativeColor {
        SpatialNativeColor(
            red: CGFloat(rgba.r),
            green: CGFloat(rgba.g),
            blue: CGFloat(rgba.b),
            alpha: CGFloat(rgba.a)
        )
    }

    public static func makeMaterial(from spec: SpatialMaterialSpec) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        let base = nativeColor(from: spec.baseColor)
        material.baseColor = .init(tint: base)
        material.roughness = .init(floatLiteral: spec.roughness)
        material.metallic = .init(floatLiteral: spec.metallic)

        if let emissive = spec.emissiveColor, spec.emissiveIntensity > 0 {
            material.emissiveColor = .init(color: nativeColor(from: emissive))
            material.emissiveIntensity = spec.emissiveIntensity
        }

        if spec.opacity < 0.99 {
            material.blending = .transparent(opacity: .init(floatLiteral: spec.opacity))
        }
        return material
    }
}
#endif
