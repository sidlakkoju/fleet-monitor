import SwiftUI

struct PriceSection: View {
    @AppStorage(Electricity.key) private var price = Electricity.usual
    @State private var text = ""

    var body: some View {
        Section {
            LabeledContent("Price per kWh, $") {
                TextField("Price per kWh in dollars", text: $text, prompt: Text(Units.fixed(Electricity.usual, 2)))
                    .labelsHidden()
                    .decimalInput()
                    .multilineTextAlignment(.trailing)
            }
            .onAppear { text = price.formatted(.number.precision(.fractionLength(2...4)).grouping(.never)) }
            .onChange(of: text) { _, text in
                if let value = text.isEmpty ? Electricity.usual : Electricity.parse(text) { price = value }
            }
        } header: {
            Text("Electricity")
        } footer: {
            if !text.isEmpty, Electricity.parse(text) == nil {
                Text("Enter a number from 0 to 100.").foregroundStyle(Theme.critical)
            } else {
                Text("Used for the costs in the history. Empty means $\(Units.fixed(Electricity.usual, 2)).")
            }
        }
    }
}
