import SwiftUI
import AVFoundation

@main
struct NovaIPTVApp: App {
    @StateObject private var store = AppStore.shared
    @StateObject private var ratings = RatingService.shared

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        // Afiş önbelleği: kaydırma akıcı, ikinci açılışta resimler anında
        URLCache.shared = URLCache(memoryCapacity: 64 * 1024 * 1024, diskCapacity: 300 * 1024 * 1024)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if store.account == nil { LoginView() } else { HomeView() }
            }
            .environmentObject(store)
            .environmentObject(ratings)
            .environmentObject(UserStore.shared)
            .preferredColorScheme(.dark)
            .tint(Color(red: 0.31, green: 0.55, blue: 1))
        }
    }
}
