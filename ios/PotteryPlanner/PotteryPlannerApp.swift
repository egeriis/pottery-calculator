import SwiftUI

@main
struct PotteryPlannerApp: App {
  @State private var model = AppModel()
  @Environment(\.scenePhase) private var scenePhase

  var body: some Scene {
    WindowGroup {
      LibraryView()
        .environment(model)
        .tint(Color.clay)
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { Task { await model.syncNow() } }
    }
  }
}

extension Color {
  static let clay = Color(red: 0.725, green: 0.376, blue: 0.227)       // #b9603a
  static let clayFill = Color(red: 0.922, green: 0.749, blue: 0.659)   // #ebbfa8
  static let water = Color(red: 0.31, green: 0.561, blue: 0.749)       // #4f8fbf
}
