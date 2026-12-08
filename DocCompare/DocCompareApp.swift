import SwiftUI
import Foundation

@main
struct DocCompareApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 980, minHeight: 640)
        }
        .defaultSize(width: 1280, height: 820)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("关于 DocCompare") {
                    NotificationCenter.default.post(name: .docCompareShowAbout, object: nil)
                }
            }
            CommandGroup(replacing: .help) {
                Button("联系方式：e24@foxmail.com") {
                    NotificationCenter.default.post(name: .docCompareShowAbout, object: nil)
                }
            }
        }
    }
}
