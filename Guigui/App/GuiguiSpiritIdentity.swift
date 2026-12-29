struct GuiguiSpiritIdentity {
    private static let stems = Array("甲乙丙丁戊己庚辛壬癸")
    fileprivate static let names = ["蓁蓁", "依依", "夭夭", "烛红", "安如", "知春", "如霜", "小星", "潮生", "癸癸"]

    // One visitor per signed-in session, including after the user clears their birthday.
    private let visitor = Int.random(in: names.indices)
    var natalDay: String?

    fileprivate static func dayIndex(_ pillar: String?) -> Int? {
        guard let stem = pillar?.first else { return nil }
        return stems.firstIndex(of: stem)
    }

    var index: Int { Self.dayIndex(natalDay) ?? visitor }
    var name: String { Self.names[index] }
}

// A pair is a snapshot of two charts, including when neither belongs to the viewer.
struct PairSpirit: Equatable {
    let index: Int

    init?(_ person: GuiguiPairPerson) {
        guard person.pillars.indices.contains(2),
              let day = GuiguiSpiritIdentity.dayIndex(person.pillars[2]) else { return nil }
        index = day
    }

    var name: String { GuiguiSpiritIdentity.names[index] }
    var assetName: String { "PairSpirit\(index)" }

    func mirrored(at seat: PairSeat) -> Bool {
        // 知春 alone faces left in the original artwork.
        (index == 5) != (seat == .lower)
    }
}

extension GuiguiStore {
    var spiritIndex: Int { birth.spirit.index }
    var spiritName: String { birth.spirit.name }
    var needsSpiritBirth: Bool {
        guard session != nil, profileLoaded, profileLoadIssue == nil else { return false }
        // The date was mandatory before date_known was introduced.
        return profile == nil || profile?.date_known == false
    }
}
