# openui-realitykit

**A native RealityKit 3D renderer for streaming [OpenUI Lang 1.0](https://github.com/thesysdev/openui/blob/main/spec/language.md), targeting visionOS with a macOS RealityKit preview host.**

Repository: <https://github.com/s546126/openui-realitykit>

`openui-realitykit` turns streamed OpenUI Lang 1.0 into a live RealityKit entity graph: procedural `MeshResource` geometry (3D bar columns, pie wedges, ring gauges, sparkline ribbons, agent orbs, depth-layered panels), `PhysicallyBasedMaterial`, and gesture-driven `SpatialActionEvent`s. Each streamed chunk becomes a minimal `SpatialPatch` that is applied in place to the existing entities, so the scene is not rebuilt per token.

![3D financial comparison rendered by RealityKit on macOS](docs/shots/02-financial-3d.png)

| Multi-agent cockpit | Spatial task form + secret redaction |
| --- | --- |
| ![Multi-agent cockpit](docs/shots/01-multi-agent-cockpit.png) | ![Task form](docs/shots/03-task-form-redaction.png) |

*Screenshots: captured from the `OpenUIRealityKitMacDemo` window on an Apple Silicon Mac running macOS 27.3 (native RealityKit rendering, not a simulator).*

---

## Verified environment (what was actually run)

All results below were produced on an Apple Silicon Mac mini on 2026-12-15:

| Check | Toolchain | Result |
| --- | --- | --- |
| `swift test` (pure-Swift core) | Xcode 27.3 (27C47), Apple Swift 6.4.4, macOS 27.3 SDK | **21 / 21 XCTests passed** |
| Library build, `-sdk xros27.3` (visionOS device SDK) | `xcodebuild -scheme openui-realitykit-Package` | BUILD SUCCEEDED |
| Library build, `-sdk xrsimulator27.3` (visionOS Simulator SDK) | same | BUILD SUCCEEDED |
| `OpenUIVisionDemo` app, `-sdk xros27.3` and `-sdk xrsimulator27.3` | XcodeGen project, unsigned | BUILD SUCCEEDED (both) |
| `OpenUIRealityKitMacDemo` app, `-sdk macosx27.3` | same project | BUILD SUCCEEDED, **run on device** |
| `Scripts/verify_static_and_spec.py` | Python 3 | all static / security checks passed |

What this does **not** cover, stated plainly:

- The visionOS app was **compiled** against the real visionOS 27.3 SDKs but **not launched**. No visionOS Simulator runtime was installed on the test machine, and no Apple Vision Pro hardware was used.
- The test suite is 21 hand-written XCTests (spec conformance, streaming, layout/diff, security bounds). It does **not** yet include a runner for the upstream OpenUI fixture corpus, so no fixture-level pass rate is claimed.

## macOS vs visionOS behaviour

The renderer shares one code path for geometry, materials, and streaming patches. The only platform split is for the SwiftUI attachment surfaces (text, inputs, buttons, tables):

- **visionOS**: rendered as `RealityViewAttachments` anchored to their 3D panels, with ornaments, `HoverEffectComponent`, and the volumetric window style.
- **macOS**: `RealityViewAttachments` is not available in the macOS 27.3 SDK, so the 3D scene renders in a `RealityView` with an orbit camera and auto-framing, and the same attachment views are hosted in a 2D side panel next to the 3D viewport.

## Demo video

The 52-second demo video was recorded from the macOS host using its opt-in **auto-demo mode** (`-capture-dir <dir>`). That mode streams the three built-in scenarios chunk by chunk, slowly turns the scene, types into the form fields, and activates nodes through the public `OpenUISpatialController.activate(nodeId:)` API, which emits the same events a click or pinch would. Capture uses ScreenCaptureKit restricted to the app's **own window** (`SCShareableContent.current`). The token typed into the `SecureField` is an obviously fake placeholder, and the on-screen event card verifies that it never appears in the emitted `SpatialActionEvent`.

---

## Architecture

```
Streaming LLM tokens (OpenUI Lang 1.0)
        │
        ▼
┌─────────────────────────────────────────────────────────────┐
│  OpenUISpatialCore  (pure Swift; no UI framework imports)   │
│  • OpenUILexer + OpenUIStreamingParser (push / finish)      │
│  • OpenUIEvaluator (builtins, hoisting, state, recovery)    │
│  • SpatialLayoutSolver (Z-depth strata, AABB anti-overlap,  │
│    BarChart3D / PieChart3D / Sparkline3D / Gauge3D / orbs)  │
│  • SpatialSceneDiff → minimal SpatialPatch (add/upd/remove) │
└─────────────────────────────────────────────────────────────┘
        │  SpatialPatch + SpatialActionEvent (secrets stripped)
        ▼
┌─────────────────────────────────────────────────────────────┐
│  OpenUIRealityKit  (visionOS 2+, macOS 15+)                 │
│  • ProceduralMeshBuilder (MeshDescriptor meshes)            │
│  • SpatialMaterialFactory (PhysicallyBasedMaterial)         │
│  • SpatialEntityCoordinator (in-place entity patching)      │
│  • OpenUISpatialView (RealityView; visionOS attachments +   │
│    ornaments, macOS orbit camera + side panel)              │
└─────────────────────────────────────────────────────────────┘
```

## Installation (Swift Package Manager)

```swift
dependencies: [
    .package(url: "https://github.com/s546126/openui-realitykit.git", branch: "main")
]
```

```swift
.target(
    name: "YourApp",
    dependencies: [
        .product(name: "OpenUISpatialCore", package: "openui-realitykit"),
        .product(name: "OpenUIRealityKit", package: "openui-realitykit"),
    ]
)
```

### Quick usage

```swift
import OpenUIRealityKit
import SwiftUI

struct MyVolumetricView: View {
    @State private var controller = OpenUISpatialController()

    var body: some View {
        OpenUISpatialView(controller: controller) { event in
            print("Spatial action:", event.humanFriendlyMessage, event.sanitizedFormState)
        }
        .task {
            controller.push(chunk: "root = Stack([bars])\n")
            controller.push(chunk: "bars = BarChart3D([\"Q1\", \"Q2\", \"Q3\"], [12, 19, 25])\n")
            controller.finish()
        }
    }
}
```

## Build & run

```bash
# 1. Core tests
swift test

# 2. Libraries against the visionOS SDKs
xcodebuild -scheme openui-realitykit-Package -sdk xros27.3 -destination 'generic/platform=visionOS' build
xcodebuild -scheme openui-realitykit-Package -sdk xrsimulator27.3 -destination 'generic/platform=visionOS Simulator' build

# 3. Demo apps (requires XcodeGen)
cd Examples/OpenUIVisionDemo
xcodegen generate
xcodebuild -project OpenUIVisionDemo.xcodeproj -scheme OpenUIVisionDemo \
  -sdk xros27.3 -destination 'generic/platform=visionOS' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project OpenUIVisionDemo.xcodeproj -scheme OpenUIRealityKitMacDemo \
  -sdk macosx27.3 -destination 'platform=macOS,arch=arm64' CODE_SIGNING_ALLOWED=NO build

# 4. Optional: unattended macOS walkthrough with own-window capture
.../OpenUIRealityKitMacDemo.app/Contents/MacOS/OpenUIRealityKitMacDemo -capture-dir /tmp/capture
```

## Safety & privacy

- **No `unsafe` Swift** in first-party code (`OpenUISpatialCore`, `OpenUIRealityKit`, demo apps): no `Unsafe*Pointer`, `unsafeBitCast`, or `@unchecked Sendable`.
- **Resource limits on both entry points**: streaming `push(chunk:)` and batch `parse(_:)` both enforce `SpatialLimits` (source bytes, statements, nodes, series length, evaluation depth, array length).
- **Trap-free numeric conversion**: `SafeNumerics.safeInt` filters `NaN` / `Infinity` and clamps before converting `Double → Int`.
- **Secret fields never reach the host**: password / token / secret inputs render as `SecureField` and are removed from `SpatialActionEvent.sanitizedFormState`; matching `params` are replaced with `[REDACTED]`.

## License

MIT. See [LICENSE](./LICENSE).
