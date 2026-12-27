import SwiftUI
import AVFoundation

// MARK: Preview with direct manipulation

/// Canvas preview. One finger moves, two fingers scale and turn around the fingers (with snapping).
/// Tap = play / pause (on a text: type in it), double-tap = fullscreen.
/// Every layer has the canvas size fixed, so a clip zoomed far past the canvas can't push the layout around.
struct PreviewArea: View {
    @ObservedObject var model: EditorModel
    @State private var grab: Grab?
    @State private var grabStart: CGRect = .zero
    @State private var pulse: (icon: String, id: Int)?
    @AppStorage("safeZone") private var safeZone = SafeZone.reels
    @AppStorage("safeZoneAlways") private var safeZoneAlways = false
    @AppStorage("guidesOn") private var guidesOn = false
    @AppStorage("guides") private var guideList = "thirds"
    @AppStorage("guideFrame") private var guideFrame = GuideFrame.off

    private enum Grab { case move, corner(Int), draw }

    // Looking closer while a panel is open: pinch to zoom the view (not the edit), drag to move around.
    @State private var viewZoom: CGFloat = 1
    @State private var anchorDragging = false
    @State private var zoomBase: CGFloat = 1
    @State private var viewOffset: CGSize = .zero
    @State private var panBase: CGSize = .zero
    @State private var pinching = false
    @State private var dragIsPan: Bool?
    /// Captions > Layout: this drag grabbed the captions (nil until it starts).
    @State private var dragMovesCaptions: Bool?
    /// A pinch that started while the captions were held: it sizes them (not the view) until it ends.
    @State private var pinchSizesCaptions = false
    /// Fingers on the preview with nothing selected: they zoom and move the view (the view when they began).
    @State private var viewGrab: (zoom: CGFloat, offset: CGSize)?
    @State private var stroke: [CGPoint] = []      // the stroke being painted (canvas points)
    @State private var censorGrab: CGRect?        // Censor Blur: the area when the drag began
    @State private var areaGrab: ClipTransform?   // an adjustment layer's area when the drag began (iOS 1.5.2 28)
    @State private var cropGrab: CropRect?          // Crop: the crop when the drag began
    @State private var zoomGrab: CGPoint?           // AutoZoom: the focus point when the drag began
    @State private var zoomCorner: CGPoint?         // AutoZoom: the tight frame's corner when the drag began
    @State private var zoomGuides: Set<Guide> = []  // AutoZoom: the canvas lines the framing snapped to
    @State private var cropGuides: [CropSnapLine] = []  // Crop: the picture's edges and middle the crop snapped to
    @State private var dropAt: CGPoint?             // Eyedropper: where the finger is
    @State private var curveStroke: [CGPoint] = []  // Crop > Curve > Draw: the stroke being drawn (screen points)
    @State private var curveFinger = CurveFinger()  // Crop > Curve: the finger, a tap or a drag
    @State private var curveGrab: CurveGrab?        // what it drags
    @State private var curvePick: CurvePick?        // the picked point
    /// Crop > Curve (iOS 1.5.2 30): one finger draws the outline (true) or moves points and shapes (false, Points).
    @AppStorage("curveDraws") private var curveDraws = true
    /// Two fingers are zooming or moving the view (iOS 1.5.2 30): the one-finger tools under them hold still.
    @State private var twoFingers = false
    @State private var fingersFrom: CGPoint = .zero  // where the two fingers were when they began (canvas points)

    var body: some View {
        GeometryReader { geo in
            let a = model.project.canvas.aspect
            let w = min(geo.size.width, geo.size.height * a)
            let h = w / a
            let canvas = CGSize(width: w, height: h)

            ZStack {
                ZStack {
                    layer(canvas) { media(canvas).clipShape(RoundedRectangle(cornerRadius: 6)) }
                    // the boxes and tools over the picture follow the playhead (on `model.clock` since 1.5,
                    // so a playback tick redraws them, not the picture's view or the rest of the editor)
                    PlayheadReader(clock: model.clock) { _ in
                        layer(canvas) { selectionBox(canvas) }
                        layer(canvas) { stackBox(canvas) }
                        layer(canvas) { overlayBox(canvas) }
                        layer(canvas) { frameGuides(canvas) }
                        layer(canvas) { safeZoneLayer(canvas) }
                        layer(canvas) { captionBox(canvas) }
                        layer(canvas) { guides(canvas) }
                        layer(canvas) { readout }
                    }
                }
                .scaleEffect(viewZoom)
                .offset(viewOffset)
                .frame(width: w, height: h)
                PlayheadReader(clock: model.clock) { _ in editingLayers(canvas, area: geo.size) }
                if let p = pulse { layer(canvas) { PlayPulse(icon: p.icon).id(p.id) } }
            }
            .frame(width: w, height: h)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
            .gesture(viewFingers(canvas, area: geo.size))
        }
        .overlay(alignment: .topLeading) { bypassEye }
        .clipped()
        // the zoom stays when something gets selected or a panel closes (iOS 1.5.2 30): the fingers then move what
        // is selected, one to one at any zoom; tap off it in the timeline and pinch out to see it all again
        .onChange(of: model.fullscreen) { resetViewZoom() }
        // picking what to track: the box is drawn on the whole picture. On a zoomed one it landed (and tracked)
        // somewhere else than under the finger (audit 1.5.2)
        .onChange(of: model.trackPick) { _, on in if on { resetViewZoom() } }
    }

    // MARK: Eyedropper

