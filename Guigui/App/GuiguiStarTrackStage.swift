import SwiftUI

// The two reading surfaces share a conversation, but each keeps its own place.
@Observable final class GuiguiStarPosition {
    var past: String?
    var pageCount = 20
    var expanded: StarReading?
    // Capture the turn when opening the page. A streamed question can receive a
    // different server ID on completion without becoming a different reading.
    fileprivate(set) var openedTurnID: String? {
        didSet { readingOffset = nil }
    }
    @ObservationIgnored var readingOffset: CGFloat?

    func saveOffset(_ offset: CGFloat, for turnID: String) {
        guard expanded != nil, openedTurnID == turnID else { return }
        readingOffset = offset
    }

    func followLatest() {
        past = nil
        expanded = nil
        openedTurnID = nil
    }

    @discardableResult
    func locate(_ messageID: String, in messages: [GuiguiMessage]) -> Bool {
        let turns = GuiguiStarTurn.pair(messages, pendingReference: nil, startedAt: nil)
        guard let index = turns.firstIndex(where: {
            $0.answer?.id == messageID || $0.question?.id == messageID || $0.answer?.clientID == messageID
        }), turns[index].answer?.answerMode != .renli else { return false }
        followLatest()
        openedTurnID = turns[index].id
        let distance = turns.count - index
        pageCount = max(pageCount, ((distance + 19) / 20) * 20)
        if distance > 1 { past = turns[index].id }
        return true
    }
}

struct GuiguiStarTrackStage: View {
    @EnvironmentObject private var store: GuiguiStore
    let reading: GuiguiStarPosition
    @FocusState.Binding var focused: Bool
    @Binding var prompts: GuiguiQuickPrompts?
    let canSuggest: Bool
    let onChart: () -> Void
    let onShape: (GuiguiShapeContext) -> Void

    var body: some View {
        let pending = store.sending || store.failedDraft != nil
        let turns = GuiguiStarTurn.pair(store.messages, pendingReference: store.chat.pendingReference,
                                        startedAt: pending ? store.chat.startedAt : nil)
        let stars = GuiguiStarTurn.readings(turns, pending: pending, mode: store.chat.pendingMode)
        let selected = reading.past.flatMap { id in stars.first { $0.id == id } } ?? stars.last
        GeometryReader { size in
            if let selected {
                VStack(spacing: 0) {
                    if size.size.height >= 155 {
                        GuiguiStarSky(turns: stars, selected: selected.id) { turn in
                            focused = false
                            guard turn.id != selected.id else { return }
                            if store.hapticsEnabled { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                            if turn.id != turns.last?.id { store.chat.keepReading() }
                            reading.past = turn.id == turns.last?.id ? nil : turn.id
                            reading.openedTurnID = turn.id
                            reading.expanded = .answer
                        }
                    }
                    article(selected, latest: selected.id == turns.last?.id)
                }
                .onChange(of: selected.id, initial: true) { _, id in
                    // A follow-up clears the old position. Keep reading on this same surface
                    // while it streams and when the server replaces its temporary message ID.
                    if reading.openedTurnID != id {
                        reading.openedTurnID = id
                        reading.expanded = .answer
                    }
                }
            } else if store.loadingMessages {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { focused = false }, including: focused ? .all : .subviews)
        .environment(\.colorScheme, .dark)
    }

    private func article(_ turn: GuiguiStarTurn, latest: Bool) -> some View {
        // A historical shortcut must still refer to the selected chart, never the newest one.
        let reference = latest ? nil : turn.visibleReference.flatMap {
            $0.mode == "explicit" && store.accepts($0) ? $0 : nil
        }
        let canAsk = canSuggest && !store.sending && store.failedDraft == nil &&
            !store.loadingMessages && (latest || reference != nil)
        return GuiguiStarDetail(turn: turn, stream: store.streaming, reading: reading, focused: focused,
                               canAsk: canAsk, onShape: onShape) { question in
            Task { await store.send(question: question, reference: reference) }
        }
        .id(turn.answer?.clientID ?? turn.question?.clientID ?? turn.id)
    }
}
