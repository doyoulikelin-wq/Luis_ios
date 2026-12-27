import Foundation

struct GuiguiPairMatch: Equatable {
    let first: GuiguiPairPerson
    let second: GuiguiPairPerson
}

/// Only the IDs selected in this conversation live beyond the sheet. Never cache a score or a profile.
struct GuiguiPairConversation {
    enum Party: Equatable {
        case selected(String)
        case named(String)
        case choose
    }

    let question: String
    var first: Party = .choose
    var second: Party = .choose
    var notice: String?
    var presented = true

    func match(in people: [GuiguiPairPerson]) -> GuiguiPairMatch? {
        guard notice == nil, case let .selected(a) = first, case let .selected(b) = second, a != b,
              let left = people.first(where: { $0.id == a }), left.isComplete,
              let right = people.first(where: { $0.id == b }), right.isComplete else { return nil }
        return GuiguiPairMatch(first: left, second: right)
    }

    mutating func choose(_ id: String, forFirst: Bool) {
        if forFirst { first = .selected(id) } else { second = .selected(id) }
    }

    var totalOnly: Bool { GuiguiPairQuestion.isTotalOnly(question) }

    /// A typed pair is local. Chart text, general questions and other conversations
    /// keep their original route, including after a local result has been closed.
    static func resolve(_ question: String, people: [(id: String, name: String)],
                        previous: Self? = nil) -> Self? {
        let text = question.filter { !$0.isWhitespace }
        guard !text.isEmpty,
              !text.contains(#/(?:[甲乙丙丁戊己庚辛壬癸][子丑寅卯辰巳午未申酉戌亥].*?){3}/#),
              !text.contains(#/翻译|改写|润色|造句|转述|这句话|合盘(?:先看什么|有哪些局限|要哪些资料|需要时辰|怎么看差异)/#)
        else { return nil }

        let query = String(text.split(separator: #/换成|换作|换为|改成|改问|改为|换回|换一下/#, omittingEmptySubsequences: false).last ?? "")
        // “替我看看甲和乙” names two others, while “替我和乙” includes the speaker.
        let clean = query.replacing(#/^(?:请你?|[给帮替]我(?![和跟与、们俩]|自己|本人)|帮忙|麻烦你?|我想|想要|能不能|可不可以|可以|看看?|算算?|问问?|聊聊|那|再|关于|这次|[，,：:])+/#, with: "")
            .replacing(#/^[给帮替](?=我)/#, with: "")
        let explicit = clean.contains(#/合(?:个|一下)?盘|合婚|缘分|合不合|配不配|般配|有缘|合适吗/#)
        let reselect = clean.wholeMatch(of: #/换(?:个?人|一位|一个)(?:吧|呢)?[？?。]?/#) != nil
        let changing = query != text || reselect
        let score = clean.contains(#/评分|分数|合盘分|打分|(?:多少|几)分(?!钟|钱|米)|得分|谁对谁|方向分|双向|两个方向|哪一?方影响|分解/#)
        let privateData = text.contains(#/档案|资料|生辰|出生|八字|命盘|四柱|的盘|信息/#)
        let mentionsPerson = people.contains { $0.id != "self" && clean.contains($0.name) }
        let followsPair = clean.contains(#/^(?:[他她我][们俩]|两人|双方|这对|这两(?:位|个?人)|这个(?:分|总分|数|结果)|几分|多少分|总分|分数|得分|怎么来的|怎么算|谁对谁|方向分|双向|两个方向|哪一?方|分解|公式|比例)|(?:解释|分解|计算).{0,5}(?:总分|分数)/#)
        // A personal chart or a document does not refer back to the pair by itself.
        let refersToParties = clean.contains(#/两(?:位|个?人)|双方|[甲乙]方|[他她我](?:们俩?|俩)的/#)
        guard !text.contains(#/结合盘面|不(?:要|再|想|是)?(?:看|算|问|做)?合盘|合盘先?不[看算问]/#) else { return nil }

        let separation = clean.firstMatch(of: #/(?:的|看看|算算)?(?:合(?:个|一下)?盘|合婚|缘分|关系|相处|感情|默契|八字|合不合|配不配|般配|合适|有缘|分数|评分|打分|(?:能|可以)?(?:得|打)?(?:几分|多少分)|怎么样|如何|呢)|[？?。，,！!]/#)
        let end = separation?.range.lowerBound ?? clean.endIndex
        let subject = clean[..<end]
        let rest = clean[end...]
        let roster = Dictionary(grouping: people, by: \.name)
        func identify(_ part: Substring, allowNew: Bool) -> Party? {
            let name = String(part)
            if ["我", "本人", "我自己", "我本人"].contains(name) { return .selected("self") }
            if let matches = roster[name] {
                return matches.count == 1 ? .selected(matches[0].id) : .named(name)
            }
            guard allowNew, name.wholeMatch(of: #/(?:\p{Han}{2,4}|[A-Za-z]{2,12})/#) != nil,
                  !name.contains(#/朋友|妈妈|爸爸|老公|老婆|同事|同学|家人|别人|对方|他们|我们|自己|本人|甲方|乙方|那个|这个|帮|请|想|看看|喜欢|工作|一起|今天|明天|怎么|为什么|[跟与]|^和|和./#)
            else { return nil }
            return .named(name)
        }

        let bare = rest.wholeMatch(of: #/呢?[？?。]?/#) != nil
        if reselect && previous != nil { return Self(question: question) }
        if previous != nil, !privateData, let party = identify(subject, allowNew: false),
           bare || GuiguiPairQuestion.isTotalOnly(String(rest)) {
            return Self(question: question, first: party)
        }
        if explicit || (mentionsPerson && (privateData || score)) ||
            (previous != nil && (privateData ? refersToParties : followsPair)) {
            // The result page has a fixed pair. Here a correction can supply two new names.
            let check = changing && !privateData ? query : question
            if let notice = GuiguiPairQuestion.localReply(check) {
                return Self(question: question, notice: notice)
            }
        }
        var candidates: [(Party, Party)] = []
        if explicit || score || bare || changing || rest.hasPrefix("的关系") || rest.hasPrefix("怎么样") {
            for i in subject.indices where "和跟与、".contains(subject[i]) {
                let lhs = subject[..<i], rhs = subject[subject.index(after: i)...]
                let allowNew = explicit || (score && (mentionsPerson || lhs == "我")) ||
                    (bare && (changing || subject[i] == "与"))
                if let left = lhs.isEmpty && explicit ? Party.selected("self") : identify(lhs, allowNew: allowNew),
                   let right = identify(rhs, allowNew: allowNew) { candidates.append((left, right)) }
            }
        }
        if !candidates.isEmpty {
            // A separator may be a character in a name. Never break ties by list order.
            guard candidates.count == 1, !rest.contains(#/[和跟与、]|换人/#) else { return Self(question: question) }
            let (a, b) = candidates[0]
            if a == b, case .selected = a { return Self(question: question, first: a) }
            return Self(question: question, first: a, second: b)
        }
        if explicit && subject.filter({ "和跟与、".contains($0) }).count > 1 {
            return Self(question: question)
        }
        if changing && (previous != nil || explicit) {
            let newParty = bare ? identify(subject, allowNew: true) : nil
            return Self(question: question, first: newParty ?? .choose)
        }

        if let previous {
            let follow = clean.replacing(#/^(?:[他她我](?:们俩?|俩)|这两(?:个)?人|这两位|双方|两人|这对|这个)的?/#, with: "")
            let samePair = follow.wholeMatch(of: #/(?:合盘)?(?:到底|是|有|能|会|该|要|能得|能打)?(?:几分|多少分|总分|得分|评分|分数|怎么约|怎么开口|怎么相处|合不合|有缘|缘分|建议|注意什么|避免什么|合盘)(?:怎么样|如何|呢|吗)?[？?。]?/#) != nil
            // Do not infer the other person from a name, a pronoun switch or a partial edit.
            let includesSelf = [previous.first, previous.second].contains(.selected("self"))
            if includesSelf, samePair, clean.contains(#/^[他她][们俩]/#) {
                return Self(question: question)
            }
            if !includesSelf,
               clean.contains(#/我(?:自己|本人|的|呢|对|和|跟|几分|多少分|们|俩)/#),
               samePair || score || explicit || clean.hasPrefix("我呢") {
                return Self(question: question, first: .selected("self"))
            }
            if score || explicit, let party = identify(subject, allowNew: false) {
                return Self(question: question, first: party)
            }
            if samePair {
                return Self(question: question, first: previous.first, second: previous.second)
            }
            if score && (followsPair || explicit || mentionsPerson) {
                return Self(question: question)
            }
        }
        if clean.wholeMatch(of: #/(?:双人|两人|我们俩|他俩|我们|他们|我想)?合(?:个|一下)?盘[？?。]?/#) != nil {
            return Self(question: question)
        }
        return nil
    }
}
