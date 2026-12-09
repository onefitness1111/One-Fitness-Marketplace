import AVFoundation
import Flutter
import UIKit

/// Burns the story overlay onto a trimmed clip, or builds a boomerang and
/// then does the same. Audio is kept unless the person mutes it.
enum StoryVideoExporter {
  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "com.onefitness/story_video", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "export":
        guard let args = call.arguments as? [String: Any] else {
          result(FlutterError(code: "bad_args", message: "Missing export arguments.", details: nil))
          return
        }
        DispatchQueue.global(qos: .userInitiated).async {
          do {
            let path = try export(args)
            DispatchQueue.main.async { result(path) }
          } catch {
            DispatchQueue.main.async {
              result(FlutterError(code: "export", message: error.localizedDescription, details: nil))
            }
          }
        }
      case "frames":
        guard let args = call.arguments as? [String: Any],
              let videoPath = args["videoPath"] as? String else {
          result(FlutterError(code: "bad_args", message: "Missing video path.", details: nil))
          return
        }
        let count = args["count"] as? Int ?? 8
        DispatchQueue.global(qos: .userInitiated).async {
          let frames = thumbnailJpegs(path: videoPath, count: count)
          DispatchQueue.main.async { result(frames) }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func export(_ args: [String: Any]) throws -> String {
    let videoPath = args["videoPath"] as? String ?? ""
    let overlayPath = args["overlayPath"] as? String ?? ""
    let outputPath = args["outputPath"] as? String ?? ""
    let startMs = args["startMs"] as? Int ?? 0
    let durationMs = args["durationMs"] as? Int ?? 5000
    let brightness = args["brightness"] as? Double ?? 1
    let mute = args["mute"] as? Bool ?? false
    let boomerang = args["boomerang"] as? Bool ?? false
    let scale = CGFloat(args["scale"] as? Double ?? 1)
    let translateX = CGFloat(args["translateX"] as? Double ?? 0)
    let translateY = CGFloat(args["translateY"] as? Double ?? 0)
    guard !videoPath.isEmpty, !outputPath.isEmpty else {
      throw ExporterError.message("Missing a video path.")
    }
    let source: URL
    if boomerang {
      let indexes = args["frameIndexes"] as? [Int] ?? []
      source = try writeBoomerang(source: URL(fileURLWithPath: videoPath), indexes: indexes)
    } else {
      source = URL(fileURLWithPath: videoPath)
    }
    let output = URL(fileURLWithPath: outputPath)
    if FileManager.default.fileExists(atPath: output.path) {
      try FileManager.default.removeItem(at: output)
    }
    var input = source
    if abs(brightness - 1) > 0.02 {
      let graded = FileManager.default.temporaryDirectory.appendingPathComponent("story-grade-\(UUID().uuidString).mov")
      try grade(input: input, output: graded, brightness: brightness, startMs: boomerang ? 0 : startMs, durationMs: durationMs, mute: mute)
      input = graded
    }
    try compose(
      input: input,
      overlay: URL(fileURLWithPath: overlayPath),
      output: output,
      startMs: (boomerang || abs(brightness - 1) > 0.02) ? 0 : startMs,
      durationMs: durationMs,
      mute: mute,
      scale: max(scale, 1),
      translateX: translateX,
      translateY: translateY
    )
    return output.path
  }

  /// AVMutableComposition trim plus AVVideoCompositionCoreAnimationTool so the
  /// story PNG is burned into every frame. H.264, AAC when audio is kept.
  private static func compose(
    input: URL,
    overlay: URL,
    output: URL,
    startMs: Int,
    durationMs: Int,
    mute: Bool,
    scale: CGFloat,
    translateX: CGFloat,
    translateY: CGFloat
  ) throws {
    let asset = AVURLAsset(url: input)
    let composition = AVMutableComposition()
    guard let sourceVideo = asset.tracks(withMediaType: .video).first,
          let videoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
      throw ExporterError.message("That clip has no picture.")
    }
    let start = CMTime(value: CMTimeValue(startMs), timescale: 1000)
    let duration = CMTime(value: CMTimeValue(max(durationMs, 1)), timescale: 1000)
    let range = CMTimeRange(start: start, duration: duration)
    try videoTrack.insertTimeRange(range, of: sourceVideo, at: .zero)
    if !mute, let sourceAudio = asset.tracks(withMediaType: .audio).first,
       let audioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
      try? audioTrack.insertTimeRange(range, of: sourceAudio, at: .zero)
    }

