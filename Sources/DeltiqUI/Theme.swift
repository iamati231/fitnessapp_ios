#if canImport(SwiftUI) && canImport(UIKit)
import DeltiqCore
import SwiftUI
#if canImport(UIKit)
import UIKit
import os
#endif

// MARK: - DEL-102 Deltiq Design-System
//
// Zentrale Theme-Schicht: Color-Palette + Card-/Button-Modifier +
// Typografie-Helfer. Lebt im UI-Modul (nicht Core), damit der Fokus auf
// SwiftUI bleibt und Widget-/Watch-Targets unabhaengig eigene Themes
// fahren koennen.
//
// **Asset-Catalog-Entscheidung:** Wir definieren die dynamischen Farben
// direkt in Code statt im `.xcassets`-Bundle. SwiftPM-Resource-Catalogs
// sind moeglich, aber das Bundle-Path-Magic mit Localizable.xcstrings ist
// uns schon genug Komplexitaet — pure-Code-Farben sind testbar, lesbar
// und vermeiden Asset-Cache-Bugs in Codemagic.

// MARK: - 1. Color Palette

public extension Color {
    /// Cross-platform Helper: liefert eine Color, die je nach ColorScheme
    /// automatisch zwischen Light- und Dark-Variante umschaltet.
    /// Auf macOS faellt der Fallback auf die Light-Variante (oder Dark via
    /// `NSAppearance`-Check, falls jemand das Mac-Catalyst-mal-anschalten
    /// will). Heute genuegt iOS.
    init(deltiqLight: Color, deltiqDark: Color) {
        #if canImport(UIKit)
        self.init(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(deltiqDark)
                : UIColor(deltiqLight)
        })
        #else
        // macOS preview / Windows-Swift fallback.
        self = deltiqLight
        #endif
    }

    /// Deltiq-Branding-Namespace. Alle UI-Surfaces lesen ueber
    /// `Color.Deltiq.xxx` statt Hex-Codes oder System-Greys einzustreuen.
    enum Deltiq {

        /// **Primaerer Marken-Akzent.** Identisch zur Bestands-Konstante
        /// `Color.deltiqOrange` (#FF9F0A) — wird hier als Alias gespiegelt,
        /// damit neue Code-Sites das Namespace-Pattern nutzen koennen,
        /// ohne dass Welle-3-bis-16-Code refactored werden muss.
        public static let primary: Color = .deltiqOrange

        /// Hero-Gradient fuer Primary-Buttons + Top-Match-Cards. Subtiler
        /// Gradient vom satten Marken-Orange in ein leicht waermeres
        /// "deep amber" — gibt CTAs Tiefe ohne Disco-Effekt.
        public static let primaryGradient = LinearGradient(
            colors: [Color.deltiqOrange,
                     Color(deltiqHex: BrandPalette.orangeDeep)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )

        /// Globaler App-Background. Light = sehr helles Off-White (HIG-
        /// Standard fuer Grouped-Backgrounds), Dark = tiefes Off-Black
        /// (warmer als #000 — verhindert OLED-Halos).
        public static let background = Color(
            deltiqLight: Color(red: 0.949, green: 0.949, blue: 0.969),  // #F2F2F7
            deltiqDark:  Color(red: 0.039, green: 0.039, blue: 0.039)   // #0A0A0A
        )

        /// Card-/Surface-Background. Sitzt EINE Stufe naeher am User als
        /// `background`. Light = reines Weiss (Card abhebend); Dark = das
        /// iOS-elevatedDark (#1C1C1E) — bekannt aus Settings-App, fuehlt
        /// sich premium an.
        public static let surface = Color(
            deltiqLight: Color.white,
            deltiqDark:  Color(red: 0.110, green: 0.110, blue: 0.118)   // #1C1C1E
        )

        /// Sekundaer-Text-Convenience — Alias auf System-`.secondary`,
        /// damit Caller nicht ueberlegen muessen, ob sie System-Defaults
        /// oder Brand-Tokens benutzen sollen.
        public static let textMuted: Color = .secondary

        // MARK: - UX-205 Semantic Color Roles
        //
        // Diese Aliases existieren damit Aufrufer NICHT raw `.green` /
        // `.red` / `.yellow` streuen — neue Code-Sites lesen ueber
        // `Color.Deltiq.success` etc. und drueck-knopf-konsistent
        // wechselt der Sweep das Token sobald sich die Palette weiter
        // entwickelt. Bestandscode wird nicht refactored (high risk,
        // low yield) — nur neue Surfaces nutzen die Tokens.

        /// "Geschafft / OK / Fertig". Default = iOS-Green, kann zu
        /// markenspezifischem Grun gemorpht werden ohne dass jeder
        /// Aufrufer geupdatet werden muss.
        public static let success: Color = .green

        public static let warning: Color = .yellow

        /// "Fehler / Destruktive Aktion". Default = iOS-Red.
        public static let error: Color = .red

        /// "Information / Neutral-Hinweis". Default = iOS-Blue.
        public static let info: Color = .blue
    }
}

// MARK: - UX-205 Design Tokens (Spacing + Radius)

/// Spacing-Skala fuer Padding/Margin in 4pt-Schritten. Apple-HIG-konform,
/// Halbschritte (z.B. 14 oder 18) bewusst NICHT enthalten — sie ruinieren
/// die Rhythmus-Konsistenz, weil Augen unbewusst auf 4-/8-/16-Schritt-
/// Vielfache eichen.
///
/// **Verwendung:** `.padding(Deltiq.Spacing.md)` statt `.padding(12)`.
/// Bestandscode bleibt unangetastet; neue Code-Sites lesen ueber das
/// Token.
public enum Deltiq {

    public enum Spacing {
        /// 4pt — minimale Trennung (zwischen Icon + Inline-Label).
        public static let xs: CGFloat = 4
        /// 8pt — kompakte Trennung (zwischen Stat-Label + Wert).
        public static let sm: CGFloat = 8
        /// 12pt — Standard-Spacing innerhalb einer Card.
        public static let md: CGFloat = 12
        /// 16pt — Card-Padding + Section-Spacing.
        public static let lg: CGFloat = 16
        /// 20pt — grosse Section-Trennung.
        public static let xl: CGFloat = 20
        /// 24pt — Hero-Section vs. Stats-Section.
        public static let xxl: CGFloat = 24
    }

    /// Corner-Radius-Skala. Definiert die Formensprache pro UI-Element.
    /// Bestandscode mit explizitem `cornerRadius: 8` etc. bleibt erstmal —
    /// neue Code-Sites lesen ueber `Deltiq.Radius.input` etc.
    public enum Radius {
        /// 6pt — Pills / kleine Inline-Badges.
        public static let pill: CGFloat = 6
        /// 8pt — Inputs (TextField), Icon-Squares (36x36) in Badges.
        public static let input: CGFloat = 8
        /// 10pt — kleine Cards / Tabs / Quick-Access-Buttons.
        public static let small: CGFloat = 10
        /// 12pt — mittlere Cards / Stat-Container.
        public static let medium: CGFloat = 12
        /// 16pt — Primary-Buttons + Active-Workout-Cards.
        public static let button: CGFloat = 16
        /// 20pt — Bento-Cards auf dem Dashboard (deltiqCardStyle-Default).
        public static let card: CGFloat = 20
    }
}

