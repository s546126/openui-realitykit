import OpenUIRealityKit
import OpenUISpatialCore
import SwiftUI

@main
struct OpenUIVisionDemoApp: App {
    var body: some Scene {
        WindowGroup(id: "spatial-stage") {
            SpatialDemoRootView()
        }
        #if os(visionOS)
        .windowStyle(.volumetric)
        .defaultSize(width: 1.2, height: 0.85, depth: 0.55, in: .meters)
        #else
        .defaultSize(width: 1440, height: 900)
        #endif

        WindowGroup("Action Event Inspector", id: "event-inspector", for: String.self) { $summary in
            VStack(alignment: .leading, spacing: 12) {
                Text("Spatial Action Inspector")
                    .font(.title2.bold())
                Text(summary ?? "Pinch any 3D bar, pie wedge, agent orb, or button in the volumetric stage.")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            .padding(24)
            .frame(minWidth: 360, minHeight: 220)
        }
    }
}