    /// Picking a color off the video: drag on it, a loupe shows the color under the finger, lift to keep it.
    private func eyedropperLayer(_ canvas: CGSize) -> some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in dropAt = v.location }
                    .onEnded { v in
                        let c = sampleColor(v.location, canvas)
                        dropAt = nil
                        model.finishEyedropper(c)
                        if c != nil { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                    })
            if let p = dropAt, let c = sampleColor(p, canvas) {
                ZStack {
                    Circle().fill(c.color)
                        .frame(width: 58, height: 58)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 3))
                        .shadow(color: .black.opacity(0.5), radius: 5)
                        .position(x: p.x, y: max(30, p.y - 70))
                    Circle().strokeBorder(.white, lineWidth: 2)
                        .frame(width: 14, height: 14)
                        .shadow(color: .black.opacity(0.6), radius: 1)
                        .position(p)
                }
                .allowsHitTesting(false)
            }
            HStack(spacing: 8) {
                Image(systemName: "eyedropper").font(.system(size: 13, weight: .bold))
                Text(model.eyedropperFrame == nil ? loc("Getting the frame…") : loc("Drag on the video to pick a color"))
                    .font(.footnote.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
                Button { model.finishEyedropper(nil) } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .heavy))
                        .frame(width: 26, height: 26)
                        .background(.white.opacity(0.2), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(loc("Cancel"))
            }
            .foregroundStyle(.white)
            .padding(.leading, 12).padding(.trailing, 4).frame(height: 34)
            .background(.black.opacity(0.7), in: Capsule())
            .padding(.top, 8)
            .opacity(dropAt == nil ? 1 : 0)
        }
    }

    /// The color of the grabbed frame under a point on the (zoomed) preview.
    private func sampleColor(_ p: CGPoint, _ canvas: CGSize) -> RGBA? {
        guard let f = model.eyedropperFrame else { return nil }
        let q = contentPoint(p, canvas)
        return f.color(u: Double(q.x / max(canvas.width, 1)), v: Double(q.y / max(canvas.height, 1)))
    }

    /// Two-finger zoom of the view while a panel is open: everywhere, except while painting a mask, picking a
    /// track box or analysing. (With no panel open the touch surface zooms the view itself.)
    private var viewFingersFree: Bool {
        // (an ellipse crop takes two fingers to size it)
        let shapeCrop = model.cropPanelOpen && model.editedCrop?.kind == .ellipse
        return model.previewScrubs && !model.maskPaint && !model.trackPick && model.analysis == nil && !shapeCrop
    }

    /// Touch handling and the tools drawn over the picture (crop, AutoZoom, mask, track pick, analysis, scrub bar).
    @ViewBuilder
    private func editingLayers(_ canvas: CGSize, area: CGSize) -> some View {
        // the picture's size, kept current also while tracking (the live box and the box to fix are worked out
        // with it; a stale size put them in the wrong spot)
        Color.clear.frame(width: 0, height: 0)
            .onAppear { model.pickCanvas = canvas }
            .onChange(of: canvas) { _, c in model.pickCanvas = c }
        if model.eyedropper != nil {
            layer(canvas) { eyedropperLayer(canvas) }
        } else if !model.trackPick && model.analysis == nil && !model.maskPaint {
            touchLayer(canvas, area: area)
        }
        if model.trackPick { layer(canvas) { pickOverlay(canvas) } }
        if model.maskPaint && model.analysis == nil { layer(canvas) { paintOverlay(canvas) } }
        if model.cropPanelOpen && !model.isPlaying && model.analysis == nil { cropLayer(canvas, area: area) }
        if model.censorPanelOpen && !model.isPlaying && model.analysis == nil { censorLayer(canvas) }
        if model.areaPanelOpen && !model.isPlaying && model.analysis == nil { areaLayer(canvas) }
        if model.transformPanelOpen && model.transformTab == .transform && !model.isPlaying && model.analysis == nil
            && model.transformOnScreen {
            layer(canvas) { anchorCross(canvas) }
        }
        if model.autoZoomPanelOpen && !model.isPlaying && model.analysis == nil { autoZoomLayer(canvas) }
        if (model.trackPanelOpen || model.pinPanelOpen) && !model.isPlaying && model.analysis == nil && !model.trackPick
            && model.live == nil && model.trimView == nil {
            // the Track panel: the path around the playhead, and the points on this frame
            layer(canvas) {
                PlayheadReader(clock: model.clock) { _ in
                    if let s = model.trackPanelScene(canvas) { TrackMarks(scene: s.scene, map: s.map) }
                }
            }
            .allowsHitTesting(false)
        }
        if let a = model.analysis {
            layer(canvas) {
                if model.trackingLive { trackingLive(a, canvas) } else { analysisOverlay(a) }
            }
            .helperAnchor(HelperAnchor.editorWorking)
        }
        if let r = model.scrubRange { layer(canvas) { scrubBar(r, canvas) } }
    }

    @ViewBuilder
    private func touchLayer(_ canvas: CGSize, area: CGSize) -> some View {
        if model.previewScrubs {
            // zoomed in, the picture spills past the canvas: the whole area takes the fingers
            let zoomed: Bool = viewZoom > 1.01
            let size: CGSize = zoomed ? area : canvas
            scrubSurface(canvas, area: area).frame(width: size.width, height: size.height)
        } else {
            // zoomed in, the picture spills past the canvas: the whole area takes the fingers (iOS 1.5.2 30)
            let zoomed: Bool = viewZoom > 1.01
            let size: CGSize = zoomed ? area : canvas
            touch(canvas, area: area, inset: zoomed ? CGSize(width: (area.width - canvas.width) / 2,
                                                             height: (area.height - canvas.height) / 2) : .zero)
                .frame(width: size.width, height: size.height)
        }
    }

    @ViewBuilder
    private func cropLayer(_ canvas: CGSize, area: CGSize) -> some View {
        if let st = model.selectedStack, model.playheadInSelectedStack {
            let crop = model.editedCrop
            layer(canvas) { cropEditor(canvas, area: area, toCanvas: Self.stackMap(model.stackTransformNow(st), canvas, flip: crop.flipScale),
                                       crop: crop ?? CropRect()) }
        } else if let i = model.selectedIndex, model.playheadInSelected {
            // with keyframes: the crop at the playhead
            layer(canvas) { cropEditor(canvas, area: area, toCanvas: model.sourceToCanvas(i, canvas: canvas),
                                       crop: model.editedCrop ?? CropRect()) }
        } else if let o = croppedOverlay {
            // with keyframes: the crop at the playhead
            layer(canvas) { cropEditor(canvas, area: area, toCanvas: overlayMap(o, canvas), crop: model.editedCrop ?? CropRect()) }
        }
    }

    /// An adjustment layer's drawn area (iOS 1.5.2 28) while its Area panel is open: drag inside to move it, a
    /// corner to size it (the opposite corner stays). Where it shows at the playhead (keyframes, Track).
    @ViewBuilder
    private func areaLayer(_ canvas: CGSize) -> some View {
        if let i = model.selectedAdjustmentIndex, let area = model.project.overlays[i].area, area.shape.drawn,
           let t = model.areaShownNow {
            let o = model.project.overlays[i]
            if model.currentTime >= o.start - 0.01 && model.currentTime < o.end + 0.01 {
                layer(canvas) { areaFrame(canvas, t, ellipse: area.shape == .ellipse) }
            }
        }
    }

    private func areaFrame(_ canvas: CGSize, _ t: ClipTransform, ellipse: Bool) -> some View {
        let W = canvas.width, H = canvas.height
        let toScreen = cropScreen(.identity, canvas)
        let cs = t.corners(W, H, canvas: canvas)
        let screen = cs.map { $0.applying(toScreen) }
        let box = t.onCanvas(W, H, canvas: canvas).concatenating(toScreen)
        let unit = CGRect(x: -W / 2, y: -H / 2, width: W, height: H)
        func outline() -> Path { (ellipse ? Path(ellipseIn: unit) : Path(unit)).applying(box) }
        /// k: 0...3 a corner (top-left clockwise), nil: the whole area.
        func drag(_ k: Int?) -> _EndedGesture<_ChangedGesture<DragGesture>> {
            DragGesture(minimumDistance: 0)
                .onChanged { v in
                    if areaGrab == nil { areaGrab = t; model.liveEditBegan() }
                    guard let g = areaGrab else { return }
                    let a = contentPoint(v.startLocation, canvas), q = contentPoint(v.location, canvas)
                    var n = g
                    if let k {
                        // the opposite corner stays where it was; the area turns with its rotation
                        let c0 = g.corners(W, H, canvas: canvas)
                        let opp = c0[(k + 2) % 4]
                        let dx = Double(q.x - opp.x), dy = Double(q.y - opp.y)
                        let cr = cos(-g.rotation), sr = sin(-g.rotation)
                        let lx = abs(dx * cr - dy * sr), ly = abs(dx * sr + dy * cr)
                        let s = max(abs(g.scale), 0.01)
                        n.stretchX = max(lx, 12) / (Double(W) * s)
                        n.stretchY = max(ly, 12) / (Double(H) * s)
                        n.x = (Double(opp.x) + dx / 2 - Double(W) / 2) / Double(W)
                        n.y = (Double(opp.y) + dy / 2 - Double(H) / 2) / Double(H)
                    } else {
                        n.x = g.x + Double(q.x - a.x) / Double(W)
                        n.y = g.y + Double(q.y - a.y) / Double(H)
                    }
                    model.moveArea(to: n)
                }
                .onEnded { _ in areaGrab = nil; model.liveEditEnded() }
        }
        return ZStack(alignment: .topLeading) {
            outline().fill(Color.white.opacity(0.001)).gesture(drag(nil))
            outline().stroke(Theme.accent, lineWidth: 2.5).allowsHitTesting(false)
            if ellipse {
                Path { q in q.addLines(screen); q.closeSubpath() }
                    .stroke(.white.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .allowsHitTesting(false)
            }
            ForEach(0..<4, id: \.self) { k in
                Circle().fill(Theme.accent).frame(width: 18, height: 18)
                    .overlay(Circle().strokeBorder(.black.opacity(0.4), lineWidth: 1))
                    .shadow(color: .black.opacity(0.4), radius: 3)
                    .contentShape(Rectangle().inset(by: -14))
                    .position(screen[k])
                    .gesture(drag(k))
            }
        }
        .frame(width: canvas.width, height: canvas.height, alignment: .topLeading)
    }

    /// Censor Blur's areas on the selected clip or layer: the drawn area to move and resize, the faces it covers.
    @ViewBuilder
    private func censorLayer(_ canvas: CGSize) -> some View {
        if let c = model.editedCensor {
            if model.selectedAdjustmentIndex != nil {
                // an adjustment layer (iOS 1.5.2 28): the area is on the finished frame
                layer(canvas) { censorFrame(canvas, toCanvas: CGAffineTransform(scaleX: canvas.width, y: canvas.height), c) }
            } else if model.selectedOverlayIndex == nil, let i = model.selectedIndex, model.playheadInSelected {
                layer(canvas) { censorFrame(canvas, toCanvas: model.sourceToCanvas(i, canvas: canvas), c) }
            } else if let o = croppedOverlay {
                layer(canvas) { censorFrame(canvas, toCanvas: overlayMap(o, canvas), c) }
            }
        }
    }

    /// The drawn area (where it is at the playhead, followed or not) with a handle on each corner: drag inside to
    /// move it, a corner to resize it. With a target of its own (iOS 1.5 11) the target is a second, dashed white
    /// box with its own handles: put it on what to follow. The faces it covers are outlined, nothing to drag there.
    private func censorFrame(_ canvas: CGSize, toCanvas: CGAffineTransform, _ c: CensorFX) -> some View {
        let toScreen = cropScreen(toCanvas, canvas)
        let toSource = toCanvas.inverted()
        let now = model.censorSourceNow, file = model.censorFile
        let r = c.areaBox(at: now, file: file)
        let target = c.targetBox(at: now, file: file)
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y).applying(toScreen) }
        func source(_ p: CGPoint) -> CGPoint { contentPoint(p, canvas).applying(toSource) }
        func corners(_ b: CGRect) -> [CGPoint] {
            [pt(b.minX, b.minY), pt(b.maxX, b.minY), pt(b.maxX, b.maxY), pt(b.minX, b.maxY)]
        }
        func outline(_ b: CGRect, ellipse: Bool) -> Path {
            (ellipse ? Path(ellipseIn: b) : Path(b)).applying(toScreen)
        }
        /// k: 0...3 a corner (top-left clockwise), nil: the whole box.
        func drag(_ b: CGRect, _ k: Int?, move: @escaping (CGRect) -> Void) -> _EndedGesture<_ChangedGesture<DragGesture>> {
            DragGesture(minimumDistance: 0)
                .onChanged { v in
                    if censorGrab == nil { censorGrab = b; model.liveEditBegan() }
                    guard let g = censorGrab else { return }
                    let a = source(v.startLocation), q = source(v.location)
                    let dx = q.x - a.x, dy = q.y - a.y
                    var n = g
                    if let k {
                        var x0 = g.minX, y0 = g.minY, x1 = g.maxX, y1 = g.maxY
                        if k == 0 || k == 3 { x0 += dx } else { x1 += dx }
                        if k == 0 || k == 1 { y0 += dy } else { y1 += dy }
                        n = CGRect(x: min(x0, x1), y: min(y0, y1), width: max(abs(x1 - x0), 0.02), height: max(abs(y1 - y0), 0.02))
                    } else {
                        n = g.offsetBy(dx: dx, dy: dy)
                    }
                    move(n)
                }
                .onEnded { _ in censorGrab = nil; model.liveEditEnded() }
        }
        @ViewBuilder
        func editor(_ b: CGRect, ellipse: Bool, color: Color, dashed: Bool, label: String?,
                    move: @escaping (CGRect) -> Void) -> some View {
            let cs = corners(b)
            outline(b, ellipse: ellipse)
                .fill(Color.white.opacity(0.001))
                .gesture(drag(b, nil, move: move))
            outline(b, ellipse: ellipse)
                .stroke(color, style: StrokeStyle(lineWidth: 2.5, dash: dashed ? [7, 5] : []))
                .allowsHitTesting(false)
            if ellipse {
                Path { q in q.addLines(cs); q.closeSubpath() }
                    .stroke(.white.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .allowsHitTesting(false)
            }
            if let label {
                Text(loc(label)).font(.caption2.weight(.heavy)).foregroundStyle(.black)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(color, in: Capsule())
                    .position(x: (cs[0].x + cs[1].x) / 2, y: min(cs[0].y, cs[1].y) - 12)
                    .allowsHitTesting(false)
            }
            ForEach(0..<4, id: \.self) { k in
                Circle().fill(color).frame(width: 18, height: 18)
                    .overlay(Circle().strokeBorder(.black.opacity(0.4), lineWidth: 1))
                    .shadow(color: .black.opacity(0.4), radius: 3)
                    .contentShape(Rectangle().inset(by: -14))
                    .position(cs[k])
                    .gesture(drag(b, k, move: move))
            }
        }
        return ZStack(alignment: .topLeading) {
            ForEach(Array(c.faceBoxes(at: now, file: file).enumerated()), id: \.offset) { _, b in
                outline(b, ellipse: true)
                    .stroke(Theme.accent.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .allowsHitTesting(false)
            }
            if c.area.drawn {
                editor(r, ellipse: c.area == .ellipse, color: Theme.accent, dashed: false,
                       label: target == nil ? nil : "Area") { model.moveCensorBox($0) }
                if let target {
                    editor(target, ellipse: false, color: .white, dashed: true, label: "Follow") { model.moveCensorTarget($0) }
                }
            }
        }
        .frame(width: canvas.width, height: canvas.height, alignment: .topLeading)
    }

    /// The Crop panel's tab decides what is drawn over the picture: the rectangle, the ellipse or the curve.
    @ViewBuilder
    private func cropEditor(_ canvas: CGSize, area: CGSize, toCanvas: CGAffineTransform, crop c: CropRect) -> some View {
        switch c.kind {
        case .rect: cropFrame(canvas, toCanvas: toCanvas, crop: c)
        case .ellipse: ellipseFrame(canvas, toCanvas: toCanvas, crop: c)
        case .curve: curveFrame(canvas, area: area, toCanvas: toCanvas, crop: c)
        }
    }

    /// The anchor point of what the Transform tab edits, a small crosshair that can be dragged: the pivot moves,
    /// the picture stays.
    @ViewBuilder
    private func anchorCross(_ canvas: CGSize) -> some View {
        if let a = model.anchorOnPreview(canvas: canvas) {
            let W = canvas.width, H = canvas.height
            let p = CGPoint(x: (a.x - W / 2) * viewZoom + W / 2 + viewOffset.width,
                            y: (a.y - H / 2) * viewZoom + H / 2 + viewOffset.height)
            ZStack {
                Circle().stroke(Color.black.opacity(0.55), lineWidth: 4).frame(width: 22, height: 22)
                Circle().stroke(Theme.accent, lineWidth: 2).frame(width: 22, height: 22)
                Rectangle().fill(Theme.accent).frame(width: 2, height: 34)
                Rectangle().fill(Theme.accent).frame(width: 34, height: 2)
            }
            .frame(width: 48, height: 48)
            .contentShape(Rectangle())
            .position(p)
            .gesture(anchorDrag(canvas))
            .accessibilityLabel(loc("Anchor point"))
        }
    }

    private func anchorDrag(_ canvas: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                if !anchorDragging {
                    anchorDragging = true
                    model.lookEditBegan()
                    UISelectionFeedbackGenerator().selectionChanged()
                }
                model.dragAnchor(to: contentPoint(v.location, canvas), canvas: canvas)
            }
            .onEnded { _ in
                anchorDragging = false
                model.lookEditEnded()
            }
    }

    /// The selected media overlay, when the playhead is over it (Crop works on it then).
    private var croppedOverlay: Overlay? {
        guard let oi = model.selectedOverlayIndex else { return nil }
        let o = model.project.overlays[oi]
        let t = model.currentTime
        guard o.isMedia, t >= o.start - 0.01, t < o.end else { return nil }
        return o
    }

    @ViewBuilder
    private func autoZoomLayer(_ canvas: CGSize) -> some View {
        if let st = model.selectedStack, let z = st.autoZoom, model.playheadInSelectedStack {
            layer(canvas) { zoomFrames(canvas, transform: model.stackTransformNow(st), zoom: z) }
        } else if let i = model.selectedIndex, let z = model.project.clips[i].autoZoom, model.playheadInSelected {
            layer(canvas) { zoomFrames(canvas, transform: model.lookAtPlayhead(i).transform, zoom: z) }
        } else if let oi = model.autoZoomLayerIndex, let z = model.project.overlays[oi].autoZoom {
            // a layer (iOS 1.5 26): the framings around the layer as placed now
            let o = model.project.overlays[oi]
            if model.currentTime >= o.start - 0.001 && model.currentTime <= o.end + 0.001 {
                layer(canvas) { zoomFrames(canvas, transform: OverlayStore.shared.shown(o, at: model.currentTime), zoom: z) }
            }
        }
    }

    /// Before / after: hold the eye and every effect and adjustment is off in the preview; let go and they are back.
    @ViewBuilder
    private var bypassEye: some View {
        if model.hasAnyEffects && !model.fullscreen {
            let on = model.effectsBypassed
            Image(systemName: on ? "eye.slash.fill" : "eye")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(on ? .black : .white)
                .frame(width: 40, height: 40)
                .background(on ? Theme.accent : Color.black.opacity(0.5), in: Circle())
                .contentShape(Circle())
                .onLongPressGesture(minimumDuration: 30, maximumDistance: 60, perform: {}, onPressingChanged: { pressing in
                    model.setEffectsBypassed(pressing)
                })
                .padding(6)
                .accessibilityLabel(loc("Hold to see without effects"))
        }
    }

    private func resetViewZoom() {
        withAnimation(.snappy(duration: 0.25)) {
            viewZoom = 1
            viewOffset = .zero
        }
        zoomBase = 1
        panBase = .zero
    }

    /// Moving around a zoomed picture: as far as it reaches past the preview area, never further.
    private func clampedOffset(_ o: CGSize, _ canvas: CGSize, _ area: CGSize) -> CGSize {
        ViewZoom.clamp(o, zoom: viewZoom, canvas: canvas, area: area)
    }

    /// A point on the screen to the same point on the (zoomed) picture.
    private func contentPoint(_ p: CGPoint, _ canvas: CGSize) -> CGPoint {
        ViewZoom.content(p, zoom: viewZoom, offset: viewOffset, canvas: canvas)
    }

    private func layer<V: View>(_ canvas: CGSize, @ViewBuilder _ content: () -> V) -> some View {
        content().frame(width: canvas.width, height: canvas.height)
    }

    /// Tap on the preview: play / pause with a light tap feel and a quick symbol.
    private func tapPlay() {
        guard !model.project.clips.isEmpty else { return }
        model.togglePlay()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let n = (pulse?.id ?? 0) + 1
        pulse = (model.isPlaying ? "play.fill" : "pause.fill", n)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { if pulse?.id == n { pulse = nil } }
    }

    /// A panel is open: drag sideways to scrub, tap to play / pause.
    private func scrubSurface(_ canvas: CGSize, area: CGSize) -> some View {
        let zoomed = viewZoom > 1.01
        // the surface is the canvas, or the whole area while zoomed: back to canvas points
        let inset = zoomed ? CGSize(width: (area.width - canvas.width) / 2, height: (area.height - canvas.height) / 2) : .zero
        return Color.clear
            .contentShape(Rectangle())
            .onTapGesture { p in
                // the end of a hold (before / after) is not a tap
                guard !model.justCompared else { return }
                let q = CGPoint(x: p.x - inset.width, y: p.y - inset.height)
                if !model.tapTitle(contentPoint(q, canvas), canvas: canvas) { tapPlay() }
            }
            .gesture(HoldToCompare { on in model.setEffectsBypassed(on) })
            .gesture(
                // one finger: scrub, or move around while zoomed in
                DragGesture(minimumDistance: 2)
                    .onChanged { v in
                        // Captions > Layout: a finger that lands on the captions moves them
                        if dragMovesCaptions == nil {
                            let q = CGPoint(x: v.startLocation.x - inset.width, y: v.startLocation.y - inset.height)
                            dragMovesCaptions = !pinching && model.captionDragBegan(at: contentPoint(q, canvas), canvas: canvas)
                        }
                        if dragMovesCaptions == true {
                            model.captionDragChanged(CGSize(width: v.translation.width / viewZoom,
                                                            height: v.translation.height / viewZoom), canvas: canvas)
                            return
                        }
                        // AutoZoom: the playhead stays on the frame being framed (Start / End), no scrubbing
                        if dragIsPan == nil { dragIsPan = viewZoom > 1.02 || pinching || model.autoZoomPanelOpen }
                        if dragIsPan == true {
                            guard !pinching else { return }
                            viewOffset = clampedOffset(CGSize(width: panBase.width + v.translation.width,
                                                              height: panBase.height + v.translation.height), canvas, area)
                        } else {
                            model.previewScrub(dx: v.translation.width, width: canvas.width, ended: false)
                        }
                    }
                    .onEnded { v in
                        if dragMovesCaptions == true {
                            dragMovesCaptions = nil
                            model.captionDragEnded()
                            return
                        }
                        dragMovesCaptions = nil
                        if dragIsPan == true {
                            panBase = viewOffset
                        } else {
                            model.previewScrub(dx: v.translation.width, width: canvas.width, ended: true)
                        }
                        dragIsPan = nil
                    }
            )
    }

    /// Two fingers on the preview while a panel is open: look closer (pinch back out to fit). On the whole preview,
    /// so it works over the crop frame, the AutoZoom framings and anything else a panel draws there. Since
    /// iOS 1.5.2 30 it zooms around the fingers and moving both fingers moves the picture, both at once.
    private func viewFingers(_ canvas: CGSize, area: CGSize) -> TwoFingerView {
        TwoFingerView(
            enabled: viewFingersFree,
            began: { p in
                twoFingers = true
                pinching = true
                viewGrab = (viewZoom, viewOffset)
                // (the fingers are told in the whole area's points, the zoom counts in the canvas's)
                fingersFrom = ViewZoom.onCanvas(p, canvas: canvas, area: area)
            },
            changed: { p, spread in
                // holding the captions (Captions > Layout): the pinch sizes them, the view stays
                if dragMovesCaptions == true || pinchSizesCaptions {
                    pinchSizesCaptions = model.captionPinchChanged(spread, canvas: canvas)
                    if pinchSizesCaptions { return }
                }
                guard let s = viewGrab else { return }
                let v = ViewZoom.pinch(zoom0: s.zoom, offset0: s.offset, from: fingersFrom,
                                       to: ViewZoom.onCanvas(p, canvas: canvas, area: area), spread: spread,
                                       canvas: canvas, area: area)
                viewZoom = v.zoom
                viewOffset = v.offset
            },
            ended: {
                twoFingers = false
                pinching = false
                viewGrab = nil
                if pinchSizesCaptions { pinchSizesCaptions = false; return }
                zoomBase = viewZoom
                panBase = viewOffset
                if viewZoom < 1.05 { resetViewZoom() }
            })
    }

    /// Slim position bar while scrubbing from a panel (like Photos, smaller).
    private func scrubBar(_ r: ClosedRange<Double>, _ canvas: CGSize) -> some View {
        let len = max(r.upperBound - r.lowerBound, 0.001)
        let here = min(max(model.currentTime - r.lowerBound, 0), len)
        return VStack {
            Spacer()
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.25))
                    Capsule().fill(Theme.accent).frame(width: max(4, g.size.width * here / len))
                }
            }
            .frame(height: 4)
            .padding(6)
            .background(.black.opacity(0.35), in: Capsule())
            .frame(width: min(canvas.width * 0.7, 220))
            .padding(.bottom, 14)
        }
        .transition(.opacity)
        .allowsHitTesting(false)
    }

    /// No panel open. Something selected: the fingers move, scale and turn it (zoomed in too, the view stays as
    /// it is). Nothing selected: two fingers zoom the view around them and move it (pinch back out to fit), one
    /// finger moves around the zoomed picture; nothing gets moved.
    private func touch(_ canvas: CGSize, area: CGSize, inset: CGSize) -> some View {
        // the surface may be the whole area (zoomed in): its points back to canvas points
        let back = CGAffineTransform(translationX: -inset.width, y: -inset.height)
        func local(_ p: CGPoint) -> CGPoint { p.applying(back) }
        func local(_ g: CGAffineTransform) -> CGAffineTransform { back.inverted().concatenating(g).concatenating(back) }
        return TouchSurface(
            onTap: { p in if !model.tapTitle(contentPoint(local(p), canvas), canvas: canvas) { tapPlay() } },
            onDoubleTap: {
                guard !model.project.clips.isEmpty else { return }
                withAnimation(.easeOut(duration: 0.2)) { model.fullscreen = true }
            },
            onBegan: { p in
                guard !model.project.clips.isEmpty else { return }
                if model.transformTarget {
                    viewGrab = nil
                    model.transformBegan(at: contentPoint(local(p), canvas), canvas: canvas)
                } else {
                    viewGrab = (viewZoom, viewOffset)
                }
            },
            onChanged: { g in
                if let s = viewGrab {
                    moveView(local(g), from: s, canvas, area)
                } else {
                    // the fingers' move on screen, as a move on the (zoomed) picture
                    model.transformChanged(gesture: ViewZoom.onPicture(local(g), zoom: viewZoom, offset: viewOffset, canvas: canvas),
                                           canvas: canvas)
                }
            },
            onEnded: {
                if viewGrab != nil { endViewGrab() } else { model.transformEnded() }
            },
            onHold: { on in model.setEffectsBypassed(on) }
        )
    }

    /// The fingers' move (g, on screen since they touched) applied to the view: its zoom follows their spread, the
    /// picture's middle follows them; never smaller than fit, never past its edges.
    private func moveView(_ g: CGAffineTransform, from s: (zoom: CGFloat, offset: CGSize), _ canvas: CGSize, _ area: CGSize) {
        let k: CGFloat = hypot(g.a, g.b)
        viewZoom = min(max(s.zoom * k, 1), 8)
        let mid = CGPoint(x: canvas.width / 2 + s.offset.width, y: canvas.height / 2 + s.offset.height)
        let moved = mid.applying(g)
        let o = CGSize(width: moved.x - canvas.width / 2, height: moved.y - canvas.height / 2)
        viewOffset = clampedOffset(o, canvas, area)
    }

    private func endViewGrab() {
        viewGrab = nil
        zoomBase = viewZoom
        panBase = viewOffset
        if viewZoom < 1.05 { resetViewZoom() }
    }

    @ViewBuilder
    private func media(_ canvas: CGSize) -> some View {
        ZStack {
            Color.black
            if model.project.clips.isEmpty {
                Text("Add a clip, text or GIF to start").foregroundStyle(Theme.muted).multilineTextAlignment(.center).padding(.horizontal, 12)
            } else {
                PlayerLayerView(player: model.player)
                // (what is around the clip goes along with it: the real picture alone shows that)
                if let l = model.live, let img = l.frame, !model.project.hasBackdrop {
                    LiveFrame(live: l, image: img, canvas: canvas, canvasAspect: model.project.canvas.aspect)
                }
                if let tv = model.trimView {
                    TrimTwoUp(view: tv)
                }
                if let sv = model.slipView {
                    SlipTwoUp(view: sv, canvas: canvas)
                }
            }
            if let e = model.buildError {
                VStack(alignment: .leading, spacing: 4) {
                    Text(e).font(.footnote)
                    if let c = model.errorCode { Text(verbatim: c).font(.caption2).opacity(0.8) }
                }
                    .padding(8)
                    .background(.red.opacity(0.8), in: RoundedRectangle(cornerRadius: 8))
                    .padding(12)
                    .onTapGesture { model.hideNote() }
            }
        }
        .frame(width: canvas.width, height: canvas.height)
    }

    /// Lime outline around the selected clip when it is the one on screen (may reach past the canvas).
    @ViewBuilder
    private func selectionBox(_ canvas: CGSize) -> some View {
        if let i = model.selectedIndex, model.trimView == nil, !model.isPlaying,
           let hit = model.project.clipIndex(at: model.currentTime), hit.index == i {
            let c = model.project.clips[i]
            let t = model.shownTransform(c)
            let base = c.baseFraction(canvasAspect: model.project.canvas.aspect)
            let pts = t.corners(base.width * canvas.width, base.height * canvas.height, canvas: canvas)
            Path { p in
                p.addLines(pts)
                p.closeSubpath()
            }
            .stroke(Theme.accent, lineWidth: 1.5)
            .allowsHitTesting(false)
        }
    }

    /// Lime outline around the selected overlay while the playhead is on it.
    @ViewBuilder
    private func overlayBox(_ canvas: CGSize) -> some View {
        if let i = model.selectedOverlayIndex, !model.isPlaying {
            let o = model.project.overlays[i]
            if model.currentTime >= o.start - 0.01 && model.currentTime < o.end + 0.01 && (!o.isAdjustment || o.hasDrawnArea)
                && !model.areaPanelOpen {
                let base = OverlayRenderer.shared.baseSize(o, canvas: canvas, canvasAspect: model.project.canvas.aspect, at: model.currentTime)
                let t = OverlayStore.shared.shown(o, at: model.currentTime)
                let pts = t.corners(base.width, base.height, canvas: canvas)
                if o.isAdjustment && o.area?.shape == .ellipse {
                    // an adjustment layer's ellipse area (iOS 1.5.2 28)
                    Path(ellipseIn: CGRect(x: -base.width / 2, y: -base.height / 2, width: base.width, height: base.height))
                        .applying(t.onCanvas(base.width, base.height, canvas: canvas))
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                        .allowsHitTesting(false)
                } else {
                    Path { p in
                        p.addLines(pts)
                        p.closeSubpath()
                    }
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                    .allowsHitTesting(false)
                }
            }
        }
    }

    /// An overlay's picture (0...1 across and down, upright) to canvas points, at the playhead.
    private func overlayMap(_ o: Overlay, _ canvas: CGSize) -> CGAffineTransform {
        let base = OverlayRenderer.shared.baseSize(o, canvas: canvas, canvasAspect: model.project.canvas.aspect, at: model.currentTime)
        let t = OverlayStore.shared.shown(o, at: model.currentTime)
        let bw = base.width, bh = base.height
        let flip = o.crop(at: model.currentTime).flipScale
        return CGAffineTransform(scaleX: bw, y: bh)
            .concatenating(CGAffineTransform(translationX: -bw / 2, y: -bh / 2))
            .concatenating(CGAffineTransform(scaleX: flip.x, y: flip.y))
            .concatenating(t.onCanvas(bw, bh, canvas: canvas))
    }

    // MARK: Picking the subject to track


    /// Picking the subject: the preview takes the box; the hint and the buttons live in the panel below
    /// (TrackPickPanel), so only the picture and the clip strip stay in view.
    private func pickOverlay(_ canvas: CGSize) -> some View {
        ZStack {
            Color.black.opacity(model.pickPhase == .adjust ? 0.2 : 0.3)
                .overlay(Theme.accent.opacity(model.pickPhase == .select ? 0.12 : 0))
                .contentShape(Rectangle())
                .gesture(pickGesture(canvas))
            if model.pickPhase == .adjust, let p = model.trackProbe, let map = model.pickMap(canvas) {
                // what it will hold on to
                TrackMarks(scene: TrackScene(look: p.look, weak: p.weak, picking: true), map: map)
            }
            if let r = model.pickRect, r.width > 2 {
                pickBox(r)
            } else if model.pickPhase == .select {
                // what to do, right on the picture (the panel below only has the buttons)
                // just the words (no button look: there is nothing to tap here, the picture itself is the target)
                Label(loc(model.stabilizeOnSubject ? "Tap what should stay in place" : model.pinPickOverlay != nil ? "Select a spot" : "Select subject"),
                      systemImage: "viewfinder")
                    .font(.title3.weight(.bold)).foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 6, y: 1)
                    .allowsHitTesting(false)
            }
            if model.pickPhase == .detecting {
                ProgressView().tint(Theme.accent).scaleEffect(1.3).allowsHitTesting(false)
            }
        }
        .onAppear {
            model.pickCanvas = canvas
            if Demo.mode == "trackpick" {
                model.pickRect = CGRect(x: canvas.width * 0.3, y: canvas.height * 0.33, width: canvas.width * 0.34, height: canvas.height * 0.3)
            }
        }
        .onChange(of: canvas) { _, c in model.pickCanvas = c }
    }

    private func pill(_ title: String, lime: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(loc(title)).font(.subheadline.weight(.bold)).foregroundStyle(lime ? .black : .white)
                .lineLimit(1).fixedSize()
                .padding(.horizontal, lime ? 20 : 14).frame(height: 42)
                .background(lime ? Theme.accent : Theme.panel2, in: Capsule())
        }
    }

    @ViewBuilder
    private func pickBox(_ r: CGRect) -> some View {
        let adjust = model.pickPhase == .adjust
        ZStack {
            Rectangle()
                .stroke(Theme.accent, style: adjust ? StrokeStyle(lineWidth: 2.5) : StrokeStyle(lineWidth: 2.5, dash: [8, 5]))
                .background(Theme.accent.opacity(adjust ? 0.08 : 0.12))
                .frame(width: r.width, height: r.height)
                .position(x: r.midX, y: r.midY)
            if adjust {
                ForEach(0..<4, id: \.self) { k in
                    let p = corner(r, k)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Theme.accent)
                        .frame(width: 14, height: 14)
                        .position(p)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func corner(_ r: CGRect, _ k: Int) -> CGPoint {
        switch k {
        case 0: return CGPoint(x: r.minX, y: r.minY)
        case 1: return CGPoint(x: r.maxX, y: r.minY)
        case 2: return CGPoint(x: r.maxX, y: r.maxY)
        default: return CGPoint(x: r.minX, y: r.maxY)
        }
    }

    /// select: draw a rough box (or tap). adjust: drag inside to move, drag a corner to resize.
    private func pickGesture(_ canvas: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                switch model.pickPhase {
                case .detecting:
                    return
                case .select:
                    let a = v.startLocation, b = v.location
                    model.pickRect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
                    grab = .draw
                case .adjust:
                    guard let r = model.pickRect else { return }
                    if grab == nil {
                        grabStart = r
                        if let k = (0..<4).first(where: { k in
                            let c = corner(r, k)
                            return hypot(c.x - v.startLocation.x, c.y - v.startLocation.y) < 30
                        }) {
                            grab = .corner(k)
                        } else if r.insetBy(dx: -12, dy: -12).contains(v.startLocation) {
                            grab = .move
                        } else {
                            grab = .draw
                        }
                    }
                    let dx = v.translation.width, dy = v.translation.height
                    let s = grabStart
                    var n = s
                    switch grab {
                    case .move?:
                        n = s.offsetBy(dx: dx, dy: dy)
                    case .corner(let k)?:
                        var x0 = s.minX, y0 = s.minY, x1 = s.maxX, y1 = s.maxY
                        if k == 0 || k == 3 { x0 += dx } else { x1 += dx }
                        if k == 0 || k == 1 { y0 += dy } else { y1 += dy }
                        n = CGRect(x: min(x0, x1), y: min(y0, y1), width: max(abs(x1 - x0), 16), height: max(abs(y1 - y0), 16))
                    default:
                        let a = v.startLocation, b = v.location
                        n = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
                    }
                    model.pickRect = n
                    // the box is moving: what was in it says nothing about where it is now
                    if model.trackProbe != nil { model.trackProbe = nil }
                }
            }
            .onEnded { v in
                defer { grab = nil }
                switch model.pickPhase {
                case .select:
                    var r = model.pickRect ?? .zero
                    if r.width < 14 || r.height < 14 {
                        r = CGRect(x: v.location.x - 10, y: v.location.y - 10, width: 20, height: 20)
                    }
                    model.pickRect = r
                    model.detectSubject(rough: r, canvas: canvas) { found in model.pickRect = found; model.probePick() }
                case .adjust:
                    // a fresh rough box drawn while adjusting: find the subject again
                    if case .draw? = grab, let r = model.pickRect, r.width > 14, r.height > 14 {
                        model.detectSubject(rough: r, canvas: canvas) { found in model.pickRect = found; model.probePick() }
                    } else {
                        model.probePick()
                    }
                case .detecting:
                    break
                }
            }
    }

    // MARK: Stacks

    /// Normalized canvas points (top-left origin) to preview points through a Stack's placement.
    static func stackMap(_ t: ClipTransform, _ canvas: CGSize, flip: (x: CGFloat, y: CGFloat) = (1, 1)) -> CGAffineTransform {
        let W = canvas.width, H = canvas.height
        return CGAffineTransform(scaleX: W, y: H)
            .concatenating(CGAffineTransform(translationX: -W / 2, y: -H / 2))
            .concatenating(CGAffineTransform(scaleX: flip.x, y: flip.y))
            .concatenating(t.onCanvas(W, H, canvas: canvas))
    }

    /// The selected Stack's outline while it is on screen.
    @ViewBuilder
    private func stackBox(_ canvas: CGSize) -> some View {
        if let st = model.selectedStack, !model.isPlaying, model.playheadInSelectedStack, !model.cropPanelOpen {
            let pts = model.stackTransformNow(st).corners(canvas.width, canvas.height, canvas: canvas)
            Path { p in
                p.addLines(pts)
                p.closeSubpath()
            }
            .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 4]))
            .allowsHitTesting(false)
        }
    }

    // MARK: Crop frame

    private enum CropPart { case left, top, right, bottom, topLeft, topRight, bottomLeft, bottomRight, move }

    /// The whole picture with the crop drawn over it: outside dimmed, lime edges with handles. Edges and corners drag,
    /// inside moves the frame. Works in the clip's own (upright source) coordinates, so a turned or zoomed clip works too.
    private func cropFrame(_ canvas: CGSize, toCanvas: CGAffineTransform, crop c: CropRect) -> some View {
        let W = canvas.width, H = canvas.height
        let toScreen = toCanvas.concatenating(CGAffineTransform(translationX: -W / 2, y: -H / 2))
            .concatenating(CGAffineTransform(scaleX: viewZoom, y: viewZoom))
            .concatenating(CGAffineTransform(translationX: W / 2 + viewOffset.width, y: H / 2 + viewOffset.height))
        let toSource = toCanvas.inverted()
        let r = c.rect
        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y).applying(toScreen) }
        let pic = [pt(0, 0), pt(1, 0), pt(1, 1), pt(0, 1)]
        let box = [pt(r.minX, r.minY), pt(r.maxX, r.minY), pt(r.maxX, r.maxY), pt(r.minX, r.maxY)]
        // lines stay on the picture area (a zoomed or turned clip reaches far past it)
        let area = CGRect(origin: .zero, size: canvas).applying(CGAffineTransform(translationX: -W / 2, y: -H / 2)
            .concatenating(CGAffineTransform(scaleX: viewZoom, y: viewZoom))
            .concatenating(CGAffineTransform(translationX: W / 2 + viewOffset.width, y: H / 2 + viewOffset.height)))
        // every handle stays where a finger can reach it: an edge past the picture area keeps its handle on the
        // area's border (a drag moves the edge by as much as the finger moves, so it never jumps)
        let reach = area.insetBy(dx: 12, dy: 12)
        func inside(_ p: CGPoint) -> CGPoint {
            CGPoint(x: min(max(p.x, reach.minX), reach.maxX), y: min(max(p.y, reach.minY), reach.maxY))
        }
        /// The middle of the part of edge a–b that is on the picture area (or the nearest spot to it).
        func edgeHandle(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
            var t0: CGFloat = 0, t1: CGFloat = 1
            let d = CGPoint(x: b.x - a.x, y: b.y - a.y)
            for (pv, qv) in [(-d.x, a.x - reach.minX), (d.x, reach.maxX - a.x), (-d.y, a.y - reach.minY), (d.y, reach.maxY - a.y)] {
                if abs(pv) < 1e-6 { if qv < 0 { t0 = 1; t1 = 0 }; continue }
                let r = qv / pv
                if pv < 0 { t0 = max(t0, r) } else { t1 = min(t1, r) }
            }
            let t = t0 <= t1 ? (t0 + t1) / 2 : 0.5
            return inside(CGPoint(x: a.x + d.x * t, y: a.y + d.y * t))
        }
        let handles: [(CropPart, CGPoint)] = [
            (.topLeft, inside(box[0])), (.topRight, inside(box[1])), (.bottomRight, inside(box[2])), (.bottomLeft, inside(box[3])),
            (.top, edgeHandle(box[0], box[1])), (.right, edgeHandle(box[1], box[2])),
            (.bottom, edgeHandle(box[2], box[3])), (.left, edgeHandle(box[3], box[0])),
        ]
        /// A finger at screen point p, in normalized source coordinates.
        func source(_ p: CGPoint) -> CGPoint { contentPoint(p, canvas).applying(toSource) }

        func drag(_ part: CropPart) -> _EndedGesture<_ChangedGesture<DragGesture>> {
            DragGesture(minimumDistance: 0)
                .onChanged { v in
                    if cropGrab == nil { cropGrab = c; model.liveEditBegan() }
                    guard let g = cropGrab else { return }
                    let q = source(v.location), a = source(v.startLocation)
                    // by how much the finger moved (the handle may sit away from its edge, see `inside`)
                    let dx = Double(q.x - a.x), dy = Double(q.y - a.y)
                    let gap = 0.05
                    // snapping (iOS 1.4.1): edges and middle of the crop to the picture's edges and middle
                    let reach = Self.cropReach(toScreen)
                    var lines: [CropSnapLine] = []
                    var n = g
                    switch part {
                    case .move:
                        var mx = min(max(dx, -g.left), g.right), my = min(max(dy, -g.top), g.bottom)
                        let x0 = g.left + mx, x1 = 1 - (g.right - mx)
                        let sx = Self.cropSnap([(x0, 0), (x0, 0.5), (x1, 0.5), (x1, 1), ((x0 + x1) / 2, 0.5)], reach: reach.x)
                        if let at = sx.line, (-g.left...g.right).contains(mx + sx.shift) { mx += sx.shift; lines.append(CropSnapLine(vertical: true, at: at)) }
                        let y0 = g.top + my, y1 = 1 - (g.bottom - my)
                        let sy = Self.cropSnap([(y0, 0), (y0, 0.5), (y1, 0.5), (y1, 1), ((y0 + y1) / 2, 0.5)], reach: reach.y)
                        if let at = sy.line, (-g.top...g.bottom).contains(my + sy.shift) { my += sy.shift; lines.append(CropSnapLine(vertical: false, at: at)) }
                        n.left = g.left + mx; n.right = g.right - mx
                        n.top = g.top + my; n.bottom = g.bottom - my
                    default:
                        /// One dragged edge (a value on its axis): to the picture's edges or middle, within reach.
                        func snapped(_ v: Double, _ r: Double, vertical: Bool) -> Double {
                            let s = Self.cropSnap([(v, 0), (v, 0.5), (v, 1)], reach: r)
                            guard let at = s.line else { return v }
                            lines.append(CropSnapLine(vertical: vertical, at: at))
                            return at
                        }
                        if [.left, .topLeft, .bottomLeft].contains(part) {
                            n.left = min(max(snapped(g.left + dx, reach.x, vertical: true), 0), 1 - n.right - gap)
                        }
                        if [.right, .topRight, .bottomRight].contains(part) {
                            n.right = min(max(1 - snapped(1 - g.right + dx, reach.x, vertical: true), 0), 1 - n.left - gap)
                        }
                        if [.top, .topLeft, .topRight].contains(part) {
                            n.top = min(max(snapped(g.top + dy, reach.y, vertical: false), 0), 1 - n.bottom - gap)
                        }
                        if [.bottom, .bottomLeft, .bottomRight].contains(part) {
                            n.bottom = min(max(1 - snapped(1 - g.bottom + dy, reach.y, vertical: false), 0), 1 - n.top - gap)
                        }
                    }
                    showCropGuides(lines)
                    let done = n
                    model.editCrop { m in
                        m.left = done.left; m.right = done.right; m.top = done.top; m.bottom = done.bottom
                    }
                }
                .onEnded { _ in cropGrab = nil; cropGuides = []; model.liveEditEnded() }
        }

        return ZStack(alignment: .topLeading) {
            // (outside the crop the picture itself is dimmed by the renderer, so softness and corners show as they are)
            Path { q in q.addLines(pic); q.closeSubpath() }
                .stroke(.white.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .allowsHitTesting(false)
                .mask(Rectangle().frame(width: area.width, height: area.height).position(x: area.midX, y: area.midY))
            // inside: drag to move the frame
            Path { q in q.addLines(box); q.closeSubpath() }
                .fill(Color.white.opacity(0.001))
                .gesture(drag(.move))
            // thirds, to frame with
            Path { q in
                for k in [1.0 / 3, 2.0 / 3] {
                    q.move(to: pt(r.minX + r.width * k, r.minY)); q.addLine(to: pt(r.minX + r.width * k, r.maxY))
                    q.move(to: pt(r.minX, r.minY + r.height * k)); q.addLine(to: pt(r.maxX, r.minY + r.height * k))
                }
            }
            .stroke(.white.opacity(0.3), lineWidth: 0.75)
            .allowsHitTesting(false)
            .mask(Rectangle().frame(width: area.width, height: area.height).position(x: area.midX, y: area.midY))
            Path { q in q.addLines(box); q.closeSubpath() }
                .stroke(Theme.accent, lineWidth: 2.5)
                .allowsHitTesting(false)
                .mask(Rectangle().frame(width: area.width + 4, height: area.height + 4).position(x: area.midX, y: area.midY))
            cropGuideLines(toScreen)
                .mask(Rectangle().frame(width: area.width, height: area.height).position(x: area.midX, y: area.midY))
            ForEach(handles, id: \.0) { part, p in
                let corner = [.topLeft, .topRight, .bottomLeft, .bottomRight].contains(part)
                Group {
                    if corner {
                        Circle().fill(Theme.accent).frame(width: 18, height: 18)
                            .overlay(Circle().strokeBorder(.black.opacity(0.4), lineWidth: 1))
                    } else {
                        Capsule().fill(Theme.accent)
                            .frame(width: [.top, .bottom].contains(part) ? 30 : 8, height: [.top, .bottom].contains(part) ? 8 : 30)
                            .overlay(Capsule().strokeBorder(.black.opacity(0.4), lineWidth: 1))
                    }
                }
                .shadow(color: .black.opacity(0.4), radius: 3)
                .contentShape(Rectangle().inset(by: -14))
                .position(p)
                .gesture(drag(part))
            }
        }
        .frame(width: W, height: H, alignment: .topLeading)
    }

    // MARK: Ellipse and curve crops

    /// Normalized picture points to screen points (the view's own zoom included).
    private func cropScreen(_ toCanvas: CGAffineTransform, _ canvas: CGSize) -> CGAffineTransform {
        let W = canvas.width, H = canvas.height
        return toCanvas.concatenating(CGAffineTransform(translationX: -W / 2, y: -H / 2))
            .concatenating(CGAffineTransform(scaleX: viewZoom, y: viewZoom))
            .concatenating(CGAffineTransform(translationX: W / 2 + viewOffset.width, y: H / 2 + viewOffset.height))
    }

    /// The picture's width / height, from how it sits on the canvas.
    private static func pictureAspect(_ toCanvas: CGAffineTransform) -> Double {
        let o = CGPoint.zero.applying(toCanvas)
        let x = CGPoint(x: 1, y: 0).applying(toCanvas), y = CGPoint(x: 0, y: 1).applying(toCanvas)
        let w: CGFloat = hypot(x.x - o.x, x.y - o.y)
        let h: CGFloat = hypot(y.x - o.x, y.y - o.y)
        return Double(w / max(h, 0.001))
    }

    /// The ellipse crop: drag inside to move it, a handle to stretch it from the middle, two fingers to size it.
    private func ellipseFrame(_ canvas: CGSize, toCanvas: CGAffineTransform, crop c: CropRect) -> some View {
        let toScreen = cropScreen(toCanvas, canvas)
        let toSource = toCanvas.inverted()
        let e = c.ellipse(aspect: Self.pictureAspect(toCanvas))
        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y).applying(toScreen) }
        let ring: [CGPoint] = (0..<72).map { k in
            let a = Double(k) / 72 * 2 * Double.pi
            return pt(e.cx + e.rx * cos(a), e.cy + e.ry * sin(a))
        }
        let handles: [(Int, CGPoint)] = [(0, pt(e.cx + e.rx, e.cy)), (1, pt(e.cx, e.cy + e.ry)),
                                         (2, pt(e.cx - e.rx, e.cy)), (3, pt(e.cx, e.cy - e.ry))]
        func source(_ p: CGPoint) -> CGPoint { contentPoint(p, canvas).applying(toSource) }
        func begin() -> CropEllipse {
            if let g = cropGrab { return g.ellipse(aspect: Self.pictureAspect(toCanvas)) }
            cropGrab = c
            model.liveEditBegan()
            return e
        }
        func end() { cropGrab = nil; cropGuides = []; model.liveEditEnded() }
        let reach = Self.cropReach(toScreen)

        let move = DragGesture(minimumDistance: 0)
            .onChanged { v in
                let g = begin()
                let q = source(v.location), a = source(v.startLocation)
                var n = g
                n.cx = min(max(g.cx + Double(q.x - a.x), 0), 1)
                n.cy = min(max(g.cy + Double(q.y - a.y), 0), 1)
                // snapping (iOS 1.4.1): the middle to the picture's middle, the sides to its edges
                var lines: [CropSnapLine] = []
                let sx = Self.cropSnap([(n.cx, 0.5), (n.cx - n.rx, 0), (n.cx + n.rx, 1)], reach: reach.x)
                if let at = sx.line { n.cx += sx.shift; lines.append(CropSnapLine(vertical: true, at: at)) }
                let sy = Self.cropSnap([(n.cy, 0.5), (n.cy - n.ry, 0), (n.cy + n.ry, 1)], reach: reach.y)
                if let at = sy.line { n.cy += sy.shift; lines.append(CropSnapLine(vertical: false, at: at)) }
                showCropGuides(lines)
                model.editCrop { $0.ellipse = n }
            }
            .onEnded { _ in end() }
        let pinch = MagnifyGesture()
            .onChanged { v in
                let g = begin()
                let k = Double(v.magnification)
                var n = g
                n.rx = min(max(g.rx * k, 0.02), 2)
                n.ry = min(max(g.ry * k, 0.02), 2)
                model.editCrop { $0.ellipse = n }
            }
            .onEnded { _ in end() }
        func stretch(_ k: Int) -> _EndedGesture<_ChangedGesture<DragGesture>> {
            DragGesture(minimumDistance: 0)
                .onChanged { v in
                    let g = begin()
                    let q = source(v.location), a = source(v.startLocation)
                    let dx = Double(q.x - a.x), dy = Double(q.y - a.y)
                    var n = g
                    switch k {
                    case 0: n.rx = max(0.02, g.rx + dx)
                    case 2: n.rx = max(0.02, g.rx - dx)
                    case 1: n.ry = max(0.02, g.ry + dy)
                    default: n.ry = max(0.02, g.ry - dy)
                    }
                    // snapping (iOS 1.4.1): the dragged side to the picture's edges or middle
                    let side = k == 0 ? n.cx + n.rx : k == 2 ? n.cx - n.rx : k == 1 ? n.cy + n.ry : n.cy - n.ry
                    let s = Self.cropSnap([(side, 0), (side, 0.5), (side, 1)], reach: k % 2 == 0 ? reach.x : reach.y)
                    var lines: [CropSnapLine] = []
                    if let at = s.line {
                        let r = k == 0 || k == 1 ? side + s.shift - (k == 0 ? n.cx : n.cy) : (k == 2 ? n.cx : n.cy) - (side + s.shift)
                        if r >= 0.02 {
                            if k % 2 == 0 { n.rx = r } else { n.ry = r }
                            lines.append(CropSnapLine(vertical: k % 2 == 0, at: at))
                        }
                    }
                    showCropGuides(lines)
                    model.editCrop { $0.ellipse = n }
                }
                .onEnded { _ in end() }
        }

        return ZStack(alignment: .topLeading) {
            Path { q in q.addLines(ring); q.closeSubpath() }
                .fill(Color.white.opacity(0.001))
                .gesture(move)
                .simultaneousGesture(pinch)
            Path { q in q.addLines(ring); q.closeSubpath() }
                .stroke(Theme.accent, lineWidth: 2.5)
                .allowsHitTesting(false)
            cropGuideLines(toScreen)
            ForEach(handles, id: \.0) { k, p in
                Circle().fill(Theme.accent).frame(width: 18, height: 18)
                    .overlay(Circle().strokeBorder(.black.opacity(0.4), lineWidth: 1))
                    .shadow(color: .black.opacity(0.4), radius: 3)
                    .contentShape(Rectangle().inset(by: -14))
                    .position(p)
                    .gesture(stretch(k))
            }
        }
        .frame(width: canvas.width, height: canvas.height, alignment: .topLeading)
    }

    /// The curve crop (iOS 1.5.2 30, several shapes iOS 1.6 13). A tap: an open shape gets its next point, a tap on its
    /// first point closes it; on a finished line it puts a point there; on a point it picks it, on the picked one it
    /// deletes it; away from everything it starts one more shape. Draw (the Draw / Points switch in the panel): one
    /// finger around something adds a whole shape to the mask. Points: a point can be dragged, a drag inside a shape
    /// moves that shape. Two fingers only zoom and move the view.
    private func curveFrame(_ canvas: CGSize, area: CGSize, toCanvas: CGAffineTransform, crop c: CropRect) -> some View {
        let toScreen = cropScreen(toCanvas, canvas)
        // the whole preview area takes the finger (a zoomed picture reaches past the canvas)
        let dx = max(0, (area.width - canvas.width) / 2), dy = max(0, (area.height - canvas.height) / 2)
        let reachArea = Path(CGRect(x: -dx, y: -dy, width: canvas.width + 2 * dx, height: canvas.height + 2 * dy))
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.white.opacity(0.001))
                .contentShape(reachArea)
                .gesture(CurveTouch { phase, p, t in curveTouch(phase, p, t, canvas, toCanvas: toCanvas) })
            CurveMarks(shapes: Self.onScreen(c, toScreen), choppy: c.choppy, picked: curvePick?.here(model.selectedForCrop, c),
                       draws: curveDraws, stroke: curveStroke, room: CGSize(width: dx, height: dy))
            cropGuideLines(toScreen)
        }
        .frame(width: canvas.width, height: canvas.height, alignment: .topLeading)
        .onDisappear { curvePick = nil }
    }

    private static func onScreen(_ c: CropRect, _ toScreen: CGAffineTransform) -> [CurveMask.Shape] {
        c.shapes.map { s in
            CurveMask.Shape(points: s.points.map { CGPoint(x: $0.x, y: $0.y).applying(toScreen) }, closed: s.closed,
                            corners: s.corners, hole: s.isHole)
        }
    }

    private func curveTouch(_ phase: CurveTouch.Phase, _ p: CGPoint, _ t: Double, _ canvas: CGSize, toCanvas: CGAffineTransform) {
        let step: CurveFinger.Step
        switch phase {
        case .down: curveFinger.down(p, t); return
        case .moved: step = twoFingers ? curveFinger.spoil(t) : curveFinger.move(p, t)
        case .up: step = twoFingers ? curveFinger.spoil(t) : curveFinger.up(t)
        case .spoiled: step = curveFinger.spoil(t)
        }
        let c = model.editedCrop ?? CropRect()
        switch step {
        case .none: break
        case .tapped(let p, let held): curveTap(p, held: held, c, canvas, toCanvas: toCanvas)
        case .began(let from, let p):
            let shapes = Self.onScreen(c, cropScreen(toCanvas, canvas)), picked = curvePick?.here(model.selectedForCrop, c)
            let what = CurveMask.grab(from, shapes, choppy: c.choppy, picked: picked, draws: curveDraws)
            curveGrab = CurveGrab(what: what, crop: c, from: what == .stroke ? from : p, picked: curvePick)
            switch what {
            case .stroke: curveStroke = [from, p]
            case .point(let at):
                curvePick = CurvePick(at, model.selectedForCrop, c)
                model.liveEditBegan()
            case .shape: model.liveEditBegan()
            case .none: curveGrab = nil
            }
        case .moved(let p): curveDrag(p, canvas, toCanvas: toCanvas)
        case .ended:
            switch curveGrab?.what {
            case .stroke:
                let stroke = curveStroke
                curveStroke = []
                if let o = CurveMask.outline(stroke) {
                    curvePick = nil
                    model.editCurve(.add(CropShape(points: o.map { curveSource($0, canvas, toCanvas) }, closed: true)),
                                    aspect: Self.pictureAspect(toCanvas))
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                }
            case .point, .shape:
                cropGuides = []
                // dragged into another shape: they merge now, in the same step
                let point = curvePick?.here(model.selectedForCrop, c).map { c.shapes[$0.shape].points[$0.index] }
                model.mergeCurve(aspect: Self.pictureAspect(toCanvas))
                model.liveEditEnded()
                pickCurve(point)
            default: break
            }
            curveGrab = nil
        case .spoiled(let undo):
            curveStroke = []
            cropGuides = []
            switch curveGrab?.what {
            case .point, .shape:
                if undo {
                    model.liveEditCancelled()
                    curvePick = curveGrab?.picked
                } else {
                    model.liveEditEnded()
                }
            default: break
            }
            curveGrab = nil
        }
    }

    /// A point on the screen as part of the picture (a little past its edges at most).
    private func curveSource(_ p: CGPoint, _ canvas: CGSize, _ toCanvas: CGAffineTransform) -> CropPoint {
        let q = contentPoint(p, canvas).applying(toCanvas.inverted())
        return CropPoint(x: min(max(Double(q.x), -0.5), 1.5), y: min(max(Double(q.y), -0.5), 1.5))
    }

    private func curveTap(_ p: CGPoint, held: Bool, _ c: CropRect, _ canvas: CGSize, toCanvas: CGAffineTransform) {
        let owner = model.selectedForCrop
        let shapes = Self.onScreen(c, cropScreen(toCanvas, canvas)), picked = curvePick?.here(owner, c)
        func edit(_ e: CurveEdit, picks point: CropPoint?) {
            model.editCurve(e, aspect: Self.pictureAspect(toCanvas))
            pickCurve(point)
        }
        func bump(_ style: UIImpactFeedbackGenerator.FeedbackStyle) { UIImpactFeedbackGenerator(style: style).impactOccurred() }
        let here = curveSource(p, canvas, toCanvas)
        switch CurveMask.tap(p, shapes, choppy: c.choppy, picked: picked, held: held) {
        case .start:
            edit(.add(CropShape(points: [here], closed: false)), picks: here)
            bump(.light)
        case .append(let s):
            edit(.append(here, shape: s), picks: here)
            bump(.light)
        case .close(let s):
            edit(.close(shape: s), picks: nil)
            bump(.medium)
        case .insert(let s, let at, let along):
            edit(.insert(here, shape: s, at: at, along: along), picks: here)
            bump(.light)
        case .pick(let at):
            curvePick = CurvePick(at, owner, c)
            UISelectionFeedbackGenerator().selectionChanged()
        case .remove(let at):
            edit(.remove(shape: at.shape, at: at.index), picks: nil)
            bump(.rigid)
        case .unpick: curvePick = nil
        case .none: break
        }
    }

    /// This point is the picked one from now on, wherever it is after a merge. nil, or it is gone: none is.
    private func pickCurve(_ p: CropPoint?) {
        let c = model.editedCrop ?? CropRect()
        curvePick = p.flatMap { p in
            for (s, shape) in c.shapes.enumerated().reversed() {
                if let i = shape.points.lastIndex(where: { $0.x == p.x && $0.y == p.y }) {
                    return CurvePick(.init(shape: s, index: i), model.selectedForCrop, c)
                }
            }
            return nil
        }
    }

    private func curveDrag(_ p: CGPoint, _ canvas: CGSize, toCanvas: CGAffineTransform) {
        guard let g = curveGrab else { return }
        // (not held to the picture's edges, so the point stays under the finger)
        let back = toCanvas.inverted()
        let q = contentPoint(p, canvas).applying(back), a = contentPoint(g.from, canvas).applying(back)
        var dx = Double(q.x - a.x), dy = Double(q.y - a.y)
        switch g.what {
        case .stroke: curveStroke.append(p)
        case .none: break
        case .point(let at):
            let was = g.crop.shapes
            guard was.indices.contains(at.shape), was[at.shape].points.indices.contains(at.index) else { return }
            var to = was[at.shape].points[at.index]
            to.x = min(max(to.x + dx, min(to.x, -0.5)), max(to.x, 1.5))
            to.y = min(max(to.y + dy, min(to.y, -0.5)), max(to.y, 1.5))
            model.editCrop { n in
                var all = n.shapes
                guard all.indices.contains(at.shape), all[at.shape].points.indices.contains(at.index) else { return }
                all[at.shape].points[at.index] = to
                n.shapes = all
            }
        case .shape(let s):
            let was = g.crop.shapes
            guard was.indices.contains(s), !was[s].points.isEmpty else { return }
            let pts = was[s].points, holes = CropShape.regions(was).first { $0.outline == s }?.holes ?? []
            // snapping (iOS 1.4.1): the shape's sides and middle to the picture's edges and middle
            let xs = pts.map(\.x), ys = pts.map(\.y)
            let x0 = xs.min()! + dx, x1 = xs.max()! + dx, y0 = ys.min()! + dy, y1 = ys.max()! + dy
            let reach = Self.cropReach(cropScreen(toCanvas, canvas))
            var lines: [CropSnapLine] = []
            let sx = Self.cropSnap([(x0, 0), (x1, 1), ((x0 + x1) / 2, 0.5)], reach: reach.x)
            if let at = sx.line { dx += sx.shift; lines.append(CropSnapLine(vertical: true, at: at)) }
            let sy = Self.cropSnap([(y0, 0), (y1, 1), ((y0 + y1) / 2, 0.5)], reach: reach.y)
            if let at = sy.line { dy += sy.shift; lines.append(CropSnapLine(vertical: false, at: at)) }
            showCropGuides(lines)
            model.editCrop { n in
                var all = n.shapes
                guard all.map(\.points.count) == was.map(\.points.count) else { return }
                // (its holes go along)
                for k in [s] + holes { all[k].points = was[k].points.map { $0.at($0.x + dx, $0.y + dy) } }
                n.shapes = all
            }
        }
    }

    /// Crop snapping (iOS 1.4.1): how far, in parts of the picture, a few screen points are along each of its sides
    /// (the view's zoom and the clip's own scale and turn included), so the pull feels the same at any size.
    private static func cropReach(_ toScreen: CGAffineTransform) -> (x: Double, y: Double) {
        let o = CGPoint.zero.applying(toScreen)
        let px = CGPoint(x: 1, y: 0).applying(toScreen), py = CGPoint(x: 0, y: 1).applying(toScreen)
        let w = Double(hypot(px.x - o.x, px.y - o.y)), h = Double(hypot(py.x - o.x, py.y - o.y))
        let points = 8.0
        return (points / max(w, 1), points / max(h, 1))
    }

    /// The smallest shift (within reach) that puts one of the values on its target, and that target.
    static func cropSnap(_ pairs: [(Double, Double)], reach: Double) -> (shift: Double, line: Double?) {
        var best: (shift: Double, line: Double?) = (0, nil)
        for (v, t) in pairs {
            let d = t - v
            if abs(d) < reach && (best.line == nil || abs(d) < abs(best.shift)) { best = (d, t) }
        }
        return best
    }

    /// New snap lines get a light tick (the same as AutoZoom's framings).
    private func showCropGuides(_ lines: [CropSnapLine]) {
        if !Set(lines).subtracting(cropGuides).isEmpty { UISelectionFeedbackGenerator().selectionChanged() }
        if lines != cropGuides { cropGuides = lines }
    }

    /// The picture's edges and middle the crop snapped to: thin dashed lime lines across the picture.
    private func cropGuideLines(_ toScreen: CGAffineTransform) -> some View {
        Path { p in
            for l in cropGuides {
                let a = l.vertical ? CGPoint(x: l.at, y: 0) : CGPoint(x: 0, y: l.at)
                let b = l.vertical ? CGPoint(x: l.at, y: 1) : CGPoint(x: 1, y: l.at)
                p.move(to: a.applying(toScreen)); p.addLine(to: b.applying(toScreen))
            }
        }
        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
        .allowsHitTesting(false)
    }


    // MARK: AutoZoom framing

    /// The first and the last framing of AutoZoom over the unzoomed clip: the wide one dashed white, the tight one
    /// lime with the rest dimmed. Drag the tight frame to choose where it goes, its corner to choose how close.
    private func zoomFrames(_ canvas: CGSize, transform t: ClipTransform, zoom z: AutoZoom) -> some View {
        let W = canvas.width, H = canvas.height
        let toScreen = CGAffineTransform(translationX: -W / 2, y: -H / 2)
            .concatenating(CGAffineTransform(scaleX: viewZoom, y: viewZoom))
            .concatenating(CGAffineTransform(translationX: W / 2 + viewOffset.width, y: H / 2 + viewOffset.height))
        // what a framing shows, on the unzoomed picture (canvas points)
        func window(_ f: AutoZoom.Framing) -> CGRect {
            Self.zoomWindow(f, transform: t, canvas: canvas)
        }
        let editsEnd = model.autoZoomEditsEnd
        let cur = editsEnd ? z.end : z.start
        let other = editsEnd ? z.start : z.end
        let cr = window(cur), or = window(other)
        let cs = cr.applying(toScreen), os = or.applying(toScreen), all = CGRect(origin: .zero, size: canvas).applying(toScreen)
        let startS = editsEnd ? os : cs, endS = editsEnd ? cs : os
        return ZStack(alignment: .topLeading) {
            // outside the framing being set: what it leaves out
            Path { q in
                q.addRect(all.union(cs).union(os).insetBy(dx: -400, dy: -400))
                q.addRoundedRect(in: cs, cornerSize: CGSize(width: 8, height: 8))
            }
            .fill(Color.black.opacity(0.42), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)
            // which way it goes: from each corner of the first framing to the same corner of the last
            Path { q in
                let a = [CGPoint(x: startS.minX, y: startS.minY), CGPoint(x: startS.maxX, y: startS.minY),
                         CGPoint(x: startS.maxX, y: startS.maxY), CGPoint(x: startS.minX, y: startS.maxY)]
                let b = [CGPoint(x: endS.minX, y: endS.minY), CGPoint(x: endS.maxX, y: endS.minY),
                         CGPoint(x: endS.maxX, y: endS.maxY), CGPoint(x: endS.minX, y: endS.maxY)]
                for (s0, e0) in zip(a, b) { Self.addArrow(&q, from: s0, to: e0) }
            }
            .stroke(Theme.accent.opacity(0.7), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .allowsHitTesting(false)
            // the canvas lines the framing snapped to
            if !zoomGuides.isEmpty {
                Self.guidePath(zoomGuides, canvas: canvas)
                    .applying(toScreen)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .allowsHitTesting(false)
            }
            // the other framing: dashed, its label switches to it
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.white.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                .frame(width: os.width, height: os.height)
                .offset(x: os.minX, y: os.minY)
                .allowsHitTesting(false)
            // the framing being set: drag it to move it, its corner to choose how close
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Theme.accent, lineWidth: 2.5)
                .background(Color.white.opacity(0.001))
                .frame(width: cs.width, height: cs.height)
                .offset(x: cs.minX, y: cs.minY)
                .gesture(zoomMoveGesture(cur, transform: t, canvas: canvas))
            Circle().fill(Theme.accent)
                .frame(width: 26, height: 26)
                .overlay(Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 10, weight: .heavy)).foregroundStyle(.black))
                .shadow(color: .black.opacity(0.4), radius: 3)
                .contentShape(Circle().inset(by: -10))
                .offset(x: cs.maxX - 13, y: cs.maxY - 13)
                .gesture(zoomCornerGesture(cr, transform: t, canvas: canvas))
            // labels: tap the other one to set that framing
            framePill(editsEnd ? "End" : "Start", lime: true).offset(x: cs.minX + 8, y: cs.minY + 8)
                .allowsHitTesting(false)
            // (when both framings start at the same corner, the other label sits just under this one)
            let stacked = abs(os.minX - cs.minX) < 70 && abs(os.minY - cs.minY) < 30
            Button { model.selectAutoZoomFraming(end: !editsEnd) } label: { framePill(editsEnd ? "Start" : "End", lime: false) }
                .buttonStyle(.plain)
                .contentShape(Rectangle().inset(by: -8))
                .offset(x: os.minX + 8, y: stacked ? cs.minY + 36 : os.minY + 8)
        }
        .frame(width: W, height: H, alignment: .topLeading)
    }

    /// Drag the framing being set to move it (snapping to the canvas edges and middle).
    private func zoomMoveGesture(_ cur: AutoZoom.Framing, transform t: ClipTransform, canvas: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { v in
                if zoomGrab == nil { zoomGrab = CGPoint(x: cur.x, y: cur.y); model.liveEditBegan() }
                guard let g0 = zoomGrab else { return }
                let dx: CGFloat = v.translation.width / viewZoom / canvas.width
                let dy: CGFloat = v.translation.height / viewZoom / canvas.height
                var nf = cur
                nf.x = Double(g0.x + dx)
                nf.y = Double(g0.y + dy)
                let snapped = Self.snapZoomMove(nf, transform: t, canvas: canvas, reach: 8 / viewZoom)
                showZoomGuides(snapped.guides)
                model.editAutoZoomFraming { f in f = snapped.framing }
            }
            .onEnded { _ in
                zoomGrab = nil
                zoomGuides = []
                model.liveEditEnded()
            }
    }

    /// Drag the corner to choose how close, around the framing's own center (an edge snaps to the canvas edge).
    private func zoomCornerGesture(_ cr: CGRect, transform t: ClipTransform, canvas: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                if zoomCorner == nil { zoomCorner = CGPoint(x: cr.maxX, y: cr.maxY); model.liveEditBegan() }
                guard let q0 = zoomCorner else { return }
                let center = CGPoint(x: cr.midX, y: cr.midY)
                let qx: CGFloat = q0.x + v.translation.width / viewZoom
                let qy: CGFloat = q0.y + v.translation.height / viewZoom
                var zs: [CGFloat] = []
                if qx - center.x > 4 { zs.append(canvas.width / 2 / (qx - center.x)) }
                if qy - center.y > 4 { zs.append(canvas.height / 2 / (qy - center.y)) }
                guard !zs.isEmpty else { return }
                let nz = Double(zs.reduce(0, +) / CGFloat(zs.count))
                let snapped = Self.snapZoomSize(min(max(nz, 1), 4), center: center, canvas: canvas, reach: 8 / viewZoom)
                showZoomGuides(snapped.guides)
                let framing = Self.zoomFraming(center: center, zoom: snapped.zoom, transform: t, canvas: canvas)
                model.editAutoZoomFraming { f in f = framing }
            }
            .onEnded { _ in
                zoomCorner = nil
                zoomGuides = []
                model.liveEditEnded()
            }
    }

    /// Moving a framing: its edges snap to the canvas edges and its middle to the canvas middle (canvas points).
    static func snapZoomMove(_ f: AutoZoom.Framing, transform t: ClipTransform, canvas: CGSize,
                             reach: CGFloat) -> (framing: AutoZoom.Framing, guides: Set<Guide>) {
        let r = zoomWindow(f, transform: t, canvas: canvas)
        let W: CGFloat = canvas.width, H: CGFloat = canvas.height
        let sx = snap1D([(0 - r.minX, .left), (W - r.maxX, .right), (W / 2 - r.midX, .centerX)], reach)
        let sy = snap1D([(0 - r.minY, .top), (H - r.maxY, .bottom), (H / 2 - r.midY, .centerY)], reach)
        var out = f
        out.x += Double(sx.shift / W)
        out.y += Double(sy.shift / H)
        var g = Set<Guide>()
        if let a = sx.guide { g.insert(a) }
        if let b = sy.guide { g.insert(b) }
        return (out, g)
    }

    /// Resizing a framing around its center: the edge closest to a canvas edge lands on it.
    static func snapZoomSize(_ zoom: Double, center c: CGPoint, canvas: CGSize, reach: CGFloat) -> (zoom: Double, guides: Set<Guide>) {
        let W: CGFloat = canvas.width, H: CGFloat = canvas.height
        let k: CGFloat = CGFloat(zoom)
        let hw: CGFloat = W / k / 2, hh: CGFloat = H / k / 2
        // (how far that edge is from its canvas edge, the zoom that puts it there)
        var options: [(CGFloat, CGFloat, Guide)] = []
        if c.x > 1 { options.append((abs(c.x - hw), W / (2 * c.x), .left)) }
        if W - c.x > 1 { options.append((abs(W - (c.x + hw)), W / (2 * (W - c.x)), .right)) }
        if c.y > 1 { options.append((abs(c.y - hh), H / (2 * c.y), .top)) }
        if H - c.y > 1 { options.append((abs(H - (c.y + hh)), H / (2 * (H - c.y)), .bottom)) }
        let near = options.filter { $0.0 < reach && $0.1 >= 1 && $0.1 <= 4 }.min { $0.0 < $1.0 }
        guard let n = near else { return (zoom, []) }
        return (Double(n.1), [n.2])
    }

    /// The smallest shift (within reach) that puts one of these on its line.
    private static func snap1D(_ options: [(CGFloat, Guide)], _ reach: CGFloat) -> (shift: CGFloat, guide: Guide?) {
        guard let best = options.filter({ abs($0.0) < reach }).min(by: { abs($0.0) < abs($1.0) }) else { return (0, nil) }
        return (best.0, best.1)
    }

    /// Lines on the canvas (canvas points) for snapping guides.
    static func guidePath(_ g: Set<Guide>, canvas: CGSize) -> Path {
        let w = canvas.width, h = canvas.height
        return Path { p in
            if g.contains(.centerX) { p.move(to: CGPoint(x: w / 2, y: 0)); p.addLine(to: CGPoint(x: w / 2, y: h)) }
            if g.contains(.centerY) { p.move(to: CGPoint(x: 0, y: h / 2)); p.addLine(to: CGPoint(x: w, y: h / 2)) }
            if g.contains(.left) { p.move(to: CGPoint(x: 1, y: 0)); p.addLine(to: CGPoint(x: 1, y: h)) }
            if g.contains(.right) { p.move(to: CGPoint(x: w - 1, y: 0)); p.addLine(to: CGPoint(x: w - 1, y: h)) }
            if g.contains(.top) { p.move(to: CGPoint(x: 0, y: 1)); p.addLine(to: CGPoint(x: w, y: 1)) }
            if g.contains(.bottom) { p.move(to: CGPoint(x: 0, y: h - 1)); p.addLine(to: CGPoint(x: w, y: h - 1)) }
        }
    }

    /// New snap lines get a light tick.
    private func showZoomGuides(_ g: Set<Guide>) {
        if !g.subtracting(zoomGuides).isEmpty { UISelectionFeedbackGenerator().selectionChanged() }
        if g != zoomGuides { zoomGuides = g }
    }

    /// What an AutoZoom framing shows, on the unzoomed picture (canvas points).
    static func zoomWindow(_ f: AutoZoom.Framing, transform t: ClipTransform, canvas: CGSize) -> CGRect {
        let W: CGFloat = canvas.width, H: CGFloat = canvas.height
        let k: CGFloat = CGFloat(max(f.zoom, 0.05))
        let tx: CGFloat = CGFloat(t.x), ty: CGFloat = CGFloat(t.y)
        let fx: CGFloat = CGFloat(f.x), fy: CGFloat = CGFloat(f.y)
        let cx: CGFloat = W / 2 + tx * W + fx * W - tx * W / k
        let cy: CGFloat = H / 2 + ty * H + fy * H - ty * H / k
        let ww: CGFloat = W / k, hh: CGFloat = H / k
        return CGRect(x: cx - ww / 2, y: cy - hh / 2, width: ww, height: hh)
    }

    /// The framing whose window is centered on `center` (canvas points) at `zoom`.
    static func zoomFraming(center: CGPoint, zoom: Double, transform t: ClipTransform, canvas: CGSize) -> AutoZoom.Framing {
        let W: CGFloat = canvas.width, H: CGFloat = canvas.height
        let k: CGFloat = CGFloat(zoom)
        let tx: CGFloat = CGFloat(t.x), ty: CGFloat = CGFloat(t.y)
        let x: CGFloat = (center.x - W / 2 - tx * W + tx * W / k) / W
        let y: CGFloat = (center.y - H / 2 - ty * H + ty * H / k) / H
        return AutoZoom.Framing(zoom: zoom, x: Double(x), y: Double(y))
    }

    /// An arrow from one corner of the first framing to the same corner of the last (skipped when they are close).
    static func addArrow(_ q: inout Path, from s0: CGPoint, to e0: CGPoint) {
        let dx: CGFloat = e0.x - s0.x, dy: CGFloat = e0.y - s0.y
        let len: CGFloat = hypot(dx, dy)
        guard len > 18 else { return }
        let ux: CGFloat = dx / len, uy: CGFloat = dy / len
        let s1 = CGPoint(x: s0.x + ux * 8, y: s0.y + uy * 8)
        let e1 = CGPoint(x: e0.x - ux * 8, y: e0.y - uy * 8)
        let bx: CGFloat = e1.x - ux * 7, by: CGFloat = e1.y - uy * 7
        q.move(to: s1)
        q.addLine(to: e1)
        q.move(to: CGPoint(x: bx - uy * 4, y: by + ux * 4))
        q.addLine(to: e1)
        q.addLine(to: CGPoint(x: bx + uy * 4, y: by - ux * 4))
    }

    private func framePill(_ title: String, lime: Bool) -> some View {
        Text(loc(title)).font(.system(size: 11, weight: .heavy)).textCase(.uppercase)
            .foregroundStyle(.black)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(lime ? Theme.accent : Color.white, in: Capsule())
            .fixedSize()
    }

    // MARK: Painting a custom mask

    /// Paint over objects to keep (lime) or remove (red); the outline shows what is picked after each stroke.
    private func paintOverlay(_ canvas: CGSize) -> some View {
        let m = model.paintTransform(canvas: canvas)
        let zoom = CGAffineTransform(translationX: -canvas.width / 2, y: -canvas.height / 2)
            .concatenating(CGAffineTransform(scaleX: viewZoom, y: viewZoom))
            .concatenating(CGAffineTransform(translationX: canvas.width / 2 + viewOffset.width, y: canvas.height / 2 + viewOffset.height))
        let brush = max(10, min(canvas.width, canvas.height) * 0.035) * viewZoom
        return ZStack {
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in stroke.append(contentPoint(v.location, canvas)) }
                        .onEnded { _ in
                            model.addStroke(stroke, canvas: canvas)
                            stroke = []
                        }
                )
            // what was painted on this frame, and the stroke under the finger
            if let m {
                ForEach(Array(model.visibleStrokes.enumerated()), id: \.offset) { _, st in
                    let pts = stride(from: 0, to: st.xy.count - 1, by: 2).map {
                        CGPoint(x: st.xy[$0], y: st.xy[$0 + 1]).applying(m).applying(zoom)
                    }
                    strokePath(pts, add: st.add, width: brush)
                }
            }
            strokePath(stroke.map { $0.applying(zoom) }, add: model.paintAdds, width: brush)
            VStack {
                Text(loc(model.paintAdds ? "Paint over what to keep" : "Paint over what to remove"))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(model.paintAdds ? Theme.accent : Color(red: 1, green: 0.42, blue: 0.4), in: Capsule())
                    .padding(.top, 12)
                    .allowsHitTesting(false)
                Spacer()
                // brush: keep (+) or remove (−), then done; bottom left, clear of the undo buttons on the right
                HStack(spacing: 8) {
                    brushButton("plus", on: model.paintAdds, tint: Theme.accent, label: "Keep") { model.paintAdds = true }
                    brushButton("minus", on: !model.paintAdds, tint: Color(red: 1, green: 0.42, blue: 0.4), label: "Remove") {
                        model.paintAdds = false
                    }
                    brushButton("checkmark", on: true, tint: .white, label: "Done") { model.finishPaint() }
                        .padding(.leading, 6)
                    Spacer()
                }
                .padding(.leading, 12)
                .padding(.bottom, 12)
            }
        }
        .onDisappear { stroke = [] }
    }

    private func brushButton(_ icon: String, on: Bool, tint: Color, label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .heavy))
                .foregroundStyle(on ? .black : .white)
                .frame(width: 44, height: 44)
                .background(on ? tint : Color.black.opacity(0.55), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(on ? 0 : 0.25), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(loc(label))
    }

    private func strokePath(_ pts: [CGPoint], add: Bool, width: CGFloat) -> some View {
        Path { p in
            guard let f = pts.first else { return }
            p.move(to: f)
            if pts.count == 1 { p.addLine(to: CGPoint(x: f.x + 0.5, y: f.y)) }
            for q in pts.dropFirst() { p.addLine(to: q) }
        }
        .stroke((add ? Theme.accent : Color(red: 1, green: 0.42, blue: 0.4)).opacity(0.55),
                style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        .allowsHitTesting(false)
    }

    /// Tracking: the frame being followed shows with what the tracker has on it, the progress sits small at the bottom.
    private func trackingLive(_ a: AnalysisState, _ canvas: CGSize) -> some View {
        let sure = model.trackLiveLook?.sure ?? true
        let covered = model.trackLiveLook.map { !$0.sure && $0.used == 0 && !$0.boxOnly } ?? false
        return ZStack(alignment: .bottom) {
            Color.clear   // the progress sits at the bottom from the start
            if let scene = model.trackLiveScene, let live = model.trackLiveTrace, let map = model.trackMap(live.target, canvas) {
                TrackMarks(scene: scene, map: map)
            }
            HStack(spacing: 12) {
                if !sure {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 13, weight: .bold))
                        .foregroundStyle(TrackMarks.unsure)
                }
                Text(verbatim: (sure ? loc(a.title) : loc(covered ? "Covered, looking for it" : "Not sure")) + " \(Int(a.progress * 100)) %")
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.7)
                ProgressView(value: a.progress).tint(sure ? Theme.accent : TrackMarks.unsure).frame(width: sure ? 90 : 50)
                Button { model.cancelAnalysis() } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .heavy)).foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(loc("Cancel"))
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.black.opacity(0.7), in: Capsule())
            .padding(.bottom, 12)
        }
    }

    private func analysisOverlay(_ a: AnalysisState) -> some View {
        VStack(spacing: 10) {
            Text(loc(a.title) + " \(Int(a.progress * 100)) %").font(.headline.weight(.bold))
            ProgressView(value: a.progress).tint(Theme.accent).frame(width: 180)
            Button { model.cancelAnalysis() } label: {
                Text("Cancel").font(.subheadline.weight(.bold)).foregroundStyle(.white.opacity(0.8))
            }
            .buttonStyle(.plain)
        }
        .padding(18)
        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 16))
    }

    /// Snap guides while dragging.
    @ViewBuilder
    private func guides(_ canvas: CGSize) -> some View {
        let g = (model.live?.guides ?? []).union(model.overlayGuides)
        if !g.isEmpty {
            let w = canvas.width, h = canvas.height
            Path { p in
                if g.contains(.centerX) { p.move(to: CGPoint(x: w / 2, y: 0)); p.addLine(to: CGPoint(x: w / 2, y: h)) }
                if g.contains(.centerY) { p.move(to: CGPoint(x: 0, y: h / 2)); p.addLine(to: CGPoint(x: w, y: h / 2)) }
                if g.contains(.left) { p.move(to: CGPoint(x: 1, y: 0)); p.addLine(to: CGPoint(x: 1, y: h)) }
                if g.contains(.right) { p.move(to: CGPoint(x: w - 1, y: 0)); p.addLine(to: CGPoint(x: w - 1, y: h)) }
                if g.contains(.top) { p.move(to: CGPoint(x: 0, y: 1)); p.addLine(to: CGPoint(x: w, y: 1)) }
                if g.contains(.bottom) { p.move(to: CGPoint(x: 0, y: h - 1)); p.addLine(to: CGPoint(x: w, y: h - 1)) }
            }
            .stroke(Theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            .allowsHitTesting(false)
        }
    }

    /// Composition guides (Guides panel): under the social layout, hidden in full screen.
    @ViewBuilder
    private func frameGuides(_ canvas: CGSize) -> some View {
        if guidesOn && !model.fullscreen {
            FrameGuidesView(guides: FrameGuide.parse(guideList), frame: guideFrame, size: canvas)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    /// The picked app's covered areas, dimmed, while a title moves (or right after picking one).
    @ViewBuilder
    private func safeZoneLayer(_ canvas: CGSize) -> some View {
        if (safeZoneAlways || model.safeZoneFlash) && safeZone != .off && !model.fullscreen && SafeZone.fits(canvas) {
            PlatformMock(zone: safeZone, size: canvas, active: model.movingTitle || model.safeZoneFlash, danger: model.titleInDanger)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .transition(.opacity)
        }
    }

    /// Dashed outline around the captions while they move, and while Captions > Layout is open (they can be dragged).
    @ViewBuilder
    private func captionBox(_ canvas: CGSize) -> some View {
        if model.movingCaptions || (model.captionLayoutOpen && !model.isPlaying), let b = model.captionBox(canvas: canvas) {
            Path { p in
                let m = CGAffineTransform(rotationAngle: b.rotation).concatenating(CGAffineTransform(translationX: b.center.x, y: b.center.y))
                let w = b.size.width, h = b.size.height
                p.addLines([CGPoint(x: -w / 2, y: -h / 2), CGPoint(x: w / 2, y: -h / 2),
                            CGPoint(x: w / 2, y: h / 2), CGPoint(x: -w / 2, y: h / 2)].map { $0.applying(m) })
                p.closeSubpath()
            }
            .stroke(Theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
            .allowsHitTesting(false)
        }
    }

    /// Scale and angle while transforming.
    @ViewBuilder
    private var readout: some View {
        if let l = model.live, l.active {
            let deg = Int((l.t.rotation * 180 / .pi).rounded())
            VStack {
                Text(verbatim: "\(Int((l.t.scale * 100).rounded()))%   \(deg)°")
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Theme.accent, in: Capsule())
                    .padding(.top, 10)
                Spacer()
            }
            .allowsHitTesting(false)
        }
    }
}

/// Brief play / pause symbol that pops and fades over the preview.
private struct PlayPulse: View {
    let icon: String
    @State private var on = false

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 30, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 72, height: 72)
            .background(.black.opacity(0.45), in: Circle())
            .scaleEffect(on ? 1.15 : 0.8)
            .opacity(on ? 0 : 1)
            .allowsHitTesting(false)
            .onAppear { withAnimation(.easeOut(duration: 0.55)) { on = true } }
    }
}