// MARK: - 2. Card Modifier (Bento Style)

/// Premium-Card-Pattern. Surface-Background + soft Corner +
/// extrem dezenter `.stroke` (statt fettem Border) + minimaler Shadow.
/// **Verwendung:** `.deltiqCardStyle()` auf jeden Card-Container im
/// Dashboard/Detail-Screen. Inneres Padding ueberschreibbar via Param.
public struct DeltiqCardModifier: ViewModifier {
    public var padding: CGFloat = 16
    public var cornerRadius: CGFloat = 20

    public init(padding: CGFloat = 16, cornerRadius: CGFloat = 20) {
        self.padding = padding
        self.cornerRadius = cornerRadius
    }

    public func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.Deltiq.surface)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            // Premium-Edge: extrem dezenter Stroke (5% opacity), holt die
            // Card-Kontur sanft vom Background ab ohne sichtbaren Rahmen.
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.primary.opacity(0.05), lineWidth: 1)
            )
            // Leichter Drop-Shadow — wirkt v.a. im Light-Mode, im Dark-Mode
            // praktisch unsichtbar (was korrekt ist).
            .shadow(color: Color.black.opacity(0.04), radius: 10, x: 0, y: 4)
    }
}

public extension View {
    func deltiqCardStyle(padding: CGFloat = 16, cornerRadius: CGFloat = 20) -> some View {
        modifier(DeltiqCardModifier(padding: padding, cornerRadius: cornerRadius))
    }
}

// MARK: - 3. Typografie

public extension View {
    /// **Fuer alle Zahlen, Timer und Gewichte verwenden.** Erzwingt
    /// `.fontDesign(.rounded)` (sportlicher als San Francisco's Sans-Serif)
    /// und `.monospacedDigit()` (verhindert das Springen, wenn Timer hoch-
    /// zaehlen oder Volumen-Werte sich aendern).
    ///
    /// Bewusst KEIN explizites `.fontWeight` — Caller setzt das selbst,
    /// damit der gleiche Helper sowohl auf grossen Hero-Zahlen (`.bold`)
    /// als auch auf kleinen Stats-Labels (`.medium`) sitzen kann.
    func fitnessNumberStyle() -> some View {
        self
            .fontDesign(.rounded)
            .monospacedDigit()
    }
}

// MARK: - 4. Primary Button Modifier

/// Haupt-Aktions-Button-Style. Voller-Breite-CTA, gradient-
/// gefuellt, weiss text, runde Ecken. Verwendung als `.deltiqButtonStyle()`
/// auf einen plain Button label.
public struct DeltiqPrimaryButtonModifier: ViewModifier {
    public init() {}

    public func body(content: Content) -> some View {
        content
            .font(.headline.weight(.bold))
            .foregroundStyle(Color.deltiqOnOrange)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Color.Deltiq.primaryGradient)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: Color.deltiqOrange.opacity(0.25), radius: 8, x: 0, y: 4)
    }
}

public extension View {
    /// Hero-Button-Style fuer primaere Aktionen (Training starten, Weiter,
    /// Speichern). Wendet automatisch DeltiqOrange-Gradient + Glow an.
    func deltiqButtonStyle() -> some View {
        modifier(DeltiqPrimaryButtonModifier())
    }
}

/// Handoff 1.9 (Button-Taxonomie, dritte Stufe "Sekundaer"): ruhige
/// Fill-Flaeche (`Deltiq.fill`) statt Gradient/Glow, Orange-Text statt
/// Weiss — fuer eine zweite, weniger dringliche Aktion direkt neben einem
/// `.deltiqButtonStyle()`-Primary (z.B. "Leerer Plan" neben "Aus Vorlage"
/// im Pläne-Leerzustand). Gleiche Hoehe/Rundung wie Primary, damit beide
/// als sichtbares Paar wirken.
public struct DeltiqSecondaryButtonModifier: ViewModifier {
    public init() {}

    public func body(content: Content) -> some View {
        content
            .font(.headline.weight(.semibold))
            .foregroundStyle(Color.deltiqOrangeText)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Color.Deltiq.fill)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

public extension View {
    func deltiqSecondaryButtonStyle() -> some View {
        modifier(DeltiqSecondaryButtonModifier())
    }
}

/// `.borderedProminent` in satter Markenfarbe mit schwarzer Schrift: Weiss auf Orange
/// erreicht nur 2,05:1.
public struct DeltiqProminentButtonStyle: PrimitiveButtonStyle {
    public func makeBody(configuration: Configuration) -> some View {
        DeltiqProminentButton(configuration: configuration)
    }
}

private struct DeltiqProminentButton: View {
    @Environment(\.isEnabled) private var isEnabled
    let configuration: PrimitiveButtonStyleConfiguration

    var body: some View {
        Button(role: configuration.role, action: configuration.trigger) {
            configuration.label
                .foregroundStyle(isEnabled ? Color.deltiqOnOrange : Color.secondary)
        }
        .buttonStyle(.borderedProminent)
        .tint(Color.deltiqOrange)
    }
}

public extension PrimitiveButtonStyle where Self == DeltiqProminentButtonStyle {
    static var deltiqProminent: DeltiqProminentButtonStyle { DeltiqProminentButtonStyle() }
}

// MARK: - 5. UX-205 Icon-Badge Modifier

/// UX-205: 36×36 Icon-Square mit gradientem Tint, hierarchical-rendering
/// und innerer Lichtkante. Wird von allen Reward-Badges (PRBadge,
/// AchievementBadge, ProgressionBadge) gleich aufgebaut — der Modifier
/// zieht die drei identischen 6-Zeilen-Snippets in eine Single Source of
/// Truth, sodass z.B. eine spaetere Frame-Size-Aenderung (36 → 40 für
/// barrierefreiere Touch-Targets) an genau einer Stelle passiert.
public struct DeltiqIconBadgeModifier: ViewModifier {
    public var tint: Color
    public var size: CGFloat = 36

    public init(tint: Color, size: CGFloat = 36) {
        self.tint = tint
        self.size = size
    }

    private var glyphColor: Color {
        tint == .deltiqOrange ? .deltiqOnOrange : .white
    }

    public func body(content: Content) -> some View {
        content
            .font(.title3)
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(glyphColor)
            .frame(width: size, height: size)
            .background(tint.gradient)
            .clipShape(RoundedRectangle(cornerRadius: Deltiq.Radius.input))
            .innerLightStroke(cornerRadius: Deltiq.Radius.input)
            // Alle drei Aufrufstellen
            // (PRBadge/AchievementBadge/ProgressionBadge) stellen das Icon rein
            // dekorativ neben bereits vollstaendig beschreibendem Text dar.
            .accessibilityHidden(true)
    }
}

public extension View {
    /// Wandelt ein `Image(systemName:)` in einen 36×36-Reward-Badge mit
    /// gradientem Tint, hierarchical-rendering und feiner Innenkante um.
    /// `tint` ist die Brand-/Status-Farbe (orange, green, yellow, ...).
    func deltiqIconBadge(tint: Color, size: CGFloat = 36) -> some View {
        modifier(DeltiqIconBadgeModifier(tint: tint, size: size))
    }
}

// MARK: - 6. Signature Screen-Gerüst (Design-Handoff Turn 2b)
// **Light Mode:** Das Handoff-Dokument spezifiziert ausschliesslich
// Dark-Werte. Alle unten neu eingefuehrten Farb-Tokens leiten ihre
// Light-Variante nach demselben Muster wie `InnerLightStrokeModifier`
// ab: gleiche Opazitaet, Farbe kippt Weiss→Schwarz, damit der
// Kontrast zum jeweiligen Hintergrund symmetrisch bleibt. Das ist eine
// plausible Herleitung, keine Design-Vorgabe — noch nicht gegengeprueft.

public extension Color.Deltiq {
    /// Sekundaertext (Untertitel, Werte, Hinweise). Deckkraft 60%.
    static let textSecondary = Color(
        deltiqLight: Color.black.opacity(0.60),
        deltiqDark:  Color.white.opacity(0.60)
    )

