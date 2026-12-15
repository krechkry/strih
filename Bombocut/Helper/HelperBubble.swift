import SwiftUI

/// Where the step's card goes: a comic speech bubble coming out of the ball. The ball rests right next to the
/// control it shows, the bubble hangs off the ball with its tail pointing at it, on the side where it fits
/// (small iPhones too) and never over the control (Krystof 2026-12-15: the bubble must never cover what Bombo
/// talks about). The rules without the screen, so tests can run them.
struct HelperBubbleLayout: Equatable {
    /// Where the ball rests (its centre).
    var ball: CGPoint
    /// The card, without its tail.
    var bubble: CGRect
    /// The ball is above the bubble (the tail on the bubble's top edge), else below it.
    var ballAbove: Bool
    /// The tail's x inside the bubble.
    var tailX: CGFloat
    /// Short on room: the ball sits on the bubble's corner, no tail (saves the tail and half the ball).
    var tight = false

    /// How far the tail sticks out of the bubble (it ends at the ball's edge).
    static let tail: CGFloat = 12
    /// The ball's radius.
    static let radius: CGFloat = HelperBall.ballSize / 2
    /// Room to the screen's sides.
    static let margin: CGFloat = 12
    /// From the control's outline to the ball.
    static let gap: CGFloat = HelperBall.pad + 6
    /// From the control's outline to the bubble, when the ball sits on the bubble's corner.
    static let tightGap: CGFloat = HelperBall.pad + 4
    /// How far the ball sticks out of the bubble's edge past its half (so the bubble never hides him).
    static let tightLift: CGFloat = radius * 0.6

    /// The bubble keeps clear of this (the control and its outline).
    static func keepClear(_ t: CGRect) -> CGRect { t.insetBy(dx: -HelperBall.pad, dy: -HelperBall.pad) }

    /// `card`: the bubble's size. `target`: the control the step shows (nil: nothing to show here).
    /// `keyboardTop`: the keyboard is up, the bubble stays above it. `pointing`: the ball points at the target
    /// (false: it's only an area to keep clear, the ball waits by the bubble).
    /// `alsoClear`: where the step's result shows (the clips, for a tool that changes the clip): the pair goes
    /// above it too when there's room, so the user sees what the tap does.
    static func make(screen: CGSize, safeTop: CGFloat, safeBottom: CGFloat, card: CGSize, target: CGRect?,
                     keyboardTop: CGFloat? = nil, pointing: Bool = true, alsoClear: CGRect? = nil) -> HelperBubbleLayout {
        let r = radius
        let w = min(card.width, screen.width - margin * 2), h = card.height
        let top = safeTop + 8
        let bottom = (keyboardTop ?? (screen.height - safeBottom)) - 8
        // ball, tail and bubble, one above the other
        let unit = r * 2 + tail + h

        func build(_ ballX: CGFloat, _ ballY: CGFloat, above: Bool) -> HelperBubbleLayout {
            let minX = min(max(ballX - w / 2, margin), screen.width - margin - w)
            let tailX = min(max(ballX - minX, 26), w - 26)
            var ballY = ballY
            var bubbleY = above ? ballY + r + tail : ballY - r - tail - h
            // never off the screen: the pair moves in together
            let pairTop = above ? ballY - r : bubbleY
            let pairBottom = above ? bubbleY + h : ballY + r
            var dy: CGFloat = 0
            if pairBottom > bottom { dy = bottom - pairBottom }
            if pairTop + dy < top { dy = top - pairTop }
            ballY += dy; bubbleY += dy
            return HelperBubbleLayout(ball: CGPoint(x: minX + tailX, y: ballY),
                                      bubble: CGRect(x: minX, y: bubbleY, width: w, height: h),
                                      ballAbove: above, tailX: tailX)
        }

        /// The bubble right at `edgeY` (its top when `below`, else its bottom), the ball sitting on its corner
        /// nearest the control, half over the bubble.
        func tightBuild(_ t: CGRect, below: Bool) -> HelperBubbleLayout {
            let cx = min(max(t.midX, margin + r), screen.width - margin - r)
            let minX = min(max(cx - w / 2, margin), screen.width - margin - w)
            let lift = tightLift
            let bubbleY = below ? max(t.maxY + tightGap + r + lift, top + r + lift) : min(t.minY - tightGap - r - lift - h, bottom - h)
            // the ball on the corner on the control's side, a little in from the edge, mostly out of the bubble
            let bx = min(max(cx, minX + r + 6), minX + w - r - 6)
            let by = below ? bubbleY - lift : bubbleY + h + lift
            return HelperBubbleLayout(ball: CGPoint(x: bx, y: by), bubble: CGRect(x: minX, y: bubbleY, width: w, height: h),
                                      ballAbove: below, tailX: bx - minX, tight: true)
        }

        if let k = keyboardTop {
            // typing: the bubble sits right on the keyboard, the ball on top of it; a panel on the keyboard (the
            // text being typed) stays in view, the bubble goes above it
            let x = target?.midX ?? screen.width / 2
            var floor = k
            if let t = target, t.maxY > k - h - 8, t.minY - gap - h - tail - 2 * r >= top { floor = t.minY - gap }
            return build(x, floor - 8 - h - tail - r, above: true)
        }
        guard let t = target else {
            // nothing to point at: the pair waits a little above the middle
            let bubbleY = screen.height * 0.42 - h / 2
            return build((screen.width - w) / 2 + 44, bubbleY - tail - r, above: true)
        }
        let x = min(max(t.midX, margin + r), screen.width - margin - r)
        let roomBelow = bottom - (t.maxY + gap)
        let roomAbove = (t.minY - gap) - top
        let fitsBelow = roomBelow >= unit, fitsAbove = roomAbove >= unit
        if fitsBelow && (!fitsAbove || t.midY < screen.height * 0.5) {
            return build(x, t.maxY + gap + r, above: true)
        }
        if fitsAbove {
            let l = build(x, t.minY - gap - r, above: false)
            // the clips sit between the tool and the bubble: the pair goes up over them when it can
            if let c = alsoClear, c.maxY <= t.minY + 1, l.bubble.intersects(keepClear(c)), c.minY - gap - r - r - tail - h >= top {
                return build(x, c.minY - gap - r, above: false)
            }
            return l
        }
        // short on room: the ball sits on the bubble's corner, no tail
        let tightBelow = bottom - (t.maxY + tightGap) >= h + r + tightLift
        let tightAbove = (t.minY - tightGap) - top >= h + r + tightLift
        if tightBelow && (!tightAbove || t.midY < screen.height * 0.5) { return tightBuild(t, below: true) }
        if tightAbove { return tightBuild(t, below: false) }
        // a control as big as the screen (a long list): the pair goes over its far end, on the side with more
        // room, so the part near the ball stays clear
        if roomBelow >= roomAbove {
            return build(x, bottom - h - tail - r, above: true)
        }
        return build(x, top + h + tail + r, above: false)
    }

