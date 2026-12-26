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
    @State private var isAddingEnding = false
    @FocusState private var focus: Field?

    private enum Field {
        case name, domain, port, description, host
    }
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
        VStack(alignment: .leading, spacing: 0) {
            preview
                .padding(24)
            Divider()
            fields
                .padding(24)
            Divider()
            footer
        }
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.portifyCanvas)
        .onAppear(perform: populateFromEditing)
        .task(id: fullDomain) {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await checkDuplicate()
        }
    }

    // MARK: - Preview

    /// Shows the project as it will look, updating as the user types.
    private var preview: some View {
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        return HStack(spacing: 14) {
            ProjectIcon(project: Project(name: trimmedName, domain: fullDomain, port: portNumber ?? 0), size: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(trimmedName.isEmpty ? (isEditing ? "Edit Project" : "New Project") : trimmedName)
                    .font(.title2.bold())
                Text(previewURL.isEmpty ? "Give your dev server a name" : previewURL)
                    .foregroundStyle(previewURL.isEmpty ? Color.secondary : Color.accentColor)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    // MARK: - Fields

    private var fields: some View {
        VStack(alignment: .leading, spacing: 18) {
            FormField(label: "Name") {
                TextField("My App", text: $name)
                    .focused($focus, equals: .name)
                    .fieldBox(isFocused: focus == .name)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 12) {
                    FormField(label: "Domain") { domainField }
                    FormField(label: "Port") {
                        TextField("3000", text: Binding(
                            get: { port },
                            set: { port = $0.filter(\.isNumber) }
                        ))
                        .monospacedDigit()
                        .focused($focus, equals: .port)
                        .fieldBox(isFocused: focus == .port, hasError: hasPortError)
                    }
                    .frame(width: 96)
                }

                if isDuplicate {
                    problem("Another project already uses this domain.")
                }
                if hasPortError {
                    problem("The port must be between 1 and 65535.")
                }
                if domainExtension.requiresSetup {
                    Text(domainExtension.detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    DomainSetupNotice(domainExtension: domainExtension)
                }
            }

            FormField(label: "Description (optional)") {
                TextField("What is this project?", text: $description, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($focus, equals: .description)
                    .fieldBox(isFocused: focus == .description)
            }

            advancedSection
        }
    }

    private var domainField: some View {
        HStack(spacing: 8) {
            TextField("myapp", text: Binding(
                get: { domainPrefix },
                set: { domainPrefix = $0.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" } }
            ))
            .focused($focus, equals: .domain)

            Menu {
                DomainExtensionPicker(selection: $domainExtension)
                    .pickerStyle(.inline)
                    .labelsHidden()
                Divider()
                Button("Add Custom Ending…") { isAddingEnding = true }
            } label: {
                HStack(spacing: 4) {
                    Text(domainExtension.rawValue)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Choose a domain ending")
            .accessibilityLabel("Domain ending, \(domainExtension.rawValue)")
        }
        .fieldBox(isFocused: focus == .domain, hasError: isDuplicate)
        .popover(isPresented: $isAddingEnding, arrowEdge: .bottom) {
            AddDomainExtensionForm {
                domainExtension = $0
                isAddingEnding = false
            }
        }
    }

    private var hasPortError: Bool {
        guard !port.isEmpty else { return false }
        return !(1...65535).contains(portNumber ?? 0)
    }

    private func problem(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(.red)
    }

    private var advancedSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Not a DisclosureGroup: on macOS only its small arrow responds to clicks.
            Button {
                showAdvanced.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .rotationEffect(.degrees(showAdvanced ? 90 : 0))
                    Text("Advanced")
                    Spacer()
                }
                .foregroundStyle(isHoveringAdvanced ? .primary : .secondary)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHoveringAdvanced = $0 }
            .accessibilityValue(showAdvanced ? "Expanded" : "Collapsed")

            if showAdvanced {
                FormField(label: "Server address") {
                    TextField("127.0.0.1", text: $host)
                        .focused($focus, equals: .host)
                        .fieldBox(isFocused: focus == .host)
                    Text("Where your dev server runs. Leave this as it is unless your server uses a different address.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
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
        .controlSize(.large)
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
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
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
            content
        }
    }
}

private extension View {
    /// A roomier field than the system style, which can also hold more than one control.
    func fieldBox(isFocused: Bool, hasError: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return self
            .textFieldStyle(.plain)
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(Color.portifyCard, in: shape)
            .overlay {
                shape.strokeBorder(
                    hasError ? Color.red : isFocused ? Color.accentColor : Color.primary.opacity(0.14),
                    lineWidth: isFocused || hasError ? 2 : 1
                )
            }
    }
}