    /// Tertiaertext (Platzhalter, Chevrons, inaktive Werte).
    /// HIG-Fix (apple-design-Skill-Audit): 30% Deckkraft ergab nur 2.1:1
    /// (Light) / 2.7:1 (Dark) gegen `surface` - unter dem 4.5:1-Minimum fuer
    /// Text < 18pt (accessibility.md). 55% trifft in beiden Modi >=4.5:1
    /// (rechnerisch ~4.76:1 Light, ~6.05:1 Dark gegen `surface`), bleibt aber
    /// unter textSecondarys 60% - Hierarchie Tertiary < Secondary bleibt erhalten.
    static let textTertiary = Color(
        deltiqLight: Color.black.opacity(0.55),
        deltiqDark:  Color.white.opacity(0.55)
    )

    /// Zeilentrennlinie, volle Breite, kein Einzug. Deckkraft 6%.
    static let divider = Color(
        deltiqLight: Color.black.opacity(0.06),
        deltiqDark:  Color.white.opacity(0.06)
    )

    /// Neutrale Flaeche fuer Kopfzeilen-Knoepfe, Suchfeld, Eingaben.
    /// Deckkraft 7%.
    static let fill = Color(
        deltiqLight: Color.black.opacity(0.07),
        deltiqDark:  Color.white.opacity(0.07)
    )

    /// Haarlinie unter der Kontextzeile: Verlauf von Akzent 55% nach
    /// transparent. `deltiqOrange` ist Light/Dark identisch, daher keine
    /// Schema-Unterscheidung noetig.
    static let hairline = LinearGradient(
        colors: [Color.deltiqOrange.opacity(0.55), Color.deltiqOrange.opacity(0)],
        startPoint: .leading,
        endPoint: .trailing
    )

    /// "Apple-Health-Hinweis bleibt in Health-Rot — das ist
    /// eine Fremdmarke, keine Deltiq-Farbe, und darf abweichen." Bisher
    /// stand an dieser Stelle System-`.pink`; das Geruest nennt explizit
    /// den Hex-Wert, daher als eigenes Token statt weiter `.pink` zu
    /// verwenden. Nur fuer den EINEN explizit genannten Hinweis gedacht
    /// (Gewichtsfeld-Badge "aus Apple Health uebernommen"), nicht fuer
    /// jedes HealthKit-Icon im Rest der App.
    static let health = Color(red: 1.0, green: 0.216, blue: 0.373)
}

// MARK: - 6.1 Signature-Icon-Quadrat (Abschnitt 1.6)

/// Eine Icon-Groesse fuer das gesamte Screen-Geruest: 32×32, Radius 8,
/// Akzent-Verlauf `#FF9F0A → #FF7300`, weisser Glyph. Loest die bisherigen
/// 30/36/38pt-Varianten mit ihren Sieben-Farben-Tints ab. Groesse bleibt
/// ueberschreibbar fuer Kachel-Faelle (Dashboard-Hero, Rechner-Kacheln),
/// die denselben Verlauf in anderen Massen brauchen.
public struct DeltiqAccentIconModifier: ViewModifier {
    public var size: CGFloat
    public var cornerRadius: CGFloat
    public var glyphSize: CGFloat

    public init(size: CGFloat = 32, cornerRadius: CGFloat = Deltiq.Radius.input, glyphSize: CGFloat = 14) {
        self.size = size
        self.cornerRadius = cornerRadius
        self.glyphSize = glyphSize
    }

