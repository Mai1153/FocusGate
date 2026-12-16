import SwiftUI

struct RuleEditorView: View {
    @EnvironmentObject var store: AppStore
    let ruleID: UUID
    @Binding var selection: SidebarItem?

    @State private var draft: BlockRule
    @State private var presetText: String
    @State private var newDomain = ""
    @State private var errorMessage: String?
    @State private var showLockSheet = false
    @State private var confirmDelete = false
    @State private var savedFlash = false

    init(ruleID: UUID, selection: Binding<SidebarItem?>) {
        self.ruleID = ruleID
        _selection = selection
        let rule = AppStore.shared.rule(ruleID) ?? BlockRule(name: "", domains: [])
        _draft = State(initialValue: rule)
        _presetText = State(initialValue: rule.limit.presetMinutes.map(String.init).joined(separator: ", "))
    }

    private var stored: BlockRule? { store.rule(ruleID) }
    private var locked: Bool { stored.map { store.isRuleLocked($0) } ?? false }
    private var lockOpen: Bool { store.isLockOpen(.rule(ruleID)) }

    private var normalizedDraft: BlockRule {
        var r = draft
        r.lock = stored?.lock
        let parsed = presetText
            .split(whereSeparator: { $0 == "," || $0 == ";" || $0 == " " })
            .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            .filter { $0 > 0 && $0 <= 24 * 60 }
        r.limit.presetMinutes = Array(Set(parsed)).sorted()
        r.name = r.name.trimmingCharacters(in: .whitespaces)
        return r
    }

    private var isDirty: Bool { normalizedDraft != stored }

