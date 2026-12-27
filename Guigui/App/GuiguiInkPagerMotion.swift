import Foundation

enum GuiguiHomePage: Int, CaseIterable {
    case pulse, renli, pair
}

// Translation is in page widths, positive towards the right. Keep the original
// selection until landing, even if a second pan catches the settling page.
struct GuiguiInkTravel: Equatable {
    let origin: GuiguiHomePage
    let height: CGFloat
    private(set) var offset: CGFloat = 0

    init(origin: GuiguiHomePage, height: CGFloat) {
        self.origin = origin
        self.height = min(1, max(0, height))
    }

    var position: CGFloat { CGFloat(origin.rawValue) - offset }
    var seam: CGFloat { offset < 0 ? 1 + offset : offset }
    var touchesPulse: Bool { position < CGFloat(GuiguiHomePage.renli.rawValue) }

    static func isHorizontal(_ movement: CGPoint) -> Bool {
        abs(movement.x) > abs(movement.y) * 1.2
    }

    func moved(by translation: CGFloat) -> Self {
        var next = self
        let low: CGFloat = origin == .pair ? 0 : -1
        let high: CGFloat = origin == .pulse ? 0 : 1
        next.offset = min(high, max(low, offset + translation))
        return next
    }

    // Speed is also measured in page widths per second, independent of device width.
    func destination(speed: CGFloat, cancelled: Bool) -> GuiguiHomePage {
        let distance = abs(offset)
        let forwardSpeed = offset < 0 ? -speed : speed
        guard !cancelled, forwardSpeed > -0.9,
              distance >= 0.25 || (distance >= 0.055 && forwardSpeed >= 0.9) else { return origin }
        return GuiguiHomePage(rawValue: origin.rawValue + (offset < 0 ? 1 : -1)) ?? origin
    }

    func distance(to page: GuiguiHomePage) -> CGFloat {
        position - CGFloat(page.rawValue)
    }

    func settling(to page: GuiguiHomePage, fraction: CGFloat) -> Self {
        let remain = 1 - min(1, max(0, fraction))
        return moved(by: distance(to: page) * (1 - remain * remain * remain))
    }
}
