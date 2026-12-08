import Foundation
import PotteryKit

/// CI screenshots: `SIMCTL_CHILD_SCREENSHOT_SCENE=<scene> xcrun simctl launch …` starts the app
/// in a fresh, signed-out library with demo pots, showing one scene. Never set in normal use.
enum Screenshots {
  static let scene: String? = ProcessInfo.processInfo.environment["SCREENSHOT_SCENE"]

  static func libraryURL() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("screenshot-\(UUID().uuidString).json")
  }

  @MainActor static func seed(_ library: Library) {
    func pot(_ name: String, _ p: [(Double, Double)]) -> Design {
      var d = Design.default
      d.name = name
      d.pts = Geometry.withAutoHandles(p)
      return d
    }
    let closed = pot("Closed form", [(3, 0), (6, 5), (5, 11), (0, 12)])
    let curl = pot("Rim below the shoulder", [(3.5, 0), (6, 6), (4.5, 10.5), (3, 8.5)])
    let bowl = pot("Bowl", [(3, 0), (7, 2.5), (9.5, 6), (10, 7.5)])
    var bigBowl = pot("Big bowl", [(3.5, 0), (8, 2.8), (11, 7), (11.8, 9)])
    bigBowl.wall = 0.6; bigBowl.floor = 0.8; bigBowl.trim = 60
    bigBowl.addTrimOutline()
    // the last one created is shown by the editor scenes
    let first: Design = switch scene {
    case "closed": closed
    case "trim": bigBowl
    default: curl
    }
    for d in [bowl, first == closed ? curl : closed, first] { _ = library.create(d) }
  }

  /// The design an editor scene opens, or nil for library scenes.
  static var opensEditor: Bool { scene == "closed" || scene == "curl" || scene == "tools" || scene == "trim" || scene == "sizes" }
  static var deleteDialog: Bool { scene == "delete" }
}
