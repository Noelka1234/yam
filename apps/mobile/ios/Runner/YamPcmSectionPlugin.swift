import AVFoundation
import Flutter
import Foundation

/// A finite, offline renderer. It does not activate AVAudioSession, open an
/// output device, own playback, or read network URLs. The Dart native mixer
/// may commit this private clip only after both source stamps and timing pass.
enum YamPcmSectionMixer {
  enum RenderError: Error { case unsupported, incomplete, cancelled }
  static let rate = 48_000

  static func samples(_ url: URL, startMillis: Int, frames: Int,
                      cancelled: @escaping () -> Bool) throws -> AVAudioPCMBuffer {
    guard !cancelled() else { throw RenderError.cancelled }
    let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32,
                               interleaved: false)
    let inputFormat = file.processingFormat
    let sampleRate = inputFormat.sampleRate
    guard sampleRate >= 8_000, sampleRate <= 192_000,
          (1...2).contains(Int(inputFormat.channelCount)), startMillis >= 0 else {
      throw RenderError.unsupported
    }
    let startFrame = AVAudioFramePosition((Double(startMillis) * sampleRate / 1000).rounded())
    let needed = Int((Double(frames) * sampleRate / Double(rate)).rounded(.up))
    guard startFrame <= file.length, file.length - startFrame >= AVAudioFramePosition(needed),
          needed > 0 else { throw RenderError.incomplete }
    // A small resampler margin is allowed, but never read the whole recording.
    let available = Int(min(file.length - startFrame, AVAudioFramePosition(needed + 128)))
    guard let input = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(available)) else {
      throw RenderError.unsupported
    }
    file.framePosition = startFrame
    guard file.framePosition == startFrame else { throw RenderError.incomplete }
    try file.read(into: input, frameCount: AVAudioFrameCount(available))
    guard Int(input.frameLength) >= needed, !cancelled() else { throw RenderError.incomplete }
    if sampleRate == Double(rate) { return input }
    guard let outputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32,
        sampleRate: Double(rate), channels: inputFormat.channelCount, interleaved: false),
        let converted = AVAudioPCMBuffer(pcmFormat: outputFormat,
            frameCapacity: AVAudioFrameCount(frames + 128)),
        let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
      throw RenderError.unsupported
    }
    // Preserve original timing; no implicit converter priming or rate stretch.
    converter.primeMethod = .none
    converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
    var consumed: Int = 0
    var error: NSError?
    let status = converter.convert(to: converted, error: &error) { requested, flag in
      let length = min(Int(requested), Int(input.frameLength) - consumed)
      guard length > 0, !cancelled() else {
        flag.pointee = .endOfStream
        return nil
      }
      guard let packet = AVAudioPCMBuffer(pcmFormat: inputFormat,
              frameCapacity: AVAudioFrameCount(length)),
            let from = input.floatChannelData, let into = packet.floatChannelData else {
        flag.pointee = .endOfStream
        return nil
      }
      packet.frameLength = AVAudioFrameCount(length)
      for channel in 0..<Int(inputFormat.channelCount) {
        into[channel].update(from: from[channel].advanced(by: consumed), count: length)
      }
      consumed += length
      flag.pointee = .haveData
      return packet
    }
    guard status != .error, error == nil, Int(converted.frameLength) >= frames,
          !cancelled() else { throw RenderError.incomplete }
    return converted
  }

  /// Frame-exact stereo PCM16 RIFF. Bounded to ten seconds by the existing
  /// renderer channel contract. A mono source is duplicated; do not silently
  /// discard channels from multichannel recordings.
  static func render(outgoing: URL, incoming: URL, startMillis: Int,
                     overlapMillis: Int, target: URL,
                     cancelled: @escaping () -> Bool = { false }) throws {
    guard (250...10_000).contains(overlapMillis), (0...1_800_000).contains(startMillis),
          target != outgoing, target != incoming else { throw RenderError.unsupported }
    let frames = rate * overlapMillis / 1000
    let a = try samples(outgoing, startMillis: startMillis, frames: frames, cancelled: cancelled)
    let b = try samples(incoming, startMillis: 0, frames: frames, cancelled: cancelled)
    guard let ap = a.floatChannelData, let bp = b.floatChannelData,
          Int(a.frameLength) >= frames, Int(b.frameLength) >= frames else { throw RenderError.incomplete }
    var data = Data()
    data.reserveCapacity(44 + frames * 4)
    func tag(_ value: String) { data.append(contentsOf: value.utf8) }
    func u16(_ value: UInt16) {
      var little = value.littleEndian
      withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }
    func u32(_ value: UInt32) {
      var little = value.littleEndian
      withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }
    tag("RIFF"); u32(UInt32(36 + frames * 4)); tag("WAVE")
    tag("fmt "); u32(16); u16(1); u16(2); u32(UInt32(rate)); u32(UInt32(rate * 4)); u16(4); u16(16)
    tag("data"); u32(UInt32(frames * 4))
    for index in 0..<frames {
      if index % 4096 == 0 && cancelled() { throw RenderError.cancelled }
      let fraction = Double(index) / Double(frames - 1)
      let outGain = cos(fraction * .pi / 2)
      let inGain = sin(fraction * .pi / 2)
      let norm = max(1.0, (outGain + inGain) / 1.25)
      for channel in 0..<2 {
        let x = Double(ap[min(channel, Int(a.format.channelCount)-1)][index])
        let y = Double(bp[min(channel, Int(b.format.channelCount)-1)][index])
        guard x.isFinite, y.isFinite else { throw RenderError.incomplete }
        let mixed = ((x * outGain + y * inGain) / norm * 32767).rounded()
        let clipped = Int16(max(-32768, min(32767, mixed)))
        u16(UInt16(bitPattern: clipped))
      }
    }
    guard !cancelled(), data.count == 44 + frames * 4 else { throw RenderError.cancelled }
    try data.write(to: target, options: .atomic)
    if cancelled() {
      try? FileManager.default.removeItem(at: target)
      throw RenderError.cancelled
    }
  }
}

