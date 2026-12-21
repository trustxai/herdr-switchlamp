import AVFoundation
import CoreMedia
import Foundation
import ScreenCaptureKit

// rec <out.mov> <seconds> <x> <y> <w> <h> [alpha] [window title]
// Records only Switchlamp's windows (nothing else of the screen) inside that rectangle of the main
// display (global top-left coordinates, points), with the cursor. With `alpha`, over a transparent
// background, as ProRes 4444; else over a solid one, as H.264. With a window title, that one
// window of another app is recorded too, and every other window of that app is left out.
let a = CommandLine.arguments
guard a.count >= 7, let secs = Double(a[2]), let x = Double(a[3]), let y = Double(a[4]),
      let w = Double(a[5]), let h = Double(a[6]) else {
    FileHandle.standardError.write("usage: rec out.mov seconds x y w h [alpha] [window title]\n".data(using: .utf8)!); exit(2)
}
let alpha = a.count > 7 && a[7] == "alpha"
let extraTitle: String? = a.count > 8 ? a[8] : nil
let url = URL(fileURLWithPath: a[1])
try? FileManager.default.removeItem(at: url)

final class Out: NSObject, SCStreamOutput {
    let writer: AVAssetWriter
    let input: AVAssetWriterInput
    var started = false
    var frames = 0
    init(url: URL, w: Int, h: Int, alpha: Bool) throws {
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let settings: [String: Any] = alpha
            ? [AVVideoCodecKey: AVVideoCodecType.proRes4444, AVVideoWidthKey: w, AVVideoHeightKey: h]
            : [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
               AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 24_000_000]]
        input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        writer.add(input)
    }
    func stream(_ s: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sb.isValid,
              let att = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = att.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
        if !started { writer.startWriting(); writer.startSession(atSourceTime: sb.presentationTimeStamp); started = true }
        if input.isReadyForMoreMediaData { input.append(sb); frames += 1 }
    }
}

func fail(_ m: String) -> Never { FileHandle.standardError.write((m + "\n").data(using: .utf8)!); exit(5) }
let content: SCShareableContent
do { content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false) }
catch { fail("shareable content: \(error)") }
// The display that holds the rectangle's centre (global coordinates), else the main one.
let centre = CGPoint(x: x + w / 2, y: y + h / 2)
guard let display = content.displays.first(where: { $0.frame.contains(centre) })
        ?? content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else { exit(3) }
let apps = content.applications.filter { $0.bundleIdentifier == "com.trustxai.switchlamp" }
guard !apps.isEmpty else { FileHandle.standardError.write("Switchlamp is not running\n".data(using: .utf8)!); exit(4) }
// With a window title: an explicit list of windows, Switchlamp's (all of them, the hidden preview
// included, so it shows when it opens) and that one window. Nothing else can get in: an app
// filter would take every window of the app (the user's own terminals), and excluding apps leaves
// in the windows no app owns.
let filter: SCContentFilter
if let title = extraTitle {
    guard let win = content.windows.first(where: { $0.title == title && $0.isOnScreen }) else {
        fail("no on-screen window titled \(title)")
    }
    let lamp = content.windows.filter { $0.owningApplication?.bundleIdentifier == "com.trustxai.switchlamp" }
    filter = SCContentFilter(display: display, including: lamp + [win])
    print("windows: \(lamp.count) of Switchlamp + \(win.windowID)")
} else {
    filter = SCContentFilter(display: display, including: apps, exceptingWindows: [])
}
let cfg = SCStreamConfiguration()
cfg.sourceRect = CGRect(x: x - display.frame.minX, y: y - display.frame.minY, width: w, height: h)
cfg.width = Int(w); cfg.height = Int(h)
cfg.showsCursor = true
cfg.minimumFrameInterval = CMTime(value: 1, timescale: 30)
// The configuration keeps the color unretained: hold it here for the whole run.
let background = alpha ? CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0)
                       : CGColor(srgbRed: 0.075, green: 0.078, blue: 0.11, alpha: 1)
cfg.backgroundColor = background
cfg.pixelFormat = kCVPixelFormatType_32BGRA
cfg.queueDepth = 6
let out: Out
do { out = try Out(url: url, w: Int(w), h: Int(h), alpha: alpha) } catch { fail("writer: \(error)") }
let stream = SCStream(filter: filter, configuration: cfg, delegate: nil)
do {
    try stream.addStreamOutput(out, type: .screen, sampleHandlerQueue: DispatchQueue(label: "rec"))
    try await stream.startCapture()
} catch { fail("capture: \(error)") }
print("recording"); fflush(stdout)
try await Task.sleep(nanoseconds: UInt64(secs * 1_000_000_000))
try await stream.stopCapture()
guard out.started else { fail("no frame arrived: is the rectangle on a display, and is anything in it?") }
out.input.markAsFinished()
await out.writer.finishWriting()
print("done frames=\(out.frames) status=\(out.writer.status.rawValue)")
withExtendedLifetime(background) {}
