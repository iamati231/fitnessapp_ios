#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import DeltiqCore
import DeltiqData

/// DEL-084: Verwaltung der Equipment-Liste (primaer Laufschuhe). Listet alle
/// `Gear`-Eintraege mit Progress-Bar (gelaufene / max km) und Markierung
/// rot, wenn ueber Maximum. Add via Header-Action, Edit via Row-Tap,
/// Delete via explizitem Knopf (kein List mehr, also keine Swipe-Geste).
@available(iOS 17.0, macOS 14.0, *)
public struct GearListView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Gear.createdAt, order: .reverse) private var allGears: [Gear]

    @State private var editingGear: Gear?
    @State private var showingNewGearSheet = false
    /// GEAR-05: Bestätigung vor dem (irreversiblen) Löschen — analog zum
    /// Custom-Exercise-Löschen in `ExerciseLibraryView`.
    @State private var pendingDelete: Gear?
    @State private var deleteErrorMessage: String?
    @State private var undoToast: String?
    @State private var undoAction: (() -> Void)?
    @State private var deleteTask: Task<Void, Never>?
    @State private var pendingDeleteIDs: Set<PersistentIdentifier> = []

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            // Signature-Geruest 1.2: direkt von SettingsView gepusht (kein
            // eigener Zwischen-Hub) - Eyebrow zeigt den Tab, selbes Muster wie
            // BackupListView/DataExportView.
            DeltiqHeader(
                eyebrow: String(localized: "tab.more", bundle: .module).uppercased(),
                title: String(localized: "gear.list.title", bundle: .module),
                onBack: { dismiss() },
                actions: [
                    DeltiqHeaderAction(
                        systemImage: "plus",
                        accessibilityLabel: String(localized: "gear.list.add.action", bundle: .module)
                    ) {
                        showingNewGearSheet = true
                    }
                ]
            )

            VStack(alignment: .leading, spacing: 18) {
                if visibleGears.isEmpty {
                    emptyState
                } else {
                    gearCard
                }
            }
            .deltiqScreen()
        }
        .background(Color.Deltiq.background.ignoresSafeArea())
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationBarBackButtonHidden(true)
        // Bug-Fix: .navigationBarBackButtonHidden(true) nimmt auf iOS die
        // Swipe-Back-Geste als Nebenwirkung mit runter - siehe
        // deltiqSwipeBackEnabled()-Dokumentation in Theme.swift.
        .deltiqSwipeBackEnabled()
        .sheet(isPresented: $showingNewGearSheet) {
            NavigationStack {
                GearEditorView(mode: .new)
            }
        }
        .sheet(item: $editingGear) { gear in
            NavigationStack {
                GearEditorView(mode: .edit(gear))
            }
        }
        // GEAR-05: Loeschen ist irreversibel (Kilometerstand-Historie geht
        // verloren) — Bestaetigung analog zu ExerciseLibraryView/BackupListView.
        .confirmationDialog(
            String(localized: "gear.delete.confirm.title", bundle: .module),
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { gear in
            Button(role: .destructive) {
                scheduleGearDelete(gear)
            } label: {
                Text("gear.delete.confirm.action", bundle: .module)
            }
            Button(role: .cancel) {
                pendingDelete = nil
            } label: {
                Text("common.cancel", bundle: .module)
            }
        } message: { gear in
            Text(String(format: String(localized: "gear.delete.confirm.message", bundle: .module), gear.name))
        }
        .overlay(alignment: .bottom) {
            if let msg = undoToast {
                HStack(spacing: 8) {
                    Text(msg)
                    if let undo = undoAction {
                        Button(String(localized: "common.undo", bundle: .module)) { undo() }
                            .bold()
                            .foregroundStyle(Color.deltiqOrange)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
                .padding(.bottom, 24)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.3), value: undoToast)
    }

    // MARK: - Empty State

    private var emptyState: some View {
        DashboardEmptyState(
            icon: "backpack.fill",
            title: "gear.list.empty.title",
            description: "gear.list.empty.description",
            ctaTitle: "gear.list.empty.cta",
            ctaAction: { showingNewGearSheet = true }
        )
        .deltiqCardStyle()
    }

    // MARK: - Gear list

    private var visibleGears: [Gear] {
        allGears.filter { !pendingDeleteIDs.contains($0.persistentModelID) }
    }

    private var gearCard: some View {
        DeltiqSection {
            ForEach(visibleGears) { gear in
                gearRow(gear, showsDivider: gear.id != visibleGears.last?.id)
            }
            hintRow(String(localized: "gear.list.footer", bundle: .module))
            if let deleteErrorMessage {
                Rectangle().fill(Color.Deltiq.divider).frame(height: 1)
                Text(deleteErrorMessage)
                    .font(.caption)
                    .foregroundStyle(Color.Deltiq.error)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
            }
        }
    }

    private func gearRow(_ gear: Gear, showsDivider: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 4) {
                // GEAR-04: echter `Button` statt `.onTapGesture` auf einem
                // VStack — gibt VoiceOver korrekte Button-Semantik (Exercise
                // Library macht das bereits richtig). Der Loesch-Knopf bleibt
                // ein eigenstaendiger SIBLING-Button (kein Nesting), damit
                // beide Tap-Ziele unabhaengig funktionieren.
                Button {
                    editingGear = gear
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            Image(systemName: gear.type == .shoe ? "shoe" : "bicycle")
                                .symbolRenderingMode(.hierarchical)
                                .font(.title3)
                                .foregroundStyle(gear.needsReplacement ? Color.Deltiq.error : Color.deltiqOrange)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(gear.name)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(Color.primary)
                                Text("\(gear.currentDistanceKm.formattedWholeOrTwoDecimals) / \(gear.maxDistanceKm.formattedWholeOrTwoDecimals) km")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(gear.needsReplacement ? Color.Deltiq.error : Color.Deltiq.textSecondary)
                            }
                            Spacer()
                            if !gear.isActive {
                                Text("gear.inactive", bundle: .module).deltiqLabel()
                            }
                        }
                        ProgressView(value: min(gear.progress, 1.0))
                            .tint(gear.needsReplacement ? Color.Deltiq.error : Color.deltiqOrange)
                        if gear.needsReplacement {
                            Label {
                                Text("gear.needsReplacement", bundle: .module)
                            } icon: {
                                Image(systemName: "exclamationmark.triangle.fill")
                            }
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.Deltiq.error)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)

                // Ersetzt das bisherige .onDelete-Swipe (List-exklusiv,
                // funktioniert nicht mehr ausserhalb einer List) durch einen
                // expliziten Loesch-Knopf pro Zeile. BL-05-Lehre (Phase 5):
                // Tap-Ziel mind. 44x44pt, eigenes Accessibility-Label.
                Button {
                    pendingDelete = gear
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.Deltiq.textTertiary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("gear.delete.action", bundle: .module))
            }
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .padding(.vertical, 8)
            if showsDivider {
                Rectangle()
                    .fill(Color.Deltiq.divider)
                    .frame(height: 1)
            }
        }
    }

    private func scheduleGearDelete(_ gear: Gear) {
        pendingDelete = nil
        let id = gear.persistentModelID
        deleteTask?.cancel()
        withAnimation(.easeInOut(duration: 0.3)) { pendingDeleteIDs.insert(id) }
        undoAction = { [self] in
            deleteTask?.cancel()
            withAnimation(.easeInOut(duration: 0.3)) {
                pendingDeleteIDs.remove(id)
                undoToast = nil
            }
            undoAction = nil
        }
        withAnimation(.easeInOut(duration: 0.3)) {
            undoToast = String(localized: "gear.deleted.toast", bundle: .module)
        }
        deleteTask = Task { @MainActor [gear] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            deleteErrorMessage = nil
            modelContext.delete(gear)
            do { try modelContext.save() } catch { deleteErrorMessage = error.localizedDescription }
            withAnimation(.easeInOut(duration: 0.3)) {
                pendingDeleteIDs.remove(id)
                undoToast = nil
            }
            undoAction = nil
        }
    }
}

