import Foundation
import SwiftUI

struct ScrobblingSettingsView: View {
    @ObservedObject var scrobbler: ScrobbleService = ScrobbleService.shared
    @State private var lbTokenInput = ""
    @State private var lfmApiKeyInput = ""
    @State private var lfmSecretInput = ""
    @State private var lfmSessionInput = ""
    @State private var notice: String?

    var body: some View {
        Form {
            if let notice {
                Section {
                    Text(notice).font(.footnote).foregroundStyle(HomePalette.coral)
                }
            }

            if let status = scrobbler.lastScrobbleStatus {
                Section("Recent activity") {
                    Text(status).font(.footnote).foregroundStyle(.secondary)
                }
            }

            Section {
                Toggle("Enable ListenBrainz scrobbling", isOn: $scrobbler.listenBrainzEnabled)
                    .disabled(!scrobbler.hasListenBrainzToken)
                LabeledContent("User token", value: scrobbler.hasListenBrainzToken ? "Saved in Keychain" : "Not set")
                SecureField("Paste ListenBrainz user token", text: $lbTokenInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                HStack {
                    Button("Save Token") {
                        scrobbler.saveListenBrainzToken(lbTokenInput)
                        lbTokenInput = ""
                        notice = "ListenBrainz token saved securely in iOS Keychain."
                    }
                    .disabled(lbTokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if scrobbler.hasListenBrainzToken {
                        Spacer()
                        Button("Clear", role: .destructive) {
                            scrobbler.clearListenBrainzToken()
                            notice = "ListenBrainz token removed."
                        }
                    }
                }
            } header: {
                Text("ListenBrainz")
            } footer: {
                Text("Find your User Token in ListenBrainz Profile Settings. Tokens are stored exclusively in the iOS Keychain and sent over HTTPS.")
            }

            Section {
                Toggle("Enable Last.fm scrobbling", isOn: $scrobbler.lastFMEnabled)
                    .disabled(!scrobbler.hasLastFMCredentials)
                LabeledContent("Credentials", value: scrobbler.hasLastFMCredentials ? "Saved in Keychain" : "Not set")
                SecureField("Last.fm API Key", text: $lfmApiKeyInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Last.fm Shared Secret", text: $lfmSecretInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Last.fm Session Key (sk)", text: $lfmSessionInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                HStack {
                    Button("Save Credentials") {
                        scrobbler.saveLastFMCredentials(
                            apiKey: lfmApiKeyInput,
                            apiSecret: lfmSecretInput,
                            sessionKey: lfmSessionInput
                        )
                        lfmApiKeyInput = ""
                        lfmSecretInput = ""
                        lfmSessionInput = ""
                        notice = "Last.fm credentials saved securely in iOS Keychain."
                    }
                    .disabled(
                        lfmApiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || lfmSecretInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || lfmSessionInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                    if scrobbler.hasLastFMCredentials {
                        Spacer()
                        Button("Clear", role: .destructive) {
                            scrobbler.clearLastFMCredentials()
                            notice = "Last.fm credentials removed."
                        }
                    }
                }
            } header: {
                Text("Last.fm")
            } footer: {
                Text("Uses your own Last.fm API credentials stored securely in iOS Keychain. No third-party keys are embedded in Muso.")
            }
        }
        .navigationTitle("Scrobbling")
        .navigationBarTitleDisplayMode(.inline)
    }
}
