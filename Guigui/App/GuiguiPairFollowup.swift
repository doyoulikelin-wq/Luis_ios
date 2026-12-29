import SwiftUI

/// Run before opening a conversation or attaching either chart.
enum GuiguiPairQuestion {
    private static let redirect = "可以聊聊两人怎么相处。比如，意见不同时，怎么开口更合适？"

    private static func compact(_ text: String) -> String {
        text.precomposedStringWithCompatibilityMapping.filter { !$0.isWhitespace }
    }

    /// Analyze affirmative choice questions without removing a later explicit refusal.
    private static func intent(_ text: String) -> String {
        compact(text).replacingOccurrences(of: #"能不能|可不可以|要不要|用不用|需不需要"#,
                                            with: "", options: .regularExpression)
    }

    private static let value = #"[\d零〇一二两三四五六七八九十百]+(?:[.点]\d+)?"#
    private static let points = value + #"分(?!钟|钱|之)"#
    private static let scoreTerms = #"(?:合盘分(?!析|工|配)|总分|分数|分值|评分|得分(?!开|手|工|清)|打分|[高低]分|匹配度|契合度|合拍度)"#

    /// Assistant history can include a legitimate local total. A direction alone
    /// (for example, who spoke to whom) is not a rating.
    static func containsBreakdown(_ text: String) -> Bool {
        containsBreakdown(text, allowLocalTotal: true)
    }