    /// How much of the control the bubble covers (0: none, what the rules aim for).
    func covers(_ target: CGRect) -> CGFloat {
        let i = bubble.intersection(Self.keepClear(target))
        return i.isNull ? 0 : i.width * i.height
    }
}

/// The card's shape: a rounded box with a tail that points at the ball.
struct HelperBubbleShape: Shape {
    var tailX: CGFloat
    /// The tail is on the top edge (the ball is above), else on the bottom one.
    var tailTop: Bool
    var corner: CGFloat = 14
    var tail: CGFloat = HelperBubbleLayout.tail

    func path(in rect: CGRect) -> Path {
        let c = min(corner, rect.height / 2)
        let half: CGFloat = 10
        let tx = rect.minX + min(max(tailX, c + half), rect.width - c - half)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + c, y: rect.minY))
        if tailTop {
            p.addLine(to: CGPoint(x: tx - half, y: rect.minY))
            p.addLine(to: CGPoint(x: tx, y: rect.minY - tail))
            p.addLine(to: CGPoint(x: tx + half, y: rect.minY))
        }
        p.addLine(to: CGPoint(x: rect.maxX - c, y: rect.minY))
        p.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY + c), radius: c)
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - c))
        p.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX - c, y: rect.maxY), radius: c)
        if !tailTop {
            p.addLine(to: CGPoint(x: tx + half, y: rect.maxY))
            p.addLine(to: CGPoint(x: tx, y: rect.maxY + tail))
            p.addLine(to: CGPoint(x: tx - half, y: rect.maxY))
        }
        p.addLine(to: CGPoint(x: rect.minX + c, y: rect.maxY))
        p.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY - c), radius: c)
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + c))
        p.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.minX + c, y: rect.minY), radius: c)
        p.closeSubpath()
        return p
    }
}
