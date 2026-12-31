#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import UIKit

/// Kurze Marken-Intro-Animation direkt nach dem Kaltstart. Laeuft als
/// Overlay UEBER `RootView` und ist per Tap uebersprungbar. Deren
/// Seeding-`.task` laeuft auf demselben Haupt-Thread: solange er arbeitet
/// (vor allem beim ersten Start), steht die Animation.
///
/// Der native `UILaunchScreen` (Info.plist) bleibt bewusst leer/statisch:
/// Apples HIG verbietet es, den System-Launch-Screen selbst zu animieren
/// oder fuer Branding zu nutzen (er muss instant und ununterscheidbar vom
/// ersten App-Frame sein) - die eigentliche Animation gehoert deshalb
/// hierher, in die App selbst.
@available(iOS 17.0, *)
public struct LaunchIntroView: View {
    public var onFinished: () -> Void

    @State private var iconScale: CGFloat = 0.85
    @State private var iconOpacity: Double = 0
    @State private var ringScale: CGFloat = 0.6
    @State private var ringOpacity: Double = 0
    @State private var glowOpacity: Double = 0
    @State private var hasFinished = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(onFinished: @escaping () -> Void) {
        self.onFinished = onFinished
    }

    public var body: some View {
        ZStack {
            Color.Deltiq.background.ignoresSafeArea()

            // Puls-Ring: laeuft der zweiten, inneren Kontur des echten Logos
            // (siehe App-Icon) zeitlich nach, ohne dessen Pfade pixelgenau
            // nachzeichnen zu muessen - expandiert leicht nach aussen und
            // verblasst, waehrend das Icon schon steht.
            Circle()
                .stroke(Color.deltiqOrange.opacity(0.5), lineWidth: 2)
                .frame(width: 168, height: 168)
                .scaleEffect(ringScale)
                .opacity(ringOpacity)

            markIcon
                .scaleEffect(iconScale)
                .opacity(iconOpacity)
                .shadow(color: Color.deltiqOrange.opacity(glowOpacity), radius: 24)
        }
        // Rein dekorativ und transient - VoiceOver soll beim Start nicht
        // damit unterbrochen werden; die App dahinter bleibt unberuehrt.
        .accessibilityHidden(true)
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .task { await runSequence() }
    }

    @ViewBuilder
    private var markIcon: some View {
        if let uiImage = Self.markImage {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFit()
                .frame(width: 112, height: 112)
                // Apples App-Icon-Maske ist ein abgerundetes Quadrat mit
                // Radius ~22.37% der Kantenlaenge (continuous/"Squircle");
                // die Icon-PNG selbst liefert Apple eckig, iOS rundet erst
                // beim Rendern auf dem Homescreen.
                .clipShape(RoundedRectangle(cornerRadius: 112 * 0.2237, style: .continuous))
        } else {
            // Fallback, falls die Bundle-Resource fehlt (sollte nicht
            // vorkommen) - verhindert einen leeren Screen ohne jedes Branding.
            RoundedRectangle(cornerRadius: 112 * 0.2237, style: .continuous)
                .fill(Color.Deltiq.surface)
                .frame(width: 112, height: 112)
                .overlay(
                    Text(verbatim: "D")
                        .font(.system(size: 48, weight: .heavy, design: .rounded))
                        .foregroundStyle(Color.deltiqOrangeText)
                )
        }
    }

    private static let markImage: UIImage? = {
        guard let url = Bundle.module.url(forResource: "LaunchMark", withExtension: "png"),
              let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }()

    private func runSequence() async {
        if reduceMotion {
            // HIG (accessibility.md): Bewegung ist niemals der einzige
            // Traeger von Bedeutung und muss abschaltbar sein - bei aktivem
            // "Bewegung reduzieren" zeigen wir das Icon direkt statisch und
            // schliessen zuegig, ohne Skalierung/Puls/Glow.
            iconOpacity = 1
            iconScale = 1
            try? await Task.sleep(for: .milliseconds(300))
            finish()
            return
        }

        withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) {
            iconScale = 1
            iconOpacity = 1
        }
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled else { return }

        DeltiqHaptics.impact(.soft)
        withAnimation(.easeOut(duration: 0.55)) {
            ringOpacity = 0.6
            ringScale = 1.2
        }
        withAnimation(.easeInOut(duration: 0.35)) {
            glowOpacity = 0.5
        }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }

        withAnimation(.easeOut(duration: 0.3)) {
            ringOpacity = 0
            glowOpacity = 0
        }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }

        finish()
    }

    private func finish() {
        guard !hasFinished else { return }
        hasFinished = true
        onFinished()
    }
}

#if DEBUG
@available(iOS 17.0, *)
#Preview("Launch-Intro") {
    LaunchIntroView(onFinished: {})
}
#endif
#endif