/// SwiftUI copy of the compositor math, used while fingers are down (instant, no re-render).
struct LiveFrame: View {
    let live: LiveTransform
    let image: UIImage
    let canvas: CGSize
    let canvasAspect: Double

    var body: some View {
        let base = Clip.baseFraction(aspect: live.aspect, fill: live.fill, canvasAspect: canvasAspect)
        let bw: CGFloat = base.width * canvas.width, bh: CGFloat = base.height * canvas.height
        let t = live.t
        let card = t.card(bw, bh, canvas: canvas)
        ZStack {
            Color.black
            placed(bw, bh)
                .projectionEffect(Self.projection(card))
                .opacity(card.map { !$0.front && t.hideBack } == true ? 0 : 1)
        }
        .frame(width: canvas.width, height: canvas.height)
        .clipped()
        .allowsHitTesting(false)
    }

    /// The flat placement: the picture at the canvas' top left, moved by the same matrix the compositor uses.
    private func placed(_ bw: CGFloat, _ bh: CGFloat) -> some View {
        let m = CGAffineTransform(translationX: -bw / 2, y: -bh / 2)
            .concatenating(live.t.onCanvas(bw, bh, canvas: canvas))
        return ZStack(alignment: .topLeading) {
            Image(uiImage: image)
                .resizable()
                .frame(width: bw, height: bh)
                .scaleEffect(x: live.flip.x, y: live.flip.y)
                .transformEffect(m)
        }
        .frame(width: canvas.width, height: canvas.height, alignment: .topLeading)
    }

