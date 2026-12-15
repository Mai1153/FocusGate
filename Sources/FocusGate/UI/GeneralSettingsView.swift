import SwiftUI

struct GeneralSettingsView: View {
    @EnvironmentObject var store: AppStore
    @State private var errorMessage: String?
    @State private var showLockSheet = false
    @State private var exclusionsText = ""

    var body: some View {
        Form {
            if store.tamperDetected {
                Section {
                    WarningBox(text: "Die Konfigurationsdateien wurden außerhalb von FocusGate verändert oder gelöscht. Die letzte gültige Version wurde wiederhergestellt.", color: .red)
                    Button("Hinweis ausblenden") { store.clearTamperWarning() }
                }
            }

            Section("Darstellung") {
                Toggle("Im Dock anzeigen", isOn: binding(\.showInDock))
                Text("FocusGate ist immer in der Menüleiste erreichbar.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Beim Anmelden starten & nach Force-Quit automatisch neu starten", isOn: binding(\.launchAtLogin))
                if LaunchAgent.isTranslocated {
                    WarningBox(text: "FocusGate läuft aus einem temporären Ordner. Bitte verschiebe die App in den Ordner „Programme“ und starte sie erneut – sonst funktioniert der automatische Neustart nicht.")
                } else if store.settings.launchAtLogin && !LaunchAgent.isRunningUnderAgent {
                    Text("Wird beim nächsten Start aktiv.").font(.caption).foregroundStyle(.secondary)
                }

                Toggle("Strenger Modus", isOn: binding(\.strictMode))
                Text("Browser, die FocusGate nicht überwachen kann (fehlende Berechtigung), werden sofort beendet. Auch unbekannte Browser werden erkannt und überwacht.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("Start & Umgehungsschutz")
            }

            Section {
                if let lock = store.settings.appLock, lock.isActive(at: store.now) {
                    LockStatusView(
                        owner: .app,
                        lock: lock,
                        now: store.now,
                        onPassword: { store.unlockApp(password: $0) },
                        onRequest: { store.requestDelayedAppUnlock() },
                        onCancel: { store.cancelDelayedAppUnlock() }
                    )
                } else {
                    Text("Verhindert, dass FocusGate beendet wird. Außerdem können Autostart, strenger Modus und Ausnahmen nicht mehr abgeschaltet werden.")
                        .font(.callout).foregroundStyle(.secondary)
                    Button {
                        showLockSheet = true
                    } label: {
                        Label("Beenden verhindern …", systemImage: "lock.shield")
                    }
                }
                if !store.lockedRules.isEmpty {
                    Text("Hinweis: Solange ein Blocker gesperrt ist, kann FocusGate ohnehin nicht beendet werden.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text("App-Schutz")
            }

            Section {
                TextField("Bundle-IDs, mit Komma getrennt", text: $exclusionsText, axis: .vertical)
                    .lineLimit(2...4)
                HStack {
                    Spacer()
                    Button("Übernehmen") {
                        var s = store.settings
                        s.excludedBundleIDs = exclusionsText
                            .split(whereSeparator: { $0 == "," || $0 == "\n" || $0 == " " })
                            .map { String($0) }
                            .filter { !$0.isEmpty }
                        apply(s)
                    }
                }
            } header: {
                Text("Ausnahmen")
            } footer: {
                Text("Apps, die Links öffnen können, aber nicht überwacht werden sollen (z. B. Browser-Auswahl-Tools).")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Zeit") {
                LabeledContent("Vertrauenswürdige Uhrzeit", value: Fmt.dateTime(store.now))
                if let sync = TrustedClock.shared.lastNetworkSync {
                    LabeledContent("Mit Internetzeit abgeglichen", value: Fmt.dateTime(sync))
                } else {
                    LabeledContent("Mit Internetzeit abgeglichen", value: "noch nicht")
                }
                Text("FocusGate verwendet eine eigene Uhr. Das Verstellen der Systemzeit hebt Sperren oder Cooldowns nicht auf.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Allgemein & Schutz")
        .onAppear {
            exclusionsText = store.settings.excludedBundleIDs.joined(separator: ", ")
        }
        .alert("Hinweis", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .sheet(isPresented: $showLockSheet) {
            LockCreationSheet(
                title: "Beenden von FocusGate verhindern",
                subtitle: "Solange der App-Schutz aktiv ist, lässt sich FocusGate nicht beenden. Wird die App gewaltsam beendet, startet sie automatisch neu."
            ) { lock in
                do {
                    try store.lockApp(lock)
                    var s = store.settings
                    if !s.launchAtLogin {
                        // Required so that a force-quit is undone (may restart the app via launchd).
                        s.launchAtLogin = true
                        try store.updateSettings(s)
                    }
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
            .environmentObject(store)
        }
    }

    private func binding(_ keyPath: WritableKeyPath<AppSettings, Bool>) -> Binding<Bool> {
        Binding(
            get: { store.settings[keyPath: keyPath] },
            set: { value in
                var s = store.settings
                s[keyPath: keyPath] = value
                apply(s)
            }
        )
    }

    private func apply(_ s: AppSettings) {
        do {
            try store.updateSettings(s)
        } catch {
            errorMessage = error.localizedDescription
            exclusionsText = store.settings.excludedBundleIDs.joined(separator: ", ")
        }
    }
}