    public func body(content: Content) -> some View {
        content
            .font(.system(size: glyphSize, weight: .semibold))
            .foregroundStyle(Color.deltiqOnOrange)
            .frame(width: size, height: size)
            .background(Color.Deltiq.primaryGradient)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

public extension View {
    func deltiqAccentIcon(size: CGFloat = 32, cornerRadius: CGFloat = Deltiq.Radius.input, glyphSize: CGFloat = 14) -> some View {
        modifier(DeltiqAccentIconModifier(size: size, cornerRadius: cornerRadius, glyphSize: glyphSize))
    }
}

// MARK: - 6.2 DeltiqScreen (Abschnitt 1.1)

/// Screen-Flaeche: randloser Hintergrund, `ScrollView` statt `List`/`Form`,
/// Seitenrand 16, Bottom-Inset 100 (140 bei zusaetzlicher Bottom-Bar, z. B.
/// aktives Training). Erwartet als Content i. d. R. einen
/// `VStack(alignment: .leading, spacing: 18)`.
///
/// Der Kopf (`DeltiqHeader`) sitzt ausserhalb — bleibt fix, scrollt nicht
/// mit. Zwischen Kopf und erstem Element liegen 12pt (siehe 1.3); das gilt
/// unabhaengig davon, ob eine `DeltiqContextRow` vorhanden ist.
public struct DeltiqScreenModifier: ViewModifier {
    public var extraBottomInset: Bool
    public var scrollToTopTrigger: UUID?

    public init(extraBottomInset: Bool = false, scrollToTopTrigger: UUID? = nil) {
        self.extraBottomInset = extraBottomInset
        self.scrollToTopTrigger = scrollToTopTrigger
    }

    @State private var scrollID: String?

    public func body(content: Content) -> some View {
        // ScrollView(.vertical) + containerRelativeFrame: verhindert horizontales
        // Scrollen, wenn ein Child breiter als der Viewport wird (vgl. DEL-214).
        ScrollView(.vertical) {
            content
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, extraBottomInset ? 140 : 100)
                .containerRelativeFrame(.horizontal)
                .id("deltiq-screen-top")
        }
        .scrollContentBackground(.hidden)
        .background(Color.Deltiq.background.ignoresSafeArea())
        .deltiqScrollEdgeFade()
        .scrollPosition(id: $scrollID, anchor: .top)
        .onChange(of: scrollToTopTrigger) { _, _ in
            scrollID = nil
            Task { @MainActor in withAnimation(.smooth(duration: 0.5)) { scrollID = "deltiq-screen-top" } }
        }
    }
}

extension View {
    /// Scroll-Kante (layout.md): Inhalt blendet unter der Kopfzeile aus, statt hart abzubrechen.
    /// In Ruhe liegt der Verlauf nur ueber dem 12-pt-Innenabstand.
    func deltiqScrollEdgeFade() -> some View {
        overlay(alignment: .top) {
            LinearGradient(colors: [Color.Deltiq.background, Color.Deltiq.background.opacity(0)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 12)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

public extension View {
    func deltiqScreen(extraBottomInset: Bool = false, scrollToTopTrigger: UUID? = nil) -> some View {
        modifier(DeltiqScreenModifier(extraBottomInset: extraBottomInset, scrollToTopTrigger: scrollToTopTrigger))
    }
}

// MARK: - 6.3 DeltiqHeader (Abschnitt 1.2)

/// Aktion in der Kopfzeile, maximal zwei pro `DeltiqHeader`. Entweder ein
/// direkter Tap (`action:`) oder ein Dropdown (`menu:`, z. B. Ellipsis mit
/// mehreren Optionen wie im aktiven Training oder beim Wasser-Tracker) —
/// visuell identisch, nur die Interaktion unterscheidet sich.
public struct DeltiqHeaderAction: Identifiable {
    // Nachtrag 6. August: eine frische UUID bei jedem Redraw liess ein
    // offenes Menu (siehe `menu:`-Initializer) spaetestens nach einer
    // Sekunde zufallen, sobald die Kopfzeile neu gezeichnet wurde - z.B.
    // durch den sekuendlich tickenden "LAEUFT · mm:ss"-Eyebrow im aktiven
    // Training. `ForEach(actions)` hielt die neue UUID fuer ein anderes
    // Element und das offene Menu gehoerte danach zu einer Ansicht, die es
    // nicht mehr gab. `systemImage` ist ueber Redraws stabil (kein Screen
    // im Repo hat zwei gleichzeitige Actions mit demselben Icon) und ersetzt
    // die UUID als Identitaet.
    public var id: String { systemImage }
    public let systemImage: String
    public let isHighlighted: Bool
    public let action: (() -> Void)?
    public let menuContent: (() -> AnyView)?
    /// Optionales VoiceOver-
    /// Label. Icon-only Header-Actions (z.B. "+"/Sortieren) haben sonst
    /// keinen gesprochenen Namen. `nil` aendert nichts am bisherigen
    /// Verhalten — additiv, kein Eingriff in bestehende Call-Sites.
    public let accessibilityLabel: String?
    /// Fuer einen
    /// Speichern-Checkmark, der nur bei gueltigem Formular aktiv sein soll
    /// (`!canSave`). Additiv, Default `false` aendert nichts an bestehenden
    /// Call-Sites. Dimmt das Icon UND deaktiviert den Tap — ein deaktivierter
    /// Menu-Trigger ergibt keinen Sinn, betrifft also praktisch nur den
    /// `action:`-Initializer.
    public let isDisabled: Bool

    public init(
        systemImage: String,
        isHighlighted: Bool = false,
        isDisabled: Bool = false,
        accessibilityLabel: String? = nil,
        action: @escaping () -> Void
    ) {
        self.systemImage = systemImage
        self.isHighlighted = isHighlighted
        self.isDisabled = isDisabled
        self.action = action
        self.menuContent = nil
        self.accessibilityLabel = accessibilityLabel
    }

    public init<MenuContent: View>(
        systemImage: String,
        isHighlighted: Bool = false,
        accessibilityLabel: String? = nil,
        @ViewBuilder menu: @escaping () -> MenuContent
    ) {
        self.systemImage = systemImage
        self.isHighlighted = isHighlighted
        self.isDisabled = false
        self.action = nil
        self.menuContent = { AnyView(menu()) }
        self.accessibilityLabel = accessibilityLabel
    }
}

/// Hilft, ein optionales Accessibility-Label additiv
/// anzuhaengen, ohne bei `nil` den Default (z.B. den systemImage-Namen) mit
/// einem leeren String zu ueberschreiben.
extension View {
    @ViewBuilder
    func conditionalAccessibilityLabel(_ label: String?) -> some View {
        if let label {
            self.accessibilityLabel(Text(label))
        } else {
            self
        }
    }
}

/// Ersetzt die native Navigationsleiste. Caller blendet sie zusaetzlich
/// aus (`.toolbar(.hidden, for: .navigationBar)`,
/// `.navigationBarBackButtonHidden(true)`) und haelt die Swipe-Back-Geste
/// ueber den System-Default am Leben — dieser View uebernimmt nur die
/// Darstellung, keine Navigationslogik.
public struct DeltiqHeader: View {
    public var eyebrow: String
    public var title: String
    public var onBack: (() -> Void)?
    public var actions: [DeltiqHeaderAction]
    /// true → modal sheet context: shows xmark instead of chevron.left, labels "Close" (F-04)
    public var isModal: Bool

    public init(
        eyebrow: String,
        title: String,
        onBack: (() -> Void)? = nil,
        actions: [DeltiqHeaderAction] = [],
        isModal: Bool = false
    ) {
        self.eyebrow = eyebrow
        self.title = title
        self.onBack = onBack
        self.actions = Array(actions.prefix(3))
        self.isModal = isModal
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if let onBack {
                Button(action: onBack) {
                    Image(systemName: isModal ? "xmark" : "chevron.left")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.deltiqOrangeText)
                        .frame(width: 32, height: 32)
                        .background(Color.Deltiq.fill)
                        .clipShape(RoundedRectangle(cornerRadius: Deltiq.Radius.input, style: .continuous))
                        // 44 pt tap target; the padding below keeps the 32 pt footprint (Review UI2-25).
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .padding(-6)
                .accessibilityLabel(isModal
                    ? Text("common.close", bundle: .module)
                    : Text("common.back", bundle: .module))
            }

            // Waechst mit der Systemschrift, aber nur bis AX2: daneben brauchen
            // Zurueck und Aktionen ihren Platz.
            DeltiqHeaderTitles(eyebrow: eyebrow, title: title)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)

            Spacer(minLength: 8)

            ForEach(actions) { headerAction in
                if let menuContent = headerAction.menuContent {
                    Menu {
                        menuContent()
                    } label: {
                        headerActionIcon(headerAction)
                    }
                    .padding(-6)
                    .conditionalAccessibilityLabel(headerAction.accessibilityLabel)
                } else if let action = headerAction.action {
                    Button(action: action) {
                        headerActionIcon(headerAction)
                    }
                    .padding(-6)
                    .disabled(headerAction.isDisabled)
                    .conditionalAccessibilityLabel(headerAction.accessibilityLabel)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .frame(minHeight: 52)
    }

    private func headerActionIcon(_ headerAction: DeltiqHeaderAction) -> some View {
        Image(systemName: headerAction.systemImage)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(headerAction.isDisabled ? Color.secondary.opacity(0.4) : Color.deltiqOrangeText)
            .frame(width: 32, height: 32)
            .background(headerAction.isHighlighted ? Color.deltiqOrange.opacity(0.16) : Color.Deltiq.fill)
            .clipShape(RoundedRectangle(cornerRadius: Deltiq.Radius.input, style: .continuous))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

/// Eigene View, damit `.dynamicTypeSize(...)` auch ihre `@ScaledMetric` begrenzt.
private struct DeltiqHeaderTitles: View {
    let eyebrow: String
    let title: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption2) private var eyebrowSize: CGFloat = 11
    @ScaledMetric(relativeTo: .title2) private var titleSize: CGFloat = 24

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !eyebrow.isEmpty {
                Text(eyebrow)
                    .font(.system(size: eyebrowSize, weight: .heavy))
                    .tracking(1.5)
                    .foregroundStyle(Color.deltiqOrangeText)
            }
            Text(title)
                .font(.system(size: titleSize, weight: .heavy, design: .rounded))
                .foregroundStyle(Color.primary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                // Untergrenze bleibt 19,2 pt, auch wenn die Systemschrift den Titel vergroessert.
                .minimumScaleFactor(min(0.8, 19.2 / titleSize))
                .fixedSize(horizontal: false, vertical: true)
                // Ersetzt `.navigationTitle` auf allen Screens, die
                // dieses Geruest nutzen — ohne eigenes Heading-Trait
                // waere der Screen-Titel fuer VoiceOver nicht mehr als
                // Ueberschrift erkennbar.
                .accessibilityAddTraits(.isHeader)
        }
    }
}

/// Standard-Schliessen-Symbol (toolbars.md): X statt Wort, mit gesprochenem Namen.
struct DeltiqCloseLabel: View {
    var body: some View {
        Label {
            Text("common.close", bundle: .module)
        } icon: {
            Image(systemName: "xmark")
        }
        .labelStyle(.iconOnly)
    }
}

// MARK: - UI-Refactor: einheitlicher Discard-Dialog fuer Editoren

/// Gemeinsamer "Änderungen
/// verwerfen?"-Dialog, den jeder Editor mit Entwurfs-/Autosave-Zustand ueber
/// seinen Zurueck-/Abbrechen-Trigger einhaengt, statt die Dialog-Bausteine
/// pro Screen zu duplizieren. Der Aufrufer traegt die eigentliche
/// Dirty-Pruefung (`onBack: { isDirty ? (showingDiscard = true) : dismiss() }`)
/// sowie die Verwerfen-Aktion selbst (reiner `dismiss()` bei Entwurfs-
/// Screens, ein Rueck-Schreiben der Schnappschuss-Werte bei Autosave-
/// Screens) — dieser Modifier liefert nur Text + Buttons.
extension View {
    func discardChangesConfirmation(isPresented: Binding<Bool>, onDiscard: @escaping () -> Void) -> some View {
        confirmationDialog(
            Text("editor.discardChanges.title", bundle: .module),
            isPresented: isPresented,
            titleVisibility: .visible
        ) {
            Button(role: .destructive, action: onDiscard) {
                Text("editor.discardChanges.confirmAction", bundle: .module)
            }
            Button(role: .cancel) {} label: {
                Text("editor.discardChanges.keepEditing", bundle: .module)
            }
        }
    }
}

// MARK: - 6.4 DeltiqPill + DeltiqContextRow (Abschnitt 1.3)

public enum DeltiqPillStyle {
    case accent
    case neutral
}

/// Kontextkapsel. `text` wird nicht automatisch grossgeschrieben — Caller
/// uebergibt bereits Grossbuchstaben (gleiche Begruendung wie bei
/// `deltiqLabel()`: unicode-spezifische Umlaute wie ß bleiben so korrekt).
public struct DeltiqPill: View {
    public var text: String
    public var style: DeltiqPillStyle

    public init(_ text: String, style: DeltiqPillStyle = .neutral) {
        self.text = text
        self.style = style
    }

    public var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(style == .accent ? Color.deltiqOrangeText : Color.Deltiq.textSecondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(style == .accent ? Color.deltiqOrange.opacity(0.15) : Color.Deltiq.fill)
            .clipShape(Capsule())
    }
}

public struct DeltiqContextItem: Identifiable {
    // Nachtrag 6. August: dieselbe Instabilitaet wie bei `DeltiqHeaderAction.id`
    // (siehe dort) - hier bisher folgenlos, weil an einer Kontextkapsel kein
    // offener Zustand haengt, aber derselbe fehleranfaellige Aufbau. `text`
    // ist innerhalb einer Zeile eindeutig und stabil ueber Redraws.
    public var id: String { text }
    public let text: String
    public let style: DeltiqPillStyle

    public init(_ text: String, style: DeltiqPillStyle = .neutral) {
        self.text = text
        self.style = style
    }
}

/// Kapselzeile + Haarlinie. Optional, aber wenn vorhanden immer als
/// erstes Element im Screen-Content (siehe `DeltiqScreen`).
public struct DeltiqContextRow: View {
    public var items: [DeltiqContextItem]

    public init(_ items: [DeltiqContextItem]) {
        self.items = items
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                ForEach(items) { item in
                    DeltiqPill(item.text, style: item.style)
                }
            }
            Rectangle()
                .fill(Color.Deltiq.hairline)
                .frame(height: 1)
        }
    }
}

// MARK: - 6.45 DeltiqPeriodPicker

/// Einheitlicher Periodenfilter fuer alle Progress-Screens.
/// Ersetzt `.pickerStyle(.segmented)` durch einen dunklen, abgerundeten
/// Track im Deltiq-Stil mit klar erkennbarem aktivem Segment.
public struct DeltiqPeriodPicker<T: Hashable>: View {
    public let items: [T]
    public let label: (T) -> String
    @Binding public var selection: T

    public init(items: [T], label: @escaping (T) -> String, selection: Binding<T>) {
        self.items = items
        self.label = label
        self._selection = selection
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { selection = item }
                } label: {
                    Text(label(item))
                        .font(.system(size: 13, weight: selection == item ? .semibold : .regular))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(selection == item ? Color.primary : Color.Deltiq.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background {
                            if selection == item {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.Deltiq.surface)
                                    .shadow(color: Color.black.opacity(0.08), radius: 3, x: 0, y: 1)
                            }
                        }
                        .accessibilityAddTraits(selection == item ? [.isSelected] : [])
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Color.Deltiq.fill)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 16)
    }
}

// MARK: - 6.5 DeltiqSection + DeltiqCard (Abschnitt 1.4)

/// Container-Variante "Sektion": Zeilenliste ohne Innenpadding, Header
/// (falls gesetzt) wandert als erste Zeile in die Karte (Abschnitt 1.5).
/// `accentEdge` markiert die eine Karte pro Screen, die die Hauptaussage
/// traegt — maximal eine pro Screen, siehe 1.4.
public struct DeltiqSection<Content: View>: View {
    public var title: String?
    public var accentEdge: Bool
    public var content: () -> Content

