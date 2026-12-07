import Foundation
import SwiftUI

@main
struct MusoWatchApp: App {
    @StateObject private var session = WatchSessionClient()

    var body: some Scene {
        WindowGroup {
            TabView {
                WatchNowPlayingView(session: session)
                WatchPlaylistsView(session: session)
            }
            .tabViewStyle(.verticalPage)
            .onAppear { session.activate() }
        }
    }
}
