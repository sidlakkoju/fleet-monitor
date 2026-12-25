import SwiftUI

struct EmptyFleet: View {
    @Environment(FleetModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 44))
                    .foregroundStyle(Theme.good)
                    .accessibilityHidden(true)
                Text("No machines yet").font(.title2.weight(.semibold))
                Text("Run this on a machine in your tailnet, then copy the line it prints.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.dim)
                    .multilineTextAlignment(.center)
                CommandText()
                    .padding(.bottom, 8)
                Button { model.sheet = .settings(.paste) } label: {
                    Label("Paste setup code", systemImage: "doc.on.clipboard").frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(.black)
                #if os(iOS)
                Button { model.sheet = .settings(.scan) } label: {
                    Label("Scan setup code", systemImage: "qrcode.viewfinder").frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.bordered)
                #endif
                Button { model.sheet = .settings(.add) } label: {
                    Text("Add by hand").frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.bordered)
            }
            .frame(maxWidth: 340)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
        .scrollBounceBehavior(.basedOnSize)
    }
}
