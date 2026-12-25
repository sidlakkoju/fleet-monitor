import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct PasteControl: UIViewRepresentable {
    var onPaste: @MainActor (String) -> Void

    func makeUIView(context: Context) -> PasteTarget {
        let view = PasteTarget()
        view.onPaste = onPaste
        return view
    }

    func updateUIView(_ view: PasteTarget, context: Context) {
        view.onPaste = onPaste
    }
}

final class PasteTarget: UIView {
    var onPaste: (@MainActor (String) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        pasteConfiguration = UIPasteConfiguration(acceptableTypeIdentifiers: [UTType.text.identifier, UTType.url.identifier])
        let look = UIPasteControl.Configuration()
        look.displayMode = .iconAndLabel
        look.cornerStyle = .capsule
        look.baseBackgroundColor = UIColor(named: "AccentColor")
        look.baseForegroundColor = .black
        let control = UIPasteControl(configuration: look)
        control.target = self
        control.frame = bounds
        control.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(control)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func paste(itemProviders: [NSItemProvider]) {
        guard let provider = itemProviders.first else { return }
        let deliver: @Sendable (String) -> Void = { [weak self] text in
            Task { @MainActor in self?.onPaste?(text) }
        }
        if provider.canLoadObject(ofClass: String.self) {
            _ = provider.loadObject(ofClass: String.self) { text, _ in deliver(text ?? "") }
        } else {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in deliver(url?.absoluteString ?? "") }
        }
    }
}
