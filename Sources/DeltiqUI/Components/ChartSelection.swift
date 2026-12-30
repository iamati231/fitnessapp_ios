#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import Charts

// MARK: - Werte-Kaestchen der Trend-Charts
//
// Ziehen zeigt das Kaestchen, ein Tipp ins Leere schliesst es.

extension View {

    /// Datum unter einem Punkt des Chart-Overlays.
    func chartDate(at location: CGPoint, proxy: ChartProxy, geo: GeometryProxy) -> Date? {
        guard let frame = proxy.plotFrame else { return nil }
        return proxy.value(atX: location.x - geo[frame].origin.x, as: Date.self)
    }

    /// Horizontales Ziehen im Chart.
    ///
    /// Die Achse wird einmalig beim ersten onChanged gesperrt (axisLock), statt
    /// bei jedem Tick neu geprueft: ein reiner Vertical-Scroll-Drag konkurrierte
    /// sonst ueber die ganze Touch-Dauer mit der ScrollView, siehe 0f983cf5
    /// (gleicher Bug bei den Mahlzeitplaner-Karten).
    func chartScrubGesture(
        proxy: ChartProxy,
        geo: GeometryProxy,
        axisLock: Binding<Bool?>,
        onSelect: @escaping (Date) -> Void
    ) -> some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { v in
                if axisLock.wrappedValue == nil {
                    axisLock.wrappedValue = abs(v.translation.width) > abs(v.translation.height)
                }
                guard axisLock.wrappedValue == true else { return }
                if let date = chartDate(at: v.location, proxy: proxy, geo: geo) { onSelect(date) }
            }
            .onEnded { _ in axisLock.wrappedValue = nil }
    }

    /// Hintergrund des Werte-Kaestchens. Deckend statt `.thinMaterial`: in der
    /// Chart-Annotation wurde das Material im hellen Modus schwarz, der dunkle
    /// Text darauf war nicht zu lesen.
    func chartCalloutBackground() -> some View {
        background(Color.Deltiq.surface, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6)
                .strokeBorder(Color.primary.opacity(0.2), lineWidth: 1))
    }
}

#endif
