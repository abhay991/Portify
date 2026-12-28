import SwiftUI

struct MenuBarView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    private static let rowHeight: CGFloat = 46
    private static let maxVisibleRows = 7

    private var running: [Project] {
        appState.runningProjects.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            projects
                .padding(6)
            Divider()
            footer
        }
        .frame(width: 300)
        .task { await appState.refreshPortStatuses() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                .fill(LinearGradient(
                    colors: appState.isProxyRunning
                        ? [Color(red: 0.25, green: 0.55, blue: 1), Color(red: 0.1, green: 0.35, blue: 0.9)]
                        : [Color(white: 0.55), Color(white: 0.42)],
                    startPoint: .top,
                    endPoint: .bottom
                ))
                .frame(width: 30, height: 30)
                .overlay {
                    Image(nsImage: PortifyGlyph.image)
                        .foregroundStyle(.white)
                }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text("Portify")
                    .font(.headline)
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Toggle("Proxy", isOn: Binding(
                get: { appState.isProxyRunning },
                set: { newValue in
                    guard newValue != appState.isProxyRunning else { return }
                    Task { await appState.toggleProxy() }
                }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
            .help(appState.isProxyRunning ? "Stop the proxy" : "Start the proxy")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var summary: String {
        guard appState.isProxyRunning else { return "Off. Turn on to open projects." }
        return running.count == 1 ? "1 project running" : "\(running.count) projects running"
    }

    @ViewBuilder
    private var projects: some View {
        if running.isEmpty {
            Text(appState.projects.isEmpty
                 ? "Add a project from the dashboard."
                 : "Start a dev server and it will show up here.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
        } else if running.count > Self.maxVisibleRows {
            // A ScrollView has no height of its own here and collapses, so it needs a fixed one.
            ScrollView { projectRows }
                .frame(height: Self.rowHeight * CGFloat(Self.maxVisibleRows))
        } else {
            projectRows
        }
    }

    private var projectRows: some View {
        VStack(spacing: 0) {
            ForEach(running) { project in
                MenuBarProjectRow(project: project, url: appState.url(for: project)) { open(project) }
                    .frame(height: Self.rowHeight)
                    .disabled(!appState.isProxyRunning)
            }
        }
    }

    private var footer: some View {
        HStack {
            FooterButton(title: "Open Dashboard", action: openDashboard)
            Spacer()
            FooterButton(title: "Quit") { NSApplication.shared.terminate(nil) }
        }
        .padding(6)
    }

    private func open(_ project: Project) {
        BrowserService.openURL(appState.url(for: project))
        dismiss()
    }

    private func openDashboard() {
        openWindow(id: "main")
        SystemService.activateApp()
        dismiss()
    }
}

private struct MenuBarProjectRow: View {
    let project: Project
    let url: String
    let onOpen: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false
    @State private var didCopy = false

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onOpen) {
                HStack(spacing: 10) {
                    ProjectIcon(project: project, size: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(project.name)
                            .fontWeight(.medium)
                        Text(project.domain)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .truncationMode(.middle)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 8)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open \(url)")

            Button {
                BrowserService.copyURL(url)
                didCopy = true
            } label: {
                Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isHovering || didCopy ? 1 : 0)
            .help("Copy URL")
            .accessibilityLabel("Copy URL for \(project.name)")
        }
        .padding(.horizontal, 8)
        .background(
            Color.primary.opacity(isHovering && isEnabled ? 0.1 : 0),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .onHover { isHovering = $0 }
        .task(id: didCopy) {
            guard didCopy else { return }
            try? await Task.sleep(for: .seconds(1.5))
            didCopy = false
        }
    }
}

private struct FooterButton: View {
    let title: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    Color.primary.opacity(isHovering ? 0.1 : 0),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}
