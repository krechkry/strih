import SwiftUI

/// The app's slider. Drawn here instead of SwiftUI's `Slider` so a double tap can reset it:
/// the system slider swallows taps before any gesture (SwiftUI's or a UIKit recognizer) sees them.
/// Dragging is relative, like the system one: a touch never makes the value jump, only movement changes it.
/// Only a sideways drag grabs it, so a panel full of sliders still scrolls up and down over them.
struct BSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var onEditingChanged: (Bool) -> Void = { _ in }
    var color: Color = Theme.accent
    /// A track that shows what each position gives (a color slider's hues, say) instead of the usual fill.
    var trackColors: [Color]? = nil
    /// The value is keyframed and the playhead is on its keyframe: the handle is lime inside.
    var keyed = false

    @Environment(\.sliderReset) private var reset
    @Environment(\.isEnabled) private var enabled
    @State private var startValue: Double?
    @State private var editing = false
    /// The newest binding and callback. The pan is a UIKit recognizer whose closures can be the ones from when
    /// the slider first appeared; going through this box they always reach the current ones. (Without it a
    /// callback that captured a value, like the sound panel's volume, wrote back the old value on letting go:
    /// the volume jumped back to 100 %.)
    @State private var live = Live()

    private final class Live {
        var value: Binding<Double>?
        var onEditingChanged: (Bool) -> Void = { _ in }

        func update(_ v: Binding<Double>, _ e: @escaping (Bool) -> Void) {
            value = v
            onEditingChanged = e
        }
    }

    init(value: Binding<Double>, in range: ClosedRange<Double>, onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
        _value = value
        self.range = range
        self.onEditingChanged = onEditingChanged
    }

    /// The track drawn with the values along it (left to right).
    func track(_ colors: [Color]) -> BSlider {
        var s = self
        s.trackColors = colors
        return s
    }

    /// Lime handle: the value is keyframed here.
    func keyed(_ on: Bool) -> BSlider {
        var s = self
        s.keyed = on
        return s
    }

    /// Same call as `Slider.tint`, so existing chains keep reading the same.
    func tint(_ c: Color) -> BSlider {
        var s = self
        s.color = c
        return s
    }

    /// Mac (block 25b): sized like a Mac slider and growing with Control size; iPhone and iPad as they always were.
    @Environment(\.mac) private var mac
    private var thumb: CGFloat { Device.mac ? mac.sliderThumb : 28 }
    private var line: CGFloat { Device.mac ? mac.pt(3) : 4 }
    private var height: CGFloat { Device.mac ? mac.pt(22) : 34 }

    var body: some View {
        let _ = live.update($value, onEditingChanged)
        GeometryReader { g in
            let w = max(1, g.size.width - thumb)
            let span = max(range.upperBound - range.lowerBound, 1e-9)
            let f = CGFloat((min(max(value, range.lowerBound), range.upperBound) - range.lowerBound) / span)
            let x = thumb / 2 + f * w
            ZStack(alignment: .leading) {
                if let trackColors {
                    Capsule().fill(LinearGradient(colors: trackColors, startPoint: .leading, endPoint: .trailing))
                        .frame(height: Device.mac ? line * 2 : 8)
                        .padding(.horizontal, thumb / 2)
                } else {
                    Capsule().fill(Color.white.opacity(0.16)).frame(height: line)
                        .padding(.horizontal, thumb / 2)
                    Capsule().fill(color).frame(width: max(0, x - thumb / 2), height: line)
                        .offset(x: thumb / 2)
                }
                Circle().fill(.white)
                    .overlay { if keyed { Circle().fill(Theme.accent).padding(Device.mac ? thumb * 0.2 : 4) } }
                    .frame(width: thumb, height: thumb)
                    .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                    .scaleEffect(editing ? 1.08 : 1)
                    .offset(x: x - thumb / 2)
            }
            .frame(height: g.size.height)
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.4)
            // a sideways drag moves it; an up / down swipe is left to the panel, which scrolls
            .gesture(SidewaysPan(changed: { [live] start, here in
                guard enabled, let b = live.value else { return }
                if startValue == nil {
                    startValue = b.wrappedValue
                    editing = true
                    live.onEditingChanged(true)
                }
                let v = (startValue ?? b.wrappedValue) + Double((here.x - start.x) / w) * span
                b.wrappedValue = min(max(v, range.lowerBound), range.upperBound)
            }, ended: { [live] in
                if editing {
                    editing = false
                    live.onEditingChanged(false)
                }
                startValue = nil
            }))
            // a double tap resets it
            .onTapGesture(count: 2) {
                guard enabled, let reset else { return }
                reset.action()
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
            .animation(.snappy(duration: 0.15), value: editing)
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityValue(Text(verbatim: "\(Int(((value - range.lowerBound) / max(range.upperBound - range.lowerBound, 1e-9) * 100).rounded())) %"))
        .accessibilityAdjustableAction { dir in
            let step = (range.upperBound - range.lowerBound) / 20
            onEditingChanged(true)
            value = min(max(value + (dir == .increment ? step : -step), range.lowerBound), range.upperBound)
            onEditingChanged(false)
        }
    }
}

struct SliderReset {
    let action: () -> Void
}

private struct SliderResetKey: EnvironmentKey {
    static let defaultValue: SliderReset? = nil
}

extension EnvironmentValues {
    var sliderReset: SliderReset? {
        get { self[SliderResetKey.self] }
        set { self[SliderResetKey.self] = newValue }
    }
}

extension View {
    /// Double tap on a slider (BSlider): back to its default.
    func doubleTapReset(_ reset: @escaping () -> Void) -> some View {
        environment(\.sliderReset, SliderReset(action: reset))
    }

    /// Double tap on a number label: the same reset as its slider.
    func doubleTapNumberReset(_ reset: @escaping () -> Void) -> some View {
        contentShape(Rectangle())
            .onTapGesture(count: 2) {
                reset()
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
    }
}

extension View {
    /// A value readout that is keyframed at the playhead: on a lime capsule (give it dark text).
    func keyedValue(_ on: Bool) -> some View {
        padding(.horizontal, on ? 8 : 0)
            .padding(.vertical, on ? 1 : 0)
            .background(on ? Theme.accent : Color.clear, in: Capsule())
    }
}
