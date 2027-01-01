#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import DeltiqCore

/// Austausch-Dialog im laufenden Workout (Geraet fehlt oder ist besetzt): Reichweite (nur diese Einheit / dauerhaft im
/// Plan / dauerhaft + Geraet ausschliessen), bei Option 3 welches Geraet, und die Ersatzuebung. Reine Auswahl - der
/// Austausch selbst laeuft ueber `SessionExerciseReplacer` im Aufrufer (`ActiveWorkoutView`).
@available(iOS 17.0, macOS 14.0, *)
struct ExerciseReplaceSheet: View {
    let entry: TrainingDayContentSnapshot.ExerciseEntry
    /// Die uebrigen Uebungen dieser Session - nie eine Uebung anbieten, die der Tag schon traegt.
    let siblings: [ExerciseSpec]
    let equipmentProfile: UserEquipmentProfile
    let baselineBands: BaselineBands?
    /// Option 3 braucht ein Profil, in das der Ausschluss geschrieben werden kann.
    let canExcludeEquipment: Bool
    let onConfirm: (ExerciseTemplateSpec, ExerciseReplacementScope) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var choice: Choice = .sessionOnly
    @State private var excludedItem: EquipmentItem?
    @State private var selected: ExerciseTemplateSpec?

    private enum Choice: Hashable { case sessionOnly, permanent, permanentExclude }

    /// Geraete, die diese Uebung braucht und die noch nicht ausgeschlossen sind (leer = Option 3 entfaellt).
    private var excludable: [EquipmentItem] {
        canExcludeEquipment
            ? ExerciseReplacementAdvisor.excludableItems(forExerciseNamed: entry.nameSnapshot, in: equipmentProfile)
            : []
    }

    private var exclusion: EquipmentItem? {
        guard choice == .permanentExclude else { return nil }
        return excludedItem.flatMap { excludable.contains($0) ? $0 : nil } ?? excludable.first
    }

    private var scope: ExerciseReplacementScope {
        switch choice {
        case .sessionOnly: return .thisSessionOnly
        case .permanent: return .permanentInPlan
        case .permanentExclude:
            return exclusion.map { ExerciseReplacementScope.permanentAndExcludeEquipment($0) } ?? .permanentInPlan
        }
    }

    private var candidates: [ExerciseTemplateSpec] {
        ExerciseReplacementAdvisor.candidates(
            replacing: entry.planSpec, siblings: siblings, profile: equipmentProfile,
            excluding: exclusion, baselineBands: baselineBands
        )
    }

    /// Die Auswahl gilt nur, solange der Kandidat noch in der Liste steht (sie aendert sich mit dem Geraete-Ausschluss).
    private func selection(among options: [ExerciseTemplateSpec]) -> ExerciseTemplateSpec? {
        selected.flatMap { options.contains($0) ? $0 : nil }
    }

    private var scopeFooter: LocalizedStringKey {
        switch choice {
        case .sessionOnly: return "active.replace.scopeSessionFooter"
        case .permanent: return "active.replace.scopePlanFooter"
        case .permanentExclude: return "active.replace.scopeExcludeFooter"
        }
    }

    var body: some View {
        // Einmal pro Render berechnet (die Kandidatenliste filtert den ganzen Katalog).
        let options = candidates
        let chosen = selection(among: options)
        return NavigationStack {
            Form {
                Section {
                    Picker(selection: $choice) {
                        Text("active.replace.scopeSession", bundle: .module).tag(Choice.sessionOnly)
                        Text("active.replace.scopePlan", bundle: .module).tag(Choice.permanent)
                        if !excludable.isEmpty {
                            Text("active.replace.scopeExclude", bundle: .module).tag(Choice.permanentExclude)
                        }
                    } label: {
                        Text("active.replace.scopeHeader", bundle: .module)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("active.replace.scopeHeader", bundle: .module)
                } footer: {
                    Text(scopeFooter, bundle: .module)
                }

                if choice == .permanentExclude {
                    Section {
                        Picker(selection: $excludedItem) {
                            ForEach(excludable, id: \.self) { item in
                                Label {
                                    Text(item.localizedName)
                                } icon: {
                                    Image(systemName: item.iconName)
                                }
                                .tag(Optional(item))
                            }
                        } label: {
                            Text("active.replace.equipmentHeader", bundle: .module)
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } header: {
                        Text("active.replace.equipmentHeader", bundle: .module)
                    }
                }

                Section {
                    if options.isEmpty {
                        Text("active.replace.noCandidates", bundle: .module)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(options, id: \.name) { candidate in
                            candidateRow(candidate, isSelected: candidate == chosen)
                        }
                    }
                } header: {
                    Text("active.replace.candidatesHeader", bundle: .module)
                } footer: {
                    Text("active.replace.candidatesFooter", bundle: .module)
                }
            }
            .navigationTitle(Text("active.replace.title", bundle: .module))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Text("common.cancel", bundle: .module)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        if let chosen { onConfirm(chosen, scope) }
                    } label: {
                        Text("active.replace.confirm", bundle: .module)
                    }
                    .disabled(chosen == nil)
                }
            }
            // Beim Wechsel zu Option 3 steht das erste Geraet schon vorgewaehlt - Anzeige und Wirkung stimmen ueberein.
            .onChange(of: choice) { _, newValue in
                if newValue == .permanentExclude, excludedItem == nil { excludedItem = excludable.first }
            }
        }
    }

    private func candidateRow(_ candidate: ExerciseTemplateSpec, isSelected: Bool) -> some View {
        Button {
            selected = candidate
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(localizedExerciseName(candidate.name))
                        .foregroundStyle(.primary)
                    Text(candidate.primaryMuscle.localizedName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.deltiqOrangeText)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
#endif
