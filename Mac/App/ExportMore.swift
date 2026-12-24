import SwiftUI
@testable import Bombocut

/// What an export can be set to by hand, the same as on the iPhone.
enum Own {
    /// `ExportJob.side` for a size to the pixel.
    static let pixels = -1
    static let sides = [144, 240, 360, 480] + VideoSize.sides
    private static let usual: [Double] = [12, 15, 23.976, 24, 25, 29.97, 30, 48, 50, 59.94, 60, 120]
    /// `now`: one that was written, it is in the list too.
    static func rates(with now: Double) -> [Double] { now > 0 && !usual.contains(now) ? (usual + [now]).sorted() : usual }
    /// Megabits a second: from a tenth to two hundred, small numbers finer.
    static let data = DialScale(place: { log(min(max($0, 0.1), 200) / 0.1) / log(2000) }, value: { ((0.1 * pow(2000, min(max($0, 0), 1))) * 10).rounded() / 10 })
}

/// A number to write, in a small box.
struct NumberBox: View {
    let name: String, value: Double, range: ClosedRange<Double>
    var digits = 0
    let set: (Double) -> Void
    @State private var text = ""
    @FocusState private var typing: Bool
    private var shown: String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: Tongue.czech ? "cs" : "en")
        (f.usesGroupingSeparator, f.minimumFractionDigits, f.maximumFractionDigits) = (false, 0, digits)
        return f.string(from: value as NSNumber) ?? ""
    }
    private func keep() {
        let v = Double(text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
        if let v, v.isFinite, text != shown { set(min(max(v, range.lowerBound), range.upperBound)) }
        text = shown
    }
    var body: some View {
        TextField("", text: $text).textFieldStyle(.plain).multilineTextAlignment(.center).font(.system(size: 12).monospacedDigit()).focused($typing)
            .padding(.horizontal, 5).frame(width: 62, height: 22)
            .background(RoundedRectangle(cornerRadius: 5).fill(typing ? Ink.control : .clear)).overlay(RoundedRectangle(cornerRadius: 5).stroke(typing ? Ink.pick : Ink.line))
            .onAppear { text = shown }.onChange(of: value) { _, _ in if !typing { text = shown } }
            .onSubmit { typing = false }.onChange(of: typing) { _, on in if !on { keep() } }
            .accessibilityLabel(name).accessibilityValue(text)
    }
}

/// Width and height to the pixel.
struct OwnPixels: View {
    @Bindable var e: ExportJob
    let shape: Canvas
    private var fits: Bool { abs(Double(e.wide) / Double(max(e.high, 1)) - shape.aspect) <= 0.01 }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Color.clear.frame(width: 84, height: 1)
                NumberBox(name: L("Width", "Šířka"), value: Double(e.wide), range: 16...8192) { e.wide = Int(Canvas.even($0)) }
                Text(verbatim: "×").foregroundStyle(Ink.soft)
                NumberBox(name: L("Height", "Výška"), value: Double(e.high), range: 16...8192) { e.high = Int(Canvas.even($0)) }
                if !fits { Button(L("As the video", "Podle videa")) { e.high = Int(Canvas.even(Double(e.wide) / shape.aspect)) }.buttonStyle(Plain()) }
                Spacer(minLength: 0)
            }
            if !fits {
                Text(L("Another shape than the video (\(shape.label)). Clips fit or fill this picture instead.", "Jiný tvar, než má video (\(shape.label)). Klipy se vejdou do tohohle obrazu, nebo ho vyplní."))
                    .font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true).padding(.leading, 92)
            }
        }
    }
}

/// Files that are damaged: the video can be made without them.
struct MissingNote: View {
    let e: ExportJob
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Ink.warn)
            VStack(alignment: .leading, spacing: 3) {
                Text(L("Something will be missing in the video, the files are damaged:", "Něco bude ve videu chybět, soubory jsou poškozené:")).foregroundStyle(Ink.text)
                ForEach(e.missing.prefix(5), id: \.self) { Text($0).foregroundStyle(Ink.soft) }
                if e.missing.count > 5 { Text(L("and \(e.missing.count - 5) more", "a další: \(e.missing.count - 5)")).foregroundStyle(Ink.soft) }
                Text(L("Add them again and they will be there.", "Když je přidáš znovu, ve videu budou.")).foregroundStyle(Ink.soft)
            }
        }.font(.small).fixedSize(horizontal: false, vertical: true).padding(.top, 12).accessibilityElement(children: .combine)
    }
}
