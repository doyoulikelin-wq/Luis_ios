struct GuiguiSpiritIdentity {
    private static let stems = Array("甲乙丙丁戊己庚辛壬癸")
    private static let names = ["蓁蓁", "依依", "夭夭", "烛红", "安如", "知春", "如霜", "小星", "潮生", "癸癸"]

    // One visitor per signed-in session, including after the user clears their birthday.
    private let visitor = Int.random(in: names.indices)
    var natalDay: String?

    var index: Int {
        guard let stem = natalDay?.first else { return visitor }
        return Self.stems.firstIndex(of: stem) ?? visitor
    }

    var name: String { Self.names[index] }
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
