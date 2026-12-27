import SwiftUI

@main
struct MaasSignApp: App {
    @StateObject private var pluginManager = PluginManager.shared
    @StateObject private var taskDiagnostics = TaskDiagnostics.shared
    @StateObject private var crashDiagnostics = CrashDiagnostics.shared

    init() {
        GlassChrome.applyNavigationBar()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(pluginManager)
                .environmentObject(taskDiagnostics)
                .environmentObject(crashDiagnostics)
        }
    }
}
