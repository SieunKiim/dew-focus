import AppKit
import ScreenCaptureKit

/// Owned by a single ripple. The stream only supplies the top-right crop,
/// with Dew's windows removed to prevent the lens from sampling itself.
@MainActor
final class CornerCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    private weak var view: WaterView?
    private var active: SCStream?
    private var startup: Task<Void, Never>?

    init(view: WaterView, screen: NSScreen, side: CGFloat, windowID: CGWindowID) {
        super.init()
        self.view = view
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return }
        let id = number.uint32Value
        let rect = CGRect(x: screen.frame.width - side, y: 0, width: side, height: side)
        let pixels = Int((side * screen.backingScaleFactor).rounded())
        startup = Task { [weak self] in
            do {
                let content = try await SCShareableContent.current
                guard !Task.isCancelled, let self,
                      let display = content.displays.first(where: { $0.displayID == id }) else { return }
                let filter: SCContentFilter
                if let dew = content.applications.first(where: { $0.processID == getpid() }) {
                    filter = SCContentFilter(display: display, excludingApplications: [dew], exceptingWindows: [])
                } else if let overlay = content.windows.first(where: { $0.windowID == windowID }) {
                    filter = SCContentFilter(display: display, excludingWindows: [overlay])
                } else {
                    return
                }
                if #available(macOS 14.2, *) { filter.includeMenuBar = true }
                let config = SCStreamConfiguration()
                config.sourceRect = rect
                config.width = pixels
                config.height = pixels
                config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
                config.queueDepth = 3
                config.showsCursor = false
                config.capturesAudio = false
                config.pixelFormat = kCVPixelFormatType_32BGRA
                config.colorSpaceName = CGColorSpace.sRGB
                let stream = SCStream(filter: filter, configuration: config, delegate: self)
                try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main)
                self.active = stream
                try await stream.startCapture()
                if Task.isCancelled { try? await stream.stopCapture() }
            } catch {
                self?.view?.update(nil)
            }
        }
    }

    func stop() {
        startup?.cancel()
        startup = nil
        view?.update(nil)
        view = nil
        if let stream = active {
            active = nil
            try? stream.removeStreamOutput(self, type: .screen)
            stream.stopCapture { _ in }
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor [weak self] in self?.view?.update(nil) }
    }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer,
                            of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid,
              let frames = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = frames.first?[.status] as? Int, let status = SCFrameStatus(rawValue: raw),
              status != .idle else { return }
        MainActor.assumeIsolated {
            guard active === stream else { return }
            view?.update(status == .complete || status == .started ? sample.imageBuffer : nil)
        }
    }
}
