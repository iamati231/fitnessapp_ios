#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import CoreTransferable
import UniformTypeIdentifiers
import PhotosUI
import DeltiqCore
import DeltiqData
#if canImport(AVKit)
import AVKit
#endif

/// DEL-161 / Issue #9: Metadaten-Editor fuer die Uebungsbibliothek. Drei Modi, abgeleitet
/// aus dem uebergebenen Template:
///   * `template == nil`        → **Create**: legt ein neues Custom-Template an.
///   * `template.isCustom`      → **Edit**: editiert Name/Muskel/Equipment/
///                                 Compound + optionales Demonstrationsmedium.
///   * `template` System-Eintrag → **Read-Only**: zeigt die Basis-Metadaten,
///                                 nicht editierbar (App-Templates geschuetzt).
@available(iOS 17.0, macOS 14.0, *)
struct ExerciseLibraryEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL

    /// Bestehendes Template (Edit/Read-Only) oder nil (Create).
    private let existing: ExerciseTemplate?

    @State private var name: String
    @State private var muscle: MuscleGroup
    @State private var equipment: Equipment
    @State private var isCompound: Bool
    @State private var showingDiscardConfirm = false
    @State private var isSaving = false
    @State private var saveErrorMessage: String?
    @State private var showGifSheet = false
    /// DEL-xxx: Custom-Templates starten in der Detailansicht (false); Create-
    /// Modus und System-Templates ignorieren diesen State.
    @State private var isEditing: Bool

    // MARK: Issue #9 — Custom media state
    @State private var mediaFilename: String?
    @State private var youtubeURL: String?
    @State private var showVideoImporter = false
    @State private var showGifImporter = false
    @State private var showPhotosPicker = false
    @State private var photosPickerItem: PhotosPickerItem?
    @State private var showYouTubeAlert = false
    @State private var youtubeInput = ""
    @State private var mediaError: String?
    @State private var showMediaFullscreen = false
    /// Prevents orphaned files from discarded create sessions.
    @State private var isSaved = false

    init(template: ExerciseTemplate?) {
        self.existing = template
        _name = State(initialValue: template?.name ?? "")
        _muscle = State(initialValue: template?.primaryMuscle ?? .chest)
        _equipment = State(initialValue: template?.equipment ?? .bodyweight)
        _isCompound = State(initialValue: template?.isSystemCompound ?? false)
        _mediaFilename = State(initialValue: template?.customMediaFilename)
        _youtubeURL = State(initialValue: template?.customYouTubeURL)
        _isEditing = State(initialValue: template == nil)
    }

    private var isReadOnly: Bool {
        guard let existing else { return false }
        if !existing.isCustom { return true }
        return !isEditing
    }

    private var isCreate: Bool { existing == nil }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var titleText: String {
        if isCreate {
            return String(localized: "customExercise.title", bundle: .module)
        }
        return existing?.displayName ?? trimmedName
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                DeltiqHeader(
                    eyebrow: String(localized: "tab.more", bundle: .module).uppercased(with: .current),
                    title: titleText,
                    onBack: {
                        if isEditing && isDirty {
                            showingDiscardConfirm = true
                        } else if isEditing && !isCreate {
                            isEditing = false
                        } else {
                            dismiss()
                        }
                    },
                    actions: isReadOnly
                        ? (existing?.isCustom == true ? [
                            DeltiqHeaderAction(systemImage: "pencil", accessibilityLabel: String(localized: "common.edit", bundle: .module)) { isEditing = true }
                          ] : [])
                        : [
                            DeltiqHeaderAction(
                                systemImage: "checkmark",
                                isDisabled: trimmedName.isEmpty || isSaving,
                                accessibilityLabel: String(localized: isCreate ? "customExercise.add" : "common.done", bundle: .module)
                            ) {
                                save()
                            }
                          ],
                    isModal: true
                )
                Form {
                    if isReadOnly {
                        readOnlyContent
                    } else {
                        editableContent
                    }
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
            }
            .background(Color.Deltiq.background.ignoresSafeArea())
            #if os(iOS)
            .toolbar(.hidden, for: .navigationBar)
            #endif
            .navigationBarBackButtonHidden(true)
            .discardChangesConfirmation(isPresented: $showingDiscardConfirm) {
                if !isCreate {
                    resetFields()
                    isEditing = false
                } else {
                    dismiss()
                }
            }
            .interactiveDismissDisabled(isReadOnly ? false : isDirty)
            .sheet(isPresented: $showGifSheet) {
                ExerciseGifSheet(
                    exerciseName: existing?.name ?? trimmedName,
                    displayName: titleText
                )
            }
            .sheet(isPresented: $showMediaFullscreen) {
                if let filename = mediaFilename {
                    CustomMediaFullscreenSheet(filename: filename, title: trimmedName.isEmpty ? titleText : trimmedName)
                }
            }
            // Einzelner fileImporter — iOS erlaubt nur einen pro View-Baum.
            // showGifImporter bestimmt die erlaubten Typen; Video ist der Default.
            .fileImporter(
                isPresented: Binding(
                    get: { showVideoImporter || showGifImporter },
                    set: { if !$0 { showVideoImporter = false; showGifImporter = false } }
                ),
                allowedContentTypes: showGifImporter
                    ? CustomExerciseMediaStore.gifTypes
                    : CustomExerciseMediaStore.videoTypes
            ) { result in
                handleImport(result: result)
            }
            .photosPicker(
                isPresented: $showPhotosPicker,
                selection: $photosPickerItem,
                matching: .videos
            )
            .onChange(of: photosPickerItem) { _, item in
                guard let item else { return }
                Task { @MainActor in
                    await handlePhotosPickerItem(item)
                    photosPickerItem = nil
                }
            }
            .alert(
                String(localized: "customExercise.media.youTubePromptTitle", bundle: .module),
                isPresented: $showYouTubeAlert
            ) {
                TextField("https://youtube.com/shorts/…", text: $youtubeInput)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Button(String(localized: "common.done", bundle: .module)) {
                    commitYouTubeURL()
                }
                Button(String(localized: "common.cancel", bundle: .module), role: .cancel) {}
            }
            .onDisappear {
                // Clean up newly staged media file if the user discarded
                guard !isSaved else { return }
                let savedFile = existing?.customMediaFilename
                if let newFile = mediaFilename, newFile != savedFile {
                    CustomExerciseMediaStore.delete(filename: newFile)
                }
            }
        }
    }

    // MARK: - isDirty

    private var isDirty: Bool {
        guard let existing, !isCreate else {
            return !name.isEmpty || muscle != .chest || equipment != .bodyweight || isCompound != false
                || mediaFilename != nil || youtubeURL != nil
        }
        return name != existing.name
            || muscle != existing.primaryMuscle
            || equipment != existing.equipment
            || isCompound != existing.isSystemCompound
            || mediaFilename != existing.customMediaFilename
            || youtubeURL != existing.customYouTubeURL
    }

    // MARK: - Editable (create + custom edit)

    @ViewBuilder
    private var editableContent: some View {
        Section {
            TextField(
                String(localized: "picker.exercise.namePlaceholder", bundle: .module),
                text: $name
            )
            .listRowBackground(Color.Deltiq.surface)
        } header: {
            Text("customExercise.section.name", bundle: .module)
        }
        .listRowSeparatorTint(Color.Deltiq.divider)

        Section {
            Picker(selection: $muscle) {
                ForEach(MuscleGroup.allCases, id: \.self) { m in
                    Text(m.localizedName).tag(m)
                }
            } label: {
                Text("customExercise.field.muscle", bundle: .module)
            }
            .listRowBackground(Color.Deltiq.surface)
            Picker(selection: $equipment) {
                ForEach(Equipment.allCases, id: \.self) { e in
                    Text(e.localizedName).tag(e)
                }
            } label: {
                Text("customExercise.field.equipment", bundle: .module)
            }
            .listRowBackground(Color.Deltiq.surface)
            Toggle(isOn: $isCompound) {
                Text("customExercise.field.compound", bundle: .module)
            }
            .tint(Color.deltiqOrange)
            .listRowBackground(Color.Deltiq.surface)
        } header: {
            Text("customExercise.section.metadata", bundle: .module)
        } footer: {
            Text("customExercise.section.metadataFooter", bundle: .module)
        }
        .listRowSeparatorTint(Color.Deltiq.divider)

        mediaSection
    }

    // MARK: - Media section (custom exercises only)

    @ViewBuilder
    private var mediaSection: some View {
        Section {
            if let error = mediaError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Color.Deltiq.error)
                    .listRowBackground(Color.Deltiq.surface)
            }
            if let filename = mediaFilename, CustomExerciseMediaStore.fileExists(filename: filename) {
                mediaFileRow(filename: filename)
            } else if let yt = youtubeURL {
                youTubeRow(url: yt)
            } else {
                // Group forces SwiftUI to expand the multi-view @ViewBuilder in an else branch
                Group { mediaAddRows }
            }
        } header: {
            Text("customExercise.section.media", bundle: .module)
        }
        .listRowSeparatorTint(Color.Deltiq.divider)
    }

    @ViewBuilder
    private var mediaAddRows: some View {
        Button {
            mediaError = nil
            showVideoImporter = true
        } label: {
            Label {
                Text("customExercise.media.addVideo", bundle: .module)
            } icon: {
                Image(systemName: "video.badge.plus")
            }
        }
        .foregroundStyle(Color.deltiqOrangeText)
        .listRowBackground(Color.Deltiq.surface)

        Button {
            mediaError = nil
            showPhotosPicker = true
        } label: {
            Label {
                Text("customExercise.media.addVideoFromPhotos", bundle: .module)
            } icon: {
                Image(systemName: "photo.on.rectangle.angled")
            }
        }
        .foregroundStyle(Color.deltiqOrangeText)
        .listRowBackground(Color.Deltiq.surface)

        Button {
            mediaError = nil
            showGifImporter = true
        } label: {
            Label {
                Text("customExercise.media.addGif", bundle: .module)
            } icon: {
                Image(systemName: "photo.badge.plus")
            }
        }
        .foregroundStyle(Color.deltiqOrangeText)
        .listRowBackground(Color.Deltiq.surface)

        Button {
            mediaError = nil
            youtubeInput = youtubeURL ?? ""
            showYouTubeAlert = true
        } label: {
            Label {
                Text("customExercise.media.addYouTube", bundle: .module)
            } icon: {
                Image(systemName: "play.rectangle.badge.plus")
            }
        }
        .foregroundStyle(Color.deltiqOrangeText)
        .listRowBackground(Color.Deltiq.surface)
    }

    @ViewBuilder
    private func mediaFileRow(filename: String) -> some View {
        HStack(spacing: 12) {
            mediaThumb(filename: filename)
                .onTapGesture { showMediaFullscreen = true }
            VStack(alignment: .leading, spacing: 4) {
                Text(filename.lowercased().hasSuffix(".gif") ? "GIF" : "Video")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.primary)
                Button(role: .destructive) {
                    // Nur die bereits GESPEICHERTE Datei (== existing?.
                    // customMediaFilename) aufschieben: `save()`s
                    // bestehender `old != mediaFilename`-Vergleich raeumt
                    // sie NACH einem erfolgreichen Save auf, damit ein
                    // nachfolgendes "Verwerfen" sie nicht schon
                    // unwiderruflich verloren hat. Eine nur GESTAGTE, nie
                    // gespeicherte Datei (neuer Upload beim Anlegen, oder
                    // ein Ersatz-Upload beim Bearbeiten) dagegen sofort
                    // loeschen - unten verliert sie ihre einzige Referenz,
                    // und weder `save()` noch `.onDisappear`/`resetFields()`
                    // kennen diesen Zwischenwert noch, um sie spaeter doch
                    // noch aufzuraeumen.
                    if let current = mediaFilename, current != existing?.customMediaFilename {
                        CustomExerciseMediaStore.delete(filename: current)
                    }
                    mediaFilename = nil
                    mediaError = nil
                } label: {
                    Text("customExercise.media.remove", bundle: .module)
                        .font(.caption)
                }
            }
            Spacer()
            Menu {
                Button { showVideoImporter = true } label: {
                    Label {
                        Text("customExercise.media.addVideo", bundle: .module)
                    } icon: { Image(systemName: "video.badge.plus") }
                }
                Button { showPhotosPicker = true } label: {
                    Label {
                        Text("customExercise.media.addVideoFromPhotos", bundle: .module)
                    } icon: { Image(systemName: "photo.on.rectangle.angled") }
                }
                Button { showGifImporter = true } label: {
                    Label {
                        Text("customExercise.media.addGif", bundle: .module)
                    } icon: { Image(systemName: "photo.badge.plus") }
                }
                Button {
                    youtubeInput = ""
                    showYouTubeAlert = true
                } label: {
                    Label {
                        Text("customExercise.media.addYouTube", bundle: .module)
                    } icon: { Image(systemName: "play.rectangle.badge.plus") }
                }
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .foregroundStyle(Color.Deltiq.textSecondary)
            }
        }
        .listRowBackground(Color.Deltiq.surface)
    }

    @ViewBuilder
    private func mediaThumb(filename: String) -> some View {
        CustomMediaThumbnailView(
            url: CustomExerciseMediaStore.url(forFilename: filename),
            isGif: filename.lowercased().hasSuffix(".gif"),
            cornerRadius: Deltiq.Radius.input
        )
        .frame(width: 60, height: 60)
    }

    @ViewBuilder
    private func youTubeRow(url: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "play.rectangle.fill")
                .font(.title2)
                .foregroundStyle(Color.deltiqOrangeText)
                .frame(width: 60, height: 60)
                .background(Color.Deltiq.fill)
                .clipShape(RoundedRectangle(cornerRadius: Deltiq.Radius.input, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text("YouTube")
                    .font(.subheadline.weight(.medium))
                Text(url)
                    .font(.caption)
                    .foregroundStyle(Color.Deltiq.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 8) {
                    Button {
                        if let u = URL(string: url) { openURL(u) }
                    } label: {
                        Text("customExercise.media.openYouTube", bundle: .module)
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .tint(Color.deltiqOrangeText)
                    Button(role: .destructive) {
                        youtubeURL = nil
                        mediaError = nil
                    } label: {
                        Text("customExercise.media.remove", bundle: .module)
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                }
            }
            Spacer()
        }
        .listRowBackground(Color.Deltiq.surface)
    }

    // MARK: - Read-only (system templates)

    @ViewBuilder
    private var readOnlyContent: some View {
        Section {
            HStack {
                Spacer()
                if existing?.isCustom == true,
                   let filename = mediaFilename,
                   CustomExerciseMediaStore.fileExists(filename: filename) {
                    Button { showMediaFullscreen = true } label: {
                        let url = CustomExerciseMediaStore.url(forFilename: filename)
                        let isGif = filename.lowercased().hasSuffix(".gif")
                        Group {
                            if isGif {
                                GifImageView(url: url, contentMode: .scaleAspectFill)
                                    .aspectRatio(1, contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: Deltiq.Radius.card, style: .continuous))
                            } else {
                                CustomMediaThumbnailView(url: url, isGif: false, cornerRadius: Deltiq.Radius.card)
                            }
                        }
                        .frame(width: 140, height: 140)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else if existing?.isCustom == true, let link = youtubeURL, let url = URL(string: link) {
                    Button { openURL(url) } label: {
                        Label {
                            Text("customExercise.media.openYouTube", bundle: .module)
                        } icon: {
                            Image(systemName: "play.rectangle.fill")
                        }
                    }
                    .buttonStyle(.bordered)
                    .tint(Color.deltiqOrangeText)
                    .padding(.vertical, 8)
                } else if existing?.isCustom != true {
                    Button { showGifSheet = true } label: {
                        ExerciseGifView(exerciseName: existing?.name ?? trimmedName, displayName: titleText)
                            .frame(width: 140, height: 140)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
        Section {
            LabeledContent {
                Text(muscle.localizedName)
            } label: {
                Text("customExercise.field.muscle", bundle: .module)
            }
            .listRowBackground(Color.Deltiq.surface)
            let secKey = ExerciseMediaProvider.normalizedKey(for: existing?.name ?? trimmedName)
            let filteredSecondary = ExerciseSecondaryMuscles.filtered(for: secKey, excluding: muscle)
            if !filteredSecondary.isEmpty {
                let muscleText = filteredSecondary
                    .map { String(localized: $0.localizedName) }
                    .joined(separator: ", ")
                if filteredSecondary.count <= 2 {
                    LabeledContent {
                        Text(muscleText)
                            .minimumScaleFactor(0.85)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .multilineTextAlignment(.trailing)
                    } label: {
                        Text("customExercise.field.secondaryMuscles", bundle: .module)
                    }
                    .listRowBackground(Color.Deltiq.surface)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("customExercise.field.secondaryMuscles", bundle: .module)
                        Text(muscleText)
                            .foregroundStyle(.secondary)
                    }
                    .listRowBackground(Color.Deltiq.surface)
                }
            }
            LabeledContent {
                Text(equipment.localizedName)
            } label: {
                Text("customExercise.field.equipment", bundle: .module)
            }
            .listRowBackground(Color.Deltiq.surface)
            LabeledContent {
                Text(isCompound ? "common.yes" : "common.no", bundle: .module)
            } label: {
                Text("customExercise.field.compound", bundle: .module)
            }
            .listRowBackground(Color.Deltiq.surface)
        } header: {
            Text("customExercise.section.metadata", bundle: .module)
        } footer: {
            if existing?.isCustom != true {
                Text("library.readOnlyFooter", bundle: .module)
            }
        }
        .listRowSeparatorTint(Color.Deltiq.divider)
        if let steps = ExerciseInstructionsProvider.steps(
            for: ExerciseMediaProvider.normalizedKey(for: existing?.name ?? trimmedName)
        ) {
            let preferred = steps.preferred()
            if !preferred.isEmpty {
                Section {
                    ForEach(Array(preferred.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(index + 1).")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Color.deltiqOrangeText)
                                .frame(minWidth: 20, alignment: .leading)
                            Text(step)
                                .font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                                .listRowBackground(Color.Deltiq.surface)
                        }
                        .listRowBackground(Color.Deltiq.surface)
                    }
                } header: {
                    Text("exercise.detail.instructions.title", bundle: .module)
                }
                .listRowSeparatorTint(Color.Deltiq.divider)
            }
        }
    }

    // MARK: - Save

    private func save() {
        guard !isSaving, !trimmedName.isEmpty else { return }
        isSaving = true

        var insertedTemplate: ExerciseTemplate?
        let originalName: String?
        let originalMuscle: MuscleGroup?
        let originalEquipment: Equipment?
        let originalIsCompound: Bool?
        let originalMediaFilename: String?
        let originalYouTubeURL: String?
        let originalSystemicFatigueFactor: Double?
        let originalLocalMuscleDamageFactor: Double?
        let originalCnsDemandFactor: Double?
        let originalAxialLoadFactor: Double?
        let originalTechnicalComplexityFactor: Double?
        let originalRecoveryClass: ExerciseRecoveryClass?
        // Name der ALTEN Mediendatei, falls sie ersetzt/entfernt
        // wird - die eigentliche Datei wird erst NACH bestaetigtem Save
        // geloescht (siehe unten), sonst waere sie bei einem fehlgeschlagenen
        // Save bereits weg, obwohl `existing.customMediaFilename` korrekt auf
        // den alten Dateinamen zurueckgerollt wird.
        var mediaFilenameToDeleteAfterSave: String?

        if let existing {
            originalName = existing.name
            originalMuscle = existing.primaryMuscle
            originalEquipment = existing.equipment
            originalIsCompound = existing.isSystemCompound
            originalMediaFilename = existing.customMediaFilename
            originalYouTubeURL = existing.customYouTubeURL
            originalSystemicFatigueFactor = existing.systemicFatigueFactor
            originalLocalMuscleDamageFactor = existing.localMuscleDamageFactor
            originalCnsDemandFactor = existing.cnsDemandFactor
            originalAxialLoadFactor = existing.axialLoadFactor
            originalTechnicalComplexityFactor = existing.technicalComplexityFactor
            originalRecoveryClass = existing.recoveryClass
            if let old = existing.customMediaFilename, old != mediaFilename {
                mediaFilenameToDeleteAfterSave = old
            }
            existing.name = trimmedName
            existing.primaryMuscle = muscle
            existing.equipment = equipment
            existing.isSystemCompound = isCompound
            existing.customMediaFilename = mediaFilename
            existing.customYouTubeURL = youtubeURL
            let editLoadFactors = ExerciseTemplate.customLoadFactors(isCompound: isCompound)
            existing.systemicFatigueFactor = editLoadFactors.systemicFatigueFactor
            existing.localMuscleDamageFactor = editLoadFactors.localMuscleDamageFactor
            existing.cnsDemandFactor = editLoadFactors.cnsDemandFactor
            existing.axialLoadFactor = editLoadFactors.axialLoadFactor
            existing.technicalComplexityFactor = editLoadFactors.technicalComplexityFactor
            existing.recoveryClass = editLoadFactors.recoveryClass
        } else {
            originalName = nil; originalMuscle = nil; originalEquipment = nil
            originalIsCompound = nil; originalMediaFilename = nil; originalYouTubeURL = nil
            originalSystemicFatigueFactor = nil; originalLocalMuscleDamageFactor = nil
            originalCnsDemandFactor = nil; originalAxialLoadFactor = nil
            originalTechnicalComplexityFactor = nil; originalRecoveryClass = nil
            let loadFactors = ExerciseTemplate.customLoadFactors(isCompound: isCompound)
            let template = ExerciseTemplate(
                name: trimmedName,
                equipment: equipment,
                primaryMuscle: muscle,
                isCustom: true,
                isSystemCompound: isCompound,
                systemicFatigueFactor: loadFactors.systemicFatigueFactor,
                localMuscleDamageFactor: loadFactors.localMuscleDamageFactor,
                cnsDemandFactor: loadFactors.cnsDemandFactor,
                axialLoadFactor: loadFactors.axialLoadFactor,
                technicalComplexityFactor: loadFactors.technicalComplexityFactor,
                recoveryClass: loadFactors.recoveryClass,
                isSystemProvided: false
            )
            template.customMediaFilename = mediaFilename
            template.customYouTubeURL = youtubeURL
            modelContext.insert(template)
            insertedTemplate = template
        }

        do {
            try modelContext.save()
        } catch {
            if let insertedTemplate { modelContext.delete(insertedTemplate) }
            if let existing, let originalName, let originalMuscle, let originalEquipment, let originalIsCompound {
                existing.name = originalName
                existing.primaryMuscle = originalMuscle
                existing.equipment = originalEquipment
                existing.isSystemCompound = originalIsCompound
                existing.customMediaFilename = originalMediaFilename
                existing.customYouTubeURL = originalYouTubeURL
                if let originalSystemicFatigueFactor, let originalLocalMuscleDamageFactor,
                   let originalCnsDemandFactor, let originalAxialLoadFactor,
                   let originalTechnicalComplexityFactor, let originalRecoveryClass {
                    existing.systemicFatigueFactor = originalSystemicFatigueFactor
                    existing.localMuscleDamageFactor = originalLocalMuscleDamageFactor
                    existing.cnsDemandFactor = originalCnsDemandFactor
                    existing.axialLoadFactor = originalAxialLoadFactor
                    existing.technicalComplexityFactor = originalTechnicalComplexityFactor
                    existing.recoveryClass = originalRecoveryClass
                }
            }
            saveErrorMessage = String(localized: "day.editor.save.failed", bundle: .module)
            isSaving = false
            return
        }
        if let mediaFilenameToDeleteAfterSave {
            CustomExerciseMediaStore.delete(filename: mediaFilenameToDeleteAfterSave)
        }
        if isCreate {
            isSaved = true
            dismiss()
        } else {
            isEditing = false
            isSaving = false
        }
    }

    private func resetFields() {
        // Eine neu gestagte, aber nie gespeicherte Mediendatei vor dem
        // Zuruecksetzen loeschen — sonst verliert `mediaFilename` ihren
        // einzigen Verweis (es zeigt gleich wieder auf die alte/keine Datei)
        // und `.onDisappear`s Aufraeumen kann den Unterschied danach nicht
        // mehr erkennen: die gestagte Datei bleibt fuer immer als Orphan auf
        // der Platte liegen.
        let savedFile = existing?.customMediaFilename
        if let staged = mediaFilename, staged != savedFile {
            CustomExerciseMediaStore.delete(filename: staged)
        }
        name = existing?.name ?? ""
        muscle = existing?.primaryMuscle ?? .chest
        equipment = existing?.equipment ?? .bodyweight
        isCompound = existing?.isSystemCompound ?? false
        mediaFilename = savedFile
        youtubeURL = existing?.customYouTubeURL
    }

    // MARK: - Helpers

    @MainActor
    private func handlePhotosPickerItem(_ item: PhotosPickerItem) async {
        mediaError = nil
        do {
            guard let video = try await item.loadTransferable(type: PickedVideo.self) else {
                mediaError = String(localized: "customExercise.media.importError", bundle: .module)
                return
            }
            defer { try? FileManager.default.removeItem(at: video.url) }
            let newFilename = try CustomExerciseMediaStore.importFile(at: video.url)
            if let old = mediaFilename, old != existing?.customMediaFilename {
                CustomExerciseMediaStore.delete(filename: old)
            }
            mediaFilename = newFilename
            youtubeURL = nil
        } catch let err as CustomMediaError {
            mediaError = err.errorDescription
        } catch {
            mediaError = String(localized: "customExercise.media.importError", bundle: .module)
        }
    }

    private func handleImport(result: Result<URL, Error>) {
        switch result {
        case .failure:
            mediaError = String(localized: "customExercise.media.importError", bundle: .module)
        case .success(let url):
            do {
                let newFilename = try CustomExerciseMediaStore.import(from: url)
                // Delete previous staged file if replaced before saving
                if let old = mediaFilename, old != existing?.customMediaFilename {
                    CustomExerciseMediaStore.delete(filename: old)
                }
                mediaFilename = newFilename
                youtubeURL = nil
                mediaError = nil
            } catch let err as CustomMediaError {
                mediaError = err.errorDescription
            } catch {
                mediaError = String(localized: "customExercise.media.importError", bundle: .module)
            }
        }
    }

    private func commitYouTubeURL() {
        let trimmed = youtubeInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard CustomExerciseMediaRules.isSupportedYouTubeURL(trimmed) else {
            mediaError = String(localized: "customExercise.media.youTubeInvalid", bundle: .module)
            return
        }
        // Delete local media file if switching to YouTube
        if let old = mediaFilename, old != existing?.customMediaFilename {
            CustomExerciseMediaStore.delete(filename: old)
        }
        youtubeURL = trimmed
        mediaFilename = nil
        mediaError = nil
    }
}

// MARK: - Video aus der Fotoauswahl

/// Nimmt das Video als Datei an statt als `Data`: so greift die Groessengrenze, ohne vorher
/// mehrere Gigabyte in den Speicher zu laden. `received.file` lebt nur waehrend des Imports,
/// deshalb die Kopie im temporaeren Ordner (auf APFS ein Klon).
private struct PickedVideo: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString + "." + received.file.pathExtension)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedVideo(url: copy)
        }
    }
}

