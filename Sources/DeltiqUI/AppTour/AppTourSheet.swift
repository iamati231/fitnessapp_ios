#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import DeltiqCore

/// App-Tour: kleines Bottom-Sheet (medium Detent), das bei jedem Schritt
/// den aktiven Tab wechselt — der Nutzer sieht die echten Tab-Inhalte
/// während die Tour erklärt.
@available(iOS 17.0, macOS 14.0, *)
public struct AppTourSheet: View {

    let showInvitation: Bool
    let onDismiss: () -> Void

    @State private var phase: Phase = .invitation
    @State private var selectedDetent: PresentationDetent = .large
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(AppNavigation.self) private var navigation

    /// Hoehe waehrend der Tourschritte. Bei sehr grosser Schrift die halbe Bildschirmhoehe, sonst passt der Text nicht.
    private var stepDetent: PresentationDetent { dynamicTypeSize.isAccessibilitySize ? .medium : .height(260) }

    public init(showInvitation: Bool, onDismiss: @escaping () -> Void) {
        self.showInvitation = showInvitation
        self.onDismiss = onDismiss
        _phase = State(initialValue: showInvitation ? .invitation : .step(0))
    }

    enum Phase: Equatable {
        case invitation
        case step(Int)
    }

    private var stepCount: Int { TourContent.steps.count }

    public var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .invitation:
                    invitationPage
                case .step(let index):
                    stepPage(index: index)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        handleDismiss()
                    } label: {
                        Text("tour.skip", bundle: .module)
                            .foregroundStyle(Color.Deltiq.textSecondary)
                    }
                }
            }
        }
        .presentationDetents([.large, stepDetent], selection: $selectedDetent)
        .presentationBackgroundInteraction(.enabled(upThrough: stepDetent))
        .presentationDragIndicator(.visible)
        // `initial`: aus den Einstellungen beginnt die Tour direkt bei Schritt 1, ohne Wechsel der Phase.
        .onChange(of: phase, initial: true) { _, newPhase in
            if case .step(let index) = newPhase {
                withAnimation(.easeInOut(duration: 0.3)) {
                    selectedDetent = stepDetent
                    navigation.selectedTab = TourContent.steps[index].tab
                }
            }
        }
    }

    // MARK: - Einladungsseite

    private var invitationPage: some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 24) {
                Image(systemName: "sparkles")
                    .font(.system(size: 64))
                    .foregroundStyle(Color.deltiqOrange)

                VStack(spacing: 10) {
                    Text("tour.invitation.title", bundle: .module)
                        .font(.title.weight(.bold))
                        .multilineTextAlignment(.center)

                    Text("tour.invitation.message", bundle: .module)
                        .font(.body)
                        .foregroundStyle(Color.Deltiq.textSecondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 32)

            Spacer()

            VStack(spacing: 12) {
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        phase = .step(0)
                    }
                } label: {
                    Text("tour.invitation.start", bundle: .module)
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.deltiqOrange)

                Button {
                    handleDismiss()
                } label: {
                    Text("tour.invitation.later", bundle: .module)
                        .font(.callout)
                        .foregroundStyle(Color.Deltiq.textSecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.Deltiq.background.ignoresSafeArea())
        .navigationTitle("")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    // MARK: - Tourschritt (kompaktes Layout für Medium-Detent)

    private func stepPage(index: Int) -> some View {
        let step = TourContent.steps[index]
        return VStack(spacing: 0) {
            // Fortschrittsbalken
            HStack(spacing: 5) {
                ForEach(0..<stepCount, id: \.self) { i in
                    Capsule()
                        .fill(i <= index ? Color.deltiqOrange : Color.secondary.opacity(0.2))
                        .frame(height: 3)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 12)

            // Icon + Text nebeneinander (kompakt), scrollbar bei grosser Schrift; die Knoepfe bleiben unten stehen.
            ScrollView {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: step.systemImage)
                        .font(.system(size: 30))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Color.deltiqOrange)
                        .frame(width: 36)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(step.titleKey, bundle: .module)
                            .font(.headline)
                        Text(step.descriptionKey, bundle: .module)
                            .font(.subheadline)
                            .foregroundStyle(Color.Deltiq.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 20)
            }
            .scrollBounceBehavior(.basedOnSize)
            .padding(.bottom, 12)

            // Navigation
            HStack(spacing: 12) {
                if index > 0 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            phase = .step(index - 1)
                        }
                    } label: {
                        Text("tour.step.back", bundle: .module)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }

                if index < stepCount - 1 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            phase = .step(index + 1)
                        }
                    } label: {
                        Text("tour.step.next", bundle: .module)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.deltiqOrange)
                } else {
                    Button {
                        handleDismiss()
                    } label: {
                        Text("tour.step.finish", bundle: .module)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.deltiqOrange)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .frame(maxWidth: .infinity)
        .background(Color.Deltiq.background.ignoresSafeArea())
        .navigationTitle("")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func handleDismiss() {
        dismiss()
        onDismiss()
    }
}

// MARK: - Tourinhalte

/// 5 Schritte, je ein Tab — wechselt den aktiven Tab beim Blättern.
enum TourContent {

    struct Step {
        let systemImage: String
        let titleKey: LocalizedStringKey
        let descriptionKey: LocalizedStringKey
        let tab: AppTab
    }

    static let steps: [Step] = [
        Step(
            systemImage: "chart.line.uptrend.xyaxis",
            titleKey: "tour.step.dashboard.title",
            descriptionKey: "tour.step.dashboard.description",
            tab: .dashboard
        ),
        Step(
            systemImage: "list.bullet.rectangle.portrait",
            titleKey: "tour.step.training.title",
            descriptionKey: "tour.step.training.description",
            tab: .plan
        ),
        Step(
            systemImage: "chart.bar.fill",
            titleKey: "tour.step.progress.title",
            descriptionKey: "tour.step.progress.description",
            tab: .progress
        ),
        Step(
            systemImage: "fork.knife",
            titleKey: "tour.step.nutrition.title",
            descriptionKey: "tour.step.nutrition.description",
            tab: .nutrition
        ),
        Step(
            systemImage: "gearshape",
            titleKey: "tour.step.settings.title",
            descriptionKey: "tour.step.settings.description",
            tab: .settings
        ),
    ]
}

// MARK: - Previews

#if DEBUG
@available(iOS 17.0, macOS 14.0, *)
#Preview("Einladung") {
    AppTourSheet(showInvitation: true) {}
        .environment(AppNavigation())
}

@available(iOS 17.0, macOS 14.0, *)
#Preview("Neustart (kein Einladungs-Screen)") {
    AppTourSheet(showInvitation: false) {}
        .environment(AppNavigation())
}
#endif
#endif
