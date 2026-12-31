import XCTest
@testable import DeltiqCore

/// Review OB-18: ein abgebrochenes Onboarding geht mit seinen Antworten weiter.
final class OnboardingDraftTests: XCTestCase {

    private func makeDefaults() throws -> UserDefaults {
        let suite = "OnboardingDraftTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    private var filled: OnboardingDraft {
        OnboardingDraft(
            step: 4, profileSex: .female, birthDate: Date(timeIntervalSince1970: 631_152_000), heightCm: 172,
            firstName: "Alex", currentWeightKg: 68.5, goalWeightKg: nil, environment: .gym,
            trainingGoal: .endurance, coachingTone: .analytical, trainingFocus: .balanced, weeklyGoal: 4,
            enduranceModality: EnduranceModality.allCases.first, trainingHistoryAnswer: TrainingHistoryAnswer.allCases.first,
            pauseLength: .sixToTwelveWeeks, priorExperienceDuration: .underOneYear,
            baselineAssessment: nil, equipmentProfile: UserEquipmentProfile(), equipmentConfirmed: true,
            planSkipped: true
        )
    }

    func testASavedDraftComesBackUnchanged() throws {
        let defaults = try makeDefaults()
        XCTAssertNil(OnboardingDraft.load(from: defaults))

        filled.save(to: defaults)

        XCTAssertEqual(OnboardingDraft.load(from: defaults), filled)
    }

    func testClearingRemovesTheDraft() throws {
        let defaults = try makeDefaults()
        filled.save(to: defaults)

        OnboardingDraft.clear(in: defaults)

        XCTAssertNil(OnboardingDraft.load(from: defaults))
    }

    /// Ein Stand aus einer anderen App-Version darf das Onboarding nicht stoeren.
    func testAnUnreadableDraftIsIgnored() throws {
        let defaults = try makeDefaults()
        defaults.set(Data("{\"step\":1}".utf8), forKey: OnboardingDraft.defaultsKey)

        XCTAssertNil(OnboardingDraft.load(from: defaults))
    }
}
