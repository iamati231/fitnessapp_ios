#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import ImageIO
import DeltiqCore

/// Zeigt das Ausfuehrungs-GIF einer Uebung — animiert (Detail, Workout)
/// oder als statisches erstes Frame (Auswahl-Listen, kein Ruckeln beim
/// Scrollen). Zeigt einen Platzhalter, wenn `ExerciseMediaProvider` kein
/// GIF kennt — nie ein falsches GIF, nie ein Crash.
public struct ExerciseGifView: View {
    private let exerciseName: String
    private let displayName: String
    private let animated: Bool
    private let cornerRadius: CGFloat
    private let contentMode: ContentMode
    private let playsWithReducedMotion: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `playsWithReducedMotion`: nur wo der User die Animation selbst angefordert hat. Sonst zeigt "Bewegung
    /// reduzieren" das erste Bild (Review UI2-11).
    ///
    /// `contentMode` default `.fill` erhaelt das Verhalten der beiden
    /// bestehenden Aufrufer (`ExerciseLibraryView`-Thumbnail,
    /// `ExerciseLibraryEditorSheet`-Detail) unveraendert — nur der neue
    /// `ExerciseGifSheet` (Bugfix "Workout-GIF-Overlay") fordert explizit
    /// `.fit` an, um das GANZE Bild ohne Beschnitt zu zeigen.
    public init(
        exerciseName: String,
        displayName: String,
        animated: Bool = true,
        cornerRadius: CGFloat = Deltiq.Radius.input,
        contentMode: ContentMode = .fill,
        playsWithReducedMotion: Bool = false
    ) {
        self.exerciseName = exerciseName
        self.displayName = displayName
        self.animated = animated
        self.cornerRadius = cornerRadius
        self.contentMode = contentMode
        self.playsWithReducedMotion = playsWithReducedMotion
    }

    private var gifURL: URL? {
        guard let fileName = ExerciseMediaProvider.gifFileName(forExerciseName: exerciseName) else {
            return nil
        }
        return ExerciseGifBundleResource.url(forGifFileName: fileName)
    }

    public var body: some View {
        content
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .accessibilityLabel(Text(accessibilityText))
    }

    @ViewBuilder
    private var content: some View {
        if let gifURL {
            #if canImport(UIKit)
            if animated && (playsWithReducedMotion || !reduceMotion) {
                GifImageView(url: gifURL, contentMode: contentMode == .fit ? .scaleAspectFit : .scaleAspectFill)
            } else {
                StaticGifFrameView(url: gifURL, contentMode: contentMode, placeholder: placeholder)
            }
            #else
            // macOS-Zweig von ActiveWorkoutView (kein UIKit): immer das
            // erste Frame, nie animiert — ImageIO/CGImageSource ist
            // plattformuebergreifend, nur der UIImageView-Wrapper ist es nicht.
            StaticGifFrameView(url: gifURL, contentMode: contentMode, placeholder: placeholder)
            #endif
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ZStack {
            Color.Deltiq.fill
            Image(systemName: "figure.strengthtraining.traditional")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Color.Deltiq.textTertiary)
        }
    }

    private var accessibilityText: String {
        let format = String(localized: "exercise.gif.a11y", bundle: .module)
        return String(format: format, displayName)
    }
}

// MARK: - Statisches erstes Frame (Auswahl-Listen)

/// Dekodiert nur `Frame 0` im Hintergrund und zeigt es als normales
/// SwiftUI-`Image` — kein UIKit-Bridging pro Listenzeile, profitiert von
/// SwiftUIs eigenem View-Recycling in Listen.
private struct StaticGifFrameView<Placeholder: View>: View {
    let url: URL
    var contentMode: ContentMode = .fill
    let placeholder: Placeholder

    @State private var frame: CGImage?

    var body: some View {
        Group {
            if let frame {
                Image(decorative: frame, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                placeholder
            }
        }
        .task(id: url) {
            let decoded = await Task.detached(priority: .userInitiated) {
                GifDecoder.loadFirstFrame(from: url)
            }.value
            if !Task.isCancelled {
                frame = decoded
            }
        }
    }
}

// MARK: - Animierte Darstellung (Detail, Workout)

#if canImport(UIKit)
import UIKit

/// `UIViewRepresentable`, weil SwiftUI keine native GIF-Animation kennt.
/// Dekodiert alle Frames + Delays im Hintergrund via `CGImageSource` und
/// spielt sie ueber `UIImageView.animationImages` in Dauerschleife ab.
struct GifImageView: UIViewRepresentable {
    let url: URL
    var contentMode: UIView.ContentMode = .scaleAspectFill

    final class Coordinator {
        var loadedURL: URL?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIImageView {
        let imageView = LoopingImageView(frame: .zero)
        imageView.contentMode = contentMode
        imageView.clipsToBounds = true
        // UIImageView würde sonst SwiftUI-onTapGesture-Aufrufer blockieren
        imageView.isUserInteractionEnabled = false
        return imageView
    }

    func updateUIView(_ uiView: UIImageView, context: Context) {
        uiView.contentMode = contentMode
        guard context.coordinator.loadedURL != url else { return }
        context.coordinator.loadedURL = url

        let targetURL = url
        DispatchQueue.global(qos: .userInitiated).async {
            guard let decoded = GifDecoder.loadFrames(from: targetURL) else { return }
            DispatchQueue.main.async {
                // Zwischenzeitlich ein anderes GIF angefordert (Uebung
                // gewechselt, View wiederverwendet) -> verwerfen.
                guard context.coordinator.loadedURL == targetURL else { return }
                uiView.image = decoded.images.first
                uiView.animationImages = decoded.images
                uiView.animationDuration = decoded.duration
                uiView.animationRepeatCount = 0
                uiView.startAnimating()
            }
        }
    }

