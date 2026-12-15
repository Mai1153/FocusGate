import SwiftUI

struct RuntimeDisplay {
    let text: String
    let symbol: String
    let color: Color

    init(_ runtime: RuleRuntime, now: Date) {
        switch runtime {
        case .disabled:
            text = "Deaktiviert"; symbol = "pause.circle"; color = .secondary
        case .scheduledOff(let next):
            text = next.map { "Inaktiv · ab \(Fmt.smart($0, now: now))" } ?? "Inaktiv (Zeitplan)"
            symbol = "moon.zzz"; color = .secondary
        case .blocked(let until):
            text = until.map { "Blockiert bis \(Fmt.smart($0, now: now))" } ?? "Blockiert"
            symbol = "nosign"; color = .red
        case .limit(let status):
            switch status {
            case .unlocked(let until):
                text = "Entsperrt · noch \(Fmt.countdown(until.timeIntervalSince(now)))"
                symbol = "lock.open"; color = .green
            case .cooldown(let until):
                text = "Cooldown · noch \(Fmt.countdown(until.timeIntervalSince(now)))"
                symbol = "hourglass"; color = .orange
            case .exhausted:
                text = "Tageslimit erreicht"
                symbol = "moon.fill"; color = .purple
            case .available(let left):
                text = "Gesperrt · entsperrbar" + (left.map { " (\($0)× übrig)" } ?? "")
                symbol = "timer"; color = .blue
            }
        }
    }
}

/// A minutes value editable as number field + stepper, with a human readable hint.
struct MinutesField: View {
    let title: String
    @Binding var value: Int
    var range: ClosedRange<Int>
    var step: Int = 5
    var zeroText: String?

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            TextField("", value: Binding(get: { value }, set: { value = min(max($0, range.lowerBound), range.upperBound) }), format: .number)
                .frame(width: 64)
                .multilineTextAlignment(.trailing)
                .textFieldStyle(.roundedBorder)
            Text("Min").foregroundStyle(.secondary)
            Stepper("", value: $value, in: range, step: step).labelsHidden()
            Text(hint)
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .leading)
        }
    }

    private var hint: String {
        if value == 0, let zeroText { return zeroText }
        return value >= 60 ? "= \(Fmt.minutes(value))" : ""
    }
}

struct WarningBox: View {
    let text: String
    var color: Color = .orange
    var symbol = "exclamationmark.triangle.fill"

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}
