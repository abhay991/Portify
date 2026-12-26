import SwiftUI

struct AddProjectView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let editing: Project?

    @State private var name = ""
    @State private var domainPrefix = ""
    @State private var port = ""
    @State private var host = "127.0.0.1"
    @State private var description = ""
    @State private var showAdvanced = false
    @State private var isHoveringAdvanced = false
    private static let advancedID = "advanced"
    @State private var domainExtension = DomainExtension.localhost
    @State private var isDuplicate = false
    @State private var isSaving = false

    private let detected: DetectedServer?

    init(editing: Project? = nil, detected: DetectedServer? = nil) {
        self.editing = editing
        self.detected = detected
    }

    private var isEditing: Bool { editing != nil }

    private var fullDomain: String {
        let prefix = domainPrefix.trimmingCharacters(in: .whitespaces).lowercased()
        guard !prefix.isEmpty else { return "" }
        return prefix + domainExtension.rawValue
    }

    private var previewURL: String {
        guard !fullDomain.isEmpty else { return "" }
        return "http://\(fullDomain)"
    }

    private var portNumber: Int? {
        Int(port)
    }

    private var isValid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty &&
        !domainPrefix.trimmingCharacters(in: .whitespaces).isEmpty &&
        portNumber != nil &&
        (1...65535).contains(portNumber ?? 0) &&
        !isDuplicate
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            formContent
            Divider()
            footer
        }
        .frame(width: 460)
        .onAppear(perform: populateFromEditing)
        .task(id: fullDomain) {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await checkDuplicate()
        }
    }

    private var header: some View {
        HStack {
            Text(isEditing ? "Edit Project" : "New Project")
                .font(.headline)
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .font(.title3)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.escape, modifiers: [])
        }
        .padding(16)
    }

    private var formContent: some View {
        ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    FormField(label: "Name") {
                        TextField("My App", text: $name)
                            .textFieldStyle(.roundedBorder)
                    }

                    FormField(label: "Domain") {
                        HStack(spacing: 0) {
                            TextField("myapp", text: Binding(
                                get: { domainPrefix },
                                set: { domainPrefix = $0.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" } }
                            ))
                                .textFieldStyle(.roundedBorder)
                            DomainExtensionPicker(selection: $domainExtension)
                                .labelsHidden()
                                .frame(width: 150)
                        }

                        AddDomainExtensionButton { domainExtension = $0 }
                            .buttonStyle(.link)
                            .font(.callout)

                        if domainExtension.requiresSetup {
                            Text(domainExtension.detail)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            DomainSetupNotice(domainExtension: domainExtension)
                        }

                        if isDuplicate {
                            Label("This domain is already in use", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }

                    FormField(label: "Port") {
                        TextField("3000", text: Binding(
                            get: { port },
                            set: { port = $0.filter(\.isNumber) }
                        ))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 100)

                        if let p = portNumber, !(1...65535).contains(p) {
                            Label("Port must be 1–65535", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }

                    if !previewURL.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "globe")
                                .foregroundStyle(.blue)
                            Text(previewURL)
                                .font(.subheadline.monospaced())
                                .foregroundStyle(.blue)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    }

                    FormField(label: "Description") {
                        TextField("Optional description…", text: $description, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(2...4)
                    }

                    advancedSection
                        .id(Self.advancedID)
                }
                .padding(16)
            }
            .frame(height: 430)
            .onChange(of: showAdvanced) { _, isOpen in
                guard isOpen else { return }
                withAnimation { scroller.scrollTo(Self.advancedID, anchor: .bottom) }
            }
        }
    }

    private var advancedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Not a DisclosureGroup: on macOS only its small arrow responds to clicks.
            Button {
                withAnimation(.easeOut(duration: 0.15)) { showAdvanced.toggle() }
            } label: {
                HStack {
                    Text("Advanced")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(showAdvanced ? 90 : 0))
                }
                .padding(10)
                .background(
                    Color.primary.opacity(isHoveringAdvanced ? 0.1 : 0.05),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHoveringAdvanced = $0 }
            .accessibilityValue(showAdvanced ? "Expanded" : "Collapsed")

            if showAdvanced {
                FormField(label: "Server address") {
                    TextField("127.0.0.1", text: $host)
                        .textFieldStyle(.roundedBorder)
                    Text("Where your dev server runs. Leave this as it is unless your server uses a different address.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Spacer()
            Button("Cancel") {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)

            Button(isEditing ? "Save Changes" : "Add Project") {
                Task { await save() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(!isValid || isSaving)
            .keyboardShortcut(.defaultAction)
        }
        .padding(16)
    }

    private func populateFromEditing() {
        guard let project = editing else {
            domainExtension = appState.settings.defaultExtension
            if let detected {
                name = detected.suggestedName
                domainPrefix = detected.suggestedDomainPrefix
                port = String(detected.port)
                host = detected.host
            }
            return
        }
        name = project.name
        port = String(project.port)
        host = project.host
        description = project.description ?? ""

        let domain = project.domain
        if let match = DomainExtension.matching(domain) {
            domainPrefix = String(domain.dropLast(match.rawValue.count))
            domainExtension = match
        } else {
            domainPrefix = domain
        }
    }

    private func checkDuplicate() async {
        let domain = fullDomain
        guard !domain.isEmpty else {
            isDuplicate = false
            return
        }
        isDuplicate = await appState.isDomainTaken(domain, excluding: editing?.id)
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }

        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        let trimmedHost = host.trimmingCharacters(in: .whitespaces)
        let serverHost = trimmedHost.isEmpty ? "127.0.0.1" : trimmedHost
        let trimmedDesc = description.trimmingCharacters(in: .whitespaces)

        if let existing = editing {
            var updated = existing
            updated.name = trimmedName
            updated.domain = fullDomain
            updated.host = serverHost
            updated.port = portNumber ?? existing.port
            updated.protocolType = "http" // The proxy doesn't serve HTTPS yet.
            updated.description = trimmedDesc.isEmpty ? nil : trimmedDesc
            try? await appState.updateProject(updated)
        } else {
            let project = Project(
                name: trimmedName,
                domain: fullDomain,
                host: serverHost,
                port: portNumber ?? 3000,
                description: trimmedDesc.isEmpty ? nil : trimmedDesc
            )
            try? await appState.addProject(project)
        }
        dismiss()
    }
}

private struct FormField<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            content
        }
    }
}
