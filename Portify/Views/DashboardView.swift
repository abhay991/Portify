import SwiftUI

enum SidebarSection: Hashable {
    case allProjects
    case running
    case stopped
    case domainEndings
    case settings
}

struct DashboardView: View {
    @Environment(AppState.self) private var appState
    @State private var selectedSection: SidebarSection? = .allProjects
    @State private var showingAddSheet = false
    @State private var columnVisibility = NavigationSplitViewVisibility.all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } detail: {
            detail
        }
        .sheet(isPresented: $showingAddSheet) {
            AddProjectView()
                .environment(appState)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showingAddSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .keyboardShortcut("n", modifiers: .command)
                .help("Add Project (⌘N)")
            }
        }
        .sheet(item: Bindable(appState).serverToAdd) { server in
            AddProjectView(detected: server)
                .environment(appState)
        }
    }

    private var sidebar: some View {
        List(selection: $selectedSection) {
            Section("Projects") {
                Label("All Projects", systemImage: "square.grid.2x2")
                    .badge(appState.projects.count)
                    .tag(SidebarSection.allProjects)
                Label("Running", systemImage: "play.circle")
                    .badge(appState.runningProjects.count)
                    .tag(SidebarSection.running)
                Label("Stopped", systemImage: "stop.circle")
                    .badge(appState.stoppedProjects.count)
                    .tag(SidebarSection.stopped)
            }

            Section("App") {
                Label("Domain Endings", systemImage: "globe")
                    .badge(DomainExtension.builtIn.count + appState.customExtensions.count)
                    .tag(SidebarSection.domainEndings)
                Label("Settings", systemImage: "gearshape")
                    .tag(SidebarSection.settings)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) { proxyStatus }
    }

    private var proxyStatus: some View {
        VStack(spacing: 0) {
            Divider()
            Toggle(isOn: Binding(
                get: { appState.isProxyRunning },
                set: { newValue in
                    guard newValue != appState.isProxyRunning else { return }
                    Task { await appState.toggleProxy() }
                }
            )) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Proxy")
                        .font(.callout.weight(.medium))
                    Text(appState.isProxyRunning ? "Running" : "Stopped")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch selectedSection {
        case .allProjects:
            ProjectListView(projects: appState.filteredProjects, title: "All Projects")
                .environment(appState)
        case .running:
            ProjectListView(projects: matchingSearch(appState.runningProjects), title: "Running", isFiltered: true)
                .environment(appState)
        case .stopped:
            ProjectListView(projects: matchingSearch(appState.stoppedProjects), title: "Stopped", isFiltered: true)
                .environment(appState)
        case .domainEndings:
            DomainEndingsView()
                .environment(appState)
        case .settings:
            SettingsView()
                .environment(appState)
        case nil:
            ContentUnavailableView("Select a Section", systemImage: "sidebar.left", description: Text("Choose a section from the sidebar."))
        }
    }

    private func matchingSearch(_ projects: [Project]) -> [Project] {
        let ids = Set(projects.map(\.id))
        return appState.filteredProjects.filter { ids.contains($0.id) }
    }
}
