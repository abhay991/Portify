import SwiftUI

enum ProjectSheet: Identifiable {
    case add
    case edit(Project)
    case detected(DetectedServer)

    var id: String {
        switch self {
        case .add: return "add"
        case .edit(let p): return p.id.uuidString
        case .detected(let server): return server.id
        }
    }
}

enum ProjectViewStyle: String, CaseIterable, Identifiable {
    case cards, list, icons

    var id: Self { self }

    var title: String {
        switch self {
        case .cards: "Cards"
        case .list: "List"
        case .icons: "Icons"
        }
    }

    var systemImage: String {
        switch self {
        case .cards: "rectangle.grid.2x2"
        case .list: "list.bullet"
        case .icons: "square.grid.3x3"
        }
    }
}

struct ProjectListView: View {
    @Environment(AppState.self) private var appState
    let projects: [Project]
    let title: String
    var isFiltered = false

    @State private var activeSheet: ProjectSheet?
    @AppStorage("projectViewStyle") private var viewStyle = ProjectViewStyle.cards

    private let columns = [
        GridItem(.adaptive(minimum: 270, maximum: 420), spacing: 16)
    ]
    private let iconColumns = [
        GridItem(.adaptive(minimum: 124, maximum: 150), spacing: 12)
    ]

    var body: some View {
        VStack(spacing: 0) {
            if !appState.isProxyRunning {
                proxyBanner
            }
            if projects.isEmpty {
                emptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if showsDetected {
                    detectedServers.padding(24)
                }
            } else {
                projectContent
            }
        }
        .background(Color.portifyCanvas)
        .navigationTitle(title)
        .searchable(text: Binding(
            get: { appState.searchText },
            set: { appState.searchText = $0 }
        ), prompt: "Search projects…")
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .add:
                AddProjectView()
                    .environment(appState)
            case .edit(let project):
                AddProjectView(editing: project)
                    .environment(appState)
            case .detected(let server):
                AddProjectView(detected: server)
                    .environment(appState)
            }
        }
    }

    private var projectContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title)
                            .font(.largeTitle.bold())
                        Text(projects.count == 1 ? "1 project" : "\(projects.count) projects")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    viewPicker
                }

                switch viewStyle {
                case .cards:
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                        ForEach(projects) { item($0) }
                        if !isFiltered {
                            AddProjectCard { activeSheet = .add }
                        }
                    }
                case .list:
                    LazyVStack(spacing: 0) {
                        ForEach(projects) { project in
                            item(project)
                            if project.id != projects.last?.id {
                                Divider().padding(.leading, 56)
                            }
                        }
                    }
                    .background(Color.portifyCard)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.09))
                    }
                case .icons:
                    LazyVGrid(columns: iconColumns, alignment: .leading, spacing: 12) {
                        ForEach(projects) { item($0) }
                    }
                }

                if showsDetected {
                    detectedServers.padding(.top, 8)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var showsDetected: Bool { !isFiltered && appState.searchText.isEmpty }

    private var detectedServers: some View {
        DetectedServersView { activeSheet = .detected($0) }
    }

    private var viewPicker: some View {
        Picker("View", selection: $viewStyle) {
            ForEach(ProjectViewStyle.allCases) { style in
                Image(systemName: style.systemImage)
                    .accessibilityLabel(style.title)
                    .help(style.title)
                    .tag(style)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help("Show projects as cards, a list or icons")
    }

    private func item(_ project: Project) -> some View {
        ProjectCard(
            project: project,
            url: appState.url(for: project),
            portStatus: appState.portStatus(for: project),
            isSelected: appState.selectedProject?.id == project.id,
            style: viewStyle,
            onOpen: { openInBrowser(project) },
            onCopy: { copyURL(project) },
            onEdit: { activeSheet = .edit(project) }
        )
        .onTapGesture(count: 2) { openInBrowser(project) }
        .simultaneousGesture(TapGesture().onEnded {
            appState.selectedProject = project
        })
        .contextMenu { contextMenu(for: project) }
    }

    private var proxyBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("The proxy is stopped, so your domains won't load.")
            Spacer()
            Button("Start Proxy") {
                Task { await appState.toggleProxy() }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.12), ignoresSafeAreaEdges: [])
    }

    @ViewBuilder
    private var emptyState: some View {
        if !appState.searchText.isEmpty {
            ContentUnavailableView.search(text: appState.searchText)
        } else if isFiltered {
            ContentUnavailableView(
                "Nothing \(title)",
                systemImage: "tray",
                description: Text("No projects are \(title.lowercased()) right now.")
            )
        } else {
            ContentUnavailableView {
                Label("No Projects", systemImage: "rectangle.stack.badge.plus")
            } description: {
                Text("Add a project to map a .localhost domain to a local port.")
            } actions: {
                Button("Add Project") {
                    activeSheet = .add
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
    }

    @ViewBuilder
    private func contextMenu(for project: Project) -> some View {
        Button {
            openInBrowser(project)
        } label: {
            Label("Open in Browser", systemImage: "safari")
        }

        Button {
            copyURL(project)
        } label: {
            Label("Copy URL", systemImage: "doc.on.doc")
        }

        Divider()

        Button {
            activeSheet = .edit(project)
        } label: {
            Label("Edit…", systemImage: "pencil")
        }

        Button {
            Task { try? await appState.toggleProject(project) }
        } label: {
            Label(
                project.isEnabled ? "Disable" : "Enable",
                systemImage: project.isEnabled ? "pause.circle" : "play.circle"
            )
        }

        if NotificationService.isAvailable {
            Toggle("Notify When Started", isOn: Binding(
                get: { !appState.isMuted(project) },
                set: { appState.setMuted(!$0, projectID: project.id) }
            ))
        }

        Divider()

        Button(role: .destructive) {
            Task { try? await appState.deleteProject(project) }
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    private func openInBrowser(_ project: Project) {
        guard let url = URL(string: appState.url(for: project)) else { return }
        NSWorkspace.shared.open(url)
    }

    private func copyURL(_ project: Project) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(appState.url(for: project), forType: .string)
    }
}

struct ProjectCard: View {
    let project: Project
    let url: String
    let portStatus: PortStatus
    let isSelected: Bool
    let style: ProjectViewStyle
    let onOpen: () -> Void
    let onCopy: () -> Void
    let onEdit: () -> Void

    @State private var isHovering = false
    @State private var didCopy = false

    private var statusColor: Color {
        if !project.isEnabled { return .secondary }
        switch portStatus {
        case .running: return .green
        case .stopped: return .orange
        case .unreachable: return .red
        case .proxyError: return .red
        }
    }

    private var statusLabel: String {
        if !project.isEnabled { return "Disabled" }
        switch portStatus {
        case .running: return "Running"
        case .stopped: return "Stopped"
        case .unreachable: return "Unreachable"
        case .proxyError: return "Error"
        }
    }

    var body: some View {
        content
            .onHover { isHovering = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovering)
            .task(id: didCopy) {
                guard didCopy else { return }
                try? await Task.sleep(for: .seconds(1.5))
                didCopy = false
            }
    }

    @ViewBuilder
    private var content: some View {
        switch style {
        case .cards: card
        case .list: row
        case .icons: tile
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ProjectIcon(project: project, size: 44)
                nameAndDomain
                Spacer(minLength: 0)
            }

            HStack(spacing: 10) {
                status
                port
                Spacer(minLength: 8)
                actions
            }
            .font(.callout)
            .lineLimit(1)
        }
        .padding(16)
        .background(
            Color.portifyCard,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isSelected ? Color.accentColor : Color.primary.opacity(isHovering ? 0.22 : 0.09),
                    lineWidth: isSelected ? 2 : 1
                )
        }
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var row: some View {
        HStack(spacing: 12) {
            ProjectIcon(project: project, size: 32)
            nameAndDomain
                .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                status
                    .frame(width: 90, alignment: .leading)
                port
                    .frame(width: 76, alignment: .leading)
                actions
            }
            .font(.callout)
            .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(selectionFill)
        .contentShape(Rectangle())
    }

    private var tile: some View {
        VStack(spacing: 10) {
            ProjectIcon(project: project, size: 60)
            VStack(spacing: 3) {
                HStack(spacing: 5) {
                    statusDot
                        .accessibilityLabel(statusLabel)
                    Text(project.name)
                        .font(.headline)
                }
                Text(project.domain)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .truncationMode(.middle)
            }
            .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(selectionFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .help("\(statusLabel), port \(String(project.port)). Double-click to open.")
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Open", onOpen)
    }

    private var selectionFill: Color {
        isSelected ? Color.accentColor.opacity(0.2) : Color.primary.opacity(isHovering ? 0.06 : 0)
    }

    private var nameAndDomain: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(project.name)
                .font(.headline)
            Text(project.domain)
                .font(.callout)
                .foregroundStyle(.secondary)
                .truncationMode(.middle)
                .help(url)
        }
        .lineLimit(1)
    }

    private var statusDot: some View {
        Circle()
            .fill(statusColor)
            .frame(width: 7, height: 7)
    }

    private var status: some View {
        HStack(spacing: 6) {
            statusDot
            Text(statusLabel)
        }
    }

    private var port: some View {
        Text(verbatim: "Port \(project.port)")
            .foregroundStyle(.secondary)
            .monospacedDigit()
    }

    private var actions: some View {
        HStack(spacing: 6) {
            iconButton("Edit", systemImage: "pencil", action: onEdit)
            iconButton(
                didCopy ? "Copied" : "Copy URL",
                systemImage: didCopy ? "checkmark" : "doc.on.doc"
            ) {
                onCopy()
                didCopy = true
            }
            Button("Open", action: onOpen)
                .disabled(!project.isEnabled)
                .help("Open \(url)")
        }
        .fixedSize()
    }

    private func iconButton(_ label: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct AddProjectCard: View {
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Label("Add Project", systemImage: "plus")
                .font(.headline)
                .foregroundStyle(isHovering ? .primary : .secondary)
                .frame(maxWidth: .infinity, minHeight: 114)
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            Color.primary.opacity(isHovering ? 0.35 : 0.18),
                            style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                        )
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

extension Color {
    /// Neutral surfaces: the system window background picks up the wallpaper's tint.
    static let portifyCanvas = dynamic(light: 0.96, dark: 0.11)
    static let portifyCard = dynamic(light: 1.0, dark: 0.16)

    private static func dynamic(light: CGFloat, dark: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(white: isDark ? dark : light, alpha: 1)
        })
    }
}