/// One private job, with cancellation fenced independently of the Dart owner.
/// Platform code is compiled by iOS CI, but reached only by explicit Preview
/// build flags and a user-enabled measured DJ section plan.
final class YamPcmSectionPlugin: NSObject, FlutterPlugin {
  private final class Job {
    let id: String
    private let lock = NSLock()
    private var stopped = false
    init(_ id: String) { self.id = id }
    func cancel() { lock.lock(); stopped = true; lock.unlock() }
    var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
  }
  private let worker = DispatchQueue(label: "dev.noelka.yam.pcm-section", qos: .utility)
  private var active: Job?
  private var detached = false
  private let cache: URL
  private let folder: URL

  private init(cache: URL) {
    self.cache = cache
    self.folder = cache.appendingPathComponent("yam-transition-pcm", isDirectory: true)
    super.init()
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    guard let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
    let plugin = YamPcmSectionPlugin(cache: cache.resolvingSymlinksInPath().standardizedFileURL)
    let channel = FlutterMethodChannel(name: "dev.noelka.yam/pcm-transition", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(plugin, channel: channel)
    registrar.publish(plugin)
  }

  private func local(_ path: String?) throws -> URL {
    guard let path else { throw YamPcmSectionMixer.RenderError.unsupported }
    let url = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
    let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
    guard url.path.hasPrefix(cache.path + "/"), !url.path.hasPrefix(folder.path + "/"),
          info.isRegularFile == true, let size = info.fileSize, size > 0,
          size <= 24 * 1024 * 1024 else { throw YamPcmSectionMixer.RenderError.unsupported }
    return url
  }

  func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    detached = true
    active?.cancel()
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    // All ownership decisions are on the platform thread.
    guard let arguments = call.arguments as? [String: Any],
          let id = arguments["id"] as? String else { result(nil); return }
    if call.method == "cancel" {
      if active?.id == id { active?.cancel() }
      result(nil)
      return
    }
    guard call.method == "render" else { result(FlutterMethodNotImplemented); return }
    guard active == nil, !detached,
          let start = arguments["startMs"] as? Int,
          let overlap = arguments["overlapMs"] as? Int,
          (arguments["trimQuietOutro"] as? Bool) != true else { result(nil); return }
    do {
      let outgoing = try local(arguments["outgoing"] as? String)
      let incoming = try local(arguments["incoming"] as? String)
      let job = Job(id)
      active = job
      worker.async { [weak self] in
        guard let self else { return }
        let target = self.folder.appendingPathComponent(UUID().uuidString + ".wav")
        var succeeded = false
        do {
          guard !job.cancelled else { throw YamPcmSectionMixer.RenderError.cancelled }
          try FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
          guard self.folder.resolvingSymlinksInPath().standardizedFileURL.path == self.folder.path else {
            throw YamPcmSectionMixer.RenderError.unsupported
          }
          // Reap only old private outputs after a crashed previous run.
          let cutoff = Date().addingTimeInterval(-86_400)
          let old = try FileManager.default.contentsOfDirectory(at: self.folder,
              includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey])
          for entry in old where entry.pathExtension == "wav" {
            let info = try? entry.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey])
            if info?.isRegularFile == true, info?.isSymbolicLink != true,
               let modified = info?.contentModificationDate, modified < cutoff {
              try? FileManager.default.removeItem(at: entry)
            }
          }
          try YamPcmSectionMixer.render(outgoing: outgoing, incoming: incoming,
              startMillis: start, overlapMillis: overlap, target: target, cancelled: { job.cancelled })
          succeeded = true
        } catch { /* Optional rendering must never disturb the active player. */ }
        let success = succeeded
        DispatchQueue.main.async {
          if self.active === job { self.active = nil }
          if success && !job.cancelled && !self.detached {
            result(["path": target.path, "startMs": start])
          } else {
            try? FileManager.default.removeItem(at: target)
            if !self.detached { result(nil) }
          }
        }
      }
    } catch { result(nil) }
  }
}