    /// Ohne diesen Override zieht SwiftUI bei
    /// der Groessenverhandlung teils `UIImageView.intrinsicContentSize`
    /// heran — die springt, sobald `image`/`animationImages` gesetzt sind,
    /// auf die echten Pixelmasse des dekodierten GIFs (oft deutlich groesser
    /// als jeder UI-Rahmen) statt auf die von aussen vorgegebene SwiftUI-
    /// Frame-Groesse. Das war die Ursache fuer das ueber Uebungsname und
    /// Satzzeilen liegende Riesen-GIF in `ExerciseCard` — der dort gesetzte
    /// `.frame(width: 44, height: 44)` wurde dadurch bei bestimmten GIF-
    /// Seitenverhaeltnissen innerhalb der Header-HStack nicht respektiert.
    /// Mit explizitem `sizeThatFits` haelt sich die Representable-Bruecke
    /// IMMER an den von SwiftUI vorgeschlagenen Platz, unabhaengig von der
    /// intrinsischen Bildgroesse.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIImageView, context: Context) -> CGSize? {
        CGSize(
            width: proposal.width ?? uiView.intrinsicContentSize.width,
            height: proposal.height ?? uiView.intrinsicContentSize.height
        )
    }

    static func dismantleUIView(_ uiView: UIImageView, coordinator: Coordinator) {
        uiView.stopAnimating()
        uiView.animationImages = nil
    }
}

/// Starts the loop again after the app or a covered screen comes back: `UIImageView` can drop it there (Review UI2-18).
private final class LoopingImageView: UIImageView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        NotificationCenter.default.addObserver(
            self, selector: #selector(resume), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        resume()
    }

    @objc private func resume() {
        guard window != nil, animationImages != nil else { return }
        startAnimating()
    }
}
#endif

// MARK: - Custom-Media-Thumbnail (Custom-Uebungen: GIF erstes Frame oder Video-Standbild)

#if canImport(AVFoundation)
import AVFoundation
#endif

/// Zeigt ein Thumbnail fuer ein lokal gespeichertes Custom-Uebungsmedium —
/// erstes GIF-Frame (via GifDecoder) oder erstes Video-Frame (via AVAssetImageGenerator).
/// Platzhalter identisch zu ExerciseGifView, damit Listen visuell konsistent bleiben.
struct CustomMediaThumbnailView: View {
    let url: URL
    let isGif: Bool
    var cornerRadius: CGFloat = Deltiq.Radius.input
    /// Obergrenze (px) des Video-Frames; nil = Originalaufloesung. Bibliothek: 360 wie die gebuendelten GIFs.
    var maxVideoPixels: CGFloat?

    @State private var frame: CGImage?

    var body: some View {
        // Quadrat zuerst, Bild nur als Overlay: Hoch-/Querformat-Frames (.fill) ragen sonst ueber 40x40 hinaus.
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let frame {
                    Image(decorative: frame, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    placeholder
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .task(id: url) {
                let decoded = await Task.detached(priority: .userInitiated) {
                    isGif ? GifDecoder.loadFirstFrame(from: url) : videoFirstFrame(from: url, maxPixels: maxVideoPixels)
                }.value
                if !Task.isCancelled { frame = decoded }
            }
    }

    private var placeholder: some View {
        ZStack {
            Color.Deltiq.fill
            Image(systemName: "figure.strengthtraining.traditional")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Color.Deltiq.textTertiary)
        }
    }
}

private func videoFirstFrame(from url: URL, maxPixels: CGFloat?) -> CGImage? {
    #if canImport(AVFoundation)
    let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
    gen.appliesPreferredTrackTransform = true
    if let maxPixels { gen.maximumSize = CGSize(width: maxPixels, height: maxPixels) }
    return try? gen.copyCGImage(at: .zero, actualTime: nil)
    #else
    return nil
    #endif
}

// MARK: - GIF-Dekodierung

enum GifDecoder {
    static func loadFirstFrame(from url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    #if canImport(UIKit)
    static func loadFrames(from url: URL) -> (images: [UIImage], duration: TimeInterval)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }

        var images: [UIImage] = []
        images.reserveCapacity(count)
        var duration: TimeInterval = 0
        for index in 0..<count {
            guard let cgImage = CGImageSourceCreateImageAtIndex(source, index, nil) else { continue }
            images.append(UIImage(cgImage: cgImage))
            duration += frameDuration(source: source, index: index)
        }
        guard !images.isEmpty else { return nil }
        return (images, duration > 0 ? duration : Double(images.count) * 0.1)
    }

    private static func frameDuration(source: CGImageSource, index: Int) -> TimeInterval {
        guard
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
            let gifProperties = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        else {
            return 0.1
        }
        let unclamped = gifProperties[kCGImagePropertyGIFUnclampedDelayTime] as? Double
        let clamped = gifProperties[kCGImagePropertyGIFDelayTime] as? Double
        let delay = unclamped ?? clamped ?? 0.1
        return delay > 0 ? delay : 0.1
    }
    #endif
}
#endif
