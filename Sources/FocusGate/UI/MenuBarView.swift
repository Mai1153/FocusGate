import SwiftUI

struct MenuBarView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "shield.lefthalf.filled")
                    .foregroundStyle(.tint)
                Text("FocusGate").font(.headline)
                Spacer()
                if store.isQuitBlocked {
                    Label("Gesperrt", systemImage: "lock.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            issues

            let sessions = store.activeSessions
            if !sessions.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Aktive Entsperrungen").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if sessions.count > 1 {
                            Button("Alle beenden") {
                                for s in sessions { store.endSession(s.rule.id) }
                            }
                            .controlSize(.small)
                        }
                    }
                    ForEach(sessions) { session in
                        HStack {
                            Image(systemName: "lock.open").foregroundStyle(.green)
                            Text(session.rule.name)
                            Spacer()
                            Text(Fmt.countdown(session.until.timeIntervalSince(store.now)))
                                .monospacedDigit()
                            Button("Beenden") { store.endSession(session.rule.id) }
                                .controlSize(.small)
                        }
                    }
                }
                Divider()
            }

            if store.rules.isEmpty {
                Text("Noch keine Blocker eingerichtet.")
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(store.rules) { rule in
                        let display = RuntimeDisplay(store.runtime(of: rule), now: store.now)
                        HStack(spacing: 8) {
                            Image(systemName: display.symbol)
                                .foregroundStyle(display.color)
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 4) {
                                    Text(rule.name).lineLimit(1)
                                    if rule.isLocked(at: store.now) {
                                        Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                                Text(display.text)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            Spacer()
                            let attempts = store.attemptsToday(rule.id)
                            if attempts > 0 {
                                Text("\(attempts)×")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .help("Heute \(attempts) Mal aufgerufen")
                            }
                        }
                    }
                }
            }

            Divider()

            HStack {
                Button("Einstellungen …") {
                    WindowOpener.shared.open()
                }
                Spacer()
                Button("Beenden") { store.requestQuit() }
                    .disabled(store.isQuitBlocked)
            }
            if store.isQuitBlocked {
                Text(store.quitBlockedReason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    @ViewBuilder
    private var issues: some View {
        if store.tamperDetected {
            WarningBox(text: "Die Konfigurationsdateien wurden manuell verändert. FocusGate hat die letzte gültige Version wiederhergestellt.", color: .red)
        }
        if store.monitorIssues.accessibilityMissing {
            WarningBox(text: "Bedienungshilfen-Berechtigung fehlt – Firefox & Co. können nicht blockiert werden.")
        }
        if !store.monitorIssues.automationDenied.isEmpty {
            WarningBox(text: "Keine Automation-Berechtigung für: \(store.monitorIssues.automationDenied.joined(separator: ", ")).")
        }
    }
}
