//
//  MusoStarterApp.swift
//  MusoStarter
//
//  Created by Nicholas Wong on 5/19/26.
//

import Foundation
import SwiftUI
import UIKit
import AppIntents
import Intents
import GoogleSignIn

final class MusoAppDelegate: NSObject, UIApplicationDelegate {
    private let siriHandler = SiriMediaIntentHandler()

    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        DownloadManager.shared.handleBackgroundSessionEvents(
            identifier: identifier,
            completionHandler: completionHandler
        )
    }

    func application(_ application: UIApplication, handlerFor intent: INIntent) -> Any? {
        if intent is INPlayMediaIntent {
            return siriHandler
        }
        return nil
    }
}

@main
struct MusoStarterApp: App {
    @UIApplicationDelegateAdaptor(MusoAppDelegate.self) private var appDelegate

    init() {
        AudioSessionManager.configureForPlayback()
        MusoAppShortcuts.updateAppShortcutParameters()
    }

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .onOpenURL { GIDSignIn.sharedInstance.handle($0) }
                .onContinueUserActivity("INPlayMediaIntent") { activity in
                    guard let intent = activity.interaction?.intent as? INPlayMediaIntent else { return }
                    let query = SiriMediaIntentHandler.extractQuery(from: intent)
                    let shuffle = intent.playShuffled ?? false
                    Task { @MainActor in
                        if query.isEmpty {
                            _ = MusoPlaybackHub.shared.playDownloads(shuffled: shuffle)
                        } else {
                            _ = await MusoPlaybackHub.shared.playQuery(query)
                        }
                    }
                }
        }
    }
}