    public init(
        _ title: String? = nil,
        accentEdge: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.accentEdge = accentEdge
        self.content = content
    }

    public var body: some View {
        ZStack(alignment: .leading) {
            VStack(alignment: .leading, spacing: 0) {
                if let title {
                    Text(title)
        .font(.system(size: 11, weight: .heavy))
                        .tracking(1.5)
                        .foregroundStyle(Color.deltiqOrangeText)
                        .padding(.horizontal, 14)
                        .padding(.top, 14)
                        .padding(.bottom, 8)
                        .accessibilityAddTraits(.isHeader)
                    Rectangle()
                        .fill(Color.Deltiq.divider)
                        .frame(height: 1)
                }
                content()
            }
            if accentEdge {
                Color.deltiqOrange.frame(width: 2)
            }
        }
        .background(Color.Deltiq.surface)
        .clipShape(RoundedRectangle(cornerRadius: Deltiq.Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Deltiq.Radius.card, style: .continuous)
                .stroke(Color.primary.opacity(0.05), lineWidth: 1)
        )
    }
}

/// Container-Variante "Karte": freier Inhalt, Padding 16 rundum. Kleinere
/// Kacheln (Hero-Metrics, Wochen-Stats) duerfen `padding` auf 12
/// reduzieren — das Gerüst nennt dafuer keinen eigenen dritten
/// Container-Typ, das Padding bleibt aber der einzige Unterschied zur
/// vollen "Karte".
public struct DeltiqCard<Content: View>: View {
    public var padding: CGFloat
    public var accentEdge: Bool
    public var content: () -> Content

