#if canImport(WidgetKit)
import WidgetKit
#endif

/// Die Home-Widgets lesen denselben Bestand wie die App und erneuern sich sonst
/// erst, wenn iOS dazu kommt.
enum HomeWidgets {
    static func reload() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}
