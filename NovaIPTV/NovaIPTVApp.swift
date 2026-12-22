import SwiftUI
import AVFoundation

@main
struct NovaIPTVApp: App {
    @StateObject private var store = AppStore.shared
    @StateObject private var ratings = RatingService.shared

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if store.account == nil { LoginView() } else { HomeView() }
            }
            .environmentObject(store)
            .environmentObject(ratings)
            .preferredColorScheme(.dark)
            .tint(Color(red: 0.31, green: 0.55, blue: 1))
        }
    }
}
