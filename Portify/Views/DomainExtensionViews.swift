import SwiftUI

struct DomainExtensionPicker: View {
    @Environment(AppState.self) private var appState
    @Binding var selection: DomainExtension

    var body: some View {
        Picker("Domain ending", selection: $selection) {
            Section("Ready to use") {
                ForEach(DomainExtension.ready) { Text($0.rawValue).tag($0) }
            }
            Section("Needs one-time setup") {
                ForEach(DomainExtension.needingSetup) { Text($0.rawValue).tag($0) }
            }
            if !customExtensions.isEmpty {
                Section("Your endings") {
                    ForEach(customExtensions) { Text($0.rawValue).tag($0) }
                }
            }
        }
    }

    /// Includes the current choice even if it isn't saved, e.g. for an imported project.
    private var customExtensions: [DomainExtension] {
        let saved = appState.customExtensions
        return selection.isBuiltIn || saved.contains(selection) ? saved : saved + [selection]
    }
}

struct AddDomainExtensionButton: View {
    let onAdd: (DomainExtension) -> Void
    @State private var isPresented = false

    var body: some View {
        Button("Add Custom Ending…") { isPresented = true }
            .popover(isPresented: $isPresented, arrowEdge: .bottom) {
                AddDomainExtensionForm {
                    isPresented = false
                    onAdd($0)
                }
            }
    }
}

struct AddDomainExtensionForm: View {
    @Environment(AppState.self) private var appState
    let onAdd: (DomainExtension) -> Void

    @State private var input = ""
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Custom Ending")
                .font(.headline)
            HStack {
                TextField("Ending", text: $input, prompt: Text(".loc"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("Add", action: add)
                    .buttonStyle(.borderedProminent)
                    .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text(errorMessage ?? "For example, .loc gives you myapp.loc.")
                .font(.callout)
                .foregroundStyle(errorMessage == nil ? Color.secondary : Color.red)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 300)
        .onChange(of: input) { errorMessage = nil }
    }

    private func add() {
        // Typing a built-in ending just selects it.
        let typed = input.trimmingCharacters(in: .whitespaces).lowercased()
        let builtIn = DomainExtension.builtIn.first { $0.rawValue == typed || $0.rawValue == "." + typed }
        switch builtIn.map(Result.success) ?? DomainExtension.custom(input) {
        case .success(let domainExtension):
            appState.addCustomExtension(domainExtension)
            onAdd(domainExtension)
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }
}

/// Shows whether an ending that needs a resolver file has one, and offers to install it.
struct DomainSetupNotice: View {
    let domainExtension: DomainExtension

    @State private var isConfigured = false
    @State private var isSettingUp = false
    @State private var setupFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: isConfigured ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(isConfigured ? .green : .orange)
                Text(isConfigured
                     ? "\(domainExtension.rawValue) is set up."
                     : "\(domainExtension.rawValue) domains won't load until you set this up once.")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if isSettingUp {
                    ProgressView().controlSize(.small)
                }
                if !isConfigured {
                    Button("Set Up…", action: setUp)
                        .disabled(isSettingUp)
                }
            }
            if setupFailed {
                Text("Setup didn't finish. Check your administrator password, and that no other tool already manages \(domainExtension.resolverPath).")
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.callout)
        .task(id: domainExtension) {
            setupFailed = false
            isConfigured = SystemService.isResolverConfigured(for: domainExtension)
        }
    }

    private func setUp() {
        let target = domainExtension
        isSettingUp = true
        setupFailed = false
        Task {
            let succeeded = await SystemService.setupResolver(for: target)
            isSettingUp = false
            guard target == domainExtension else { return }
            isConfigured = SystemService.isResolverConfigured(for: target)
            setupFailed = !succeeded || !isConfigured
        }
    }
}
