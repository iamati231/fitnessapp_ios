#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import DeltiqCore
import DeltiqData
import DeltiqActivities

@available(iOS 17.0, macOS 14.0, *)
public struct BackupListView: View {

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    /// Gegenstueck zu SettingsView.resetApp()'s Pausen-Timer-Fix —
    /// dieselbe Instanz, die RootView injiziert (`.environment(restTimerActivity)`),
    /// BackupListView sitzt im selben MainTabView-Teilbaum.
    @Environment(RestTimerActivityController.self) private var restTimerActivity
    @Environment(AppNavigation.self) private var navigation

    @State private var generations: [BackupService.Generation] = []
    @State private var pendingRestore: BackupService.Generation?
    @State private var pendingDelete: BackupService.Generation?
    @State private var operation: Operation = .idle
    @State private var resultMessage: String?
    @State private var errorMessage: String?
    /// Getrennt von `generations.isEmpty`
    /// — ein echter Ladefehler (Berechtigung, Datentraeger) darf nicht wie
    /// "noch nie gesichert" aussehen.
    @State private var listLoadError: String?
    /// Meldung des letzten fehlgeschlagenen automatischen Laufs.
    @State private var automaticBackupError: String?
    /// Abgelehnte Zeilen der letzten Wiederherstellung und ihr Protokoll.
    @State private var rejectedRows = 0
    @State private var errorLogURL: URL?

    enum Operation: Equatable {
        case idle
        case creating
        case restoring
        case deleting
    }

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            DeltiqHeader(
                eyebrow: String(localized: "tab.more", bundle: .module).uppercased(with: .current),
                title: String(localized: "backups.title", bundle: .module),
                onBack: operation == .idle ? { dismiss() } : nil
            )