    let render = CGSize(width: 1080, height: 1920)
    let instruction = AVMutableVideoCompositionInstruction()
    instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
    let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
    layerInstruction.setTransform(fit(track: sourceVideo, render: render, scale: scale, dx: translateX, dy: translateY), at: .zero)
    instruction.layerInstructions = [layerInstruction]

    let videoComposition = AVMutableVideoComposition()
    videoComposition.instructions = [instruction]
    videoComposition.frameDuration = CMTime(value: 1, timescale: 30)
    videoComposition.renderSize = render

    let parent = CALayer()
    let videoLayer = CALayer()
    let overlayLayer = CALayer()
    parent.frame = CGRect(origin: .zero, size: render)
    videoLayer.frame = parent.frame
    overlayLayer.frame = parent.frame
    if let image = UIImage(contentsOfFile: overlay.path)?.cgImage {
      overlayLayer.contents = image
      overlayLayer.contentsGravity = .resizeAspectFill
    }
    parent.addSublayer(videoLayer)
    parent.addSublayer(overlayLayer)
    videoComposition.animationTool = AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer: videoLayer, in: parent)

    guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPreset1920x1080) else {
      throw ExporterError.message("Couldn't prepare the video.")
    }
    exporter.outputURL = output
    exporter.outputFileType = .mp4
    exporter.videoComposition = videoComposition
    exporter.shouldOptimizeForNetworkUse = true
    let group = DispatchGroup()
    group.enter()
    var exportError: Error?
    exporter.exportAsynchronously {
      if exporter.status != .completed {
        exportError = exporter.error ?? ExporterError.message("Export didn't finish.")
      }
      group.leave()
    }
    group.wait()
    if let exportError { throw exportError }
  }

  private static func grade(input: URL, output: URL, brightness: Double, startMs: Int, durationMs: Int, mute: Bool) throws {
    let asset = AVURLAsset(url: input)
    let composition = AVMutableVideoComposition(asset: asset, applyingCIFiltersWithHandler: { request in
      let amount = CGFloat(brightness)
      let filter = CIFilter(name: "CIColorMatrix")
      filter?.setValue(request.sourceImage, forKey: kCIInputImageKey)
      filter?.setValue(CIVector(x: amount, y: 0, z: 0, w: 0), forKey: "inputRVector")
      filter?.setValue(CIVector(x: 0, y: amount, z: 0, w: 0), forKey: "inputGVector")
      filter?.setValue(CIVector(x: 0, y: 0, z: amount, w: 0), forKey: "inputBVector")
      filter?.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
      request.finish(with: filter?.outputImage ?? request.sourceImage, context: nil)
    })
    guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset1920x1080) else {
      throw ExporterError.message("Couldn't adjust the brightness.")
    }
    if FileManager.default.fileExists(atPath: output.path) {
      try? FileManager.default.removeItem(at: output)
    }
    exporter.outputURL = output
    exporter.outputFileType = .mov
    exporter.videoComposition = composition
    let start = CMTime(value: CMTimeValue(startMs), timescale: 1000)
    let duration = CMTime(value: CMTimeValue(max(durationMs, 1)), timescale: 1000)
    exporter.timeRange = CMTimeRange(start: start, duration: duration)
    let group = DispatchGroup()
    group.enter()
    var exportError: Error?
    exporter.exportAsynchronously {
      if exporter.status != .completed {
        exportError = exporter.error
      }
      group.leave()
    }
    group.wait()
    if let exportError { throw exportError }
  }

  private static func writeBoomerang(source: URL, indexes: [Int]) throws -> URL {
    let asset = AVURLAsset(url: source)
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 1080, height: 1920)
    let duration = asset.duration
    let seconds = CMTimeGetSeconds(duration)
    let count = max(indexes.max() ?? 0, 1)
    var frames: [CGImage] = []
    let samples = max(count + 1, 2)
    for i in 0..<samples {
      let time = CMTime(seconds: seconds * Double(i) / Double(samples - 1), preferredTimescale: 600)
      if let image = try? generator.copyCGImage(at: time, actualTime: nil) {
        frames.append(image)
      }
    }
    if frames.isEmpty { throw ExporterError.message("Couldn't read the boomerang.") }
    let order = indexes.isEmpty ? Array(0..<frames.count) : indexes
    let output = FileManager.default.temporaryDirectory.appendingPathComponent("story-boomerang-\(UUID().uuidString).mov")
    let writer = try AVAssetWriter(outputURL: output, fileType: .mov)
    let settings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: 1080,
      AVVideoHeightKey: 1920,
    ]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
        kCVPixelBufferWidthKey as String: 1080,
        kCVPixelBufferHeightKey as String: 1920,
      ]
    )
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    let fps: Int32 = 15
    var frameIndex: Int64 = 0
    for index in order {
      let image = frames[min(max(index, 0), frames.count - 1)]
      while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.01) }
      if let buffer = pixelBuffer(from: image) {
        let time = CMTime(value: frameIndex, timescale: fps)
        adaptor.append(buffer, withPresentationTime: time)
        frameIndex += 1
      }
    }
    input.markAsFinished()
    let group = DispatchGroup()
    group.enter()
    writer.finishWriting { group.leave() }
    group.wait()
    if writer.status != .completed {
      throw writer.error ?? ExporterError.message("Couldn't build the boomerang.")
    }
    return output
  }

  private static func pixelBuffer(from image: CGImage) -> CVPixelBuffer? {
    var buffer: CVPixelBuffer?
    let attrs = [
      kCVPixelBufferCGImageCompatibilityKey: true,
      kCVPixelBufferCGBitmapContextCompatibilityKey: true,
    ] as CFDictionary
    CVPixelBufferCreate(kCFAllocatorDefault, 1080, 1920, kCVPixelFormatType_32ARGB, attrs, &buffer)
    guard let buffer else { return nil }
    CVPixelBufferLockBaseAddress(buffer, [])
    let context = CGContext(
      data: CVPixelBufferGetBaseAddress(buffer),
      width: 1080,
      height: 1920,
      bitsPerComponent: 8,
      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
    )
    context?.draw(image, in: CGRect(x: 0, y: 0, width: 1080, height: 1920))
    CVPixelBufferUnlockBaseAddress(buffer, [])
    return buffer
  }

  private static func fit(track: AVAssetTrack, render: CGSize, scale: CGFloat, dx: CGFloat, dy: CGFloat) -> CGAffineTransform {
    let natural = track.naturalSize.applying(track.preferredTransform)
    let width = abs(natural.width)
    let height = abs(natural.height)
    let base = max(render.width / max(width, 1), render.height / max(height, 1)) * scale
    let fitted = CGSize(width: width * base, height: height * base)
    let tx = (render.width - fitted.width) / 2 + dx
    let ty = (render.height - fitted.height) / 2 + dy
    return track.preferredTransform
      .concatenating(CGAffineTransform(scaleX: base, y: base))
      .concatenating(CGAffineTransform(translationX: tx, y: ty))
  }

  private static func thumbnailJpegs(path: String, count: Int) -> [FlutterStandardTypedData] {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 180, height: 320)
    let seconds = max(CMTimeGetSeconds(asset.duration), 0.1)
    let samples = max(count, 1)
    var out: [FlutterStandardTypedData] = []
    for i in 0..<samples {
      let time = CMTime(seconds: seconds * Double(i) / Double(samples), preferredTimescale: 600)
      if let image = try? generator.copyCGImage(at: time, actualTime: nil),
         let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.7) {
        out.append(FlutterStandardTypedData(bytes: data))
      }
    }
    return out
  }
}

private enum ExporterError: Error, LocalizedError {
  case message(String)
  var errorDescription: String? {
    switch self {
    case .message(let text): return text
    }
  }
}
