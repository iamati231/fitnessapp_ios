/// Farbe und Form fuer Linien ohne feste Zuordnung. Beide laufen getrennt im
/// Kreis: Bei 3 Farben und 5 Formen wiederholt sich ein Paar erst nach 15 Linien.
public enum ChartLineStyleIndex {
    public static func pair(forLine line: Int, colors: Int, symbols: Int) -> (color: Int, symbol: Int) {
        (line % colors, line % symbols)
    }
}
