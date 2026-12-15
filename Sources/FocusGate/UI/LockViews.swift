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
    @State private var hours = 24
    @State private var minutes = 0
    @State private var date = Date().addingTimeInterval(7 * 86400)
    @State private var delayMinutes = 30
    @State private var confirmed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.title2.bold())
            Text(subtitle).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            Picker("Art der Sperre", selection: $kind) {
                ForEach(LockKind.allCases) { Text($0.title).tag($0) }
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
                    Text("Gesperrt bis \(Fmt.dateTime(store.now.addingTimeInterval(lockDuration)))")
                        .font(.caption).foregroundStyle(.secondary)
                case .date:
                    DatePicker("Gesperrt bis", selection: $date, in: Date().addingTimeInterval(60)..., displayedComponents: [.date, .hourAndMinute])
                case .delay:
                    MinutesField(title: "Wartezeit nach Anforderung", value: $delayMinutes, range: 1...1440, step: 5)
                }
            }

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
    let lock: LockConfig
    let now: Date
    var onPassword: (String) -> Bool
    var onRequest: () -> Void
    var onCancel: () -> Void

    @State private var password = ""
    @State private var wrong = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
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
