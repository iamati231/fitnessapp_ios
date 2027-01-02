import ActivityKit
import WidgetKit
import SwiftUI
import DeltiqCore
import DeltiqData

// „Darstellung“ aus der App und die Farben für alle Flächen der Extension.

extension AppearancePreference {
    /// Die Kopie, die die App in die App-Gruppe legt (`RootView`).
    static var fromApp: AppearancePreference {
        read(from: UserDefaults(suiteName: SharedStore.appGroupIdentifier))
    }
}

// MARK: - Farben

extension Color {
    init(widgetHex hex: Int) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }
}

// DeltiqWidgets kann DeltiqUI/Theme.swift nicht importieren, daher hier der Marken-Ton: auf hellem Grund der
// dunkle (wie `Color.deltiqOrangeText` in der App), sonst der kräftige.
func deltiqOrangeInk(_ scheme: ColorScheme) -> Color {
    Color(widgetHex: scheme == .dark ? BrandPalette.orange : BrandPalette.orangeText)
}

/// Grün, Gelb und Cyan: im Dunkeln die Systemfarben, auf hellem Grund die dunklen Töne aus `BrandPalette`.
enum WidgetInk {
    static func green(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .green : Color(widgetHex: BrandPalette.greenText)
    }

    static func yellow(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .yellow : Color(widgetHex: BrandPalette.yellowText)
    }

    static func cyan(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .cyan : Color(widgetHex: BrandPalette.cyanText)
    }
}

// MARK: - Home-Bildschirm

/// Home-Widgets folgen „Darstellung“. Erzwungen bekommen sie einen deckenden Grund: Auf `.fill.tertiary` bestimmt
/// das iPhone, wie hell es dahinter ist. Wann erzwungen wird, steht in `forcedWidgetDark`.
struct HomeWidgetAppearance<Content: View>: View {
    private let preference: AppearancePreference
    private let content: Content

    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.showsWidgetContainerBackground) private var showsBackground
    @Environment(\.widgetRenderingMode) private var renderingMode

    init(preference: AppearancePreference, @ViewBuilder content: () -> Content) {
        self.preference = preference
        self.content = content()
    }

    var body: some View {
        let forced = preference.forcedWidgetDark(
            showsBackground: showsBackground, isFullColor: renderingMode == .fullColor)
        content
            .environment(\.colorScheme, forced.map { $0 ? ColorScheme.dark : ColorScheme.light } ?? systemScheme)
            .containerBackground(for: .widget) {
                if let forced {
                    Color(widgetHex: forced ? BrandPalette.darkSurface : BrandPalette.lightSurface)
                } else {
                    Rectangle().fill(.fill.tertiary)
                }
            }
    }
}

// MARK: - Sperrbildschirm

/// Karte einer Live-Aktivität. Grund, Systemknopf und Schrift kommen aus derselben Antwort, sonst steht je nach
/// Modus dunkle Schrift auf dunklem Grund. `content` bekommt sie für die farbigen Teile.
struct ActivityCard<Content: View>: View {
    private let content: (ColorScheme) -> Content

    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.isLuminanceReduced) private var isDimmed
    @Environment(\.isActivityFullscreen) private var isFullScreen

    init(@ViewBuilder content: @escaping (ColorScheme) -> Content) {
        self.content = content
    }

    var body: some View {
        let isDark = AppearancePreference.fromApp.isActivityCardDark(
            systemIsDark: systemScheme == .dark, isDimmed: isDimmed, isFullScreen: isFullScreen)
        let scheme: ColorScheme = isDark ? .dark : .light
        content(scheme)
            .foregroundStyle(isDark ? Color.white : Color.black)
            .environment(\.colorScheme, scheme)
            .activityBackgroundTint(isDark ? Color.black.opacity(0.85) : Color.white)
            .activitySystemActionForegroundColor(isDark ? Color.white : Color.black)
    }
}
