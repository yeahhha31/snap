import SwiftUI
import WatchConnectivity

struct WatchAccount: Identifiable {
    let id: String
    let name: String
    let currency: String
}

final class SnapWatchStore: NSObject, ObservableObject, WCSessionDelegate {
    @Published var snapshot: [String: Any] = [:]

    override init() {
        super.init()
        if WCSession.isSupported() {
            snapshot = WCSession.default.receivedApplicationContext
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    var hasAccess: Bool {
        guard let value = snapshot["accessUntil"] as? NSNumber else { return false }
        return value.doubleValue > Date().timeIntervalSince1970 * 1000
    }

    var accounts: [WatchAccount] {
        (snapshot["accounts"] as? [[String: Any]] ?? []).compactMap { item in
            guard let id = item["id"] as? String, let currency = item["currency"] as? String else { return nil }
            return WatchAccount(id: id, name: item["name"] as? String ?? currency, currency: currency)
        }
    }

    func label(_ key: String, _ fallback: String) -> String {
        (snapshot["labels"] as? [String: String])?[key] ?? fallback
    }

    func add(kind: String, amount: String, account: WatchAccount, note: String) -> Bool {
        guard hasAccess, let owner = snapshot["owner"] as? String,
              WCSession.default.activationState == .activated,
              let value = Decimal(string: amount.replacingOccurrences(of: ",", with: "."), locale: Locale(identifier: "en_US_POSIX")),
              value > 0 else { return false }
        WCSession.default.transferUserInfo([
            "id": UUID().uuidString.lowercased(),
            "kind": kind, "amount": amount, "account": account.id, "note": note,
            "owner": owner, "date": Int64(Date().timeIntervalSince1970 * 1000),
        ])
        return true
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async { self.snapshot = session.receivedApplicationContext }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        DispatchQueue.main.async { self.snapshot = applicationContext }
    }
}

struct SnapWatchHome: View {
    @ObservedObject var store: SnapWatchStore

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 60)) { _ in
                List {
                    if store.hasAccess {
                        Section(store.label("budget", "Available today")) {
                            ForEach(store.snapshot["budget"] as? [String] ?? [], id: \.self) { value in
                                Text(value).font(.title3.bold()).privacySensitive()
                            }
                            HStack {
                                action("income", "arrow.down.left")
                                Spacer()
                                action("expense", "arrow.up.right")
                            }
                        }
                        if let goals = store.snapshot["goals"] as? [[String: Any]], !goals.isEmpty {
                            Section(store.label("goals", "Goals")) {
                                ForEach(goals.indices, id: \.self) { index in
                                    VStack(alignment: .leading) {
                                        Text(goals[index]["name"] as? String ?? "")
                                        ProgressView(value: Double(goals[index]["progress"] as? Int ?? 0), total: 100)
                                    }
                                    .privacySensitive()
                                }
                            }
                        }
                        if let payments = store.snapshot["payments"] as? [String], !payments.isEmpty {
                            Section(store.label("payments", "Payments")) {
                                ForEach(payments.indices, id: \.self) { index in
                                    Text(payments[index]).privacySensitive()
                                }
                            }
                        }
                    } else {
                        Text("Snap Plus").font(.headline)
                        Text(store.label("refresh", "Refresh on iPhone"))
                    }
                }
            }
            .navigationTitle("$nap")
        }
    }

    private func action(_ kind: String, _ icon: String) -> some View {
        NavigationLink {
            SnapWatchEntry(store: store, kind: kind)
        } label: {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .semibold))
                .accessibilityLabel(store.label(kind, kind == "income" ? "Income" : "Expense"))
        }
        .buttonStyle(.bordered)
    }
}

struct SnapWatchEntry: View {
    @ObservedObject var store: SnapWatchStore
    let kind: String
    @State private var amount = ""
    @State private var note = ""
    @State private var accountId = ""
    @State private var queued = false

    var body: some View {
        List {
            if queued {
                Text(store.label("pending", "Waiting to sync"))
            } else {
                TextField(store.label("amount", "Amount"), text: $amount)
                TextField(store.label("note", "Note"), text: $note)
                Picker(store.label("account", "Account"), selection: $accountId) {
                    ForEach(store.accounts) { row in
                        Text("\(row.name) · \(row.currency)").tag(row.id)
                    }
                }
                Button(store.label("save", "Save")) {
                    if let account = store.accounts.first(where: { $0.id == accountId }) {
                        queued = store.add(kind: kind, amount: amount, account: account, note: note)
                    }
                }
                .disabled(!store.hasAccess || amount.isEmpty || accountId.isEmpty)
            }
        }
        .onAppear { accountId = store.accounts.first?.id ?? "" }
        .navigationTitle(store.label(kind, kind))
    }
}

@main
struct SnapWatch: App {
    @StateObject private var store = SnapWatchStore()
    var body: some Scene {
        WindowGroup { SnapWatchHome(store: store) }
    }
}
