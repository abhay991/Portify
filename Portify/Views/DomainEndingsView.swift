import SwiftUI

struct DomainEndingsView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Domain Endings")
                        .font(.largeTitle.bold())
                    Text("The last part of your local addresses, like .localhost in myapp.localhost.")
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 16)
                AddDomainExtensionButton { _ in }
                    .fixedSize()
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)

            Form {
                Section("Your Endings") {
                    if appState.customExtensions.isEmpty {
                        Text("You haven't added any yet.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(appState.customExtensions) { DomainEndingRow(domainExtension: $0) }
                }
                Section("Built In") {
                    ForEach(DomainExtension.builtIn) { DomainEndingRow(domainExtension: $0) }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
        .frame(maxWidth: 720)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.portifyCanvas)
        .navigationTitle("Domain Endings")
    }
}

private struct DomainEndingRow: View {
    @Environment(AppState.self) private var appState
    let domainExtension: DomainExtension

    @State private var isConfigured = false
    @State private var isWorking = false
    @State private var errorMessage: String?

    private var isDefault: Bool { appState.settings.defaultExtension == domainExtension }
    private var isReady: Bool { !domainExtension.requiresSetup || isConfigured }

    var body: some View {
        let projectCount = appState.projectCount(using: domainExtension)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(domainExtension.rawValue)
                            .font(.body.weight(.medium))
                        if isDefault {
                            Text("Default")
                                .font(.caption)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.1), in: Capsule())
                        }
                    }
                    Text(domainExtension.detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if appState.endingsWithoutHTTPS.contains(domainExtension.rawValue) {
                        Text("Works with http://. Approve it in Settings to use https:// too.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    if projectCount > 0 {
                        Text(projectCount == 1 ? "Used by 1 project" : "Used by \(projectCount) projects")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 8)

                if isWorking {
                    ProgressView().controlSize(.small)
                } else if isReady {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text("Ready")
                    }
                } else {
                    Button("Set Up…", action: setUp)
                }

                menu(isInUse: projectCount > 0)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear(perform: refresh)
    }

    private func menu(isInUse: Bool) -> some View {
        Menu {
            Button("Use for New Projects") {
                appState.settings.defaultExtension = domainExtension
                appState.saveSettings()
            }
            .disabled(isDefault)

            if domainExtension.requiresSetup && isConfigured {
                Button("Undo Setup…", action: undoSetup)
                    .disabled(isInUse)
            }
            if !domainExtension.isBuiltIn {
                Divider()
                Button(isInUse ? "Remove (Used by a Project)" : "Remove", role: .destructive, action: remove)
                    .disabled(isInUse)
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(isWorking)
        .accessibilityLabel("Options for \(domainExtension.rawValue)")
    }

    private func refresh() {
        isConfigured = SystemService.isResolverConfigured(for: domainExtension)
    }

    private func setUp() {
        perform(
            failure: "Setup didn't finish. Check your administrator password, and that no other tool already manages \(domainExtension.resolverPath)."
        ) {
            await SystemService.setupResolver(for: domainExtension)
        }
    }

    private func undoSetup() {
        perform(failure: "\(domainExtension.rawValue) is still set up. Try again and enter your administrator password.") {
            await SystemService.removeResolver(for: domainExtension)
        }
    }

    private func remove() {
        perform(failure: "\(domainExtension.rawValue) wasn't removed. Try again and enter your administrator password.") {
            await appState.removeCustomExtension(domainExtension)
        }
    }

    private func perform(failure: String, _ action: @escaping () async -> Bool) {
        isWorking = true
        errorMessage = nil
        Task {
            let succeeded = await action()
            refresh()
            errorMessage = succeeded ? nil : failure
            isWorking = false
        }
    }
}
