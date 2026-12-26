import SwiftUI

struct SetupView: View {
    @Environment(ComputerSetup.self) private var setup: ComputerSetup?

    var body: some View {
        if let setup { SetupDialog(setup: setup) }
    }
}

private struct SetupDialog: View {
    let setup: ComputerSetup

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Set up this computer").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            VStack(spacing: 14) {
                SetupSwitch(title: "Background monitoring", text: "Keeps the energy history and lets your other devices see this computer.",
                            isOn: setup.monitoringIsOn, isBusy: setup.busy == .monitoring,
                            canSwitch: setup.monitoringIsOn ? setup.canSwitch : setup.canSwitchOn()) { on in
                    Task { await setup.setMonitoring(on) }
                }
                Divider()
                SetupSwitch(title: "AI usage", text: "Shows what is left of your Claude, Codex and Grok plans.", note: setup.state?.status.ai.found,
                            isOn: setup.aiIsOn, isBusy: setup.busy == .ai,
                            canSwitch: setup.aiIsOn ? setup.canSwitch : setup.canSwitchOn()) { on in
                    Task { await setup.setAI(on) }
                }
            }
            .setupBox()
            if let problem = setup.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.critical)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let steps = setup.state?.steps, !steps.isEmpty {
                VStack(spacing: 12) {
                    ForEach(steps, id: \.self) { step in
                        if step != steps.first { Divider() }
                        SetupStepRow(step: step, isBusy: setup.busy == .step(step), canPress: setup.busy == nil) {
                            Task { await setup.perform(step) }
                        }
                        if step == .showCode, let pairing = setup.pairing { SetupCode(pairing: pairing) }
                    }
                }
                .setupBox()
            }
            HStack {
                Spacer()
                Button(setup.monitoringIsOn || setup.aiIsOn ? "Done" : "Not now") { setup.close() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onExitCommand { setup.close() }
        .task { await setup.poll() }
    }
}

private extension View {
    func setupBox() -> some View {
        padding(14).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
    }
}

private struct SetupSwitch: View {
    var title: String
    var text: String
    var note: String?
    var isOn: Bool
    var isBusy: Bool
    var canSwitch: Bool
    var change: @MainActor (Bool) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(Theme.dim)
                if let note { Text(note).font(.callout).foregroundStyle(Theme.dim) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityHidden(true)
            Spacer(minLength: 8)
            if isBusy { ProgressView().controlSize(.small) }
            Toggle(title, isOn: Binding(get: { isOn }, set: { change($0) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .disabled(!canSwitch)
                .accessibilityHint([text, note].compactMap(\.self).joined(separator: " "))
        }
    }
}

private struct SetupStepRow: View {
    var step: SetupStep
    var isBusy: Bool
    var canPress: Bool
    var press: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(step.reason).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if isBusy { ProgressView().controlSize(.small) }
            Button(step.button, action: press).disabled(!canPress).fixedSize()
        }
    }
}

private struct SetupCode: View {
    var pairing: SetupStatus.Pairing

    var body: some View {
        VStack(spacing: 10) {
            QRCode(rows: pairing.qr).frame(width: 200, height: 200)
            Text("Scan this in Fleety. It works once, for 10 minutes.").foregroundStyle(Theme.dim)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct QRCode: View {
    var rows: [String]
    private static let margin = 4

    var body: some View {
        Canvas { context, size in
            let cell = (min(size.width, size.height) / Double(rows.count + 2 * Self.margin)).rounded(.down)
            let start = (min(size.width, size.height) - cell * Double(rows.count)) / 2
            var path = Path()
            for (y, row) in rows.enumerated() {
                for (x, module) in row.utf8.enumerated() where module == UInt8(ascii: "1") {
                    path.addRect(CGRect(x: start + Double(x) * cell, y: start + Double(y) * cell, width: cell, height: cell))
                }
            }
            context.fill(path, with: .color(.black))
        }
        .background(.white, in: .rect(cornerRadius: 8))
        .accessibilityLabel("Setup code")
    }
}
