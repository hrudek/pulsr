import Foundation

/// Standard 5-zone cycling heart rate classification based on percentage of maximum heart rate.
public struct HeartRateZone: Sendable, Equatable {
    public let number: Int
    public let code: String
    public let name: String
    public let percentOfMax: Int

    public init(number: Int, code: String, name: String, percentOfMax: Int) {
        self.number = number
        self.code = code
        self.name = name
        self.percentOfMax = percentOfMax
    }

    public static func evaluate(bpm: Int, maxHeartRate: Int) -> HeartRateZone {
        let safeMax = max(120, min(230, maxHeartRate))
        let pct = max(0, Int((Double(bpm) / Double(safeMax) * 100.0).rounded()))

        switch pct {
        case ..<60:
            return HeartRateZone(number: 1, code: "Z1", name: "Regeneration", percentOfMax: pct)
        case 60..<70:
            return HeartRateZone(number: 2, code: "Z2", name: "Grundlage", percentOfMax: pct)
        case 70..<80:
            return HeartRateZone(number: 3, code: "Z3", name: "Tempo", percentOfMax: pct)
        case 80..<90:
            return HeartRateZone(number: 4, code: "Z4", name: "Schwelle", percentOfMax: pct)
        default:
            return HeartRateZone(number: 5, code: "Z5", name: "Spitzenbereich", percentOfMax: pct)
        }
    }
}