    /// The 3D turn as SwiftUI's projection (identity when flat).
    static func projection(_ c: Card3D?) -> ProjectionTransform {
        var p = ProjectionTransform()
        guard let c else { return p }
        p.m11 = c.m11; p.m12 = c.m12; p.m13 = c.m13
        p.m21 = c.m21; p.m22 = c.m22; p.m23 = c.m23
        p.m31 = c.m31; p.m32 = c.m32; p.m33 = c.m33
        return p
    }
}

/// Trim viewer: the frame at the edge being trimmed (the new first or last frame), with how much changed.
/// Slip: the new first and last frame side by side (or stacked, on a tall canvas), and how far the footage moved.
struct SlipTwoUp: View {
    let view: SlipView
    let canvas: CGSize

    var body: some View {
        let tall = canvas.height > canvas.width
        ZStack(alignment: .top) {
            Color.black
            let layout = tall ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
            layout {
                frame(view.first, "Start")
                frame(view.last, "End")
            }
            .padding(6)
            Text(verbatim: Fmt.delta(view.delta))
                .font(.system(size: 15, weight: .bold).monospacedDigit())
                .foregroundStyle(.black)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(Theme.accent, in: Capsule())
                .padding(.top, 10)
        }
        .allowsHitTesting(false)
    }

