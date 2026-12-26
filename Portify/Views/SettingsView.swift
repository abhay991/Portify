import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @State private var launchAtLogin = SystemService.isLaunchAtLoginEnabled()
    @State private var loginError: String?
    @State private var isSettingUp = false
    @State private var setupFailed = false
    @State private var notificationPermission = NotificationService.Permission.allowed

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings")
                .font(.largeTitle.bold())
                .padding(.horizontal, 24)
                .padding(.top, 24)

            Form {
                generalSection
                notificationsSection
                proxySection
                projectsSection
                aboutSection
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
        .frame(maxWidth: 720)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.portifyCanvas)
        .navigationTitle("Settings")
        .onAppear { appState.refreshPortForwarding() }
        .task { notificationPermission = await NotificationService.permission() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { notificationPermission = await NotificationService.permission() }
        }
        .onChange(of: appState.settings) { appState.saveSettings() }
    }

    // MARK: - General

    private var generalSection: some View {
        @Bindable var appState = appState
        return Section("General") {
            Picker("Appearance", selection: $appState.settings.appearance) {
                Text("System").tag(AppSettings.Appearance.system)
                Text("Light").tag(AppSettings.Appearance.light)
                Text("Dark").tag(AppSettings.Appearance.dark)
            }
            .pickerStyle(.segmented)
            .onChange(of: appState.settings.appearance) { _, appearance in
                SystemService.applyAppearance(appearance)
            }

            Toggle(isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin)) {
                SettingLabel(
                    "Start at login",
                    detail: SystemService.canLaunchAtLogin
                        ? "Open Portify when you log in to your Mac."
                        : "Only available when Portify is packaged as an app."
                )
            }
            .disabled(!SystemService.canLaunchAtLogin)

            if let loginError {
                Label(loginError, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
            }
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try SystemService.setLaunchAtLogin(enabled)
            loginError = nil
        } catch {
            loginError = "Couldn't change the login item: \(error.localizedDescription)"
        }
        launchAtLogin = SystemService.isLaunchAtLoginEnabled()
        appState.settings.startAtLogin = launchAtLogin
    }

    // MARK: - Notifications

    private var notificationsSection: some View {
        @Bindable var appState = appState
        return Section("Notifications") {
            Group {
                Toggle(isOn: $appState.settings.notifiesProjectStarted) {
                    SettingLabel("When a project starts", detail: "Click the notification to open it in your browser.")
                }
                Toggle(isOn: $appState.settings.notifiesServerFound) {
                    SettingLabel("When a new dev server is found", detail: "Offers to give it a domain.")
                }
            }
            .disabled(notificationPermission == .unavailable)

            switch notificationPermission {
            case .unavailable:
                Text("Only available when Portify is packaged as an app.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            case .denied:
                HStack {
                    Label("Notifications are turned off for Portify in macOS.", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                    Spacer()
                    Button("Open System Settings", action: NotificationService.openSystemSettings)
                }
            case .notAsked, .allowed:
                EmptyView()
            }
        }
    }

    // MARK: - Proxy

    private var proxySection: some View {
        @Bindable var appState = appState
        return Section("Proxy") {
            Toggle(isOn: $appState.settings.autoStartProxy) {
                SettingLabel(
                    "Start proxy automatically",
                    detail: "Your domains work as soon as Portify opens."
                )
            }

            LabeledContent {
                forwardingControl
            } label: {
                SettingLabel("Web addresses without a port", detail: forwardingDetail)
            }

            if setupFailed {
                Label(
                    "That didn't finish. Try again and enter your Mac's administrator password.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.callout)
                .foregroundStyle(.red)
            }
        }
    }

    private var forwardingDetail: String {
        if !appState.isProxyRunning {
            return "Start the proxy to check whether this is working."
        }
        if !appState.isPortForwardingActive {
            return "Forwards port 80 to Portify. Needs your administrator password."
        }
        return appState.isPortForwardingPersistent
            ? "Port 80 is forwarded to Portify, including after a restart."
            : "Working now, but it may stop when you restart your Mac."
    }

    @ViewBuilder
    private var forwardingControl: some View {
        if !appState.isProxyRunning {
            Button("Start Proxy") {
                Task { await appState.toggleProxy() }
            }
        } else {
            HStack(spacing: 10) {
                if isSettingUp {
                    ProgressView()
                        .controlSize(.small)
                }
                if !appState.isPortForwardingActive {
                    Button("Set Up…") { changeForwarding(turnOn: true) }
                        .buttonStyle(.borderedProminent)
                } else if !appState.isPortForwardingPersistent {
                    Button("Keep After Restart…") { changeForwarding(turnOn: true) }
                        .buttonStyle(.borderedProminent)
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("Working")
                        .foregroundStyle(.primary)
                    Button("Remove…") { changeForwarding(turnOn: false) }
                }
            }
            .disabled(isSettingUp)
        }
    }

    private func changeForwarding(turnOn: Bool) {
        isSettingUp = true
        setupFailed = false
        Task {
            let succeeded = turnOn
                ? await SystemService.setupPortForwarding()
                : await SystemService.removePortForwarding()
            appState.refreshPortForwarding()
            setupFailed = !succeeded || appState.isPortForwardingActive != turnOn
            isSettingUp = false
        }
    }

    // MARK: - Projects

    private var projectsSection: some View {
        @Bindable var appState = appState
        return Section("New Projects") {
            LabeledContent {
                DomainExtensionPicker(selection: $appState.settings.defaultExtension)
                    .labelsHidden()
                    .fixedSize()
            } label: {
                SettingLabel("Default domain ending", detail: appState.settings.defaultExtension.detail)
            }

            if appState.settings.defaultExtension.requiresSetup {
                DomainSetupNotice(domainExtension: appState.settings.defaultExtension)
            }
        }
    }

    // MARK: - About

    private var version: String {
        let number = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return number.map { "Version \($0)" } ?? "Development build"
    }

    private var aboutSection: some View {
        Section("About") {
            LabeledContent("Portify", value: version)
        }
    }
}

private struct SettingLabel: View {
    let title: String
    let detail: String

    init(_ title: String, detail: String) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}
