import SwiftUI

enum SidebarItem: Hashable {
    case rule(UUID)
    case general
    case permissions
    case about
}

struct MainView: View {
    @EnvironmentObject var store: AppStore
    @State private var selection: SidebarItem? = nil

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("Blocker") {
                    ForEach(store.rules) { rule in
                        RuleRow(rule: rule)
                            .tag(SidebarItem.rule(rule.id))
                    }
                    if store.rules.isEmpty {
                        Text("Noch keine Blocker – klicke auf +")
                            .foregroundStyle(.secondary)
                            .font(.callout)
                    }
                }
                Section("App") {
                    Label("Allgemein & Schutz", systemImage: "gearshape")
                        .tag(SidebarItem.general)
                    Label("Berechtigungen", systemImage: "hand.raised")
                        .tag(SidebarItem.permissions)
                    Label("Info", systemImage: "info.circle")
                        .tag(SidebarItem.about)
                }
            }
            .navigationSplitViewColumnWidth(min: 230, ideal: 260)
            .toolbar {
                ToolbarItem {
                    AddRuleMenu(selection: $selection)
                }
            }
        } detail: {
            switch selection {
            case .rule(let id):
                if store.rule(id) != nil {
                    RuleEditorView(ruleID: id, selection: $selection)
                        .id(id)
                } else {
                    ContentUnavailableView("Kein Blocker ausgewählt", systemImage: "shield")
                }
            case .general:
                GeneralSettingsView()
            case .permissions:
                PermissionsView()
            case .about:
                AboutView()
            case nil:
                if store.settings.onboardingDone {
                    GeneralSettingsView()
                } else {
                    PermissionsView()
                }
            }
        }
        .navigationTitle("FocusGate")
    }
}

struct RuleRow: View {
    @EnvironmentObject var store: AppStore
    let rule: BlockRule

    var body: some View {
        let display = RuntimeDisplay(store.runtime(of: rule), now: store.now)
        HStack(spacing: 8) {
            Image(systemName: rule.mode == .fullBlock ? "nosign" : "timer")
                .foregroundStyle(display.color)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(rule.name).lineLimit(1)
                    if rule.lock != nil {
                        Image(systemName: store.isRuleLocked(rule) ? "lock.fill" : "lock.open.fill").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Text(display.text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .monospacedDigit()
            }
        }
        .padding(.vertical, 2)
    }
}

struct AddRuleMenu: View {
    @EnvironmentObject var store: AppStore
    @Binding var selection: SidebarItem?

    var body: some View {
        Menu {
            Button("Leerer Blocker") { add(name: "Neuer Blocker", domains: []) }
            Divider()
            ForEach(SitePreset.all) { preset in
                Button(preset.name) { add(name: preset.name, domains: preset.domains) }
            }
        } label: {
            Label("Blocker hinzufügen", systemImage: "plus")
        }
        .help("Blocker hinzufügen")
    }

    private func add(name: String, domains: [String]) {
        let rule = BlockRule(name: name, domains: domains)
        store.addRule(rule)
        selection = .rule(rule.id)
    }
}