            VStack(alignment: .leading, spacing: 18) {
                // Notzustand zuerst — wenn die App auf dem Ersatz-Store
                // laeuft, sind alle anderen Angaben auf diesem Screen mit Vorsicht
                // zu lesen und es werden bewusst keine Backups mehr geschrieben.
                unhealthyStoreCard
                introCard
                if let automaticBackupError {
                    automaticErrorCard(automaticBackupError)
                }
                if let listLoadError {
                    loadErrorCard(listLoadError)
                } else if generations.isEmpty {
                    emptyCard
                } else {
                    generationsCard
                }
                actionCard
            }
            .deltiqScreen()
        }
        .background(Color.Deltiq.background.ignoresSafeArea())
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationBarBackButtonHidden(true)
        // .navigationBarBackButtonHidden(true) nimmt auf iOS die
        // Swipe-Back-Geste als Nebenwirkung mit runter - siehe
        // deltiqSwipeBackEnabled()-Dokumentation in Theme.swift.
        .deltiqSwipeBackEnabled(operation == .idle)
        .task { reload() }
        .confirmationDialog(
            Text("backups.restore.confirm.title", bundle: .module),
            isPresented: Binding(
                get: { pendingRestore != nil },
                set: { if !$0 { pendingRestore = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(role: .destructive) {
                if let target = pendingRestore { restore(target) }
                pendingRestore = nil
            } label: {
                Text("backups.restore.action", bundle: .module)
            }
            Button(role: .cancel) { pendingRestore = nil } label: {
                Text("common.cancel", bundle: .module)
            }
        } message: {
            if let pendingRestore {
                Text(String(
                    format: String(localized: "backups.restore.confirm.message", bundle: .module),
                    Self.dateText(pendingRestore.createdAt)
                ))
            }
        }
        .confirmationDialog(
            Text("backups.delete.confirm.title", bundle: .module),
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(role: .destructive) {
                if let target = pendingDelete { delete(target) }
                pendingDelete = nil
            } label: {
                Text("backups.delete.action", bundle: .module)
            }
            Button(role: .cancel) { pendingDelete = nil } label: {
                Text("common.cancel", bundle: .module)
            }
        } message: {
            if let pendingDelete {
                Text(String(
                    format: String(localized: "backups.delete.confirm.message", bundle: .module),
                    Self.dateText(pendingDelete.createdAt)
                ))
            }
        }
    }

    // MARK: Sections

    /// Sichtbarer Hinweis auf den Ersatz-Datenspeicher. Ohne den
    /// wuerde der User nur bemerken, dass keine neuen Generationen mehr
    /// dazukommen — und das erst, wenn er sie braucht.
    @ViewBuilder
    private var unhealthyStoreCard: some View {
        if case .fellBackAfterGroupStoreFailure = SharedStore.health {
            DeltiqSection {
                VStack(alignment: .leading, spacing: 6) {
                    Label {
                        Text("backups.unhealthy.title", bundle: .module)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                    }
                    .font(.headline)
                    .foregroundStyle(Color.Deltiq.error)
                    Text("backups.unhealthy.description", bundle: .module)
                        .font(.caption)
                        .foregroundStyle(Color.Deltiq.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
        }
    }

    private var introCard: some View {
        DeltiqSection {
            Text("backups.intro", bundle: .module)
                .font(.footnote)
                .foregroundStyle(Color.Deltiq.textSecondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
        }
    }

    /// Ein fehlgeschlagener Lauf im Hintergrund bliebe sonst unsichtbar.
    private func automaticErrorCard(_ message: String) -> some View {
        DeltiqSection {
            VStack(alignment: .leading, spacing: 6) {
                Label {
                    Text("backups.automaticError.title", bundle: .module)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .font(.headline)
                .foregroundStyle(Color.Deltiq.error)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(Color.Deltiq.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    private var emptyCard: some View {
        DashboardEmptyState(
            icon: "clock.arrow.circlepath",
            title: "backups.empty.title",
            description: "backups.empty.description"
        )
        .deltiqCardStyle()
    }

    /// Ein echter Lesefehler (Zugriff
    /// entzogen, Datentraeger-Problem) sieht jetzt sichtbar anders aus als
    /// "noch nie gesichert" (`emptyCard`) — sonst verschwinden bestehende
    /// Backups scheinbar spurlos, obwohl sie noch da sind.
    private func loadErrorCard(_ message: String) -> some View {
        DeltiqSection {
            VStack(alignment: .leading, spacing: 6) {
                Label {
                    Text("backups.loadError.title", bundle: .module)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .font(.headline)
                .foregroundStyle(Color.Deltiq.error)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(Color.Deltiq.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    reload()
                } label: {
                    Text("backups.loadError.retry", bundle: .module)
                }
                .font(.caption.weight(.semibold))
                .tint(Color.deltiqOrangeText)
                .padding(.top, 2)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    private var generationsCard: some View {
        DeltiqSection {
            ForEach(generations) { generation in
                row(for: generation, showsDivider: generation.id != generations.last?.id)
            }
        }
    }

    /// Wiederherstellen ist destruktiv und darf nicht versehentlich per Tap
    /// auf die Zeile passieren — deshalb ein explizites Menu statt eines
    /// tappable Rows. Ersetzt die List-exklusiven `.swipeActions`/
    /// `.contextMenu`, die ausserhalb einer List nicht mehr greifen.
    private func row(for generation: BackupService.Generation, showsDivider: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Self.dateText(generation.createdAt))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.primary)
                    HStack(spacing: 6) {
                        Text(Self.reasonText(generation.reason))
                        Text("·")
                        Text(Self.sizeText(generation.byteCount))
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(Color.Deltiq.textSecondary)
                }
                Spacer()
                Menu {
                    Button {
                        pendingRestore = generation
                    } label: {
                        Label {
                            Text("backups.restore.action", bundle: .module)
                        } icon: {
                            Image(systemName: "clock.arrow.circlepath")
                        }
                    }
                    Button(role: .destructive) {
                        pendingDelete = generation
                    } label: {
                        Label {
                            Text("backups.delete.action", bundle: .module)
                        } icon: {
                            Image(systemName: "trash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.Deltiq.textSecondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                // Waehrend eines Laufs kein zweiter (Wiederherstellen oder Loeschen).
                .disabled(operation != .idle)
                // BL-05: Label MIT Datum, sonst liest VoiceOver nur "Mehr",
                // ohne zu sagen, fuer welche Sicherung.
                .accessibilityLabel(Text(String(
                    format: String(localized: "backups.actions.menu", bundle: .module),
                    Self.dateText(generation.createdAt)
                )))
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

    @ViewBuilder
    private var actionCard: some View {
        DeltiqSection {
            Button {
                createNow()
            } label: {
                HStack {
                    Label {
                        Text("backups.createNow", bundle: .module)
                    } icon: {
                        Image(systemName: "arrow.clockwise")
                    }
                    Spacer()
                    if operation != .idle { ProgressView() }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .disabled(operation != .idle)

            if let runningLabelKey = operationRunningLabelKey {
                Rectangle().fill(Color.Deltiq.divider).frame(height: 1)
                Text(String(localized: runningLabelKey, bundle: .module))
                    .font(.caption)
                    .foregroundStyle(Color.Deltiq.textSecondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
            }
            if let resultMessage {
                Rectangle().fill(Color.Deltiq.divider).frame(height: 1)
                Text(resultMessage)
                    .font(.caption)
                    .foregroundStyle(Color.Deltiq.success)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
            }
            if rejectedRows > 0 {
                Rectangle().fill(Color.Deltiq.divider).frame(height: 1)
                HStack {
                    Text("settings.dataImport.result.errors", bundle: .module)
                    Spacer()
                    Text(String(rejectedRows)).monospacedDigit()
                }
                .font(.caption)
                .foregroundStyle(Color.Deltiq.error)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                if let errorLogURL {
                    ShareLink(item: errorLogURL) {
                        Label {
                            Text("settings.dataImport.action.shareErrors", bundle: .module)
                        } icon: {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .tint(Color.deltiqOrangeText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
            }
            if let errorMessage {
                Rectangle().fill(Color.Deltiq.divider).frame(height: 1)
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(Color.Deltiq.error)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
            }

            hintRow(String(localized: "backups.footer", bundle: .module))
        }
    }

    private var operationRunningLabelKey: String.LocalizationValue? {
        switch operation {
        case .idle:      nil
        case .creating:  "backups.creating.running"
        case .restoring: "backups.restore.running"
        case .deleting:  "backups.deleting.running"
        }
    }

    // MARK: Aktionen

    private func reload() {
        automaticBackupError = UserDefaults.standard.string(forKey: BackupService.lastAutoBackupErrorKey)
        do {
            generations = try BackupService.listGenerations()
            listLoadError = nil
        } catch {
            listLoadError = error.localizedDescription
        }
    }

    private func createNow() {
        operation = .creating
        resultMessage = nil
        errorMessage = nil
        let ctx = modelContext
        Task {
            do {
                // Echtes `Task` statt
                // komplett synchronem Aufruf — `createBackupAsync` haelt den
                // Main-Thread waehrend ZIP-Kompression + Schreiben responsiv.
                _ = try await BackupService.createBackupAsync(context: ctx, reason: .manual)
                await MainActor.run {
                    self.reload()
                    self.operation = .idle
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                    self.operation = .idle
                }
            }
        }
    }

    private func delete(_ generation: BackupService.Generation) {
        // Einzelne Datei loeschen ist nahezu instantan — bleibt synchron,
        // zeigt aber jetzt den Fehler statt ihn mit `try?` zu verschlucken
        // (Befund BL-05).
        operation = .deleting
        resultMessage = nil
        errorMessage = nil
        do {
            try BackupService.delete(generation)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
        operation = .idle
    }

    /// Wiederherstellen = Replace-Import des gewaehlten ZIPs.
    ///
    /// Reihenfolge ist bewusst: ZUERST die Ziel-Generation lesen, DANN der
    /// Restore-Point des jetzigen Stands, DANN der Import. Faellt der Import
    /// um, ist der Ausgangszustand gesichert; waehlt der User versehentlich
    /// einen zu alten Stand, kann er ueber die `preImport`-Generation zurueck.
    /// Der Importer selbst validiert vor dem Wipe, ein kaputtes ZIP
    /// kann also nichts loeschen.
    ///
    /// Das Lesen MUSS vor dem Anlegen der `preImport`-Sicherung
    /// passieren, nicht danach — `createBackupAsync` rotiert intern auf
    /// `maxGenerations` (siehe `BackupService.store`). Bei Rotation am Limit
    /// UND Restore der aeltesten der `maxGenerations` Generationen (ein ganz
    /// gewoehnlicher Anwendungsfall: genau dafuer gibt es mehrere
    /// Generationen) wuerde die frisch angelegte `preImport`-Sicherung die
    /// Ziel-Generation selbst aus der Rotation draengen, BEVOR sie gelesen
    /// wird — 100% reproduzierbar, kein Timing-Zufall.
    private func restore(_ generation: BackupService.Generation) {
        operation = .restoring
        resultMessage = nil
        errorMessage = nil
        rejectedRows = 0
        errorLogURL = nil
        let ctx = modelContext
        Task { @MainActor in
            do {
                // Reines Datei-I/O auf einer bereits abgeschlossenen ZIP —
                // sicher per `Task.detached`, haelt den Main-Thread waehrend
                // des Lesens einer potenziell grossen Generation responsiv.
                let data = try await Task.detached { try Data(contentsOf: generation.url) }.value
                try await BackupService.createBackupAsync(context: ctx, reason: .preImport)
                // Bis das Ergebnis steht, duerfen die anderen Tabs nichts anfassen (auch beim Abbruch freigeben).
                await navigation.beginDataReplacement()
                defer { navigation.endDataReplacement() }
                let result = try await DataImportService.performImport(
                    zipData: data,
                    context: ctx,
                    strategy: .replace
                )
                // Nachgetragene Laeufe aus einer Sicherung vor dem Dauer-Fix
                // (1-2 Min statt der eingetragenen Laufzeit) nachziehen.
                SessionDurationRepair.repairAfterImport(in: ctx)
                await MainActor.run {
                    // Das Ersetzen hat alle Trainings geloescht: Ein noch
                    // laufender Zeitformat-Lauf (stilles Hintergrund-Audio +
                    // Live Activity) hat keine Session mehr.
                    TimedWorkoutBackground.shared.endAll()
                    self.restTimerActivity.endRestTimer(reason: .skipped)
                    Task { await ReminderScheduler.cancelRestTimerEnd() }
                    HomeWidgets.reload()
                    self.resultMessage = String(
                        format: String(localized: "backups.restore.done", bundle: .module),
                        result.totalImported, result.totalSkipped
                    )
                    // Sonst liest der Nutzer "wiederhergestellt" und merkt den Verlust erst spaeter.
                    self.rejectedRows = result.errorRows
                    self.errorLogURL = Self.writeErrorLog(result.errorsCSV)
                    self.operation = .idle
                }
                // Die wiederhergestellten Erinnerungs-Schalter (settings.csv) sind
                // jetzt in UserDefaults, die geplanten Benachrichtigungen im System
                // aber noch die alten - gleich abgleichen statt erst beim naechsten
                // Kaltstart.
                await ReminderPreferencesApplier.applyStoredSchedules()
                await MainActor.run { self.reload() }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedImportMessage
                    self.operation = .idle
                    // Ohne reload() zeigt die Liste bei einem
                    // Fehlschlag weiter eine evtl. bereits rotierte/entfernte
                    // Generation an - ein zweiter Versuch wuerde denselben
                    // Mechanismus nochmal durchlaufen.
                    self.reload()
                }
            }
        }
    }

    private static func writeErrorLog(_ csv: Data?) -> URL? {
        guard let csv else { return nil }
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("import-errors.csv")
        do {
            try csv.write(to: url)
            return url
        } catch {
            return nil
        }
    }

    // MARK: Formatierung

    private static func dateText(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    private static func reasonText(_ reason: BackupService.Reason) -> String {
        switch reason {
        case .automatic: String(localized: "backups.reason.automatic", bundle: .module)
        case .manual:    String(localized: "backups.reason.manual", bundle: .module)
        case .preImport: String(localized: "backups.reason.preImport", bundle: .module)
        case .preReset:  String(localized: "backups.reason.preReset", bundle: .module)
        }
    }

    private static func sizeText(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

#if DEBUG
@available(iOS 17.0, macOS 14.0, *)
#Preview {
    NavigationStack {
        BackupListView()
    }
    .modelContainer(PreviewSeed.dashboardContainer)
}
#endif
#endif
