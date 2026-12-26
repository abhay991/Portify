import SwiftUI

struct ProjectDetailView: View {
    @Environment(AppState.self) private var appState
    let project: Project

    @State private var showingEditSheet = false

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                headerCard
                detailsCard
                actionsCard
            }
            .padding(24)
            .frame(maxWidth: 600)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle(project.name)
        .sheet(isPresented: $showingEditSheet) {
            AddProjectView(editing: project)
                .environment(appState)
        }
    }

    private var headerCard: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(project.isEnabled
                            ? Color.green.opacity(0.15)
                            : Color.secondary.opacity(0.1))
                        .frame(width: 48, height: 48)
                    Text(String(project.name.prefix(1)).uppercased())
                        .font(.title2)
                        .fontWeight(.bold)
                        .foregroundStyle(project.isEnabled ? .green : .secondary)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(project.name)
                        .font(.title2)
                        .fontWeight(.semibold)

                    HStack(spacing: 6) {
                        Circle()
                            .fill(project.isEnabled ? Color.green : Color.secondary)
                            .frame(width: 7, height: 7)
                        Text(project.isEnabled ? "Running" : "Stopped")
                            .font(.subheadline)
                            .foregroundStyle(project.isEnabled ? .green : .secondary)
                    }
                }

                Spacer()
            }

            Button {
                if let url = URL(string: project.url) {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                HStack {
                    Image(systemName: "link")
                    Text(project.url)
                        .lineLimit(1)
                }
                .font(.subheadline)
                .foregroundStyle(.blue)
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                if hovering {
                    NSCursor.pointingHand.push()
                } else {
                    NSCursor.pop()
                }
            }
        }
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(.separator, lineWidth: 0.5)
        )
    }

    private var detailsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Details")
                .font(.headline)
                .padding(.bottom, 12)

            DetailRow(label: "Domain", value: project.domain)
            Divider().padding(.vertical, 8)
            DetailRow(label: "Destination", value: "\(project.host):\(String(project.port))")
            Divider().padding(.vertical, 8)
            DetailRow(label: "Protocol", value: project.protocolType.uppercased())

            if let desc = project.description, !desc.isEmpty {
                Divider().padding(.vertical, 8)
                DetailRow(label: "Description", value: desc)
            }

            Divider().padding(.vertical, 8)
            DetailRow(
                label: "Created",
                value: project.createdAt.formatted(date: .abbreviated, time: .shortened)
            )
        }
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(.separator, lineWidth: 0.5)
        )
    }

    private var actionsCard: some View {
        HStack(spacing: 12) {
            Button {
                if let url = URL(string: project.url) {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                Label("Open in Browser", systemImage: "safari")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(project.url, forType: .string)
            } label: {
                Label("Copy URL", systemImage: "doc.on.doc")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)

            Button {
                showingEditSheet = true
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)

            Spacer()

            Button {
                Task { try? await appState.toggleProject(project) }
            } label: {
                Label(
                    project.isEnabled ? "Disable" : "Enable",
                    systemImage: project.isEnabled ? "pause.circle.fill" : "play.circle.fill"
                )
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .tint(project.isEnabled ? .orange : .green)
        }
    }
}

private struct DetailRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: 100, alignment: .trailing)
            Text(value)
                .font(.subheadline)
                .textSelection(.enabled)
            Spacer()
        }
    }
}
