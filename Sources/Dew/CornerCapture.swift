import AppKit
import ScreenCaptureKit

/// Live top-right crop. Exclude Dew and the system banner from both surfaces.
@MainActor
final class CornerCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    private var deliver: ((CVPixelBuffer?) -> Void)?
    private var active: SCStream?
    private var startup: Task<Void, Never>?

    static let centerID = "com.apple.notificationcenterui"

    convenience init(view: WaterView, screen: NSScreen, side: CGFloat, windowID: CGWindowID) {
        self.init(screen: screen, size: CGSize(width: side, height: side), windowID: windowID,
                  masking: false) { [weak view] frame in view?.update(frame) }
    }

    init(screen: NSScreen, size: CGSize, windowID: CGWindowID, masking: Bool,
         deliver: @escaping (CVPixelBuffer?) -> Void) {
        super.init()
        self.deliver = deliver
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return }
        let id = number.uint32Value
        let rect = CGRect(x: screen.frame.width - size.width, y: 0, width: size.width, height: size.height)
        let scale = screen.backingScaleFactor
        startup = Task { [weak self] in
            do {
                let content = try await SCShareableContent.current
                guard !Task.isCancelled, let self,
                      let display = content.displays.first(where: { $0.displayID == id }) else { return }
                let centers = content.applications.filter { $0.bundleIdentifier == Self.centerID }
                guard !masking || !centers.isEmpty else { deliver(nil); return }
                var excluded = centers
                var windows = [SCWindow]()
                if let dew = content.applications.first(where: { $0.processID == getpid() }) {
                    excluded.append(dew)
                } else if let overlay = content.windows.first(where: { $0.windowID == windowID }) {
                    windows.append(overlay)
                } else {
                    deliver(nil)
                    return
                }
                // exceptingWindows would re-include windows. Use a window filter
                // when ScreenCaptureKit has no application entry for Dew.
                let filter: SCContentFilter
                if windows.isEmpty {
                    filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
                } else {
                    windows += content.windows.filter { $0.owningApplication?.bundleIdentifier == Self.centerID }
                    guard !masking || windows.count > 1 else { deliver(nil); return }
                    filter = SCContentFilter(display: display, excludingWindows: windows)
                }
                if #available(macOS 14.2, *) { filter.includeMenuBar = true }
                let config = SCStreamConfiguration()
                config.sourceRect = rect
                config.width = Int((size.width * scale).rounded())
                config.height = Int((size.height * scale).rounded())
                config.minimumFrameInterval = CMTime(value: 1, timescale: masking ? 30 : 60)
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
                self?.deliver?(nil)
            }
        }
    }

    func stop() {
        startup?.cancel()
        startup = nil
        deliver = nil
        if let stream = active {
            active = nil
            try? stream.removeStreamOutput(self, type: .screen)
            stream.stopCapture { _ in }
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor [weak self] in self?.deliver?(nil) }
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
            deliver?(status == .complete || status == .started ? sample.imageBuffer : nil)
        }
    }
}
