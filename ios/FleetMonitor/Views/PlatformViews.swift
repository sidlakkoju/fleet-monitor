import SwiftUI

/// The few places where the two platforms need different modifiers.
extension View {
    /// The title of a pushed screen on the iPhone and of a sheet on the Mac, which shows no navigation title there.
    func screenTitle(_ title: String) -> some View {
        #if os(macOS)
        safeAreaInset(edge: .top, spacing: 0) {
            Text(title).font(.headline).frame(maxWidth: .infinity, alignment: .leading).padding([.horizontal, .top], 20)
        }
        #else
        navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        #endif
    }

    /// For addresses, codes and names that the keyboard must not correct.
    func literalInput(isURL: Bool = false) -> some View {
        #if os(macOS)
        autocorrectionDisabled()
        #else
        keyboardType(isURL ? .URL : .default)
            .textContentType(.none)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
        #endif
    }

    func decimalInput() -> some View {
        #if os(macOS)
        self
        #else
        keyboardType(.decimalPad)
        #endif
    }

    /// A sheet: half a screen on the iPhone, a dialog of this height on the Mac.
    func dialog(height: CGFloat, isLarge: Bool = false) -> some View {
        #if os(macOS)
        formStyle(.grouped).frame(width: 460, height: height)
        #else
        presentationDetents(isLarge ? [.large] : [.medium, .large])
        #endif
    }

    /// The side a panel goes to when `PanelColumns` has room for two.
    func column(_ index: Int) -> some View { layoutValue(key: PanelColumn.self, value: index) }
}

enum Metrics {
    #if os(macOS)
    static let target: CGFloat = 26
    #else
    static let target: CGFloat = 44
    #endif
}

private struct PanelColumn: LayoutValueKey {
    static let defaultValue: Int? = nil
}

/// Stacks panels in one column, or in two when there is room. A panel without a `column` takes the full width.
struct PanelColumns: Layout {
    var spacing: CGFloat = 16
    var twoColumnWidth: CGFloat = 820

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 400, height: 0)).width
        return CGSize(width: width, height: frames(width, subviews).map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(bounds.width, subviews)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }

    private func frames(_ width: CGFloat, _ subviews: Subviews) -> [CGRect] {
        let isWide = width >= twoColumnWidth
        let half = (width - spacing) / 2
        var bottoms: [CGFloat] = [0, 0]
        return subviews.map { subview in
            let column = isWide ? subview[PanelColumn.self] : nil
            let columnWidth = column == nil ? width : half
            let height = subview.sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height
            let top = column.map { bottoms[$0] } ?? bottoms.max()!
            let bottom = height > 0 ? top + height + spacing : top
            if let column { bottoms[column] = bottom } else { bottoms = [bottom, bottom] }
            return CGRect(x: column == 1 ? half + spacing : 0, y: top, width: columnWidth, height: height)
        }
    }
}
