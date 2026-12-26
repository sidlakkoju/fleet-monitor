import Charts
import SwiftUI

/// What is left of every AI plan, and the tokens used.
struct AIUsageView: View {
    @Environment(FleetModel.self) private var model
    #if os(macOS)
    @Environment(ComputerSetup.self) private var setup: ComputerSetup?
    #endif
    @AppStorage("aiUsageRange") private var range = HistoryRange.week
    @State private var tokens = TokenStore()
    @State private var width = 0.0

    private struct Refresh: Equatable {
        var machines: [Machine]
        var range: HistoryRange
        var isActive: Bool
        var reloads: Int
    }

    private var machines: [Machine] { model.machines.map(\.machine) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 16) {
                    Picker("Range", selection: $range) {
                        ForEach([HistoryRange.day, .week, .month]) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    let usage = tokens.usage(on: machines, range: range)
                    let providers = AIProvider.all(model.ai.accounts(on: machines, range: range), usage)
                    if !providers.isEmpty {
                        if let usage {
                            TokenPanel(usage: usage, range: range, isWide: width >= 640).id("Tokens")
                        }
                        ForEach(providers) { provider in
                            ProviderPanel(provider: provider, range: range, limitSpan: model.ai.span(on: machines, range: range), tokenSpan: usage?.span, width: width)
                                .id(provider.id)
                        }
                        notes
                    } else if machines.allSatisfy({ model.ai.isLoaded($0, range) }), usage?.scanning != true {
                        nothing
                    } else {
                        ProgressView("Loading").padding(.top, 80)
                    }
                }
                .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .refreshable {
                await model.ai.load(machines, range: range)
                await tokens.load(machines, range: range)
            }
            #if DEBUG
            .task {
                guard let name = DebugLaunch.current.section else { return }
                try? await Task.sleep(for: .seconds(3))
                proxy.scrollTo(name, anchor: .top)
            }
            #endif
        }
        .background(Theme.background)
        .navigationTitle("AI usage")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .loadsAIUsage(while: model.historyMayLoad, range: range)
        .task(id: Refresh(machines: machines, range: range, isActive: model.historyMayLoad, reloads: model.reloads)) {
            guard model.historyMayLoad else { return }
            while !Task.isCancelled {
                await tokens.load(machines, range: range)
                let isScanning = tokens.usage(on: machines, range: range)?.scanning == true
                try? await Task.sleep(for: .seconds(isScanning ? 3 : 60))
            }
        }
    }

    private var unread: [Machine] { machines.filter { model.ai.problems[$0.id] != nil } }

    private var notes: some View {
        ForEach(machines) { machine in
            if let problem = model.ai.problems[machine.id] {
                note("\(machine.name) is not included. \(problem.title).")
            } else if let problem = tokens.problems[machine.id] {
                note("The tokens used on \(machine.name) are not included. \(problem.text)")
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(Theme.dim).frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var nothing: some View {
        if let machine = unread.first, let problem = model.ai.problems[machine.id], unread.count == machines.count {
            Banner(icon: "exclamationmark.triangle", text: "\(machine.name): \(problem.title). \(problem.text)")
        }
        #if os(macOS)
        if setup != nil {
            ContentUnavailableView {
                Label("No AI plans", systemImage: "sparkles")
            } description: {
                Text("Turn on AI usage to see what is left of your Claude, Codex and Grok plans. The limits show up here a minute later.")
            } actions: {
                Button("Set up this computer") { model.sheet = .setup }
            }
        } else {
            noPlans
        }
        #else
        noPlans
        #endif
    }

    private var noPlans: some View {
        ContentUnavailableView {
            Label("No AI plans", systemImage: "sparkles")
        } description: {
            Text("Run this on a machine where you use Claude Code, Codex or Grok Build. The limits show up here a minute later.")
            Text("~/.local/bin/fleet-agent -ai-usage on").font(.figure).textSelection(.enabled)
        }
    }
}

private struct ChartHeading: View {
    var title: String
    var note: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.figureBold).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            if let note { Text(note).font(.small).foregroundStyle(Theme.dim) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

private struct TokenBars: View {
    var tracks: [HistoryTrack]
    var range: HistoryRange
    var span: ClosedRange<Date>
    @Binding var selected: Date?
    @ScaledMetric(relativeTo: .footnote) private var height = 150.0

    var body: some View {
        let picked = selected.flatMap { LineChart.pick(tracks, $0) }
        Chart {
            ForEach(tracks) { track in
                ForEach(track.points) { point in
                    BarMark(x: .value("Time", point.start, unit: range.barUnit), y: .value("Tokens", point.value))
                        .foregroundStyle(Theme.provider(track.id).opacity(picked == nil || picked?.start == point.start ? 1 : 0.35))
                        .accessibilityLabel("\(track.name), \(range.label(point.start))")
                        .accessibilityValue("\(Units.tokens(point.value)) tokens")
                }
            }
        }
        .historyAxes(span, Units.tokens)
        .dateSelection($selected)
        .frame(height: height)
    }
}

private struct TokenPanel: View {
    var usage: TokenUsage
    var range: HistoryRange
    var isWide: Bool
    @State private var selected: Date?

    private struct Share: Identifiable {
        var id: String
        var name: String
        var counts: TokenUsage.Counts
    }

    var body: some View {
        let tracks = usage.providers.map(\.track)
        let picked = selected.flatMap { LineChart.pick(tracks, $0) }
        let shares = usage.providers.map { provider in
            Share(id: provider.id, name: provider.name, counts: picked.map { provider.bar(at: $0.middle)?.counts ?? .init() } ?? provider.total)
        }
        let total = shares.reduce(TokenUsage.Counts()) { $0 + $1.counts }
        let when = picked.map { range.label($0.start) } ?? range.caption
        Panel(title: "tokens used", note: usage.scanning ? "still counting" : "all providers", accent: Theme.ai) {
            let layout = isWide ? AnyLayout(HStackLayout(alignment: .top, spacing: 24)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            layout {
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(Units.tokens(total.all)).font(.system(.largeTitle, design: .rounded, weight: .bold)).foregroundStyle(Theme.text)
                        Text(when).font(.small).foregroundStyle(Theme.dim)
                    }
                    .accessibilityElement(children: .combine)
                    ForEach(shares) { share in
                        KeyRow(color: Theme.provider(share.id), name: share.name,
                               value: Units.tokens(share.counts.all) + (Units.percent(total.all > 0 ? share.counts.all / total.all * 100 : 0)).leftPad(6))
                    }
                }
                .frame(width: isWide ? 230 : nil)
                VStack(alignment: .leading, spacing: 8) {
                    ChartHeading(title: "Tokens per \(range.barName)")
                    TokenBars(tracks: tracks, range: range, span: usage.span, selected: $selected)
                }
            }
            FactGrid(facts: [
                Fact(name: "cached input", value: Units.tokens(total.cacheRead)),
                Fact(name: "new input", value: Units.tokens(total.input)),
                Fact(name: "cache writes", value: Units.tokens(total.cacheWrite)),
                Fact(name: "output", value: Units.tokens(total.output)),
            ], minimum: 130)
        }
    }
}

private struct ProviderPanel: View {
    var provider: AIProvider
    var range: HistoryRange
    var limitSpan: ClosedRange<Date>?
    var tokenSpan: ClosedRange<Date>?
    var width: Double

    var body: some View {
        let only = provider.accounts.count == 1 ? provider.accounts[0] : nil
        Panel(title: provider.name.lowercased(), note: only?.newest.plan, accent: Theme.provider(provider.id)) {
            if width >= 820, let only {
                HStack(alignment: .top, spacing: 24) {
                    AccountLimits(account: only).frame(width: 230)
                    chart(only)
                    tokens
                }
            } else if width >= 560 {
                ForEach(provider.accounts) { account in
                    HStack(alignment: .top, spacing: 24) {
                        AccountLimits(account: account, title: only == nil ? account.newest.plan : nil)
                        chart(account)
                    }
                }
                tokens
            } else {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(provider.accounts) { account in
                        AccountLimits(account: account, title: only == nil ? account.newest.plan : nil)
                        chart(account)
                    }
                    tokens
                }
            }
        }
    }

    @ViewBuilder
    private func chart(_ account: AIAccount) -> some View {
        if let limitSpan, !account.tracks.isEmpty {
            LimitChart(tracks: account.tracks, color: Theme.provider(provider.id), range: range, span: limitSpan)
        }
    }

    @ViewBuilder
    private var tokens: some View {
        if let tokens = provider.tokens, let tokenSpan {
            ProviderTokens(tokens: tokens, range: range, span: tokenSpan)
        }
    }
}

private struct LimitChart: View {
    var tracks: [HistoryTrack]
    var color: Color
    var range: HistoryRange
    var span: ClosedRange<Date>
    @State private var selected: Date?

    var body: some View {
        let colors = [color, Theme.text]
        let index = { (id: String) in tracks.firstIndex { $0.id == id } ?? 0 }
        let picked = selected.flatMap { LineChart.pick(tracks, $0) }
        let spans = tracks.map { $0.span(within: span) }
        VStack(alignment: .leading, spacing: 8) {
            ChartHeading(title: "Limit left over time", note: picked.map { range.label($0.start, fine: true) } ?? "now")
            LineChart(tracks: tracks, color: { index($0) < 2 ? colors[index($0)] : Theme.dim }, isDashed: { index($0) >= 2 }, range: range,
                      span: spans.min { $0.lowerBound < $1.lowerBound } ?? span, ceiling: 100,
                      average: { id in tracks.first { $0.id == id }?.points.last?.value },
                      format: { Units.percent($0).trimmed + " left" }, axis: Units.axisPercent, selected: $selected)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct ProviderTokens: View {
    var tokens: TokenUsage.Provider
    var range: HistoryRange
    var span: ClosedRange<Date>
    @State private var selected: Date?

    var body: some View {
        let track = tokens.track
        let picked = selected.flatMap { LineChart.pick([track], $0) }
        VStack(alignment: .leading, spacing: 8) {
            ChartHeading(title: "Tokens per \(range.barName)", note: picked.map { "\(range.label($0.start)): \(Units.tokens($0.value))" } ?? "\(Units.tokens(tokens.total.all)) total")
            TokenBars(tracks: [track], range: range, span: span, selected: $selected)
            VStack(spacing: 6) {
                ForEach(tokens.models.prefix(3)) { model in
                    HStack(spacing: 8) {
                        Text(model.name).foregroundStyle(Theme.dim).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(Units.tokens(model.tokens)).foregroundStyle(Theme.text)
                    }
                    .font(.figure)
                    .lineLimit(1)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct AccountLimits: View {
    var account: AIAccount
    var title: String?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            VStack(alignment: .leading, spacing: 10) {
                ChartHeading(title: "Limits left", note: title)
                if let text = account.problemText(at: now) {
                    Label(text, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundStyle(Theme.caution).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(account.newest.windows) { window in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(window.name)
                            Spacer(minLength: 8)
                            Text(leftText(window, now)).fontWeight(.semibold)
                        }
                        .font(.figure)
                        .foregroundStyle(Theme.text)
                        BlockMeter(percent: window.left(at: now) ?? 0, color: Theme.ramp(window.used / 100))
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
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var facts: [Fact] {
        var facts: [Fact] = []
        if let credits = account.newest.credits { facts.append(Fact(name: "credits left", value: Units.fixed(credits, 2))) }
        if let spend = account.newest.spend { facts.append(Fact(name: "extra usage", value: spend.text)) }
        return facts
    }

    private func leftText(_ window: AIUsage.Window, _ now: Date) -> String {
        guard let left = window.left(at: now) else { return "–" }
        return left < 0.5 ? "used up" : Units.percent(left).trimmed + " left"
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
        Panel(title: "ai usage", note: "left · resets in", accent: Theme.ai, isHeader: false) { AIUsageRows(accounts: model.aiAccounts) }
    }
}

struct AIUsageRows: View {
    var accounts: [AIAccount]

    private struct Row: Identifiable {
        var id: String
        var label: String
        var left: Double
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
                    MeterRow(label: row.label.rightPad(width), percent: row.left, detail: row.reset.leftPad(resetWidth),
                             spoken: row.label + " limit, left and time to reset", color: Theme.ramp(row.used / 100))
                        .opacity(row.isStale ? 0.5 : 1)
                }
            }
        }
    }

    private func rows(at now: Date) -> [Row] {
        accounts.flatMap { account in
            let name = account.newest.name.lowercased().split(separator: " ").first.map(String.init) ?? ""
            return account.summary(at: now).map { window in
                Row(id: "\(account.id) \(window.id)", label: "\(name) \(window.name.lowercased())", left: window.left(at: now) ?? .nan, used: window.used,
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
        var reloads: Int
    }

    func body(content: Content) -> some View {
        let machines = model.machines.map(\.machine)
        content.task(id: Refresh(machines: machines, range: range, isActive: isActive, reloads: model.reloads)) {
            guard isActive else { return }
            while !Task.isCancelled {
                await model.ai.load(machines, range: range)
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }
}
