import Testing
import UIKit

struct RunnerTests {
  @Test func playbackConfiguration() throws {
    let info = try #require(Bundle.main.infoDictionary)
    let modes = try #require(info["UIBackgroundModes"] as? [String])
    #expect(modes.contains("audio"))
    #expect(info["NSLocalNetworkUsageDescription"] != nil)
  }
}
