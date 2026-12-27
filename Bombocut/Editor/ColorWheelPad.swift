import SwiftUI

/// The three color wheels of Adjust > Advanced side by side, each with its brightness slider under it.
struct ColorWheels: View {
    @ObservedObject var model: EditorModel
    /// The biggest a wheel gets (iPad: the panel is wide but not tall).
    private static let most: CGFloat = Device.pad ? 168 : 132

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ForEach(ColorWheel.allCases) { w in
                ColorWheelColumn(model: model, wheel: w).frame(maxWidth: Self.most).frame(maxWidth: .infinity)
            }
        }
    }
}

private struct ColorWheelColumn: View {
    @ObservedObject var model: EditorModel
    let wheel: ColorWheel
    /// The brightness while its slider moves: shown in place of the name, there is no room for both.
    @State private var sliding = false

    private var point: WheelPoint { model.adjustLook().effects[wheel] }
    private static let trackColors: [Color] = [Color(white: 0.2), Color(white: 0.9)]

    var body: some View {
        let light: Double = point.light
        VStack(spacing: Device.window.height < 700 ? 3 : 6) {
            Text(verbatim: sliding ? LookParam.exposure.display(light) : loc(wheel.title))
                .font(.footnote.weight(.bold).monospacedDigit())
                .foregroundStyle(sliding ? .white : Theme.muted)
                .lineLimit(1).minimumScaleFactor(0.6)
                .accessibilityHidden(true)
            ColorWheelPad(model: model, wheel: wheel)
            BSlider(value: Binding(get: { model.adjustLook().effects[wheel].light }, set: { v in
                let v: Double = abs(v) < 0.03 ? 0 : v
                if v == 0, point.light != 0 { UISelectionFeedbackGenerator().selectionChanged() }
                model.editLook { $0.effects[wheel].light = v }
            }), in: -1...1, onEditingChanged: { on in
                sliding = on
                if on { model.lookEditBegan() } else { model.lookEditEnded() }
            })
            .track(Self.trackColors)
            .doubleTapReset { model.setWheel(wheel) { $0.light = 0 } }
            .accessibilityLabel(Text(verbatim: loc(wheel.title) + ", " + loc("Brightness")))
        }
    }
}

/// One wheel: hues around the rim, fading into the middle, and a dot where it is set. A drag may start anywhere on it and
/// moves the dot slower than the finger, so small changes are easy and the finger isn't on what it changes.
private struct ColorWheelPad: View {
    @ObservedObject var model: EditorModel
    let wheel: ColorWheel
    @State private var drag: WheelDrag?

    private static let turn: Double = WheelDrag.turn
    private static let dot: CGFloat = 14

    /// SwiftUI goes around clockwise from the right.
    private static let hues: [Color] = (0...24).map { k in
        let hue: Double = (720 - Double(k) * 15 - turn).truncatingRemainder(dividingBy: 360)
        return Color(hue: hue / 360, saturation: 0.78, brightness: 0.92)
    }

    private var point: WheelPoint { model.adjustLook().effects[wheel] }

