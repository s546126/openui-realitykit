#if os(macOS)
import AppKit
import AVFoundation
import Foundation
import ScreenCaptureKit

/// Opt-in, macOS-only capture of this app's *own* window via ScreenCaptureKit.
///
/// Enabled only when launched with `-capture-dir <path>`. Uses
/// `SCShareableContent.current` (current-process content), so it never
/// captures other apps or the rest of the desktop.
@MainActor
final class MacDemoCapture {
    static let shared = MacDemoCapture()

    let outputDirectory: URL?
    private var stream: SCStream?
    private var recordingOutput: SCRecordingOutput?

    private init() {
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-capture-dir"), i + 1 < args.count {
            outputDirectory = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        } else {
            outputDirectory = nil
        }
    }

    var isEnabled: Bool { outputDirectory != nil }

    private func ownWindowFilter() async throws -> (SCContentFilter, SCStreamConfiguration) {
        let content = try await SCShareableContent.current
        let pid = ProcessInfo.processInfo.processIdentifier
        guard let window = content.windows
            .filter({ $0.owningApplication?.processID == pid && $0.isOnScreen && $0.frame.width > 400 })
            .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else {
            throw CocoaError(.featureUnsupported)
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        config.width = Int(filter.contentRect.width * scale) & ~1
        config.height = Int(filter.contentRect.height * scale) & ~1
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.showsCursor = false
        return (filter, config)
    }

    func screenshot(named name: String) async {
        guard let dir = outputDirectory else { return }
        do {
            let (filter, config) = try await ownWindowFilter()
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            let rep = NSBitmapImageRep(cgImage: image)
            if let data = rep.representation(using: .png, properties: [:]) {
                try data.write(to: dir.appendingPathComponent("\(name).png"))
            }
        } catch {
            NSLog("MacDemoCapture screenshot failed: \(error)")
        }
    }

    func startRecording() async {
        guard let dir = outputDirectory else { return }
        do {
            let (filter, config) = try await ownWindowFilter()
            let stream = SCStream(filter: filter, configuration: config, delegate: nil)
            let recConfig = SCRecordingOutputConfiguration()
            recConfig.outputURL = dir.appendingPathComponent("raw-recording.mov")
            recConfig.outputFileType = .mov
            recConfig.videoCodecType = .h264
            let output = SCRecordingOutput(configuration: recConfig, delegate: RecordingDelegate.shared)
            try stream.addRecordingOutput(output)
            try await stream.startCapture()
            self.stream = stream
            self.recordingOutput = output
        } catch {
            NSLog("MacDemoCapture recording failed: \(error)")
        }
    }

    func stopRecording() async {
        guard let stream else { return }
        try? await stream.stopCapture()
        self.stream = nil
        self.recordingOutput = nil
    }
}

private final class RecordingDelegate: NSObject, SCRecordingOutputDelegate, Sendable {
    static let shared = RecordingDelegate()
}
#endif
