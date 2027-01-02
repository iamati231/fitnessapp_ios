import Foundation

/// Markenfarben als sRGB-Hex, damit sich der Kontrast ohne SwiftUI testen laesst.
public enum BrandPalette {
    /// Flaechen, Diagramme und Schrift im Dunkelmodus.
    public static let orange = 0xFF9F0A
    /// Ende des Verlaufs auf den Hauptknoepfen.
    public static let orangeDeep = 0xFF7300
    /// Schrift und Symbole auf hellem Grund.
    public static let orangeText = 0x9A5700
    /// Schrift und Symbole auf satter Orangeflaeche.
    public static let onOrange = 0x000000

    /// Grün, Gelb und Cyan der Widgets und Live-Aktivitäten auf hellem Grund; die Systemfarben sind dort kaum zu
    /// sehen. Im Dunkeln bleiben die Systemfarben.
    public static let greenText = 0x1E7A32
    public static let yellowText = 0x806600
    public static let cyanText = 0x0A6685

    public static let lightSurface = 0xFFFFFF
    public static let lightBackground = 0xF2F2F7
    public static let darkSurface = 0x1C1C1E
    public static let darkBackground = 0x0A0A0A

    /// Kontrastverhaeltnis zweier Farben nach WCAG, 1 bis 21.
    public static func contrast(_ first: Int, _ second: Int) -> Double {
        let a = luminance(first), b = luminance(second)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// `top` mit der Deckkraft `alpha` ueber `bottom`.
    public static func blend(_ top: Int, _ alpha: Double, over bottom: Int) -> Int {
        [16, 8, 0].reduce(0) { mixed, shift in
            let upper = Double((top >> shift) & 0xFF), lower = Double((bottom >> shift) & 0xFF)
            return mixed | Int((lower + (upper - lower) * alpha).rounded()) << shift
        }
    }

    private static func luminance(_ color: Int) -> Double {
        let parts = [16, 8, 0].map { shift -> Double in
            let value = Double((color >> shift) & 0xFF) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
    }
}