    var body: some View {
        GeometryReader { g in
            let side: CGFloat = min(g.size.width, g.size.height)
            let reach: CGFloat = max(side / 2 - Self.dot / 2, 1)
            let at: CGPoint = WheelDrag.shown(point)
            ZStack {
                Circle().fill(AngularGradient(colors: Self.hues, center: .center))
                Circle().fill(RadialGradient(colors: [Theme.panel2, Theme.panel2.opacity(0.74), Theme.panel2.opacity(0)],
                                             center: .center, startRadius: 0, endRadius: side / 2))
                Circle().strokeBorder(.white.opacity(0.14), lineWidth: 1)
                // the middle, to find the way back
                Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1).frame(width: Self.dot + 6, height: Self.dot + 6)
                Circle().fill(.white)
                    .frame(width: Self.dot, height: Self.dot)
                    .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                    .scaleEffect(drag == nil ? 1 : 1.2)
                    .offset(x: at.x * reach, y: -at.y * reach)
            }
            .frame(width: side, height: side)
            .contentShape(Circle())
            .gesture(SidewaysPan(anyWay: true, changed: { _, here in moved(here, reach) }, ended: { ended() }))
            .onTapGesture(count: 2) {
                model.setWheel(wheel) { $0 = WheelPoint() }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
            .animation(.snappy(duration: 0.15), value: drag == nil)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(loc(wheel.title))
        .accessibilityValue(spoken)
        .accessibilityAdjustableAction { dir in
            model.setWheel(wheel) { $0 = $0.stronger(dir == .increment ? 0.1 : -0.1) }
        }
        .accessibilityActions {
            ForEach(WheelPoint.names, id: \.hue) { n in
                Button(loc(n.title)) { model.setWheel(wheel) { $0 = $0.towards(n.hue) } }
            }
            Button(loc("Reset")) { model.setWheel(wheel) { $0 = WheelPoint() } }
        }
    }

    private var spoken: Text {
        let p = point
        let percent = Int((p.amount * 100).rounded())
        return Text(verbatim: percent == 0 ? "0 %" : loc(p.name) + ", \(percent) %")
    }

    private func moved(_ here: CGPoint, _ reach: CGFloat) {
        guard var d = drag else {
            model.lookEditBegan()
            drag = WheelDrag(from: point, finger: here)
            return
        }
        if d.moved(to: here, reach: reach) { UISelectionFeedbackGenerator().selectionChanged() }
        drag = d
        model.editLook { $0.effects[wheel] = d.point($0.effects[wheel]) }
    }

    private func ended() {
        guard drag != nil else { return }
        drag = nil
        model.lookEditEnded()
    }
}

/// A finger moving a wheel's dot. On the wheel as drawn: x right, y up, 1 = the rim.
struct WheelDrag {
    /// How far the dot goes for the finger's way.
    static let pace: CGFloat = 0.45
    /// The dot catches in the middle this close to it.
    static let catching: CGFloat = 0.07
    /// Red sits where a vectorscope has it, a little left of the top.
    static let turn: Double = 103

    private var finger: CGPoint
    /// Where the finger has brought the dot, before it catches in the middle.
    private var raw: CGPoint
    private(set) var caught: Bool

    init(from p: WheelPoint, finger: CGPoint) {
        self.finger = finger
        raw = Self.shown(p)
        caught = p.amount == 0
    }

    /// The finger is here now (`reach`: points from the middle to the rim). True when the dot has just caught in the middle.
    mutating func moved(to here: CGPoint, reach: CGFloat) -> Bool {
        raw.x += (here.x - finger.x) * Self.pace / reach
        raw.y -= (here.y - finger.y) * Self.pace / reach
        finger = here
        // past the rim it slides along it, and comes back as soon as the finger does
        let r: CGFloat = hypot(raw.x, raw.y)
        if r > 1 { raw = CGPoint(x: raw.x / r, y: raw.y / r) }
        let was = caught
        caught = r < Self.catching
        return caught && !was
    }

    /// The wheel's setting for where the dot is, with the brightness it has.
    func point(_ p: WheelPoint) -> WheelPoint {
        if caught { return WheelPoint(light: p.light) }
        let a: Double = -Self.turn * .pi / 180
        let x = Double(raw.x), y = Double(raw.y)
        return p.color(x * cos(a) - y * sin(a), x * sin(a) + y * cos(a))
    }

    /// Where a setting's dot is drawn.
    static func shown(_ p: WheelPoint) -> CGPoint {
        let a: Double = turn * .pi / 180
        return CGPoint(x: p.x * cos(a) - p.y * sin(a), y: p.x * sin(a) + p.y * cos(a))
    }
}

// MARK: Without dragging (VoiceOver)

extension WheelPoint {
    /// The colors by name, by their hue.
    static let names: [(title: String, hue: Double)] = [("Red", 0), ("Yellow", 60), ("Green", 120), ("Aqua", 180), ("Blue", 240), ("Magenta", 300)]

    /// The name nearest to its hue.
    var name: String { Self.names[Int((hue / 60).rounded()) % 6].title }

    /// A step towards a color.
    func towards(_ hue: Double, by step: Double = 0.1) -> WheelPoint {
        let a: Double = hue * .pi / 180
        return color(x + cos(a) * step, y + sin(a) * step).tidy
    }

    /// More or less of the color it has.
    func stronger(_ step: Double) -> WheelPoint {
        guard amount > 0 else { return self }
        return color(hue: hue, amount: min(max(amount + step, 0), 1)).tidy
    }

    /// Back in the middle when it is all but there.
    private var tidy: WheelPoint { amount < 0.02 ? WheelPoint(light: light) : self }
}

extension EditorModel {
    /// One change of a wheel as one undo step.
    func setWheel(_ wheel: ColorWheel, _ change: (inout WheelPoint) -> Void) {
        lookEditBegan()
        editLook { change(&$0.effects[wheel]) }
        lookEditEnded()
    }
}
