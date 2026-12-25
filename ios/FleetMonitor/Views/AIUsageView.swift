import SwiftUI

/// The limits of every AI plan, with their history.
struct AIUsageView: View {
    @Environment(FleetModel.self) private var model
    @AppStorage("aiUsageRange") private var range = HistoryRange.week

    private var machines: [Machine] { model.machines.map(\.machine) }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Picker("Range", selection: $range) {
                    ForEach([HistoryRange.day, .week, .month]) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                let accounts = model.ai.accounts(on: machines, range: range)
                if !accounts.isEmpty {
                    PanelColumns {
                        ForEach(accounts) { account in
                            AIAccountPanel(account: account).column(0)
                            if let span = model.ai.span(on: machines, range: range), !account.tracks.isEmpty {
                                history(account, span).column(1)
                            }
                        }
                    }
                    ForEach(unread) { machine in
                        Text("\(machine.name) is not included. \(model.ai.problems[machine.id]?.title ?? "").")
                            .font(.footnote).foregroundStyle(Theme.dim).frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else if machines.allSatisfy({ model.ai.isLoaded($0, range) }) {
                    nothing
                } else {
                    ProgressView("Loading").padding(.top, 80)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .refreshable { await model.ai.load(machines, range: range) }
        .background(Theme.background)
        .navigationTitle("AI usage")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .loadsAIUsage(while: model.historyMayLoad, range: range)
    }

    private var unread: [Machine] { machines.filter { model.ai.problems[$0.id] != nil } }

    private func history(_ account: AIAccount, _ span: ClosedRange<Date>) -> some View {
        LinePanel(title: "\(account.newest.name.lowercased()) history", accent: Theme.ai, tracks: account.tracks,
                  color: { id in Theme.machine(account.newest.windows.firstIndex { $0.id == id } ?? 0) },
                  range: range, span: span, ceiling: 100, summary: "highest",
                  average: { id in account.tracks.first { $0.id == id }?.points.map(\.value).max() },
                  format: { Units.percent($0).trimmed })
    }

    @ViewBuilder
    private var nothing: some View {
        if let machine = unread.first, let problem = model.ai.problems[machine.id], unread.count == machines.count {
            Banner(icon: "exclamationmark.triangle", text: "\(machine.name): \(problem.title). \(problem.text)")
        }
        ContentUnavailableView {
            Label("No AI plans", systemImage: "sparkles")
        } description: {
            Text("Run this on a machine where you use Claude Code, Codex or Grok Build. The limits show up here a minute later.")
            Text("~/.local/bin/fleet-agent -ai-usage on").font(.figure).textSelection(.enabled)
        }
    }
}

private struct AIAccountPanel: View {
    var account: AIAccount

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            Panel(title: account.newest.name.lowercased(), note: account.newest.plan, accent: Theme.ai) {
                if let text = account.problemText(at: now) {
                    Label(text, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundStyle(Theme.caution).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(account.newest.windows) { window in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(window.name)
                            Spacer(minLength: 8)
                            Text(window.used(at: now).map { Units.percent($0).trimmed + " used" } ?? "–")
                        }
                        .font(.figure)
                        .foregroundStyle(Theme.text)
                        BlockMeter(percent: window.used(at: now) ?? 0, color: nil)
                        Text(resetText(window, now)).font(.small).foregroundStyle(Theme.dim)
                    }
                    .accessibilityElement(children: .combine)
                }
                .opacity(account.isStale(at: now) ? 0.5 : 1)
                ForEach(facts) { fact in
                    HStack {
                        Text(fact.name).foregroundStyle(Theme.dim)
                        Spacer(minLength: 8)
                        Text(fact.value).foregroundStyle(Theme.text)
                    }
                    .font(.figure)
                    .accessibilityElement(children: .combine)
                }
                Text(source(now)).font(.small).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var facts: [Fact] {
        var facts: [Fact] = []
        if let credits = account.newest.credits { facts.append(Fact(name: "credits left", value: Units.fixed(credits, 2))) }
        if let spend = account.newest.spend { facts.append(Fact(name: "extra usage", value: spend.text)) }
        return facts
    }

    private func resetText(_ window: AIUsage.Window, _ now: Date) -> String {
        guard let resetsAt = window.resetsAt else { return "not started" }
        guard let left = window.resetsIn(at: now) else { return "has reset, not read since" }
        let day: Date.FormatStyle = left < 6 * 86400 ? .dateTime.weekday(.abbreviated) : .dateTime.month(.abbreviated).day()
        let time = Date(timeIntervalSince1970: resetsAt).formatted(day.hour().minute())
        return "resets in \(Units.duration(left)), \(time)"
    }

    private func source(_ now: Date) -> String {
        let machines = account.machines.formatted(.list(type: .and))
        guard let readAt = account.newest.readAt else { return "from \(machines)" }
        return "read \(Units.ago(now.timeIntervalSince1970 - readAt)) · from \(machines)"
    }
}

/// The main limits of every plan, one line each, for the overview.
struct AIUsageCard: View {
    @Environment(FleetModel.self) private var model

    var body: some View {
        if !model.aiAccounts.isEmpty {
            #if os(macOS)
            Button { model.path = [.ai] } label: { card }.buttonStyle(CardButtonStyle())
            #else
            NavigationLink(value: Route.ai) { card }.buttonStyle(CardButtonStyle())
            #endif
        }
    }

    private var card: some View {
        Panel(title: "ai usage", note: "resets in", accent: Theme.ai, isHeader: false) { AIUsageRows(accounts: model.aiAccounts) }
    }
}

struct AIUsageRows: View {
    var accounts: [AIAccount]

    private struct Row: Identifiable {
        var id: String
        var label: String
        var used: Double
        var reset: String
        var isStale: Bool
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let rows = rows(at: context.date)
            let width = rows.map(\.label.count).max() ?? 0
            let resetWidth = rows.map(\.reset.count).max() ?? 0
            VStack(alignment: .leading, spacing: 10) {
                ForEach(rows) { row in
                    MeterRow(label: row.label.rightPad(width), percent: row.used, detail: row.reset.leftPad(resetWidth), spoken: row.label + " limit, time to reset")
                        .opacity(row.isStale ? 0.5 : 1)
                }
            }
        }
    }

    private func rows(at now: Date) -> [Row] {
        accounts.flatMap { account in
            let name = account.newest.name.lowercased().split(separator: " ").first.map(String.init) ?? ""
            return account.summary(at: now).map { window in
                Row(id: "\(account.id) \(window.id)", label: "\(name) \(window.name.lowercased())", used: window.used(at: now) ?? .nan,
                    reset: window.resetsIn(at: now).map(Units.duration) ?? "–", isStale: account.isStale(at: now))
            }
        }
    }
}

extension FleetModel {
    var aiAccounts: [AIAccount] { ai.accounts(on: machines.map(\.machine)) }
}

extension View {
    /// Asks the agents once a minute. They answer from memory; this causes no request to a provider.
    func loadsAIUsage(while isActive: Bool, range: HistoryRange? = nil) -> some View {
        modifier(AIUsageLoader(isActive: isActive, range: range))
    }
}

private struct AIUsageLoader: ViewModifier {
    var isActive: Bool
    var range: HistoryRange?
    @Environment(FleetModel.self) private var model

    private struct Refresh: Equatable {
        var machines: [Machine]
        var range: HistoryRange?
        var isActive: Bool
    }

    func body(content: Content) -> some View {
        let machines = model.machines.map(\.machine)
        content.task(id: Refresh(machines: machines, range: range, isActive: isActive)) {
            guard isActive else { return }
            while !Task.isCancelled {
                await model.ai.load(machines, range: range)
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }
}
