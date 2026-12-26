import SwiftUI

struct DetectedServersView: View {
    @Environment(AppState.self) private var appState
    let onSetUp: (DetectedServer) -> Void

    var body: some View {
        let servers = appState.suggestedServers
        let hiddenCount = appState.hiddenServerCount

        if !servers.isEmpty || hiddenCount > 0 {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Running on This Mac")
                            .font(.title3.weight(.semibold))
                        if !servers.isEmpty {
                            Text("Dev servers that don't have a domain yet.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if hiddenCount > 0 {
                        Button("Show \(hiddenCount) Hidden") { appState.showHiddenServers() }
                            .buttonStyle(.link)
                            .font(.callout)
                    }
                }

                if !servers.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(servers) { server in
                            row(server)
                            if server.id != servers.last?.id {
                                Divider().padding(.leading, 12)
                            }
                        }
                    }
                    .background(Color.portifyCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.09))
                    }
                }
            }
        }
    }

    private func row(_ server: DetectedServer) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(server.suggestedName)
                    .font(.headline)
                Text(server.displayFolder)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .truncationMode(.middle)
                    .help(server.folder)
            }
            .lineLimit(1)

            Spacer(minLength: 8)

            Text(verbatim: "Port \(server.port)")
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Button("Hide") { appState.hideServer(server) }
                .buttonStyle(.borderless)
                .help("Stop suggesting this server")
            Button { onSetUp(server) } label: {
                Label("Add Domain", systemImage: "plus")
            }
            .buttonStyle(TintedCapsuleButtonStyle())
            .help("Give \(server.suggestedName) a domain")
        }
        .padding(12)
    }
}

private struct TintedCapsuleButtonStyle: ButtonStyle {
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                Color.accentColor.opacity(configuration.isPressed ? 0.32 : isHovering ? 0.24 : 0.15),
                in: Capsule()
            )
            .contentShape(Capsule())
            .onHover { isHovering = $0 }
    }
}
