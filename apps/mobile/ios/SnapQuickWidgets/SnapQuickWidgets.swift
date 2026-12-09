import SwiftUI
import WidgetKit

struct QuickEntry: TimelineEntry {
    let date: Date
}

struct QuickProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuickEntry { QuickEntry(date: .now) }

    func getSnapshot(in context: Context, completion: @escaping (QuickEntry) -> Void) {
        completion(QuickEntry(date: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<QuickEntry>) -> Void) {
        completion(Timeline(entries: [QuickEntry(date: .now)], policy: .never))
    }
}

enum QuickKind: String {
    case income, expense, menu

    var url: URL {
        URL(string: "snap://quick/\(rawValue)")!
    }

    var symbol: String {
        switch self {
        case .income: "arrow.down.left"
        case .expense: "arrow.up.right"
        case .menu: "plus"
        }
    }

    var title: String {
        let region = Locale.current.language.languageCode?.identifier
        let labels: [String: (String, String, String)] = [
            "ru": ("Доход", "Расход", "Быстрый ввод"),
            "be": ("Даход", "Расход", "Хуткі ўвод"),
            "uk": ("Дохід", "Витрата", "Швидке введення"),
            "pl": ("Dochód", "Wydatek", "Szybki wpis"),
            "de": ("Einnahme", "Ausgabe", "Schnellerfassung"),
        ]
        let row = labels[region ?? "en"] ?? ("Income", "Expense", "Quick entry")
        switch self {
        case .income: return row.0
        case .expense: return row.1
        case .menu: return row.2
        }
    }
}

struct QuickWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let kind: QuickKind

    var body: some View {
        Group {
            if kind == .menu && (family == .systemMedium || family == .systemLarge) {
                HStack(spacing: 16) {
                    Link(destination: QuickKind.income.url) { button(.income) }
                    Link(destination: QuickKind.expense.url) { button(.expense) }
                }
            } else {
                button(kind)
                    .widgetURL(kind.url)
            }
        }
        .containerBackground(.background, for: .widget)
    }

    private func button(_ action: QuickKind) -> some View {
        VStack(spacing: 8) {
            Image(systemName: action.symbol)
                .font(.system(size: 21, weight: .semibold))
            if family != .accessoryCircular {
                Text(action.title).font(.system(.caption, weight: .medium))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.primary)
        .accessibilityLabel(action.title)
    }
}

struct SnapQuickWidget: Widget {
    let kind: QuickKind

    init() { kind = .menu }

    init(kind: QuickKind) { self.kind = kind }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "snap.quick.\(kind.rawValue)", provider: QuickProvider()) { _ in
            QuickWidgetView(kind: kind)
        }
        .configurationDisplayName(kind.title)
        .description(Text(verbatim: "$nap"))
        .supportedFamilies(kind == .menu
            ? [.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular]
            : [.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

struct FinanceEntry: TimelineEntry {
    let date: Date
    let summary: [String: Any]

    var available: Bool {
        guard let expires = summary["widgetAccessUntil"] as? NSNumber else { return false }
        return date.timeIntervalSince1970 * 1000 < expires.doubleValue
    }

    func label(_ key: String, _ fallback: String) -> String {
        (summary["labels"] as? [String: String])?[key] ?? fallback
    }
}

struct FinanceProvider: TimelineProvider {
    func placeholder(in context: Context) -> FinanceEntry { FinanceEntry(date: .now, summary: [:]) }

    func getSnapshot(in context: Context, completion: @escaping (FinanceEntry) -> Void) {
        completion(load())
    }

    private func load() -> FinanceEntry {
        FinanceEntry(date: .now,
            summary: UserDefaults(suiteName: "group.com.yeahhha31.snapMobile.widgets")?
                .dictionary(forKey: "summary") ?? [:])
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FinanceEntry>) -> Void) {
        let entry = load()
        var entries = [entry]
        if let millis = entry.summary["widgetAccessUntil"] as? NSNumber {
            let time = Date(timeIntervalSince1970: millis.doubleValue / 1000)
            if time > entry.date { entries.append(FinanceEntry(date: time, summary: [:])) }
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

struct SnapFinanceWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "snap.finance", provider: FinanceProvider()) { entry in
            FinanceWidgetView(entry: entry)
        }
        .configurationDisplayName("Snap Plus")
        .description(Text(verbatim: "$nap"))
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular])
    }
}

struct FinanceWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: FinanceEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if entry.available {
                if family == .systemMedium || family == .systemLarge {
                    field("balance", "Balance")
                }
                field("budget", "Available today")
                if family != .accessoryRectangular,
                   let goal = (entry.summary["goals"] as? [[String: Any]])?.first {
                    Text(goal["name"] as? String ?? "").font(.caption)
                    ProgressView(value: Double(goal["progress"] as? Int ?? 0), total: 100)
                }
            } else {
                Text("Snap Plus").font(.headline)
                Text("—")
            }
        }
        .privacySensitive()
        .containerBackground(.background, for: .widget)
    }

    private func field(_ key: String, _ fallback: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.label(key, fallback)).font(.caption2)
            Text((entry.summary[key] as? [String])?.first ?? "—")
                .font(.headline)
                .lineLimit(1)
        }
    }
}

@main
struct SnapQuickWidgets: WidgetBundle {
    var body: some Widget {
        SnapQuickWidget(kind: .menu)
        SnapQuickWidget(kind: .income)
        SnapQuickWidget(kind: .expense)
        SnapFinanceWidget()
    }
}
