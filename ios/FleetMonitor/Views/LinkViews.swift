import SwiftUI

struct LinkConfirmView: View {
    let link: MachineLink
    @Environment(FleetModel.self) private var model

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Name", value: link.name)
                    LabeledContent("Address") {
                        Text(link.address.fullText).font(.system(.body, design: .monospaced))
                    }
                    LabeledContent("Token", value: "included")
                } footer: {
                    if let existing = model.existing(at: link.address) {
                        Text("This address is already saved as \(existing.name). Its name and token will be replaced.")
                            .foregroundStyle(Theme.caution)
                    } else {
                        Text("Add this machine only if you made the setup code yourself.")
                    }
                }
                #if os(iOS)
                Section { confirm }
                #endif
            }
            .screenTitle(model.existing(at: link.address) == nil ? "Add this machine?" : "Replace this machine?")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.sheet = nil } }
                #if os(macOS)
                ToolbarItem(placement: .confirmationAction) { confirm }
                #endif
            }
        }
        .dialog(height: 205)
    }

    private var confirm: some View {
        Button(model.existing(at: link.address) == nil ? "Add machine" : "Replace machine") { model.accept(link) }
    }
}

struct BadLinkView: View {
    let text: String
    @Environment(FleetModel.self) private var model

    var body: some View {
        NavigationStack {
            ContentUnavailableView("Link not used", systemImage: "exclamationmark.triangle", description: Text(text + " Nothing was changed."))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close") { model.sheet = nil } }
                }
        }
        .dialog(height: 235)
    }
}