// MARK: - Custom media fullscreen sheet

@available(iOS 17.0, macOS 14.0, *)
private struct CustomMediaFullscreenSheet: View {
    let filename: String
    let title: String
    @Environment(\.dismiss) private var dismiss

    private var mediaURL: URL { CustomExerciseMediaStore.url(forFilename: filename) }
    private var isGif: Bool { filename.lowercased().hasSuffix(".gif") }

    var body: some View {
        NavigationStack {
            VStack {
                Spacer(minLength: 0)
                mediaContent
                    .clipShape(RoundedRectangle(cornerRadius: Deltiq.Radius.card, style: .continuous))
                Spacer(minLength: 0)
            }
            .padding(24)
            .background(Color.Deltiq.surface.ignoresSafeArea())
            .navigationTitle(Text(title))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Text("common.close", bundle: .module)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var mediaContent: some View {
        if isGif {
            #if canImport(UIKit)
            GifImageView(url: mediaURL, contentMode: .scaleAspectFit)
                .frame(width: 280, height: 280)
                .background(Color.white)
            #else
            Image(systemName: "photo.fill")
                .frame(width: 280, height: 280)
            #endif
        } else {
            #if canImport(AVKit)
            VideoPlayer(player: AVPlayer(url: mediaURL))
                .frame(height: 300)
            #else
            Image(systemName: "video.fill")
                .frame(height: 300)
            #endif
        }
    }
}
#endif
