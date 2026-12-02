import SwiftUI

/// The whole dock window: the notch, which the panel grows out of.
struct DockRootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let dock = model.dock
        VStack(spacing: 0) {
            NotchSurface()
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { dock.surfaceRect = $0 }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.36, dampingFraction: 0.84), value: dock.isExpanded)
    }
}
