import Foundation
import SwiftUI

struct WatchNowPlayingView: View {
    @ObservedObject var session: WatchSessionClient

    var body: some View {
        VStack(spacing: 10) {
            VStack(spacing: 2) {
                Text(session.title)
                    .font(.headline)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                if !session.artist.isEmpty {
                    Text(session.artist)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            HStack(spacing: 16) {
                Button {
                    session.sendCommand("previous")
                } label: {
                    Image(systemName: "backward.end.fill")
                }
                .buttonStyle(.plain)

                Button {
                    session.sendCommand("toggle")
                } label: {
                    Image(systemName: session.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 38))
                        .foregroundStyle(Color.pink)
                }
                .buttonStyle(.plain)

                Button {
                    session.sendCommand("next")
                } label: {
                    Image(systemName: "forward.end.fill")
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 18) {
                Button {
                    session.sendCommand("shuffle")
                } label: {
                    Image(systemName: "shuffle")
                        .foregroundStyle(session.isShuffled ? .pink : .secondary)
                }
                .buttonStyle(.plain)

                Button {
                    session.sendCommand("like")
                } label: {
                    Image(systemName: session.isLiked ? "heart.fill" : "heart")
                        .foregroundStyle(session.isLiked ? .pink : .secondary)
                }
                .buttonStyle(.plain)

                Button {
                    session.sendCommand("repeat")
                } label: {
                    Image(systemName: session.repeatMode == "one" ? "repeat.1" : "repeat")
                        .foregroundStyle(session.repeatMode == "off" ? .secondary : .pink)
                }
                .buttonStyle(.plain)
            }
            .font(.caption)
        }
        .padding(.horizontal, 8)
    }
}
