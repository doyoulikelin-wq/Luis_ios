import Foundation

struct BirthInput: Codable, Equatable, Sendable {
    /// The UTC+08 representation of the resolved instant is used by the solar-term and luck engine.
    let birth: String
    let gender: String
    /// Guigui resolves the year/month by solar terms and day/hour in the birthplace's civil clock.
    let pillars: [String]
    let observationZone: String
}

struct DayunPeriod: Codable, Equatable, Identifiable, Sendable {
    let step: Int
    let pillar: String
    let startMs: Double
    let endMs: Double

    var id: Int { step }
}

struct OrbitFrame: Decodable, Sendable {
    let natal: [Double]?
    let flow: [Double]
    let birthPillars: [String]
    let hiddenStems: [[String]]
    let flowPillars: [String]
    let dayun: String
    let dayunPeriods: [DayunPeriod]
    let epochMs: Double
    let birthMs: Double
    let nowMs: Double
    let seedPointsRemaining: Int
    let profileLabel: String
    let mode: String

    var date: Date { Date(timeIntervalSince1970: epochMs / 1_000) }
}

enum OrbitEngineError: LocalizedError, Sendable {
    case unavailable(String)
    case invalidResponse
    case cancelled

    var errorDescription: String? {
        switch self {
        case .unavailable(let message): return message
        case .invalidResponse: return "轨迹计算返回无效数据，请重新生成。"
        case .cancelled: return "本次计算已取消。"
        }
    }
}

struct FlowLayerLink: Decodable, Sendable {
    let channel: String
    let targetSlot: Int
    let source: String
    let target: String
    let relation: String
    let element: String
    let layerFraction: Double
    let natalFraction: Double
    let strength: Double
}

struct FlowLayerSnapshot: Sendable {
    let samples: [Double]
    let elements: [String]
    let links: [FlowLayerLink]
}
