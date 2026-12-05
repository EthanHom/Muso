import Foundation
import SwiftUI

struct WatchPlaylistsView: View {
    @ObservedObject var session: WatchSessionClient

    var body: some View {
        NavigationStack {
            List {
                if session.downloadCount > 0 {
                    Section("Offline") {
                        Button {
                            session.sendCommand("playDownloads", extra: ["shuffled": true])
                        } label: {
                            Label("Shuffle Offline (\(session.downloadCount))", systemImage: "arrow.down.circle.fill")
                        }
                    }
                }

                if !session.playlists.isEmpty {
                    Section("Playlists") {
                        ForEach(session.playlists) { playlist in
                            Button {
                                session.sendCommand("playPlaylist", extra: ["playlistID": playlist.id])
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(playlist.name).lineLimit(1)
                                    Text("\(playlist.count) songs")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                if !session.upcoming.isEmpty {
                    Section("Up Next") {
                        ForEach(session.upcoming) { item in
                            Button {
                                session.sendCommand("playQueueEntry", extra: ["entryID": item.id])
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title).lineLimit(1)
                                    if !item.artist.isEmpty {
                                        Text(item.artist)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Muso")
        }
    }
}
