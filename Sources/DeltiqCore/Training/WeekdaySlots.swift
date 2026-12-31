/// Ein Plan hat hoechstens einen Tag je Wochentag (1 = Sonntag ... 7 = Samstag).
public enum WeekdaySlots {
    /// Europaeische Reihenfolge, Montag zuerst.
    public static let mondayFirst = [2, 3, 4, 5, 6, 7, 1]

    public static func firstFree(taken: Set<Int>) -> Int? {
        mondayFirst.first { !taken.contains($0) }
    }

    /// Neu angelegte Tage, die auf einem belegten Wochentag liegen, mit ihrem neuen Wochentag. Frei heisst: weder von
    /// einem bleibenden noch von einem anderen neuen Tag gebraucht. Ist die Woche voll, bleibt der Tag, wo er ist.
    public static func relocated<ID: Hashable>(added: [(id: ID, weekday: Int)], keeping: Set<Int>) -> [ID: Int] {
        var occupied = keeping
        var colliding: [ID] = []
        for day in added where !occupied.insert(day.weekday).inserted {
            colliding.append(day.id)
        }
        var moves: [ID: Int] = [:]
        for id in colliding {
            guard let free = firstFree(taken: occupied) else { break }
            occupied.insert(free)
            moves[id] = free
        }
        return moves
    }
}
