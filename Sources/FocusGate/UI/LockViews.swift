import SwiftUI

struct LockCreationSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    let title: String
    let subtitle: String
    var onCreate: (LockConfig) -> Void

    @State private var kind: LockKind = .timer
    @State private var password = ""
    @State private var passwordRepeat = ""
    @State private var hours = 0
    @State private var minutes = 30
    @State private var date = Date().addingTimeInterval(7 * 86400)
    @State private var delayMinutes = 30
    @State private var confirmed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.title2.bold())
            Text(subtitle).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            Picker("Art der Sperre", selection: $kind) {
                ForEach(LockKind.creatable) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            Text(kind.explanation)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Group {
                switch kind {
                case .password:
                    SecureField("Passwort", text: $password)
                    SecureField("Passwort wiederholen", text: $passwordRepeat)
                    if !passwordRepeat.isEmpty && password != passwordRepeat {
                        Text("Die Passwörter stimmen nicht überein.").font(.caption).foregroundStyle(.red)
                    }
                case .timer:
                    HStack {
                        Stepper("\(hours) Std", value: $hours, in: 0...720)
                        Stepper("\(minutes) Min", value: $minutes, in: 0...55, step: 5)
                    }
                    Text("Zum Entsperren muss das FocusGate-Fenster \(Fmt.longDuration(lockDuration)) am Stück vorne sein.")
                        .font(.caption).foregroundStyle(.secondary)
                case .date:
                    DatePicker("Gesperrt bis", selection: $date, in: Date().addingTimeInterval(60)..., displayedComponents: [.date, .hourAndMinute])
                case .delay:
                    MinutesField(title: "Dauer des Countdowns", value: $delayMinutes, range: 1...1440, step: 5)
                }
            }

            Text("Entsperren öffnet die Sperre nur vorübergehend: Sobald das FocusGate-Fenster nicht mehr aktiv ist, greift sie automatisch wieder. Dauerhaft entfernen lässt sie sich nur, während sie geöffnet ist.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Toggle("Mir ist klar, dass ich die Sperre nicht vorzeitig aufheben kann\(kind == .password ? " (außer mit dem Passwort)" : "").", isOn: $confirmed)

            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Sperren") {
                    onCreate(makeLock())
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(!isValid)
            }
        }
        .padding(24)
        .frame(width: 520)
    }

    private var lockDuration: TimeInterval {
        TimeInterval(hours * 3600 + minutes * 60)
    }

    private var isValid: Bool {
        guard confirmed else { return false }
        switch kind {
        case .password: return password.count >= 4 && password == passwordRepeat
        case .timer: return lockDuration >= 60
        case .date: return date > Date()
        case .delay: return delayMinutes >= 1
        }
    }

    private func makeLock() -> LockConfig {
        let now = store.now
        switch kind {
        case .password: return .password(password, now: now)
        case .timer: return .timer(seconds: lockDuration, now: now)
        case .date:
            // Convert the chosen wall-clock date into trusted time.
            let trusted = date.addingTimeInterval(TrustedClock.shared.systemClockOffset)
            return .date(trusted, now: now)
        case .delay: return .delay(minutes: delayMinutes, now: now)
        }
    }
}

