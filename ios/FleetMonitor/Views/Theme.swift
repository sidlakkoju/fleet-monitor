import SwiftUI

enum Theme {
    static let background = Color("Background")
    static let text = Color(red: 0.90, green: 0.92, blue: 0.94)
    static let dim = Color(red: 0.61, green: 0.65, blue: 0.70)
    static let unlit = Color.white.opacity(0.09)

    static let good = Color(red: 0.30, green: 0.84, blue: 0.51)
    static let caution = Color(red: 0.96, green: 0.80, blue: 0.32)
    static let critical = Color(red: 0.98, green: 0.42, blue: 0.42)

    static let cpu = Color(red: 0.36, green: 0.78, blue: 1.00)
    static let gpu = Color(red: 0.62, green: 0.86, blue: 0.40)
    static let memory = Color(red: 0.75, green: 0.61, blue: 0.97)
    static let disk = Color(red: 0.50, green: 0.67, blue: 1.00)
    static let network = Color(red: 0.32, green: 0.84, blue: 0.77)
    static let upload = Color(red: 0.93, green: 0.56, blue: 0.80)
    static let sensors = Color(red: 0.97, green: 0.63, blue: 0.42)
    static let battery = Color(red: 0.92, green: 0.82, blue: 0.48)
    static let ai = Color(red: 0.86, green: 0.60, blue: 0.95)
    static let processes = Color(red: 0.95, green: 0.53, blue: 0.60)

    // Chart fills. Darker than the colours above, so that neighbours in a stack
    // stay apart, for colour-blind readers too.
    static let partSystem = Color(red: 0.85, green: 0.47, blue: 0.25)

    static func part(_ id: String) -> Color {
        switch id {
        case "cpu": Color(red: 0.18, green: 0.61, blue: 0.88)
        case "gpu": Color(red: 0.44, green: 0.66, blue: 0.23)
        case "memory": Color(red: 0.60, green: 0.44, blue: 0.91)
        case "system": partSystem
        default: dim
        }
    }

    static func machine(_ index: Int) -> Color {
        let colors = [(0.20, 0.55, 0.93), (0.91, 0.40, 0.14), (0.00, 0.66, 0.53), (0.82, 0.56, 0.02),
                      (0.89, 0.30, 0.55), (0.04, 0.67, 0.14), (0.60, 0.53, 0.94), (0.92, 0.38, 0.39)]
        guard colors.indices.contains(index) else { return dim }
        return Color(red: colors[index].0, green: colors[index].1, blue: colors[index].2)
    }

    static func provider(_ id: String) -> Color {
        switch id {
        case "claude": Color(red: 0.851, green: 0.467, blue: 0.341)
        case "codex": Color(red: 0.098, green: 0.702, blue: 0.541)
        case "grok": Color(red: 0.561, green: 0.522, blue: 0.961)
        default: dim
        }
    }

    static func ramp(_ position: Double) -> Color {
        let stops = [(0.27, 0.84, 0.50), (0.96, 0.82, 0.30), (0.98, 0.38, 0.38)]
        let x = min(max(position, 0), 1) * 2
        let i = min(Int(x), 1)
        let f = x - Double(i)
        let a = stops[i], b = stops[i + 1]
        return Color(red: a.0 + (b.0 - a.0) * f, green: a.1 + (b.1 - a.1) * f, blue: a.2 + (b.2 - a.2) * f)
    }

    static func color(_ level: Warning.Level) -> Color { level == .critical ? critical : caution }
}

extension Font {
    #if os(macOS) // where the text styles are smaller
    static let figure = Font.system(size: 12, design: .monospaced)
    static let figureBold = Font.system(size: 12, weight: .semibold, design: .monospaced)
    static let small = Font.system(size: 11, design: .monospaced)
    static let panelTitle = Font.system(size: 13, weight: .semibold, design: .monospaced)
    #else
    static let figure = Font.system(.footnote, design: .monospaced)
    static let figureBold = Font.system(.footnote, design: .monospaced, weight: .semibold)
    static let small = Font.system(.caption, design: .monospaced)
    static let panelTitle = Font.system(.subheadline, design: .monospaced, weight: .semibold)
    #endif
}

struct Panel<Content: View>: View {
    var title: String
    var note: String?
    var accent: Color
    var isHeader = true
    @ViewBuilder var content: Content
    @ScaledMetric(relativeTo: .subheadline) private var tagHeight = 20.0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.top, tagHeight + 6)
            .padding(.bottom, 14)
            .background {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(accent.opacity(0.45), lineWidth: 1)
                    .padding(.top, tagHeight / 2 - 1)
            }
            .overlay(alignment: .top) {
                HStack(spacing: 12) {
                    tag(title, font: .panelTitle, color: accent)
                        .accessibilityAddTraits(isHeader ? .isHeader : [])
                        .layoutPriority(1)
                    Spacer(minLength: 0)
                    if let note { tag(note, font: .small, color: Theme.dim) }
                }
                .padding(.horizontal, 14)
            }
    }

    private func tag(_ text: String, font: Font, color: Color) -> some View {
        Text(text)
            .font(font)
            .foregroundStyle(color)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 6)
            .background(Theme.background)
            .frame(height: tagHeight)
    }
}

struct WarningList: View {
    var warnings: [Warning]

    var body: some View {
        VStack(spacing: 5) { ForEach(warnings) { row($0) } }
    }

    private func row(_ warning: Warning) -> some View {
        Label {
            Text(warning.text).foregroundStyle(Theme.text)
        } icon: {
            Image(systemName: warning.level == .critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.color(warning.level))
        }
        .font(.system(.footnote, weight: .medium))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.color(warning.level).opacity(0.14), in: .rect(cornerRadius: 8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((warning.level == .critical ? "Critical. " : "Warning. ") + warning.text)
    }
}

struct ProblemNote: View {
    var problem: AgentProblem?
    var receivedAt: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { context in
            VStack(alignment: .leading, spacing: 3) {
                Label(headline(now: context.date), systemImage: icon)
                    .font(.system(.footnote, weight: .semibold))
                    .foregroundStyle(problem == nil ? Theme.dim : Theme.critical)
                if let problem {
                    Text(problem.text)
                        .font(.footnote)
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var icon: String {
        switch problem {
        case .badToken: "key.slash"
        case .agent, .blocked: "xmark.octagon"
        case .unreachable: "wifi.slash"
        case nil: "clock"
        }
    }

    private func headline(now: Date) -> String {
        let title = problem?.title ?? "Updating"
        guard let receivedAt else { return title }
        return "\(title) · values from \(Units.ago(now.timeIntervalSince(receivedAt)))"
    }
}