    private static func containsBreakdown(_ text: String, allowLocalTotal: Bool) -> Bool {
        // Mask just the clock expression for inspection, keeping any nearby score.
        let hour = #"(?<![\d零〇一二两三四五六七八九十百])(?:[01]?\d|2[0-3]|[零〇]?[零〇一二两三四五六七八九]|十[一二三四五六七八九]?|二十[一二三]?)"#
        let minute = #"(?:[0-5]?\d|[零〇]?[零〇一二三四五六七八九]|[二三四五]?十[一二三四五六七八九]?)"#
        let q = compact(text).replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: hour + "[点时]" + minute + "分", with: "时刻", options: .regularExpression)
        func matches(_ pattern: String) -> Bool { q.range(of: pattern, options: .regularExpression) != nil }
        // Only history can contain a total calculated on this device. Exempt the
        // standalone result, never a component or an explanation attached to it.
        let claim = [scoreTerms, points, "权重"].joined(separator: "|")
        if matches(claim) {
            let total = #"^(?:两人|双方)?(?:合盘)?(?:总分|分数|得分|评分|分)?[:为是=]?"# + value + #"分?(?:[。!?;]|$)"#
            guard allowLocalTotal, let end = q.range(of: total, options: .regularExpression) else { return true }
            let rest = q[end.upperBound...]
            if rest.range(of: claim, options: .regularExpression) != nil ||
                rest.range(of: #"^(?:主要|之所以)?(?:是)?(?:因为|原因|理由|说明|意味着)"#, options: .regularExpression) != nil {
                return true
            }
        }
        let party = #"(?:[甲乙]方?|[AB]|我|你|他|她|对方)"#
        let direction = party + #"(?:对|向|给|→|⇒|->)"# + party
        let side = #"(?:[甲乙]方(?:[这那]?一?[边侧])?|第[一二12]项|[正反]向|较?[高低]的?一[方项边])"#
        let pair = #"(?:两[项边侧]|两个方向|双方|甲乙双方|双向)"#
        let rating = #"(?:得分|评分|打分|分数|分值|影响分|支持度|分)"#
        let label = "的?" + rating + #"?(?:分别|各自)?[:为是约=]*"#
        let number = value + #"(?:分(?!钟|钱|之)|%|(?=[,;/、。!?甲乙AB]|$))"#
        let comparison = #"(?:比"# + party + #"的?)?(?:更|偏|较|最|谁|哪[个边方])?[高低](?:于|了|一些|一点|[啊呢吗,。!?]|$)"#
        let labeled = side + label
        if matches(direction + label + "(?:" + number + "|" + comparison + "|多少)") ||
            matches(#"(?:哪一?[边方项]|哪个方向|[正反]向|[甲乙]方这边)"# + label + comparison) ||
            matches(side + "的?" + rating + "[:为是约=]*(?:" + comparison + "|" + number + ")") ||
            matches(labeled + number + #"[,、;]"# + labeled + number) ||
            matches(pair + label + value + #"分?[、,/和与及]"# + number) ||
            matches(pair + label + #"(?:都|均|各自)?(?:一高一低|一低一高|偏[高低]|[高低]于中点)"#) { return true }

        // Require an identified side for a share, or an explicit score for arithmetic.
        let share = #"(?:分别|各自)?(?:占(?:比|了|到)?|权重)[:为是约=]*(?:一半|"# + value + #"(?:%|成|分之))"#
        let score = "(?:" + scoreTerms + #"|较[高低]的?一[方项边]|两个方向|双向)"#
        let reason = #"(?:权重|加权|占比|公式|算法|分解|计算|取整|四舍五入|平均|占\d+%|之所以|因为|说明|意味着|偏[高低]|加上|乘以?|除以|[倍×÷+*])"#
        return matches("(?:" + direction + "|" + side + "|" + pair + ")的?" + share) ||
            matches(#"方向分|单向分|分项得分|合盘(?:分解|算法|公式)|分数解释|评分规则|\d+[×*]\d+%[+＋]"#) ||
            matches(score + #"[^。!?]{0,24}"# + reason) ||
            matches(score + #"(?:为|是)?\d*分?"# + comparison)
    }

    private static func mentionsScore(_ q: String) -> Bool {
        let request = #"分项|各项[各多几占]|各占|谁(?:对谁.{0,3}影响|影响谁)|哪(?:个|一)?方向|分解|分[高低]|分差|几分(?!钟)|多少分(?!钟)|这[个点]?分"#
        let method = #"权重|算法|公式|占比|百分比|比例|怎么算出来|[高低]于?\d+分|合盘[分数]*(?:高不高|低不低|怎么打)|这[个些]?(?:数[字值]?|结果).{0,5}(?:怎么算|怎么来|怎么得|怎么回事|解释)|(?:为什么|为何|怎么)(?:才|只有|这么|那么)(?:[高低]|\d)|合盘.{0,5}(?:计算|怎么算|规则)"#
        let pattern = [scoreTerms, request, method, points, value + "%"].joined(separator: "|")
        return q.range(of: pattern, options: .regularExpression) != nil ||
            containsBreakdown(q)
    }

    private static func restriction(_ q: String) -> String? {
        func matches(_ pattern: String) -> Bool { q.range(of: pattern, options: .regularExpression) != nil }
        let refusal = #"(?:不(?:要|许|想|愿意?|必|用|需要|准|再|能|可以|同意)|别|勿|无需|禁止|停止|取消)"#
        let subject = #"(?:资料|(?<!发)(?<!发送)信息|档案|生辰|八字|四柱|盘(?!子)|上传|提交|联网|读取|调用|分享|保存|[发传](?:出|走|给服务器))"#
        // A bare 发/算 must end the request. “不想给他发消息” is about the other person.
        let negative = "(?:" + refusal + #"|不)(?:再|继续|先|帮我)*"#
        let stop = #"(?:发送|发|上传|传|提交|算|看盘|合盘)(?:出去|这条)?[了吧吗么呢呀啊啦]*(?:好吗|可以吗|行吗)?(?:$|[,。!?;])"#
        if matches(negative + stop) || matches(negative + #"(?:上传|提交|联网|保存|合盘|调取|读取|发送(?!消息|信息|短信))"#)
            || matches("(?:" + refusal + #"|不(?:看|算|发|传|参考|使用|提供|带上)|忽略|撇开|抛开|脱离|去掉)[^。!?]{0,24}"# + subject)
            || matches(subject + #".{0,5}(?:不用|不要|别|不看|不算|不再|先不|不发|不传|不许)"#)
            || matches(#"^(?:先|就)?(?:算了|停一下|只想聊聊)|(?:别|不要|不用)(?:再)?(?:发给|发出|用我的|用这)"#) {
            return "这次没有发送。想只聊事情本身，可以回人理接着说。"
        }
        if matches(#"换(?:成|为|人|盘|掉|另|一?[个对位组张](?:人|盘|对象|组合|朋友|同事|伴侣|算|看|吧|$))|改[成用为]|另(?:外)?[一两]?[位个对组](?:人|朋友|同事|对象|伴侣|盘)|重新选|不是这两|换[甲乙]方|换.{0,10}(?:合盘|[和与跟]我|我[和与跟])"#) {
            return "请先回到合盘重新选人。这句话还没有发送。"
        }
        return nil
    }

    private static let pairReferences = ["我们", "我们俩", "我俩", "他们", "她们", "他们俩", "她们俩", "他俩", "她俩", "双方", "两人", "这两人", "这两位", "甲乙双方"]

    // “跟某某合盘” has the same two participants as “我跟某某合盘”.
    private static func includingSpeaker(_ text: String) -> String {
        text.range(of: #"^(?:跟|与|和(?![好解平睦气]))"#, options: .regularExpression) == nil ? text : "我" + text
    }

    // Match the whole request. Keep the subject for the caller that knows the pair.
    private static func totalSubject(_ q: String, includeIndividual: Bool = false) -> String? {
        let suffix = #"(?:的)?(?:合盘)?(?:总分|得分|分数|评分)?(?:是|有|能?得|能?打)?(?:多少分|几分)|(?:的)?(?:合盘)?(?:总分|合盘分|得分|分数|评分)(?:是多少)?"#
        let text = q.replacingOccurrences(of: #"^(?:那么?|请问|请|帮我看看?|只看|查一下|我想知道)[,，]?"#,
                                          with: "", options: .regularExpression)
        guard let end = text.range(of: "(?:" + suffix + #")[呢呀啊吗]?[?。!]*$"#, options: .regularExpression) else { return nil }
        let subject = includingSpeaker(String(text[..<end.lowerBound]))
        if includeIndividual && (subject == "我" || subject == "本人") { return subject }
        if subject.isEmpty || pairReferences.contains(subject) { return subject }
        guard subject.range(of: #"^[\p{L}\d·]{1,24}[与和跟、][\p{L}\d·]{1,24}$"#, options: .regularExpression) != nil,
              !mentionsScore(subject) else { return nil }
        return subject
    }

    static func isTotalOnly(_ text: String) -> Bool {
        let q = intent(text)
        return restriction(q) == nil && totalSubject(q) != nil
    }

    static func localReply(_ text: String) -> String? {
        let q = intent(text)
        if let stop = restriction(q) { return stop }
        return totalSubject(q) == nil && mentionsScore(q) ? redirect : nil
    }

    private static func matchesSelection(_ subject: String, selfSide: String?,
                                         selectedNames: [String] = [], names: [String] = []) -> Bool {
        let parts = subject.components(separatedBy: CharacterSet(charactersIn: "与和跟、"))
        if parts.count == 1 {
            guard subject.isEmpty || pairReferences.contains(subject) else { return false }
            if subject.contains("我") { return selfSide != nil }
            if subject.hasPrefix("他") || subject.hasPrefix("她") { return selfSide == nil }
            return true
        }
        guard parts.count == 2 else { return false }
        if selfSide == nil && Set(parts) == ["他", "她"] { return true }
        func matches(_ name: String, at index: Int) -> Bool {
            let side = index == 0 ? "甲方" : "乙方"
            if name == side { return true }
            if name == "我" || name == "本人" { return selfSide == side }
            if ["他", "她", "对方"].contains(name) { return selfSide != nil && selfSide != side }
            return selectedNames.count == 2 && compact(selectedNames[index]) == name &&
                names.filter { compact($0) == name }.count == 1
        }
        return (matches(parts[0], at: 0) && matches(parts[1], at: 1)) ||
               (matches(parts[0], at: 1) && matches(parts[1], at: 0))
    }

    // A new name may not be in the library. Only continue a named comparison
    // when the participants are already represented by pronouns or by 甲方/乙方.
    private static func needsReselection(_ q: String, selfSide: String?) -> Bool {
        for side in ["甲方", "乙方"] where side != selfSide {
            if q.range(of: "(?:我是" + side + "|" + side + "是我)(?:$|[,。!?;])",
                       options: .regularExpression) != nil { return true }
        }
        let aliases = ["甲方", "乙方", "本人", "对方", "我", "他", "她"]
        let intro = #"^(?:那么?|这次|这回|请问|帮我|再|先|看[看下]?|想问|请|问一下|算算?)+"#
        for part in q.split(whereSeparator: { ",，。?！!；;：:".contains($0) }) {
            let clause = includingSpeaker(part.replacingOccurrences(of: intro, with: "", options: .regularExpression))
            guard let join = clause.firstIndex(where: { "和与跟、".contains($0) }), join != clause.startIndex else {
                if clause.range(of: #"^(?:改|另|单独?)(?:看|问|算)[\p{L}\d·]+"#, options: .regularExpression) != nil {
                    return true
                }
                if let marker = clause.range(of: #"的?(?:合盘|合婚|八字|命盘)"#, options: .regularExpression) {
                    let subject = String(clause[..<marker.lowerBound])
                    if aliases.contains(subject) {
                        if selfSide == nil && (subject == "我" || subject == "本人") { return true }
                        continue
                    }
                    if subject.isEmpty || pairReferences.contains(subject) {
                        if !matchesSelection(subject, selfSide: selfSide) { return true }
                        continue
                    }
                    if subject.range(of: #"^(?:按|根据|结合|从|[这那]一?[份次个组对张])"#, options: .regularExpression) == nil {
                        return true
                    }
                }
                continue
            }
            let left = String(clause[..<join])
            let right = clause[clause.index(after: join)...]
            if aliases.contains(left) {
                let other: String?
                if let marker = right.range(of: #"的?(?:合盘|合婚|合不合|命盘)"#, options: .regularExpression) {
                    other = String(right[..<marker.lowerBound])
                } else {
                    other = aliases.first(where: { right.hasPrefix($0) })
                }
                guard let other, matchesSelection(left + "和" + other, selfSide: selfSide) else { return true }
                continue
            }
            if right.hasPrefix("我") { return true }
            if left.count <= 4 && (1...4).contains(right.count) && part == q.trimmingCharacters(in: .punctuationCharacters) {
                return true
            }
            if right.range(of: #"^[\p{L}\d·]{1,24}(?:合盘|合不合|合适|合婚|相配|相处|匹配|缘分|关系|在一起|合作|怎么样|如何|呢$)"#,
                           options: .regularExpression) != nil { return true }
        }
        return false
    }

    enum Delivery: Equatable {
        case local(String)
        case send(String)
    }

    static func prepare(_ text: String, first: [String], second: [String], selfSide: String?,
                        names: [String], selectedNames: [String] = []) -> Delivery {
        let q = intent(text)
        if let reply = restriction(q) { return .local(reply) }
        guard GuiguiPairAdvice.valid(first), GuiguiPairAdvice.valid(second) else {
            return .local("请先核对两人的四柱。")
        }
        if let subject = totalSubject(q, includeIndividual: selfSide == nil) {
            guard matchesSelection(subject, selfSide: selfSide, selectedNames: selectedNames, names: names) else {
                return .local("请先确认合盘的两个人，再看总分。")
            }
            guard let total = GuiguiPairScore.total(first, second) else { return .local("请先核对两人的四柱。") }
            return .local("合盘总分 \(total) 分")
        }
        if mentionsScore(q) { return .local(redirect) }
        var question = text
        var scoped = q
        let mentioned = names.filter { !$0.isEmpty && q.contains(compact($0)) }
        if !mentioned.isEmpty {
            // Only an unambiguous, explicitly matched pair may be anonymized.
            let subject = q.replacingOccurrences(of: #"^(?:请|帮|给|麻烦)+"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"的?合盘[?。!]*$"#, with: "", options: .regularExpression)
            guard matchesSelection(includingSpeaker(subject), selfSide: selfSide, selectedNames: selectedNames, names: names),
                  selectedNames.count == 2, subject.contains(where: { "和与跟、".contains($0) }) else {
                return .local("请核对人选，用甲方、乙方代称。这句话没有发送。")
            }
            for name in mentioned {
                guard let index = selectedNames.firstIndex(of: name), question.contains(name) else {
                    return .local("请先确认人选，这句话没有发送。")
                }
                question = question.replacingOccurrences(of: name, with: index == 0 ? "甲方" : "乙方")
            }
            scoped = intent(question)
        }
        guard scoped.range(of: #"住址|地址|出生地|出生于|生日是|姓名|\d{4}[-/.年]\d{1,2}|1\d{10}"#, options: .regularExpression) == nil else {
            return .local("请用甲方、乙方代称，别写姓名、生日或地址。这句话没有发送。")
        }
        // dao_context parses every pillar in the message, including the user's last line.
        if q.range(of: #"[甲乙丙丁戊己庚辛壬癸][子丑寅卯辰巳午未申酉戌亥]"#, options: .regularExpression) != nil {
            return .local("请用「甲方日柱」这样的说法代替干支，以免与两人的四柱混在一起。这句话没有发送。")
        }
        if selfSide == nil, q.range(of: #"我[和与跟]|[和与跟]我|我俩|我们|我的[八四命盘]|(?:^|那)我(?:自己|本人|呢|的呢|[?。!]|$)"#, options: .regularExpression) != nil {
            return .local("当前选的两人里没有你。要看自己的合盘，请先重新选人。")
        }
        if needsReselection(scoped, selfSide: selfSide) {
            return .local("请回到合盘重新确认两个人。这句话没有发送。")
        }
        let side = selfSide.map { "，\($0)是我" } ?? ""
        let content = """
        合盘（不用账号档案\(side)）
        甲方：\(first.joined(separator: " "))
        乙方：\(second.joined(separator: " "))
        \(question)
        """
        guard content.unicodeScalars.count <= 6000 else { return .local("问题太长了，请缩短后再发。") }
        return .send(content)
    }

    static func answer(_ message: GuiguiMessage) throws -> String {
        let text = (message.detail?.isEmpty == false ? message.detail : nil) ?? message.content
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard message.role == "assistant", !body.isEmpty else { throw GuiguiFailure.local("暂时没收到回答。") }
        // Review the complete answer before display, never individual streaming fragments.
        return containsBreakdown(body, allowLocalTotal: false) ? redirect : body
    }
}

struct GuiguiPairFollowup: View {
    let first: GuiguiPairPerson
    let second: GuiguiPairPerson
    @Binding var expanded: Bool
    @EnvironmentObject private var store: GuiguiStore

    var body: some View {
        PairExchange(first: first, second: second, expanded: $expanded)
            .id([store.session?.username ?? "", first.id, second.id] + first.pillars + second.pillars)
    }
}

private struct PairExchange: View {
    let first: GuiguiPairPerson
    let second: GuiguiPairPerson
    @Binding var expanded: Bool
    @EnvironmentObject private var store: GuiguiStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var editing: Bool
    @State private var draft = ""
    @StateObject private var dialog = GuiguiPairDialog()

    @Environment(\.colorScheme) private var scheme
    private var ink: Color {
        scheme == .dark ? Color(red: 0.61, green: 0.82, blue: 0.75) : Color(red: 0.18, green: 0.37, blue: 0.32)
    }

    private func setExpanded(_ value: Bool) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
            expanded = value
        }
    }

    private func slide(onHandle: Bool) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global).onEnded { drag in
            let y = drag.translation.height
            guard abs(y) > 24, abs(y) > abs(drag.translation.width) else { return }
            // Dragging down inside a reply always reads earlier text.
            if y < 0 && !expanded { setExpanded(true) }
            if y > 0 && expanded && onHandle { setExpanded(false) }
            if y > 0 && !expanded && !onHandle { editing = false }
        }
    }

    private var handle: some View {
        Button { setExpanded(!expanded) } label: {
            HStack(spacing: 10) {
                Rectangle().fill(ink.opacity(0.20)).frame(height: 0.5)
                Text("问答")
                    .font(GuiguiType.font(15, emphasis: true))
                    .fixedSize()
                Image(systemName: "chevron.up")
                    .font(.system(size: 12, weight: .medium))
                    .rotationEffect(.degrees(expanded ? 180 : 0))
                Rectangle().fill(ink.opacity(0.20)).frame(height: 0.5)
            }
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(expanded ? "收起问答" : "展开问答")
        .accessibilityHint(expanded ? "也可以下拉此处查看解读" : "也可以上滑问答区")
        .accessibilityIdentifier("pair.followup.toggle")
        .highPriorityGesture(slide(onHandle: true))
    }

    var body: some View {
        GeometryReader { area in
            VStack(alignment: .leading, spacing: 0) {
                handle
                GeometryReader { viewport in
                    timeline(height: viewport.size.height)
                }
                .contentShape(Rectangle())
                .simultaneousGesture(slide(onHandle: false), including: expanded ? .subviews : .all)
                composer.padding(.top, 6)
            }
            .padding(.horizontal, area.size.width * 0.06)
            .padding(.bottom, 10)
        }
        .font(.body)
        .onDisappear { dialog.cancel() }
    }

    private func identity(height: CGFloat) -> some View {
        let full = "甲方 · \(first.label)\(typeSize.isAccessibilitySize ? "\n" : "　")乙方 · \(second.label)"
        let names = Text(verbatim: full)
            .accessibilityIdentifier("pair.followup.identity")
        let header = VStack(alignment: .leading, spacing: 8) {
            names
            if dialog.turns.isEmpty {
                Text("请用甲方、乙方代称，别写姓名、住址或生日。")
                    .font(.footnote).foregroundStyle(.primary.opacity(0.72))
            }
        }
        return Group {
            if typeSize.isAccessibilitySize && !expanded && dialog.turns.isEmpty {
                ViewThatFits(in: .vertical) {
                    header.fixedSize(horizontal: false, vertical: true)
                    names.fixedSize(horizontal: false, vertical: true)
                    ViewThatFits(in: .horizontal) {
                        Text(verbatim: "甲·\(first.label) 乙·\(second.label)").fixedSize()
                        if first.name.first != second.name.first {
                            Text(verbatim: "甲·\(first.name.prefix(1))　乙·\(second.name.prefix(1))").fixedSize()
                        }
                        Text("上滑看全名")
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: height)
                    .accessibilityLabel(Text(verbatim: full))
                    .accessibilityIdentifier("pair.followup.identity")
                }
                .frame(maxWidth: .infinity, maxHeight: height, alignment: .topLeading)
                .transition(.identity)
            } else {
                header.transition(.identity)
            }
        }
        .font(.subheadline.weight(.medium))
    }

    private func timeline(height: CGFloat) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    identity(height: height)
                    ForEach(dialog.turns) { turn in
                        if turn.id != dialog.turns.first?.id { Divider() }
                        // The last turn needs room to align its first line at the
                        // top even when a short reply replaces a taller retry row.
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: turn.question)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(ink)
                            if let answer = turn.answer {
                                Text(verbatim: answer)
                                    .lineSpacing(2)
                                    .textSelection(.enabled)
                                    .accessibilityIdentifier("pair.followup.answer")
                            } else if let failed = dialog.failed, turn.id == failed.id {
                                Text("没收到回答，可以重试。")
                                    .accessibilityIdentifier("pair.followup.error")
                                Button("重试") { submit(failed) }
                                    .tint(ink)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .accessibilityIdentifier("pair.followup.retry")
                                    .id("retry")
                            } else if dialog.sending && turn.id == dialog.turns.last?.id {
                                HStack {
                                    ProgressView().controlSize(.small)
                                    Text("正在看两人的四柱…").font(.footnote)
                                }
                            }
                        }
                        .padding(.vertical, 3)
                        .frame(minHeight: turn.id == dialog.turns.last?.id ? height : nil, alignment: .topLeading)
                        .id(turn.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            // The first swipe belongs to the outer drag. The reader can still
            // align new turns and failed replies while the timeline is compact.
            .scrollDisabled(!expanded)
            .scrollBounceBehavior(.always, axes: .vertical)
            .scrollDismissesKeyboard(.interactively)
            .accessibilityIdentifier("pair.followup.scroll")
            .onChange(of: dialog.turns.last?.id) { _, id in
                if let id { scroll.scrollTo(id, anchor: .top) }
            }
            .onChange(of: dialog.sending) { _, waiting in
                if dialog.failed != nil { scroll.scrollTo("retry", anchor: .bottom) }
                else if !waiting, let id = dialog.turns.last?.id { scroll.scrollTo(id, anchor: .top) }
            }
        }
    }

    private var composer: some View {
        let disabled = dialog.sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 4) {
            TextField(typeSize.isAccessibilitySize ? "提问" : "问问两人的事", text: $draft, axis: .vertical)
                .focused($editing)
                .textFieldStyle(.plain)
                .lineLimit(1...(typeSize.isAccessibilitySize ? 1 : 2))
                .accessibilityIdentifier("pair.followup.input")
            Button {
                let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !question.isEmpty else { return }
                draft = ""
                submit(.init(question: question))
            } label: {
                Image(systemName: "arrow.up.circle.fill").font(.title)
                    .foregroundStyle(ink.opacity(disabled ? 0.45 : 1))
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("发送")
            .accessibilityIdentifier("pair.followup.send")
            .disabled(disabled)
        }
        .padding(.leading, 14)
        .padding(.trailing, 3)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
        // Move the whole bar with the keyboard even if the first keystroke enables Send mid-animation.
        .geometryGroup()
    }

    private func submit(_ turn: GuiguiPairDialog.Turn) {
        editing = false
        dialog.submit(turn, first: first, second: second, store: store)
    }
}

/// One result, one independent thread. A retry reuses both the thread and the
/// original client ID, including when the server already stored the answer.
@MainActor
final class GuiguiPairDialog: ObservableObject {
    struct Turn: Identifiable {
        let id = UUID()
        let question: String
        private(set) var spiritIndex: Int?
        var answer: String?

        mutating func requestBody(content: String, currentSpirit: Int) -> [String: Any] {
            let speaker = spiritIndex ?? currentSpirit
            spiritIndex = speaker
            return ["client_id": id.uuidString, "content": content, "spirit_index": speaker]
        }
    }

    @Published private(set) var turns: [Turn] = []
    @Published private(set) var failed: Turn?
    @Published private(set) var sending = false
    private var thread: String?
    private var task: Task<Void, Never>?

    func cancel() { task?.cancel() }

    func submit(_ turn: Turn, first: GuiguiPairPerson, second: GuiguiPairPerson, store: GuiguiStore) {
        guard !sending else { return }
        if failed?.id != turn.id { turns.append(turn) }
        failed = nil

        let side = first.isSelf ? "甲方" : second.isSelf ? "乙方" : nil
        let people = store.pairLibrary.people
        guard first.id != second.id, first.isComplete, second.isComplete, people.contains(first), people.contains(second) else {
            finish(turn, "两人的资料需要重新确认，请回到合盘选人。")
            return
        }
        let names = people.filter { !$0.isSelf }.map(\.name)
        let content: String
        switch GuiguiPairQuestion.prepare(turn.question, first: first.pillars, second: second.pillars,
                                          selfSide: side, names: names, selectedNames: [first.name, second.name]) {
        case .local(let text):
            finish(turn, text)
            return
        case .send(let message):
            content = message
        }
        guard let token = store.session?.token else {
            finish(turn, "请先确认登录状态和两人的资料。")
            return
        }

        sending = true
        task = Task { @MainActor in
            var outgoing = turn
            defer { sending = false; task = nil }
            @MainActor func current() -> Bool {
                !Task.isCancelled && store.session?.token == token &&
                    store.pairLibrary.people.contains(first) && store.pairLibrary.people.contains(second)
            }
            do {
                guard current() else { throw CancellationError() }
                if thread == nil {
                    let chat = try await GuiguiAPI.request(GuiguiAPI.NewChat.self, "POST", ["conversations"],
                                                          token: token, body: ["title": "双人合盘"])
                    guard current() else { throw CancellationError() }
                    thread = chat.conversation.id
                }
                guard let thread else { return }
                if outgoing.spiritIndex == nil {
                    await store.birth.waitForPendingProfile()
                    guard current() else { throw CancellationError() }
                }
                let response = try await GuiguiAPI.streamAnswer(
                    conversation: thread, token: token,
                    body: outgoing.requestBody(content: content, currentSpirit: store.spiritIndex),
                    onProgress: { _ in }, onText: { _, _ in })
                guard current() else { throw CancellationError() }
                finish(turn, try GuiguiPairQuestion.answer(response.message))
            } catch {
                if !current() || store.scoped(error, token: token) != nil { failed = outgoing }
            }
        }
    }

    private func finish(_ turn: Turn, _ text: String) {
        guard turns.last?.id == turn.id else { return }
        turns[turns.count - 1].answer = text
    }
}
