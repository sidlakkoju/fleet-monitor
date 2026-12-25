import SwiftUI

/// Tells whether any part of the window it sits in can be seen. A window that is closed, minimised, hidden, fully
/// covered or on another space counts as not visible; one that is only behind the active app still does.
struct VisibilityReader: NSViewRepresentable {
    var onChange: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> VisibilityView {
        let view = VisibilityView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: VisibilityView, context: Context) { view.onChange = onChange }
}

final class VisibilityView: NSView {
    var onChange: (@MainActor (Bool) -> Void)?
    private var last = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(windowChanged), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        windowChanged()
    }

    @objc private func windowChanged() {
        // Later, because SwiftUI may be in the middle of a view update.
        DispatchQueue.main.async { [self] in
            let isVisible = window?.occlusionState.contains(.visible) ?? false
            guard isVisible != last else { return }
            last = isVisible
            onChange?(isVisible)
        }
    }
}