    public init(padding: CGFloat = 16, accentEdge: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.padding = padding
        self.accentEdge = accentEdge
        self.content = content
    }

    public var body: some View {
        ZStack(alignment: .leading) {
            content()
                .padding(padding)
                .frame(maxWidth: .infinity, alignment: .leading)
            if accentEdge {
                Color.deltiqOrange.frame(width: 2)
            }
        }
        .background(Color.Deltiq.surface)
        .clipShape(RoundedRectangle(cornerRadius: Deltiq.Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Deltiq.Radius.card, style: .continuous)
                .stroke(Color.primary.opacity(0.05), lineWidth: 1)
        )
    }
}

// MARK: - 6.6 DeltiqSegmentedPicker (Abschnitt 2.4 Erscheinungsbild-Picker)

public struct DeltiqSegmentedOption<Value: Hashable>: Identifiable {
    public var id: Value { value }
    public let value: Value
    public let label: String
    /// Optionaler, von `label` abweichender VoiceOver-Text — fuer Faelle, in
    /// denen mehrere Picker auf demselben Screen denselben sichtbaren
    /// Kurztext verwenden (z.B. "Passend"/"Just right" bei Dauer- UND
    /// Belastungsfrage in `PeriodicCheckInView`) und das Segment ohne
    /// zusaetzlichen Fragekontext sonst nicht eindeutig angesagt wuerde.
    /// `nil` (Default) behaelt `label` als Accessibility-Text —
    /// unveraendertes Verhalten fuer jeden bestehenden Aufrufer.
    public let accessibilityLabel: String?
    /// Optionaler, sprachunabhaengiger Identifier fuer UI-/Geraetetests —
    /// `nil` (Default) setzt KEINEN Identifier (unveraendertes Verhalten).
    public let accessibilityIdentifier: String?

    public init(
        _ value: Value,
        label: String,
        accessibilityLabel: String? = nil,
        accessibilityIdentifier: String? = nil
    ) {
        self.value = value
        self.label = label
        self.accessibilityLabel = accessibilityLabel
        self.accessibilityIdentifier = accessibilityIdentifier
    }
}

/// Ersatz fuer den System-Segmented-Picker (Systemgrau-
/// Segmente) - aktives Segment Orange mit dunkler #1A1A1A-Schrift, Spur
/// Weiss/Fill 7%. Eigenbau statt `UISegmentedControl.appearance()`-Proxy:
/// dieser gilt GLOBAL fuer jeden Segmented-Picker im Repo (siehe z.B.
/// ChartTimeRange, PlateCalculatorView, OnboardingView) - hier soll nur
/// dieser eine Picker das neue Aussehen bekommen.
public struct DeltiqSegmentedPicker<Value: Hashable>: View {
    public var options: [DeltiqSegmentedOption<Value>]
    @Binding public var selection: Value

    public init(options: [DeltiqSegmentedOption<Value>], selection: Binding<Value>) {
        self.options = options
        self._selection = selection
    }

    public var body: some View {
        HStack(spacing: 4) {
            ForEach(options) { option in
                let isSelected = option.value == selection
                Button {
                    selection = option.value
                } label: {
                    Text(option.label)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(
                            isSelected
                                ? Color(red: 0.102, green: 0.102, blue: 0.102)
                                : Color.primary
                        )
                        // Bugfix (writing-block.md 4.1, "Mahlzeittyp-Auswahl
                        // bricht in mehrere Zeilen um"): ohne `.lineLimit`
                        // wraps ein `Text` von sich aus — bei 4 gleich
                        // breiten Segmenten auf einem schmalen iPhone reicht
                        // das fuer laengere DE/TR-Uebersetzungen ("Abendessen",
                        // "Öğle Yemeği") nicht aus. `.minimumScaleFactor`
                        // schrumpft die Schrift statt umzubrechen - fuer die
                        // kurzen, bereits funktionierenden Labels an jedem
                        // anderen Aufrufer (ChartTimeRange, PlateCalculatorView,
                        // OnboardingView) aendert sich dadurch nichts sichtbar.
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(isSelected ? Color.deltiqOrange : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: Deltiq.Radius.input, style: .continuous))
                }
                .buttonStyle(.plain)
                // Auswahl ist bisher NUR farblich kodiert (Orange-Hintergrund +
                // dunklerer Text) — fuer VoiceOver/Switch Control unsichtbar.
                // `.isSelected` macht sie ueber den Accessibility-Trait
                // nachvollziehbar, ohne das visuelle Design zu aendern.
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityLabel(option.accessibilityLabel ?? option.label)
                .accessibilityIdentifier(option.accessibilityIdentifier ?? "")
            }
        }
        .padding(4)
        .background(Color.Deltiq.fill)
        .clipShape(RoundedRectangle(cornerRadius: Deltiq.Radius.input + 4, style: .continuous))
        .animation(.easeOut(duration: 0.15), value: selection)
    }
}

// MARK: - 6.7 DeltiqControlRow (Abschnitt 2.4 Einstellungen)

/// Zeile mit einem frei waehlbaren, rechtsbuendigen Control (Toggle,
/// Picker, TextField, ...) statt eines statischen Wert-Texts wie bei
/// `DeltiqRow` - fuer Einstellungs-Zeilen (Settings, Messung-Formulare),
/// die `DeltiqRow`s feste Icon/Label/Untertitel/Wert/Chevron-Form nicht
/// abdeckt. `icon` optional: Zeilen ohne sinnvolles Symbol lassen es weg
/// und ruecken den Text nach links auf den normalen 14pt-Zeilenrand
/// (siehe 2.4) - dafuer reicht der bedingte Icon-Slot unten, kein
/// zusaetzlicher Parameter noetig.
public struct DeltiqControlRow<Control: View>: View {
    public var icon: String?
    public var label: String
    public var showsDivider: Bool
    public var control: () -> Control

    public init(
        icon: String? = nil,
        label: String,
        showsDivider: Bool = true,
        @ViewBuilder control: @escaping () -> Control
    ) {
        self.icon = icon
        self.label = label
        self.showsDivider = showsDivider
        self.control = control
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                if let icon {
                    Image(systemName: icon)
                        .deltiqAccentIcon()
                }
                Text(label)
                    .font(.system(size: 15))
                    .foregroundStyle(Color.primary)
                    .layoutPriority(1)
                Spacer(minLength: 12)
                control()
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(minHeight: 44)
            if showsDivider {
                Rectangle()
                    .fill(Color.Deltiq.divider)
                    .frame(height: 1)
            }
        }
    }
}

// MARK: - 6.8 DeltiqRow (Abschnitt 1.6)

/// Zeile innerhalb einer `DeltiqSection`. `icon` ist optional — Zeilen
/// ohne sinnvolles Symbol lassen es weg, statt einen leeren Platzhalter
/// zu zeigen (siehe 2.4). `showsDivider` steuert die Trennlinie am Fuss
/// der Zeile; die letzte Zeile einer Sektion setzt sie auf `false`, damit
/// die Karte nicht mit einer Linie direkt vor der Rundung abschliesst.
public struct DeltiqRow: View {
    public var icon: String?
    public var label: String
    public var subtitle: String?
    public var value: String?
    public var showsChevron: Bool
    public var showsDivider: Bool
    public var action: (() -> Void)?

