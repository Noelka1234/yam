import Testing
import UIKit
import AVFoundation
@testable import Runner

struct RunnerTests {
  @Test func playbackConfiguration() throws {
    let info = try #require(Bundle.main.infoDictionary)
    let modes = try #require(info["UIBackgroundModes"] as? [String])
    #expect(modes.contains("audio"))
    #expect(info["NSLocalNetworkUsageDescription"] != nil)
  }

  // Original constant diagnostic signals, not a recording or melody.
  private func diagnosticWav(_ url: URL, rate: Int, amplitude: Int16) throws {
    let count = rate * 4
    var data = Data()
    func tag(_ value: String) { data.append(contentsOf: value.utf8) }
    func u16(_ value: UInt16) {
      var n = value.littleEndian
      withUnsafeBytes(of: &n) { data.append(contentsOf: $0) }
    }
    func u32(_ value: UInt32) {
      var n = value.littleEndian
      withUnsafeBytes(of: &n) { data.append(contentsOf: $0) }
    }
    tag("RIFF"); u32(UInt32(36+count*2)); tag("WAVE")
    tag("fmt "); u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate*2)); u16(2); u16(16)
    tag("data"); u32(UInt32(count*2))
    for _ in 0..<count { u16(UInt16(bitPattern: amplitude)) }
    try data.write(to: url)
  }

  @Test func finiteDjPcmFramesAndCancellation() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let a = folder.appendingPathComponent("a.wav")
    let b = folder.appendingPathComponent("b.wav")
    let target = folder.appendingPathComponent("mixed.wav")
    try diagnosticWav(a, rate: 44_100, amplitude: 6_000)
    try diagnosticWav(b, rate: 48_000, amplitude: 12_000)
    let originalA = try Data(contentsOf: a), originalB = try Data(contentsOf: b)
    try YamPcmSectionMixer.render(outgoing: a, incoming: b, startMillis: 1000,
      overlapMillis: 2500, target: target)
    let file = try AVAudioFile(forReading: target, commonFormat: .pcmFormatFloat32, interleaved: false)
    #expect(file.length == 120_000)
    #expect(file.processingFormat.sampleRate == 48_000)
    #expect(file.processingFormat.channelCount == 2)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 120_000))
    try file.read(into: buffer)
    let values = try #require(buffer.floatChannelData)
    #expect(buffer.frameLength == 120_000)
    // Interior endpoints avoid the converter's finite filter settling samples.
    #expect(abs(values[0][100] - 6000.0/32768.0) < 0.02)
    #expect(abs(values[0][119_990] - 12000.0/32768.0) < 0.02)
    #expect(abs(values[0][60_000]-values[1][60_000]) < 0.001)
    #expect(values[0][60_000] > 0.25)
    let afterA = try Data(contentsOf: a), afterB = try Data(contentsOf: b)
    #expect(afterA == originalA)
    #expect(afterB == originalB)
    let rejected = folder.appendingPathComponent("rejected.wav")
    #expect(throws: YamPcmSectionMixer.RenderError.self) {
      try YamPcmSectionMixer.render(outgoing: a, incoming: b, startMillis: 3900,
        overlapMillis: 2500, target: rejected)
    }
    #expect(!FileManager.default.fileExists(atPath: rejected.path))
    #expect(throws: YamPcmSectionMixer.RenderError.self) {
      try YamPcmSectionMixer.render(outgoing: a, incoming: b, startMillis: 1000,
        overlapMillis: 2500, target: rejected, cancelled: { true })
    }
    #expect(!FileManager.default.fileExists(atPath: rejected.path))
  }
}
