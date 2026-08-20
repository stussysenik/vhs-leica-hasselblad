import SwiftUI

@main
struct EmulsionApp: App {
    var body: some Scene {
        WindowGroup {
            // Optional deep-launch for QA: `-instrument <id>` opens that tool.
            let deepLaunch = launchInstrumentID()
            GalleryView(initialInstrumentID: deepLaunch)
        }
    }

    private func launchInstrumentID() -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-instrument"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
}
