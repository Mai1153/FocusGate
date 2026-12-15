import SwiftUI
import Carbon

enum AutomationStatus {
    case granted, denied, notDetermined, notRunning, unknown

    var text: String {
        switch self {
        case .granted: "Erlaubt"
        case .denied: "Verweigert"
        case .notDetermined: "Noch nicht gefragt"
        case .notRunning: "Browser läuft nicht"
        case .unknown: "Unbekannt"
        }
    }

    var color: Color {
        switch self {
        case .granted: .green
        case .denied: .red
        case .notDetermined: .orange
        case .notRunning, .unknown: .secondary
        }
    }
}

enum Permissions {
    static func automationStatus(for bundleID: String, ask: Bool) -> AutomationStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        guard let desc = target.aeDesc else { return .unknown }
        let status = AEDeterminePermissionToAutomateTarget(desc, AEEventClass(typeWildCard), AEEventID(typeWildCard), ask)
        switch status {
        case 0: return .granted
        case -1743: return .denied // errAEEventNotPermitted
        case -1744: return .notDetermined // errAEEventWouldRequireUserConsent
        case -600: return .notRunning // procNotFound
        default: return .unknown
        }
    }

    static func openSettings(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}

struct PermissionsView: View {
    @EnvironmentObject var store: AppStore
    @State private var axTrusted = AX.isTrusted
    @State private var statuses: [String: AutomationStatus] = [:]
    @State private var installed: [BrowserInfo] = []
    private let refresh = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                Text("Damit FocusGate Webseiten in jedem Browser direkt im geöffneten Tab auf die Blockiert-Seite umleiten kann, braucht die App zwei macOS-Berechtigungen.")
                    .fixedSize(horizontal: false, vertical: true)
                if !store.settings.onboardingDone {
                    Button("Fertig – zu den Einstellungen") {
                        store.setOnboardingDone()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

            Section {
                HStack {
                    Image(systemName: axTrusted ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(axTrusted ? .green : .red)
                    Text(axTrusted ? "Erteilt" : "Nicht erteilt")
                    Spacer()
                    Button("Anfragen") { AX.requestTrust() }
                        .disabled(axTrusted)
                    Button("Systemeinstellungen öffnen") { Permissions.openSettings("Privacy_Accessibility") }
                }
                Text("Benötigt für Firefox, Zen, LibreWolf, Floorp, Orion und alle unbekannten Browser. FocusGate liest damit die angezeigte Adresse und gibt die Adresse der Blockiert-Seite ein.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("Bedienungshilfen")
            }

            Section {
                if installed.filter({ $0.engine.usesAppleScript }).isEmpty {
                    Text("Keine Safari- oder Chromium-Browser gefunden.").foregroundStyle(.secondary)
                }
                ForEach(installed.filter { $0.engine.usesAppleScript }, id: \.bundleID) { browser in
                    let status = statuses[browser.bundleID] ?? .unknown
                    HStack {
                        Circle().fill(status.color).frame(width: 9, height: 9)
                        Text(browser.name)
                        Spacer()
                        Text(status.text).foregroundStyle(.secondary).font(.callout)
                        Button("Anfragen") { ask(browser.bundleID) }
                            .disabled(status == .granted || status == .notRunning)
                    }
                }
                HStack {
                    Spacer()
                    Button("Systemeinstellungen öffnen") { Permissions.openSettings("Privacy_Automation") }
                }
                Text("Für Safari, Chrome, Brave, Edge, Arc, Vivaldi, Opera … Die Anfrage erscheint, sobald der Browser läuft. Bei „Browser läuft nicht“ den Browser kurz öffnen.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("Automation (Browser steuern)")
            }

            Section("Mitteilungen") {
                Text("FocusGate benachrichtigt dich 1 Minute vor Ablauf einer Entsperrung. Erlaube Mitteilungen in den Systemeinstellungen, falls du keine erhältst.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Mitteilungen erlauben") { Notifier.setup() }
            }

            Section {
                WarningBox(
                    text: "Nach jedem Update auf eine neue FocusGate-Version musst du die Berechtigungen eventuell erneut erteilen (die App ist nicht von Apple notarisiert). Entferne dazu den alten Eintrag in der Liste und füge ihn neu hinzu.",
                    color: .blue, symbol: "info.circle.fill"
                )
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Berechtigungen")
        .onAppear {
            installed = BrowserCatalog.installed()
            update()
        }
        .onReceive(refresh) { _ in update() }
    }

    private func update() {
        axTrusted = AX.isTrusted
        let ids = installed.filter { $0.engine.usesAppleScript }.map(\.bundleID)
        DispatchQueue.global(qos: .userInitiated).async {
            var map: [String: AutomationStatus] = [:]
            for id in ids {
                let running = !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
                map[id] = running ? Permissions.automationStatus(for: id, ask: false) : .notRunning
            }
            DispatchQueue.main.async { statuses = map }
        }
    }

    private func ask(_ bundleID: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            _ = Permissions.automationStatus(for: bundleID, ask: true)
            DispatchQueue.main.async { update() }
        }
    }
}

struct AboutView: View {
    var body: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 72, height: 72)
                    VStack(alignment: .leading) {
                        Text("FocusGate").font(.title.bold())
                        Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")")
                            .foregroundStyle(.secondary)
                        Text("Website-Blocker für deinen Social-Media-Detox")
                    }
                }
            }
            Section("So funktioniert's") {
                Text("FocusGate prüft mehrmals pro Sekunde die geöffneten Tabs aller Browser. Ruft ein Tab eine blockierte Seite auf, wird er sofort auf eine lokale Blockiert-Seite umgeleitet – im selben Tab. Bei Blockern mit Zeitlimit kannst du die Seite dort für eine begrenzte Zeit entsperren.")
                Text("Safari und Chromium-Browser werden per AppleScript gesteuert, Firefox-basierte und alle anderen Browser über die Bedienungshilfen-Schnittstelle von macOS.")
            }
            Section("Schutz vor Umgehung") {
                Text("• Eigene, manipulationssichere Uhr (Verstellen der Systemzeit bringt nichts)\n• Signierte Einstellungen mit automatischer Wiederherstellung\n• Automatischer Neustart nach Force-Quit (über launchd)\n• Sperren (Passwort, Timer, Zeitpunkt, Verzögerung) für Blocker und die App\n• Strenger Modus: nicht überwachbare Browser werden beendet")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Info")
    }
}