    public init(
        icon: String? = nil,
        label: String,
        subtitle: String? = nil,
        value: String? = nil,
        showsChevron: Bool = false,
        showsDivider: Bool = true,
        action: (() -> Void)? = nil
    ) {
        self.icon = icon
        self.label = label
        self.subtitle = subtitle
        self.value = value
        self.showsChevron = showsChevron
        self.showsDivider = showsDivider
        self.action = action
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let action {
                Button(action: action) { rowBody }
                    .buttonStyle(.plain)
            } else {
                rowBody
            }
            if showsDivider {
                Rectangle()
                    .fill(Color.Deltiq.divider)
                    .frame(height: 1)
            }
        }
    }

    private var rowBody: some View {
        HStack(spacing: 12) {
            if let icon {
                Image(systemName: icon)
                    .deltiqAccentIcon()
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 15))
                    .foregroundStyle(Color.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.Deltiq.textSecondary)
                        .lineSpacing(4)
                }
            }
            .layoutPriority(1)
            .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8)

            if let value {
                Text(value)
                    .font(.system(size: 15))
                    .foregroundStyle(Color.Deltiq.textSecondary)
                    .fitnessNumberStyle()
            }

            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.Deltiq.textTertiary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

// MARK: - 6.9 [entfernt] DeltiqCentralActionButton (Abschnitt 1.11, Nachtrag Weg B)
//
// Design-Entscheidung 5. August (README.md, Nachtrag zu 1.11, Weg B): der
// ueberstehende, frei schwebende Aktionsknopf liess sich gegen die
// tatsaechliche Tab-Leiste (eine schwebende Kapsel mit eigenem Aussenabstand,
// nicht die Bildschirmkante) nicht robust positionieren - die Kapsel
// verteilt ihre vier sichtbaren Symbole neu, sobald der Platzhalter keine
// eigene Spalte bekommt, und ihre Oberkante laesst sich nicht aus dem
// sicheren Bereich ableiten. Ersetzt durch ein echtes fuenftes Tab-Symbol
// (Akzent-Kreis 34pt, Label "Start") in MainTabView/RootView.swift - siehe
// dort. `DeltiqCentralActionButton` und `.deltiqCentralActionButtonOverlay`
// sind damit ersatzlos entfallen.

// MARK: - 6.10 Swipe-Back-Fix (Bug-Report)

#if canImport(UIKit)
/// `.navigationBarBackButtonHidden(true)` deaktiviert auf iOS als
/// dokumentierte Nebenwirkung auch den `interactivePopGestureRecognizer`
/// der UINavigationController - obwohl das Verstecken des nativen Zurueck-
/// Buttons rein visuell gemeint war. Jeder Signature-Geruest-Screen
/// versteckt die native Leiste komplett (eigener Chevron in `DeltiqHeader`
/// uebernimmt die Optik) und will die Wisch-Geste trotzdem behalten - das
/// war von Anfang an so dokumentiert (`DeltiqHeader`: "haelt die Swipe-
/// Back-Geste ueber den System-Default am Leben"), lief aber durch diesen
/// UIKit-Quirk ins Leere.
///
/// Hostet einen unsichtbaren `UIViewController`, der sobald er im
/// Navigation-Stack sitzt den Pop-Gesture-Recognizer des umschliessenden
/// `UINavigationController` steuert.
///
/// Korrektur V7 (Mehrebenen-Bug): `viewWillAppear` statt einmaligem
/// `makeUIViewController` — feuert bei JEDEM Sichtbarwerden, auch nach
/// Pop eines darueber gestapelten Screens.
///
/// Korrektur V8 (isDirty-Wechsel-Bug): ein einziger Typ mit `enabled`-
/// Parameter statt zwei getrennter Typen (SwipeBackEnabler/Disabler).
/// Bei zwei Typen baut SwiftUI bei jedem `enabled`-Wechsel den alten Typ
/// ab und den neuen auf — `navigationController` ist beim ersten
/// `updateUIViewController`-Aufruf noch nil, das Disable greift nicht.
/// Mit einem Typ wird nur `updateUIViewController` auf derselben Instanz
/// aufgerufen; `navigationController` ist dann bereits valid.
private struct SwipeBackController: UIViewControllerRepresentable {
    let enabled: Bool

    func makeUIViewController(context: Context) -> HostController { HostController() }
    func updateUIViewController(_ c: HostController, context: Context) { c.apply(enabled: enabled) }

    final class HostController: UIViewController {
        private var pendingEnabled: Bool = true

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
            // Sicherheitsnetz: navigationController ist bei viewDidLoad oft
            // noch nil (async Einbettung durch SwiftUI).
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.apply(enabled: self.pendingEnabled)
            }
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            // Hauptpfad: feuert bei JEDEM Sichtbarwerden (auch Re-Appear
            // nach Pop eines darueber gestapelten Screens).
            apply(enabled: pendingEnabled)
        }

        func apply(enabled: Bool) {
            pendingEnabled = enabled
            guard let navController = navigationController else { return }
            // Den Original-Delegate (navController selbst) NICHT ersetzen:
            // Nur so bleiben Kanten-Einschraenkung und Gesture-Interaction-
            // Chains intakt — sonst konkuriert der Pop-Recognizer mit
            // .menu-Picker-Interaktionen und verschiebt die Ansicht horizontal.
            navController.interactivePopGestureRecognizer?.isEnabled = enabled
            // Geraete-Befund (Feedback nach v0.1.74): auf echtem Geraet reagiert
            // der native interactivePopGestureRecognizer trotz isEnabled=true auf
            // JEDEM Screen ueberhaupt nicht mehr (nicht nur verdraengt durch eine
            // ScrollView-Geste — buchstaeblich keinerlei Reaktion, einheitlich).
            // Zwei Versuche, die vermutete fehlende require(toFail:)-Verkettung
            // mit der UIScrollView aus DeltiqScreenModifier nachzuholen (Ancestor-
            // Walk, dann Tiefensuche ueber alle ScrollViews), haben daran nichts
            // geaendert — die Ursache liegt also vermutlich nicht dort.
            // Statt weiter zu raten: ein VOM System-Recognizer komplett
            // unabhaengiger Edge-Pan, der bei Erkennung direkt `popViewController`
            // aufruft. Kein interaktives Mitziehen des Fingers mehr, aber
            // garantiert funktionierendes Zurueck-Wischen, unabhaengig von jeder
            // ScrollView-Interna. Pro NavigationController nur EINMAL installiert
            // (ueber alle Screens hinweg), gated ueber genau das isEnabled oben.
            EdgeSwipeCoordinator.install(on: navController)
        }
    }
}