// MARK: - GearEditorView (Add + Edit)

/// Gruppe B (Sheet): praesentiert per `.sheet`. UI-Refactor (DeltiqHeader-
/// Muster fuer Editoren) hebt die vormalige Handoff-Regel "Sheets sind kein
/// Fall fuer DeltiqHeader" fuer diesen Screen bewusst auf — DeltiqHeader
/// wird innerhalb des Sheets im eigenen `NavigationStack` gerendert
/// (`.toolbar(.hidden, for: .navigationBar)` + `.navigationBarBackButtonHidden`),
/// der Praesentations-Modus selbst (`.sheet`) bleibt unveraendert. Die
/// Form-Rows tragen weiterhin die Deltiq-Karten-Flaeche.
@available(iOS 17.0, macOS 14.0, *)
private struct GearEditorView: View {
    enum Mode {
        case new
        case edit(Gear)
    }

    let mode: Mode

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""
    @State private var type: GearType = .shoe
    @State private var maxDistance: Double = 800
    @State private var currentDistance: Double = 0
    /// Modul-6-Audit: Schnappschuss von `currentDistanceKm` beim Oeffnen.
    /// Anders als die uebrigen vier Felder hat dieses einen zweiten,
    /// nebenlaeufigen Schreiber (`GearOdometer`, z.B. Workout-Abschluss mit
    /// diesem Gear waehrend das Sheet offen bleibt) — `isDirty`/`save()`
    /// vergleichen deshalb gegen diesen Ladewert statt gegen `gear.
    /// currentDistanceKm` live, sonst wuerde eine zwischenzeitliche Buchung
    /// beim Speichern stillschweigend wieder verworfen.
    @State private var loadedCurrentDistance: Double = 0
    @State private var isActive: Bool = true
    @State private var didInit: Bool = false
    /// UI-Refactor (DeltiqHeader-Muster): siehe `BodyDataEditorView`.
    @State private var showingDiscardConfirm = false
    /// Task 5 (docs/superpowers/sdd/2026-10-22-ui-consistency): Doppeltap-
    /// Schutz — `save()` legt im `.new`-Modus per `insert()` ein neues
    /// `Gear` an; ohne Guard koennten zwei schnell aufeinanderfolgende Taps
    /// zwei Eintraege anlegen.
    @State private var isSaving = false
    /// Task 5: sichtbare Fehlermeldung — `save()` rief bisher GAR kein
    /// `modelContext.save()` auf (verliess sich komplett auf SwiftDatas
    /// impliziten Autosave), ein fehlgeschlagener Schreibvorgang sah fuer
    /// den Nutzer wie Erfolg aus. Gleiches Inline-Muster wie
    /// `GearListView.deleteErrorMessage` oben im selben File.
    @State private var saveErrorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            // UI-Refactor (DeltiqHeader-Muster fuer Editoren): ersetzt
            // natives Cancel/Save-Toolbar, siehe `BodyDataEditorView`.
            DeltiqHeader(
                eyebrow: String(localized: "tab.more", bundle: .module).uppercased(),
                title: navigationTitle,
                onBack: { isDirty ? (showingDiscardConfirm = true) : dismiss() },
                actions: [
                    DeltiqHeaderAction(
                        systemImage: "checkmark",
                        isDisabled: name.trimmingCharacters(in: .whitespaces).isEmpty || isSaving,
                        accessibilityLabel: String(localized: "common.save", bundle: .module)
                    ) {
                        save()
                    }
                ]
            )
            gearForm
        }
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationBarBackButtonHidden(true)
        .keyboardDismissToolbar()
        .discardChangesConfirmation(isPresented: $showingDiscardConfirm) {
            dismiss()
        }
        // UI-Refactor (Korrektur, Punkt 4): interaktives Wegziehen des
        // Sheets ist sonst ein ungesicherter Verlassen-Weg am Discard-Dialog
        // vorbei. Ohne Aenderungen (`!isDirty`) bleibt es normal moeglich.
        .interactiveDismissDisabled(isDirty)
    }

    private var gearForm: some View {
        Form {
            Section {
                TextField(String(localized: "gear.editor.field.name", bundle: .module), text: $name)
                    .listRowBackground(Color.Deltiq.surface)
                Picker(selection: $type) {
                    Text("gear.editor.type.shoe", bundle: .module).tag(GearType.shoe)
                    Text("gear.editor.type.bike", bundle: .module).tag(GearType.bike)
                } label: {
                    Text("gear.editor.field.type", bundle: .module)
                }
                .listRowBackground(Color.Deltiq.surface)
                Toggle(isOn: $isActive) {
                    Text("gear.editor.toggle.active", bundle: .module)
                }
                .tint(Color.deltiqOrange)
                .listRowBackground(Color.Deltiq.surface)
            } header: {
                Text("gear.editor.section.general", bundle: .module)
            }
            .listRowSeparatorTint(Color.Deltiq.divider)
            // Xcode-26-Fix: Section("Distanz") { … } footer: { … } prallt
            // gegen den strikten Section-API-Match — string-init kollidiert
            // mit der footer-Trailing-Closure-Overload. Explizit den
            // `header:` Closure verwenden, dann ist es eindeutig.
            Section {
                Stepper(value: $maxDistance, in: 100...3000, step: 50) {
                    LabeledContent {
                        Text("\(Int(maxDistance))")
                    } label: {
                        Text("gear.editor.field.maxKm", bundle: .module)
                    }
                }
                .listRowBackground(Color.Deltiq.surface)
                TextField(value: $currentDistance,
                          format: .number,
                          prompt: Text("0")) {
                    Text("gear.editor.field.currentKm", bundle: .module)
                }
                    .decimalKeyboard()
                    .listRowBackground(Color.Deltiq.surface)
            } header: {
                Text("gear.editor.section.distance", bundle: .module)
            } footer: {
                Text("gear.editor.distance.footer", bundle: .module)
                    .font(.footnote)
            }
            .listRowSeparatorTint(Color.Deltiq.divider)
            if let saveErrorMessage {
                Section {
                    Text(saveErrorMessage)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.Deltiq.error)
                        .listRowBackground(Color.Deltiq.surface)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.Deltiq.background.ignoresSafeArea())
        .onAppear {
            guard !didInit else { return }
            didInit = true
            if case .edit(let gear) = mode {
                name = gear.name
                type = gear.type
                maxDistance = gear.maxDistanceKm
                currentDistance = gear.currentDistanceKm
                loadedCurrentDistance = gear.currentDistanceKm
                isActive = gear.isActive
            }
        }
    }

    private var navigationTitle: String {
        if case .new = mode { return String(localized: "gear.editor.title.new", bundle: .module) }
        return String(localized: "gear.editor.title.edit", bundle: .module)
    }

    /// UI-Refactor (DeltiqHeader-Muster): `.new` vergleicht gegen die
    /// Init-Defaults, `.edit` gegen das geladene `Gear`.
    private var isDirty: Bool {
        switch mode {
        case .new:
            return !name.isEmpty || type != .shoe || maxDistance != 800 || currentDistance != 0 || !isActive
        case .edit(let gear):
            return name != gear.name
                || type != gear.type
                || maxDistance != gear.maxDistanceKm
                || currentDistance != loadedCurrentDistance
                || isActive != gear.isActive
        }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !isSaving, !trimmed.isEmpty else { return }
        isSaving = true

        var insertedGear: Gear?
        // ponytail-audit (zweiter Durchlauf, gleicher Fehler wie
        // `CardioGoalEditorView.save()`, Commit 8bdb416): Schnappschuss der
        // fuenf Felder, die der `.edit`-Zweig gleich live mutiert - ohne das
        // bliebe ein fehlgeschlagener Save mit nie bestaetigten Werten auf dem
        // lebenden `Gear`-Objekt stehen (der `.new`-Zweig war bereits
        // abgesichert, der `.edit`-Zweig nicht).
        var editSnapshot: (gear: Gear, name: String, type: GearType, maxDistanceKm: Double, currentDistanceKm: Double, isActive: Bool)?
        switch mode {
        case .new:
            let gear = Gear(
                name: trimmed,
                type: type,
                maxDistanceKm: maxDistance,
                currentDistanceKm: GearDistance.clamped(currentDistance).rounded(toDecimals: 2),
                isActive: isActive
            )
            modelContext.insert(gear)
            insertedGear = gear
        case .edit(let gear):
            editSnapshot = (gear, gear.name, gear.type, gear.maxDistanceKm, gear.currentDistanceKm, gear.isActive)
            gear.name = trimmed
            gear.type = type
            gear.maxDistanceKm = maxDistance
            // Modul-6-Audit: nur zurueckschreiben, wenn der User das Feld
            // selbst angefasst hat - sonst wuerde eine zwischenzeitliche
            // GearOdometer-Buchung hier stillschweigend wieder verworfen.
            if currentDistance != loadedCurrentDistance {
                gear.currentDistanceKm = GearDistance.clamped(currentDistance).rounded(toDecimals: 2)
            }
            gear.isActive = isActive
        }
        // Task 5: vorher GAR kein `context.save()` hier — verliess sich
        // komplett auf SwiftDatas impliziten Autosave (derselbe Musterfehler
        // wie `DayEditorView.saveAndDismiss()`/`GearListView.confirmDelete`
        // oben im selben File, das den Save bereits korrekt macht).
        do {
            try modelContext.save()
        } catch {
            if let insertedGear {
                modelContext.delete(insertedGear)
            }
            // Gezielte Feld-fuer-Feld-Wiederherstellung, kein
            // `modelContext.rollback()` (wuerde auch andere, unabhaengige,
            // noch ausstehende Aenderungen im geteilten Context verwerfen).
            if let editSnapshot {
                editSnapshot.gear.name = editSnapshot.name
                editSnapshot.gear.type = editSnapshot.type
                editSnapshot.gear.maxDistanceKm = editSnapshot.maxDistanceKm
                editSnapshot.gear.currentDistanceKm = editSnapshot.currentDistanceKm
                editSnapshot.gear.isActive = editSnapshot.isActive
            }
            saveErrorMessage = String(localized: "day.editor.save.failed", bundle: .module)
            isSaving = false
            return
        }
        dismiss()
    }
}
#endif