struct LockStatusView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.appearsActive) private var appearsActive

    let owner: LockOwner
    let lock: LockConfig
    let now: Date
    var onPassword: (String) -> Bool
    var onRequest: () -> Void
    var onCancel: () -> Void

    @State private var password = ""
    @State private var wrong = false
    @State private var confirmRemove = false

    private var isOpen: Bool { store.isLockOpen(owner) }
    /// Date reached / requested delay elapsed: the lock may be opened, but it still has to be opened actively.
    private var isFulfilled: Bool { !lock.isAttendedCountdown && lock.kind != .password && !lock.isActive(at: now) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isOpen {
                openControls
            } else {
                engagedControls
            }
        }
        .onAppear {
            // Opening another blocker (or the app settings) engages every other open lock again.
            store.relockAll(except: owner)
        }
        .onChange(of: store.now) { _, _ in
            let inFront = appearsActive && NSApp.isActive
            if isOpen {
                if !inFront { store.relockIfFocusLeft() }
                return
            }
            if store.attended[owner] != nil {
                if inFront { store.attendBeat(owner) } else { store.resetAttended(owner) }
            } else if inFront && lock.isAttendedCountdown {
                // The countdown (re)starts automatically – from the beginning – whenever the window is in front.
                store.startAttended(owner)
            }
        }
        .onChange(of: appearsActive) { _, active in
            if !active {
                store.resetAttended(owner)
                store.relockIfFocusLeft()
            }
        }
        .onChange(of: isOpen) { _, _ in confirmRemove = false }
        .onDisappear {
            store.resetAttended(owner)
            store.relock(owner)
        }
    }

    @ViewBuilder
    private var engagedControls: some View {
        if isFulfilled {
            Label(lock.kind == .delay ? "Wartezeit abgelaufen" : "Zeitpunkt erreicht", systemImage: "lock.fill")
            Text("Die Sperre bleibt aktiv, bis du sie öffnest.")
                .font(.caption).foregroundStyle(.secondary)
            Button {
                store.openFulfilledLock(owner)
            } label: {
                Label("Sperre öffnen", systemImage: "lock.open")
            }
        } else {
            Label(lock.statusText(at: now), systemImage: "lock.fill")
                .monospacedDigit()
            switch lock.kind {
            case .password:
                HStack {
                    SecureField("Passwort", text: $password)
                        .onSubmit(tryPassword)
                    Button("Entsperren", action: tryPassword)
                        .disabled(password.isEmpty)
                }
                if wrong {
                    Text("Falsches Passwort.").font(.caption).foregroundStyle(.red)
                }
            case .timer where lock.isAttendedCountdown, .delay where lock.isAttendedCountdown:
                attendedControls
            case .timer, .date:
                if let until = lock.until {
                    ProgressView(value: progress(until: until))
                }
                Text("Es gibt keine Möglichkeit, diese Sperre vorzeitig aufzuheben.")
                    .font(.caption).foregroundStyle(.secondary)
            case .delay:
                if lock.unlockRequestedAt == nil {
                    Button("Entsperrung anfordern") { onRequest() }
                } else {
                    Button("Anforderung zurückziehen") { onCancel() }
                }
            }
        }
    }

    @ViewBuilder
    private var openControls: some View {
        Label("Sperre vorübergehend geöffnet", systemImage: "lock.open.fill")
            .foregroundStyle(.green)
        Text(openHint)
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        if confirmRemove {
            VStack(alignment: .leading, spacing: 8) {
                Text("Sperre wirklich dauerhaft entfernen? Danach greift sie nicht mehr automatisch, und du musst bei Bedarf eine neue Sperre anlegen.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Abbrechen") { confirmRemove = false }
                    Button(role: .destructive) {
                        try? store.removeLock(owner)
                        confirmRemove = false
                    } label: {
                        Label("Endgültig entfernen", systemImage: "lock.slash")
                    }
                }
            }
            .padding(10)
            .background(.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        } else {
            HStack {
                Button {
                    store.relock(owner)
                } label: {
                    Label("Wieder sperren", systemImage: "lock")
                }
                Button(role: .destructive) {
                    confirmRemove = true
                } label: {
                    Label("Sperre dauerhaft entfernen …", systemImage: "lock.slash")
                }
            }
        }
    }

    private var openHint: String {
        let what: String
        switch owner {
        case .rule: what = "Du kannst den Blocker jetzt bearbeiten, deaktivieren oder löschen."
        case .app: what = "Du kannst die geschützten Einstellungen jetzt ändern."
        }
        return what + " Die Sperre greift automatisch wieder, sobald dieses Fenster nicht mehr aktiv ist (App- oder Fensterwechsel, Menüleisten-Menü, Bildschirmsperre, Ruhezustand), du einen anderen Blocker öffnest oder FocusGate neu startet. Zum Aufheben brauchst du dann wieder \(unlockRequirement)."
    }

    private var unlockRequirement: String {
        switch lock.kind {
        case .password: return "das Passwort"
        case .timer: return "den vollständigen Countdown"
        case .delay: return lock.isAttendedCountdown ? "den vollständigen Countdown" : "die Wartezeit"
        case .date: return "einen Klick auf „Sperre öffnen“"
        }
    }

    @ViewBuilder
    private var attendedControls: some View {
        let total = lock.countdownSeconds
        if let remaining = store.attendedRemaining(owner) {
            VStack(alignment: .leading, spacing: 8) {
                Text(Fmt.countdown(remaining))
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.tint)
                ProgressView(value: total > 0 ? 1 - remaining / total : 1)
                Text("Der Countdown läuft nur, solange dieses Fenster vorne ist. Wechselst du die App oder das Fenster, öffnest das Menüleisten-Menü, sperrst den Bildschirm oder der Mac schläft, beginnt er von vorne.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            if store.wasRecentlyReset(owner) {
                WarningBox(text: "Der Countdown wurde zurückgesetzt, weil FocusGate nicht mehr im Vordergrund war.")
            }
            Text("Countdown: \(Fmt.longDuration(total)). Er startet, sobald dieses Fenster vorne ist.")
                .font(.callout)
            Button {
                onRequest()
            } label: {
                Label("Countdown starten", systemImage: "timer")
            }
        }
    }

    private func progress(until: Date) -> Double {
        let total = until.timeIntervalSince(lock.createdAt)
        guard total > 0 else { return 1 }
        return min(1, max(0, now.timeIntervalSince(lock.createdAt) / total))
    }

    private func tryPassword() {
        wrong = !onPassword(password)
        password = ""
    }
}