    var body: some View {
        Form {
            if locked, let lock = stored?.lock {
                Section {
                    WarningBox(
                        text: "Dieser Blocker ist gesperrt und kann nicht bearbeitet, deaktiviert oder gelöscht werden. \(lock.statusText(at: store.now))",
                        color: .blue, symbol: "lock.fill"
                    )
                }
            } else if lockOpen {
                Section {
                    WarningBox(
                        text: "Die Sperre ist vorübergehend geöffnet. Sie greift automatisch wieder, sobald du das Fenster verlässt oder einen anderen Blocker öffnest.",
                        color: .green, symbol: "lock.open.fill"
                    )
                }
            }

            Section("Allgemein") {
                TextField("Name", text: $draft.name)
                Toggle("Blocker aktiv", isOn: $draft.isEnabled)
                Picker("Art", selection: $draft.mode) {
                    ForEach(RuleMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(draft.mode == .fullBlock
                     ? "Die Webseiten sind komplett gesperrt – optional nur an bestimmten Tagen und Uhrzeiten."
                     : "Die Webseiten sind gesperrt, können aber für eine begrenzte Zeit entsperrt werden – mit Cooldown und maximaler Anzahl pro Tag.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .disabled(locked)

            domainsSection.disabled(locked)
            scheduleSection.disabled(locked)
            if draft.mode == .limit {
                limitSection.disabled(locked)
            }
            lockSection

            Section {
                HStack {
                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        Label("Blocker löschen", systemImage: "trash")
                    }
                    .disabled(locked)
                    Spacer()
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(draft.name.isEmpty ? "Blocker" : draft.name)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if savedFlash {
                    Label("Gespeichert", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .labelStyle(.titleAndIcon)
                }
                Button("Verwerfen") { reset() }
                    .disabled(!isDirty || locked)
                Button("Speichern") { save() }
                    .keyboardShortcut("s", modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(!isDirty || locked)
            }
        }
        .alert("Fehler", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .confirmationDialog("„\(draft.name)“ wirklich löschen?", isPresented: $confirmDelete) {
            Button("Löschen", role: .destructive) {
                do {
                    try store.deleteRule(ruleID)
                    selection = .general
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        }
        .sheet(isPresented: $showLockSheet) {
            LockCreationSheet(title: "Blocker „\(draft.name)“ sperren",
                              subtitle: "Solange die Sperre aktiv ist, kann der Blocker weder bearbeitet, deaktiviert noch gelöscht werden – und FocusGate lässt sich nicht beenden.") { lock in
                do {
                    try store.lockRule(ruleID, with: lock)
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
            .environmentObject(store)
        }
        .onChange(of: stored?.lock) { _, _ in
            // keep draft's lock in sync so the dirty check stays correct
            draft.lock = stored?.lock
        }
    }

    // MARK: Sections

    private var domainsSection: some View {
        Section {
            ForEach(Array(draft.domains.enumerated()), id: \.offset) { index, domain in
                HStack {
                    Image(systemName: "globe").foregroundStyle(.secondary)
                    Text(domain)
                    Spacer()
                    Button {
                        draft.domains.remove(at: index)
                    } label: {
                        Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                    }
                    .buttonStyle(.borderless)
                }
            }
            HStack {
                TextField("z. B. youtube.com oder youtube.com/shorts", text: $newDomain)
                    .onSubmit(addDomain)
                Button("Hinzufügen", action: addDomain)
                    .disabled(newDomain.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Menu("Vorlage hinzufügen") {
                ForEach(SitePreset.all) { preset in
                    Button(preset.name) {
                        for d in preset.domains where !draft.domains.contains(d) { draft.domains.append(d) }
                        if draft.name == "Neuer Blocker" { draft.name = preset.name }
                    }
                }
            }
            .fixedSize()
        } header: {
            Text("Webseiten")
        } footer: {
            Text("Subdomains (z. B. m.youtube.com) werden automatisch mit blockiert. Mit einem Pfad wie „youtube.com/shorts“ lässt sich auch nur ein Bereich sperren.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var scheduleSection: some View {
        Section {
            Toggle("Nur zu bestimmten Zeiten aktiv", isOn: $draft.useSchedule)
            if draft.useSchedule {
                ForEach($draft.schedule) { $window in
                    TimeWindowEditor(window: $window) {
                        draft.schedule.removeAll { $0.id == window.id }
                    }
                }
                Button {
                    draft.schedule.append(TimeWindow())
                } label: {
                    Label("Zeitfenster hinzufügen", systemImage: "plus.circle")
                }
                .buttonStyle(.borderless)
            }
        } header: {
            Text("Zeitplan")
        } footer: {
            Text(draft.useSchedule
                 ? "Außerhalb der Zeitfenster sind die Seiten frei zugänglich. Fenster über Mitternacht (z. B. 22:00–06:00) sind möglich."
                 : (draft.mode == .fullBlock ? "Ohne Zeitplan ist die Sperre rund um die Uhr aktiv." : "Ohne Zeitplan gilt das Limit rund um die Uhr."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var limitSection: some View {
        Section {
            Picker("Entsperrdauer", selection: $draft.limit.unlockMode) {
                ForEach(UnlockMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            if draft.limit.allowsPreset {
                HStack {
                    Text("Vorgegebene Zeiten")
                    Spacer()
                    TextField("5, 10, 15", text: $presetText)
                        .frame(width: 160)
                        .textFieldStyle(.roundedBorder)
                    Text("Min").foregroundStyle(.secondary)
                }
            }
            if draft.limit.allowsCustom {
                MinutesField(title: "Maximale selbst gewählte Dauer", value: $draft.limit.maxCustomMinutes, range: 1...600, step: 5)
            }
            MinutesField(title: "Cooldown nach einer Entsperrung", value: $draft.limit.cooldownMinutes, range: 0...2880, step: 15, zeroText: "kein Cooldown")
            HStack {
                Text("Max. Entsperrungen pro Tag")
                Spacer()
                Text(draft.limit.maxUnlocksPerDay == 0 ? "unbegrenzt" : "\(draft.limit.maxUnlocksPerDay)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Stepper("", value: $draft.limit.maxUnlocksPerDay, in: 0...50).labelsHidden()
            }
            HStack {
                Text("Bedenkzeit vor dem Entsperren")
                Spacer()
                Text("\(draft.limit.pauseSeconds) Sek")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Stepper("", value: $draft.limit.pauseSeconds, in: 0...120, step: 5).labelsHidden()
            }
        } header: {
            Text("Limit")
        } footer: {
            Text(limitFooter)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var limitFooter: String {
        let l = draft.limit
        var parts: [String] = []
        switch l.unlockMode {
        case .preset: parts.append("Auf der Blockiert-Seite stehen die vorgegebenen Zeiten zur Auswahl.")
        case .custom: parts.append("Auf der Blockiert-Seite gibst du selbst ein, wie lange (max. \(Fmt.minutes(l.maxCustomMinutes))).")
        case .both: parts.append("Auf der Blockiert-Seite kannst du eine vorgegebene Zeit wählen oder selbst eine Dauer eingeben.")
        }
        if l.cooldownMinutes > 0 {
            parts.append("Nach Ablauf der Entsperrung ist die Seite \(Fmt.minutes(l.cooldownMinutes)) lang gesperrt.")
        }
        parts.append("Die Zeit läuft ab dem Entsperren – unabhängig davon, ob die Seite offen ist.")
        return parts.joined(separator: " ")
    }

    private var lockSection: some View {
        Section {
            if let lock = stored?.lock {
                LockStatusView(
                    owner: .rule(ruleID),
                    lock: lock,
                    now: store.now,
                    onPassword: { store.unlockRule(ruleID, password: $0) },
                    onRequest: { store.requestDelayedUnlock(ruleID) },
                    onCancel: { store.cancelDelayedUnlock(ruleID) }
                )
            } else {
                Text("Ein gesperrter Blocker kann nicht deaktiviert, bearbeitet oder gelöscht werden. Solange ein Blocker gesperrt ist, lässt sich FocusGate nicht beenden.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack {
                    Button {
                        showLockSheet = true
                    } label: {
                        Label("Blocker sperren …", systemImage: "lock")
                    }
                    .disabled(isDirty || !(stored?.isEnabled ?? false) || (stored?.domains.isEmpty ?? true))
                    if isDirty {
                        Text("Bitte zuerst speichern.").font(.caption).foregroundStyle(.secondary)
                    } else if !(stored?.isEnabled ?? false) {
                        Text("Nur aktive Blocker können gesperrt werden.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Sperre (Lock)")
        }
    }

    // MARK: Actions

    private func addDomain() {
        let raw = newDomain
        guard let normalized = DomainPattern.normalize(raw) else {
            errorMessage = "„\(raw)“ ist keine gültige Webseite."
            return
        }
        if !draft.domains.contains(normalized) { draft.domains.append(normalized) }
        newDomain = ""
    }

    private func save() {
        do {
            try store.updateRule(normalizedDraft)
            draft = store.rule(ruleID) ?? draft
            presetText = draft.limit.presetMinutes.map(String.init).joined(separator: ", ")
            savedFlash = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { savedFlash = false }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func reset() {
        if let s = stored {
            draft = s
            presetText = s.limit.presetMinutes.map(String.init).joined(separator: ", ")
        }
    }
}

struct TimeWindowEditor: View {
    @Binding var window: TimeWindow
    var onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                ForEach(Weekdays.ordered, id: \.self) { day in
                    Toggle(Weekdays.short(day), isOn: Binding(
                        get: { window.weekdays.contains(day) },
                        set: { on in
                            if on { window.weekdays.insert(day) } else { window.weekdays.remove(day) }
                        }
                    ))
                    .toggleStyle(.button)
                }
                Spacer()
                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Zeitfenster entfernen")
            }
            HStack {
                Toggle("Ganztägig", isOn: $window.allDay)
                if !window.allDay {
                    Spacer()
                    DatePicker("Von", selection: minuteBinding(\.startMinute), displayedComponents: .hourAndMinute)
                        .fixedSize()
                    DatePicker("Bis", selection: minuteBinding(\.endMinute), displayedComponents: .hourAndMinute)
                        .fixedSize()
                }
            }
            if !window.allDay && window.endMinute <= window.startMinute && window.endMinute != window.startMinute {
                Text("Über Mitternacht bis zum Folgetag")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func minuteBinding(_ keyPath: WritableKeyPath<TimeWindow, Int>) -> Binding<Date> {
        Binding(
            get: {
                Calendar.current.startOfDay(for: Date()).addingTimeInterval(TimeInterval(window[keyPath: keyPath] * 60))
            },
            set: { date in
                let c = Calendar.current.dateComponents([.hour, .minute], from: date)
                window[keyPath: keyPath] = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            }
        )
    }
}
