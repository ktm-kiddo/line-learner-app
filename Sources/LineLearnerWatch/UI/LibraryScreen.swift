import SwiftUI
import LineLearnerCore

/// The scripts on your iPhone, here too, and any rehearsal under way.
struct LibraryScreen: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        let store = model.store
        Group {
            if store.scripts.isEmpty {
                EmptyLibrary(hasSynced: store.hasSynced, incoming: store.incoming)
            } else {
                List {
                    if let script = model.rehearsingHere {
                        NavigationLink(value: Route.player) {
                            NowRehearsingRow(script: script, remote: model.local.state, place: "Here")
                        }
                        .listRowBackground(RoundedRectangle(cornerRadius: 16).fill(Theme.accent.opacity(0.28)))
                    }
                    if let script = model.nowRehearsing, let remote = model.remote {
                        NavigationLink(value: Route.remote) {
                            NowRehearsingRow(script: script, remote: remote, place: "on iPhone")
                        }
                        .listRowBackground(RoundedRectangle(cornerRadius: 16).fill(Theme.accent.opacity(0.28)))
                    }
                    Section {
                        ForEach(store.scripts) { script in
                            NavigationLink(value: Route.script(script.id)) { ScriptRow(script: script) }
                        }
                    } footer: {
                        if store.incoming > 0 {
                            Label("\(counted(store.incoming, "more script")) on the way from your iPhone", systemImage: "arrow.down.circle")
                        }
                    }
                }
            }
        }
        .navigationTitle("Greenroom")
    }
}

/// A script in the library: its title, and who you play in it.
struct ScriptRow: View {
    let script: Script

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(script.title)
                .font(.system(.headline, design: .serif))
                .lineLimit(2)
            let roles = script.myRoles
            if roles.isEmpty {
                Text("Choose your part")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 5) {
                    CharacterAvatar(character: roles[0], size: 16)
                    Text(roles.map(\.displayName).joined(separator: ", "))
                        .foregroundStyle(Theme.ink(for: roles[0]))
                        .lineLimit(1)
                    Text("· \(counted(script.myLineCount, "line"))")
                        .foregroundStyle(.secondary)
                        .layoutPriority(1)
                }
                .font(.footnote)
            }
        }
        .padding(.vertical, 2)
    }
}

/// A rehearsal under way, on this watch or on the iPhone: tap for its controls.
struct NowRehearsingRow: View {
    let script: Script
    let remote: RemoteState
    /// "Here", "on iPhone".
    let place: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: remote.isYourLine ? "mic.fill" : "waveform")
                .font(.system(size: 17, weight: .semibold))
                .symbolEffect(.variableColor.iterative, isActive: remote.isActive)
                .foregroundStyle(remote.isYourLine ? Theme.go : .white)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(remote.isYourLine ? "Your Line" : remote.isActive ? "Rehearsing \(place)" : "Paused \(place)")
                    .font(.caption2.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(.white.opacity(0.75))
                Text(script.title)
                    .font(.system(.headline, design: .serif))
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Nothing here yet: say where scripts come from, and whether they're coming.
struct EmptyLibrary: View {
    let hasSynced: Bool
    let incoming: Int

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                Image(systemName: incoming > 0 ? "arrow.down.circle" : hasSynced ? "theatermasks" : "iphone.gen3.radiowaves.left.and.right")
                    .font(.system(size: 34))
                    .foregroundStyle(Theme.accent.gradient)
                    .symbolEffect(.pulse, isActive: incoming > 0 || !hasSynced)
                    .padding(.bottom, 2)
                Text(incoming > 0 ? "Scripts on the Way" : hasSynced ? "No Scripts" : "Waiting for iPhone")
                    .font(.headline)
                Text(incoming > 0 ? "\(counted(incoming, "script")) coming from your iPhone."
                     : hasSynced ? "Scripts you add to Greenroom on your iPhone appear here."
                     : "Open Greenroom on your iPhone and your scripts will appear here.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
        }
    }
}
