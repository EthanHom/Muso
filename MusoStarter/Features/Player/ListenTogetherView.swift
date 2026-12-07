import Foundation
import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreGraphics
import UIKit

struct ListenTogetherView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var service: ListenTogetherService = ListenTogetherService.shared
    @ObservedObject var player: AVPlayerService
    @State private var joinCodeInput = ""

    var body: some View {
        NavigationStack {
            Form {
                if service.isActive {
                    Section("Active Room") {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(service.role == .hosting ? "Hosting Room" : "Joined Room")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text(service.roomCode)
                                    .font(.largeTitle.bold().monospaced())
                                    .foregroundStyle(HomePalette.coral)
                            }
                            Spacer()
                            if let qr = generateQRCode(from: "muso://listen/\(service.roomCode)") {
                                Image(uiImage: qr)
                                    .interpolation(.none)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 96, height: 96)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                        }
                        .padding(.vertical, 4)

                        if let status = service.statusMessage {
                            Text(status).font(.footnote).foregroundStyle(.secondary)
                        }

                        if !service.connectedPeers.isEmpty {
                            ForEach(service.connectedPeers, id: \.self) { peer in
                                Label(peer, systemImage: "iphone")
                            }
                        }

                        if service.role == .hosting, let current = player.queueStore.current {
                            Button {
                                service.broadcastPlayback(
                                    video: current.video,
                                    isPlaying: player.isPlaying,
                                    elapsedTime: player.elapsedTime
                                )
                            } label: {
                                Label("Sync Current Track Now", systemImage: "arrow.triangle.2.circlepath")
                            }
                            .disabled(service.connectedPeers.isEmpty)
                        }

                        Button("Leave Room", role: .destructive) {
                            service.leaveRoom()
                        }
                    }
                } else {
                    Section {
                        Button {
                            MusoHaptics.trigger()
                            service.startHosting()
                        } label: {
                            Label("Start a Listening Room", systemImage: "person.2.wave.2.fill")
                                .font(.headline)
                        }
                    } header: {
                        Text("Host")
                    } footer: {
                        Text("Creates an encrypted local peer-to-peer room over Wi-Fi / Bluetooth. Listeners sync automatically with your playback.")
                    }

                    Section("Join a Room") {
                        TextField("4-character room code (e.g. K7M2)", text: $joinCodeInput)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .font(.body.monospaced())
                        Button("Join Room") {
                            MusoHaptics.trigger()
                            service.joinRoom(code: joinCodeInput)
                        }
                        .disabled(joinCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).count != 4)

                        if let status = service.statusMessage {
                            Text(status).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Listen Together")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func generateQRCode(from string: String) -> UIImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