/// Eigener, vom System-`interactivePopGestureRecognizer` unabhaengiger
/// Links-Kanten-Pan — siehe Begruendung in `HostController.apply(enabled:)`.
/// Genau EIN Coordinator pro `UINavigationController` (ueber `NSMapTable`
/// mit `weakMemory`-Keys verwaltet, stirbt also automatisch mit dem
/// NavController) statt einem pro Screen, sonst wuerden mehrere Recognizer
/// auf demselben `navController.view` akkumulieren und einen einzigen Wisch
/// mehrfach als Pop auszahlen.
private final class EdgeSwipeCoordinator: NSObject, UIGestureRecognizerDelegate {
    private static let coordinators = NSMapTable<UINavigationController, EdgeSwipeCoordinator>(
        keyOptions: .weakMemory, valueOptions: .strongMemory
    )
    // Review-Fund (2026-12-01, vor dem require(toFail:)-Fix): ob dieser
    // Fix wirkt oder auf Geraeten mit totem System-Recognizer (siehe
    // "Geraete-Befund" unten) das Swipe-Back komplett stummschaltet, laesst
    // sich aus dem Code allein nicht beweisen - diese Breadcrumbs sind die
    // einzige Chance, das bei einer 6. Wiederholung tatsaechlich zu sehen
    // statt wieder zu raten.
    private static let logger = Logger(subsystem: "com.deltiq.Deltiq", category: "EdgeSwipeCoordinator")

    private weak var navigationController: UINavigationController?

    static func install(on navController: UINavigationController) {
        guard coordinators.object(forKey: navController) == nil else { return }
        let coordinator = EdgeSwipeCoordinator()
        coordinator.navigationController = navController
        let recognizer = UIScreenEdgePanGestureRecognizer(target: coordinator, action: #selector(handle(_:)))
        recognizer.edges = .left
        recognizer.delegate = coordinator
        // Root-Cause-Fund (2026-12-01, build 51 - still crashing after the
        // shouldRecognizeSimultaneouslyWith veto below): returning false
        // there does NOT reliably stop simultaneous recognition - UIKit
        // allows it if EITHER recognizer's delegate agrees, and the
        // system's own interactivePopGestureRecognizer delegate is
        // permissive by design (it has to coexist with content scrolling).
        // So both recognizers could still fire on the same edge-swipe, each
        // calling a pop on the same UINavigationController - matching the
        // black-screen-after-swipe-back report and three device crash logs
        // whose sampled main-thread frame sat inside UINavigationController
        // edge-inset layout / SwiftUI's gesture-value graph, spinning for
        // the full watchdog budget. `require(toFail:)` is the actual
        // mechanical guarantee: our recognizer cannot leave .possible until
        // the system one has definitively failed for this touch, so at most
        // one of them ever drives a pop.
        if let systemPop = navController.interactivePopGestureRecognizer {
            recognizer.require(toFail: systemPop)
        } else {
            // Sollte praktisch nie vorkommen (siehe Begruendung oben), aber
            // still ausfallen hiesse: dieser eine NavController haelt fuer
            // seine gesamte Lebensdauer KEINEN Schutz gegen den Doppel-Pop -
            // ohne Log waere das bei einer Wiederholung unauffindbar.
            logger.fault("install(on:) ohne interactivePopGestureRecognizer - kein require(toFail:) gesetzt, Doppel-Pop-Schutz fehlt fuer diesen NavController.")
        }
        navController.view.addGestureRecognizer(recognizer)
        coordinators.setObject(coordinator, forKey: navController)
    }

    @objc private func handle(_ recognizer: UIScreenEdgePanGestureRecognizer) {
        guard recognizer.state == .ended,
              let nav = navigationController,
              nav.viewControllers.count > 1,
              // Respektiert dieselbe Pro-Screen-Freigabe wie der (weiterhin
              // gesetzte) System-Recognizer — kein zweiter Enabled-Zustand.
              nav.interactivePopGestureRecognizer?.isEnabled == true
        else { return }
        let translation = recognizer.translation(in: recognizer.view).x
        let velocity = recognizer.velocity(in: recognizer.view).x
        if translation > 60 || velocity > 500 {
            // Feuert dieser Log nach dem require(toFail:)-Fix nie wieder auf
            // einem Geraet, das vorher "Swipe-Back reagiert gar nicht"
            // gemeldet hat, ist das der Beweis, dass der Fix genau DEN
            // alten Geraete-Bug wieder zurueckgebracht hat (System-Recognizer
            // haengt in .possible fest statt zu .failed zu wechseln).
            Self.logger.debug("Edge-Pan ausgeloest popViewController (translation=\(translation, privacy: .public), velocity=\(velocity, privacy: .public)).")
            nav.popViewController(animated: true)
        }
    }

    // Erlaubt Gleichzeitigkeit mit jeder anderen Geste (ScrollView-Pan,
    // Picker, ...) — der Edge-Pan startet ohnehin nur bei Touches nahe am
    // linken Bildschirmrand und loest erst bei .ended + Mindestdistanz aus,
    // konkurriert also praktisch nie mit normaler Bildschirminteraktion.
    // Ausnahme: der System-eigene `interactivePopGestureRecognizer` bleibt
    // bewusst (isEnabled = true, siehe `apply(enabled:)` oben) installiert,
    // kann also denselben Links-Kanten-Touch gleichzeitig erkennen und dabei
    // selbst eine (ggf. nie fertig werdende) interaktive Pop-Transition
    // anstossen - zusammen mit diesem Recognizers eigenem direktem
    // `popViewController`-Aufruf waeren das zwei konkurrierende Pop-Vorgaenge
    // auf demselben UINavigationController. Genau dafuer gilt die Ausnahme.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        otherGestureRecognizer !== navigationController?.interactivePopGestureRecognizer
    }
}
#endif

public extension View {
    /// Stellt die Swipe-Back-Geste wieder her, nachdem
    /// `.navigationBarBackButtonHidden(true)` sie (iOS-Quirk) mit
    /// abgeschaltet hat. `enabled: false` fuer Screens, die den nativen
    /// Zurueck-Weg bewusst UND vollstaendig sperren wollen (z.B.
    /// WorkoutSummaryView im frischen Post-Finish-Modus, wo `onBack`
    /// ebenfalls `nil` ist). Auf Nicht-UIKit-Plattformen (macOS-Build fuer
    /// `swift test`) ein No-Op.
    func deltiqSwipeBackEnabled(_ enabled: Bool = true) -> some View {
        #if canImport(UIKit)
        background {
            SwipeBackController(enabled: enabled)
        }
        #else
        self
        #endif
    }
}

func hintRow(_ text: String) -> some View {
    Text(text)
        .font(.system(size: 12))
        .foregroundStyle(Color.Deltiq.textSecondary)
        .lineSpacing(4)
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 8)
}

func sectionHeader(_ text: String) -> some View {
    Text(text.uppercased(with: .current))
        .font(.system(size: 11, weight: .heavy))
        .tracking(1.5)
        .foregroundStyle(Color.deltiqOrangeText)
        .textCase(nil)
}

func sectionHeaderForKey(_ key: String) -> some View {
    Text(String(localized: String.LocalizationValue(stringLiteral: key), bundle: .module).uppercased(with: .current))
        .font(.system(size: 11, weight: .heavy))
        .tracking(1.5)
        .foregroundStyle(Color.deltiqOrangeText)
        .textCase(nil)
}
#endif