    private func frame(_ img: UIImage?, _ label: String) -> some View {
        ZStack(alignment: .bottomLeading) {
            Color(white: 0.08)
            if let img { Image(uiImage: img).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity) }
            Text(loc(label)).font(.system(size: 11, weight: .heavy)).textCase(.uppercase).foregroundStyle(.black)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(.white, in: Capsule())
                .padding(8)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

struct TrimTwoUp: View {
    let view: TrimView

    var body: some View {
        ZStack(alignment: .top) {
            Color.black
            if view.roll {
                // roll: the left clip's last frame and the right clip's first, side by side
                HStack(spacing: 3) {
                    side(view.left)
                    side(view.right)
                }
            } else if let img = view.leading ? view.right : view.left {
                Image(uiImage: img).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            VStack(spacing: 6) {
                Text(verbatim: Fmt.delta(view.delta))
                    .font(.system(size: 15, weight: .bold).monospacedDigit())
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Theme.accent, in: Capsule())
                // trimming (not rolling, popup not open yet): how to get the exact length
                if !view.roll && !view.precise {
                    Label(loc("Tap anywhere while holding for precise trim"), systemImage: "pencil")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(.black.opacity(0.55), in: Capsule())
                }
            }
            .padding(.top, 10)
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func side(_ img: UIImage?) -> some View {
        if let img {
            Image(uiImage: img).resizable().scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Color.black.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: Fullscreen

/// Clean fullscreen playback for screen recording: tap = play / pause, double-tap = exit.
/// The scrub bar exists only while paused and vanishes the instant playback starts.
struct FullscreenPlayer: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black
            PlayerLayerView(player: model.player)
            if !model.isPlaying {
                scrubBar
                    .transaction { $0.animation = nil }
            }
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { exit() }
        .onTapGesture {
            guard !model.justCompared else { return }
            model.togglePlay()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()   // felt, not seen: screen recordings stay clean
        }
        // hold: before / after (effects off until the finger lifts)
        .gesture(HoldToCompare { on in model.setEffectsBypassed(on) })
        // a horizontal video: turn the phone and it fills the screen sideways
        .onAppear {
            let s = model.project.canvas.size(shortSide: 1080)
            Orientation.allowLandscape(s.width > s.height)
        }
        .onDisappear { Orientation.allowLandscape(false) }
        // swipe up (or down) to leave fullscreen
        .simultaneousGesture(
            DragGesture(minimumDistance: 30)
                .onEnded { v in
                    let dy = v.translation.height, dx = v.translation.width
                    guard abs(dy) > 80, abs(dy) > abs(dx) * 1.5 else { return }
                    exit()
                }
        )
    }

    private func exit() {
        withAnimation(.easeOut(duration: 0.2)) { model.fullscreen = false }
    }

    private var scrubBar: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(spacing: 10) {
                GeometryReader { g in
                    let p = model.duration > 0 ? model.currentTime / model.duration : 0
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.25)).frame(height: 4)
                        Capsule().fill(Theme.accent).frame(width: max(0, g.size.width * p), height: 4)
                        Circle().fill(.white).frame(width: 16, height: 16)
                            .offset(x: g.size.width * p - 8)
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { v in
                                model.isScrubbing = true
                                model.scrubFrame(to: Double(max(0, min(1, v.location.x / g.size.width))) * model.duration)
                            }
                            .onEnded { _ in model.isScrubbing = false }
                    )
                }
                .frame(height: 30)
                HStack {
                    PlayheadReader(clock: model.clock) { now in Text(Fmt.time(now)) }
                    Spacer()
                    Text(Fmt.time(model.duration)).foregroundStyle(.white.opacity(0.6))
                }
                .font(.footnote.monospacedDigit().weight(.semibold))
            }
            // a visible way out next to the bar (double-tap and swiping still work too)
            Button(action: exit) {
                Image(systemName: "arrow.down.right.and.arrow.up.left")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.16), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(loc("Exit fullscreen"))
        }
        .padding(.horizontal, 22)
        .padding(.top, 50)
        .padding(.bottom, 40)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
    }
}

struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    final class LayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        let v = LayerView()
        v.backgroundColor = .black
        v.playerLayer.videoGravity = .resizeAspect
        v.playerLayer.player = player
        return v
    }

    func updateUIView(_ v: LayerView, context: Context) {
        if v.playerLayer.player !== player { v.playerLayer.player = player }
    }
}


/// A line of the picture the crop snapped to (iOS 1.4.1): an edge (0 or 1) or the middle (0.5), across or down.
struct CropSnapLine: Hashable {
    var vertical: Bool
    var at: Double
}
