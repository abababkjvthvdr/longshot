import SwiftUI
import Photos
import PhotosUI
import CoreImage.CIFilterBuiltins

struct EditableImage: Identifiable { let id = UUID(); let image: UIImage }

/// 编辑器参数：单例 + 即时写入本地存储，和是否保存图片无关
final class EditorSettings {
    static let shared = EditorSettings()
    private let d = UserDefaults.standard

    var fontSize: Double { didSet { d.set(fontSize, forKey: "ed.fontSize") } }
    var angle: Double { didSet { d.set(angle, forKey: "ed.angle") } }
    var arrowW: Double { didSet { d.set(arrowW, forKey: "ed.arrowW") } }
    var boxW: Double { didSet { d.set(boxW, forKey: "ed.boxW") } }
    var brushW: Double { didSet { d.set(brushW, forKey: "ed.brushW") } }
    var colorHex: String { didSet { d.set(colorHex, forKey: "ed.color") } }

    private init() {
        fontSize = d.object(forKey: "ed.fontSize") as? Double ?? 90
        angle = d.object(forKey: "ed.angle") as? Double ?? 0
        arrowW = d.object(forKey: "ed.arrowW") as? Double ?? 6
        boxW = d.object(forKey: "ed.boxW") as? Double ?? 6
        brushW = d.object(forKey: "ed.brushW") as? Double ?? 40
        colorHex = d.string(forKey: "ed.color") ?? "#FF0000"
    }
}

/// 图片编辑：浏览缩放 / 文字 / 箭头 / 框 / 马赛克 / 裁剪。
struct EditorScreen: View {
    @Environment(\.dismiss) private var dismiss
    let source: UIImage

    enum Tool: String, CaseIterable {
        case browse = "浏览", text = "文字", sticker = "贴纸", arrow = "箭头", box = "框", mosaic = "马赛克", crop = "裁剪"
    }
    enum Handle { case none, crop, textMove }

    struct StickerItem: Identifiable { let id = UUID(); var image: UIImage; var p: CGPoint; var size: Double; var ord: Int = 0 }
    struct TextItem: Identifiable { let id = UUID(); var text: String; var p: CGPoint; var size: CGFloat; var color: Color; var angle: Double = 0 }
    struct ArrowItem: Identifiable { let id = UUID(); var a: CGPoint; var b: CGPoint; var w: CGFloat; var ord: Int }
    struct BoxItem: Identifiable { let id = UUID(); var r: CGRect; var w: CGFloat; var color: Color; var ord: Int }
    struct MosaicItem: Identifiable { let id = UUID(); var r: CGRect; var ord: Int }

    @State private var tool: Tool = .browse
    @State private var zoom: CGFloat = 1
    @State private var texts: [TextItem] = []
    @State private var stickers: [StickerItem] = []
    @State private var stickerPick: PhotosPickerItem?
    @State private var chosenSticker: UUID?
    @State private var recentStickers: [UIImage] = []
    @State private var showRecent = false
    @AppStorage("ed.stickerSize") private var stickerSize: Double = 40
    @State private var arrows: [ArrowItem] = []
    @State private var boxes: [BoxItem] = []
    @State private var mosaics: [MosaicItem] = []
    @State private var strokes: [(pts: [CGPoint], ord: Int)] = []
    @State private var seq = 0
    @State private var mosaicBox = false
    @State private var pix: UIImage?
    @State private var chosen: UUID?
    @State private var color: Color = .red
    @AppStorage("ed.fontSize") private var fontSizeRaw: Double = 6
    @AppStorage("ed.arrowW") private var arrowWRaw: Double = 6
    @AppStorage("ed.boxW") private var boxWRaw: Double = 6
    @AppStorage("ed.brushW") private var brushWRaw: Double = 40
    @AppStorage("ed.angle") private var angleRaw: Double = 0
    @AppStorage("ed.color") private var colorHex: String = "#FF0000"
    private var lineWidth: CGFloat {
        get { CGFloat(fontSizeRaw) }
        nonmutating set { fontSizeRaw = Double(newValue) }
    }
    private var arrowW: CGFloat { get { CGFloat(arrowWRaw) } nonmutating set { arrowWRaw = Double(newValue) } }
    private var boxW: CGFloat { get { CGFloat(boxWRaw) } nonmutating set { boxWRaw = Double(newValue) } }
    private var brushW: CGFloat { get { CGFloat(brushWRaw) } nonmutating set { brushWRaw = Double(newValue) } }
    private var textAngle: Double { get { angleRaw } nonmutating set { angleRaw = newValue } }
    @State private var draft: CGRect?
    @State private var arrowDraft: (CGPoint, CGPoint)?
    @State private var brush: [CGPoint] = []
    @State private var cropRect = CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
    @State private var image: UIImage?          // 裁剪后的图
    @State private var pendingText = ""
    @State private var askText = false
    @State private var tapPoint: CGPoint = .zero
    @State private var msg: String?

    private var base: UIImage { image ?? source }

    // MARK: 回退（撤销 / 重做）
    /// 一步编辑的完整快照：文字 / 贴纸 / 箭头 / 框 / 马赛克 / 裁剪框 / 裁剪后的图。
    /// 任何一个工具动了之前先存一份，点「回退」就整份还原 —— 这样每个功能都能退。
    struct Snap {
        var texts: [TextItem] = []
        var stickers: [StickerItem] = []
        var arrows: [ArrowItem] = []
        var boxes: [BoxItem] = []
        var mosaics: [MosaicItem] = []
        var strokes: [(pts: [CGPoint], ord: Int)] = []
        var cropRect: CGRect = CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
        var image: UIImage?
    }
    @State private var undoStack: [Snap] = []
    @State private var redoStack: [Snap] = []
    @State private var lastSnapAt = Date.distantPast
    @State private var draggingText: UUID?
    @State private var draggingSticker: UUID?

    private func snapshot() -> Snap {
        Snap(texts: texts, stickers: stickers, arrows: arrows, boxes: boxes,
             mosaics: mosaics, strokes: strokes, cropRect: cropRect, image: image)
    }
    /// 改动之前存一份（一次编辑最多留 60 步）
    private func remember() {
        undoStack.append(snapshot())
        if undoStack.count > 60 { undoStack.removeFirst() }
        redoStack.removeAll()
        lastSnapAt = Date()
    }
    /// 滑杆那种连续改动：0.6 秒内只记一步，不然退一次只挪一像素
    private func rememberThrottled() {
        if Date().timeIntervalSince(lastSnapAt) > 0.6 { remember() }
    }
    private func apply(_ s: Snap) {
        texts = s.texts; stickers = s.stickers; arrows = s.arrows
        boxes = s.boxes; mosaics = s.mosaics; strokes = s.strokes
        cropRect = s.cropRect
        if image !== s.image {
            image = s.image
            pix = EditorScreen.pixelate(base, 26)
        }
    }
    private func undo() {
        guard let s = undoStack.popLast() else { return }
        redoStack.append(snapshot())
        apply(s)
    }
    private func redo() {
        guard let s = redoStack.popLast() else { return }
        undoStack.append(snapshot())
        apply(s)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                GeometryReader { geo in
                    canvas(geo.size)
                }
                panel
            }
            .overlay(alignment: .trailing) {
                GeometryReader { g in
                    VStack(spacing: 6) {
                        Slider(value: $zoom, in: 0.4...3)
                            .rotationEffect(.degrees(-90))
                            .frame(width: g.size.height * 0.85)
                            .frame(width: 30, height: g.size.height * 0.85)
                        Text("\(Int(zoom * 100))%").font(.caption2)
                            .padding(3).background(.ultraThinMaterial, in: Capsule())
                    }
                    .frame(width: 34)
                    .position(x: g.size.width - 22, y: g.size.height / 2)
                }
                .allowsHitTesting(true)
            }
            .onAppear {
                loadRecentStickers()
                let d = UserDefaults.standard
                if d.object(forKey: "ed.fontSize") != nil { lineWidth = d.double(forKey: "ed.fontSize") }
                if d.object(forKey: "ed.arrowW") != nil { arrowW = d.double(forKey: "ed.arrowW") }
                if d.object(forKey: "ed.boxW") != nil { boxW = d.double(forKey: "ed.boxW") }
                if d.object(forKey: "ed.brushW") != nil { brushW = d.double(forKey: "ed.brushW") }
                if d.object(forKey: "ed.angle") != nil { textAngle = d.double(forKey: "ed.angle") }
                if let hex = d.string(forKey: "ed.color"), let c = UIColor(hexString: hex) { color = Color(c) }
                pix = EditorScreen.pixelate(base, 26)
            }
            .onChange(of: lineWidth) { _, v in UserDefaults.standard.set(v, forKey: "ed.fontSize") }
            .onChange(of: arrowW) { _, v in UserDefaults.standard.set(v, forKey: "ed.arrowW") }
            .onChange(of: boxW) { _, v in UserDefaults.standard.set(v, forKey: "ed.boxW") }
            .onChange(of: brushW) { _, v in UserDefaults.standard.set(v, forKey: "ed.brushW") }
            .onChange(of: textAngle) { _, v in UserDefaults.standard.set(v, forKey: "ed.angle") }
            .onChange(of: color) { _, v in UserDefaults.standard.set(UIColor(v).hexString, forKey: "ed.color") }
            .navigationTitle("编辑")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { save() } }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { undo() } label: {
                        Label("撤销", systemImage: "arrow.uturn.backward")
                    }
                    .disabled(undoStack.isEmpty)
                    Button { redo() } label: {
                        Label("重做", systemImage: "arrow.uturn.forward")
                    }
                    .disabled(redoStack.isEmpty)
                    Spacer()
                    Text("可撤销 \(undoStack.count) 步").font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .alert("输入文字", isPresented: $askText) {
                TextField("内容", text: $pendingText)
                Button("取消", role: .cancel) { pendingText = "" }
                Button("添加") {
                    if !pendingText.isEmpty {
                        remember()
                        let item = TextItem(text: pendingText, p: tapPoint, size: CGFloat(fontSizeRaw), color: color)
                        texts.append(item)
                        chosen = item.id
                        lineWidth = 90
                    }
                    pendingText = ""
                }
            }
            .alert(msg ?? "", isPresented: Binding(get: { msg != nil }, set: { if !$0 { msg = nil } })) {
                Button("好", role: .cancel) { msg = nil }
            }
        }
    }

    // MARK: 画布
    private func canvas(_ box: CGSize) -> some View {
        let natural = min(box.width, box.height * base.size.width / max(base.size.height, 1))
        let fitW = natural * (tool == .crop ? 0.98 : zoom)
        let fitH = fitW * base.size.height / max(base.size.width, 1)
        let offsetY = max(0, (box.height - fitH) / 2)
        let offsetX = max(0, (box.width - fitW) / 2)

        return ZStack(alignment: .topLeading) {
            Color.black.opacity(0.001)
            ZStack(alignment: .topLeading) {
                Image(uiImage: base).resizable().frame(width: fitW, height: fitH)
                gestures(fitW, fitH)
                marks(fitW, fitH)
                if tool == .crop { cropLayer(fitW, fitH) }
            }
            .frame(width: fitW, height: fitH)
            .offset(x: offsetX, y: offsetY)
            if tool == .crop {
                // 整块工作区都能落点，裁剪范围仍限制在图片内
                CropDragLayer(frame: CGRect(x: offsetX, y: offsetY, width: fitW, height: fitH)) { r in
                    cropRect = r
                }
                .frame(width: box.width, height: box.height)
            }
        }
        .frame(width: box.width, height: box.height)
        .clipped()
    }

    @ViewBuilder
    private func marks(_ w: CGFloat, _ h: CGFloat) -> some View {
        let k = w / max(base.size.width, 1)
        Canvas { ctx, _ in
            let mosaicSource = pix.map { Image(uiImage: $0).resizable() }
            enum Kind { case mosaic(CGRect), stroke([CGPoint]), box(BoxItem), arrow(ArrowItem), sticker(StickerItem) }
            var kinds: [(Int, Kind)] = []
            for m in mosaics { kinds.append((m.ord, .mosaic(m.r))) }
            for st in strokes { kinds.append((st.ord, .stroke(st.pts))) }
            for b in boxes { kinds.append((b.ord, .box(b))) }
            for a in arrows { kinds.append((a.ord, .arrow(a))) }

            for (_, kind) in kinds.sorted(by: { $0.0 < $1.0 }) {
                switch kind {
                case .mosaic(let r0):
                    let r = CGRect(x: r0.minX * w, y: r0.minY * h, width: r0.width * w, height: r0.height * h)
                    if let src = mosaicSource {
                        ctx.drawLayer { layer in
                            layer.clip(to: Path(r))
                            layer.draw(src, in: CGRect(x: 0, y: 0, width: w, height: h))
                        }
                    }
                case .stroke(let pts):
                    var path = Path()
                    path.addLines(pts.map { CGPoint(x: $0.x * w, y: $0.y * h) })
                    if let src = mosaicSource {
                        ctx.drawLayer { layer in
                            layer.clip(to: path.strokedPath(StrokeStyle(lineWidth: brushW * k, lineCap: .round, lineJoin: .round)))
                            layer.draw(src, in: CGRect(x: 0, y: 0, width: w, height: h))
                        }
                    }
                case .box(let b):
                    let r = CGRect(x: b.r.minX * w, y: b.r.minY * h, width: b.r.width * w, height: b.r.height * h)
                    ctx.stroke(Path(r), with: .color(b.color), lineWidth: b.w * k)
                case .sticker(let st):
                    let side = base.size.width * (st.size / 100) * k
                    let ratio = st.image.size.height / max(st.image.size.width, 1)
                    ctx.draw(Image(uiImage: st.image),
                             in: CGRect(x: st.p.x * w - side / 2, y: st.p.y * h - side * ratio / 2,
                                        width: side, height: side * ratio))
                case .arrow(let a):
                    let s0 = CGPoint(x: a.a.x * w, y: a.a.y * h)
                    let e0 = CGPoint(x: a.b.x * w, y: a.b.y * h)
                    let ang = atan2(e0.y - s0.y, e0.x - s0.x)
                    let lw = a.w * k
                let head = max(12 * k, lw * 4)
                    var p = Path()
                    p.move(to: s0)
                    p.addLine(to: CGPoint(x: e0.x - head * 0.8 * cos(ang), y: e0.y - head * 0.8 * sin(ang)))
                    ctx.stroke(p, with: .color(.red), lineWidth: lw)
                    var tri = Path()
                    tri.move(to: e0)
                    tri.addLine(to: CGPoint(x: e0.x - head * cos(ang) + head * 0.5 * sin(ang),
                                            y: e0.y - head * sin(ang) - head * 0.5 * cos(ang)))
                    tri.addLine(to: CGPoint(x: e0.x - head * cos(ang) - head * 0.5 * sin(ang),
                                            y: e0.y - head * sin(ang) + head * 0.5 * cos(ang)))
                    tri.closeSubpath()
                    ctx.fill(tri, with: .color(.red))
                }
            }
            if brush.count > 1, let src = mosaicSource {
                var path = Path()
                path.addLines(brush.map { CGPoint(x: $0.x * w, y: $0.y * h) })
                ctx.drawLayer { layer in
                    layer.clip(to: path.strokedPath(StrokeStyle(lineWidth: brushW * k, lineCap: .round, lineJoin: .round)))
                    layer.draw(src, in: CGRect(x: 0, y: 0, width: w, height: h))
                }
            }
            if let d = draft, tool != .crop {
                ctx.stroke(Path(CGRect(x: d.minX * w, y: d.minY * h, width: d.width * w, height: d.height * h)),
                           with: .color(.blue), lineWidth: 2)
            }
        }
        .allowsHitTesting(false)
        .overlay {
            ForEach(texts) { t in
                Text(t.text)
                    .font(.system(size: t.size * k))
                    .foregroundColor(t.color)
                    .padding(4)
                    .overlay(Rectangle().stroke(chosen == t.id ? Color.blue : Color.clear, lineWidth: 1))
                    .rotationEffect(.degrees(t.angle))
                    .position(x: t.p.x * w, y: t.p.y * h)
                    .gesture(DragGesture(minimumDistance: 6)
                        .onChanged { v in
                            guard tool == .text else { return }
                            if chosen != t.id { chosen = t.id }
                            if draggingText != t.id { remember(); draggingText = t.id }
                            if let i = texts.firstIndex(where: { $0.id == t.id }) {
                                texts[i].p = CGPoint(x: v.location.x / w, y: v.location.y / h)
                            }
                        }
                        .onEnded { _ in draggingText = nil })
                    .onTapGesture { chosen = t.id }
            }
            ForEach(stickers) { st in
                let side = base.size.width * (st.size / 100) * k
                let ratio = st.image.size.height / max(st.image.size.width, 1)
                Image(uiImage: st.image)
                    .resizable()
                    .frame(width: side, height: side * ratio)
                    .overlay(Rectangle().stroke(chosenSticker == st.id ? Color.blue : Color.clear, lineWidth: 1.5))
                    .overlay(alignment: .topTrailing) {
                        if chosenSticker == st.id {
                            Button {
                                remember()
                                stickers.removeAll { $0.id == st.id }
                                chosenSticker = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill").font(.system(size: 22)).foregroundStyle(.white, .red)
                            }.offset(x: 12, y: -12)
                        }
                    }
                    .position(x: st.p.x * w, y: st.p.y * h)
                    .zIndex(Double(st.ord))
                    .gesture(DragGesture(minimumDistance: 1)
                        .onChanged { v in
                            guard tool == .sticker else { return }
                            chosenSticker = st.id
                            if draggingSticker != st.id { remember(); draggingSticker = st.id }
                            if let i = stickers.firstIndex(where: { $0.id == st.id }) {
                                stickers[i].p = CGPoint(x: v.location.x / w, y: v.location.y / h)
                            }
                        }
                        .onEnded { _ in draggingSticker = nil })
                    .onTapGesture { if tool == .sticker { chosenSticker = st.id } }
            }
        }
    }

    // MARK: 手势
    private func gestures(_ w: CGFloat, _ h: CGFloat) -> some View {
        Color.white.opacity(0.001)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    let p = norm(v.location, w, h)
                    switch tool {
                    case .text, .sticker: break
                    case .arrow: arrowDraft = (norm(v.startLocation, w, h), p)
                    case .box: draft = rect(norm(v.startLocation, w, h), p)
                    case .mosaic:
                        if mosaicBox { draft = rect(norm(v.startLocation, w, h), p) } else { brush.append(p) }
                    case .crop: cropRect = rect(norm(v.startLocation, w, h), p)
                    case .browse: break
                    }
                }
                .onEnded { v in
                    let p = norm(v.location, w, h)
                    switch tool {
                    case .sticker:
                        guard tool == .sticker else { break }
                        if hypot(v.translation.width, v.translation.height) < 12 {
                            // 点选：找最上层、且点在范围内的贴纸
                            var hit: StickerItem?
                            for st in stickers.sorted(by: { $0.ord > $1.ord }) {
                                let wpx = base.size.width * (st.size / 100)
                                let hpx = wpx * st.image.size.height / max(st.image.size.width, 1)
                                let rect = CGRect(x: st.p.x * base.size.width - wpx / 2,
                                                  y: st.p.y * base.size.height - hpx / 2,
                                                  width: wpx, height: hpx)
                                if rect.contains(CGPoint(x: p.x * base.size.width, y: p.y * base.size.height)) {
                                    hit = st; break
                                }
                            }
                            chosenSticker = hit?.id
                        }
                    case .text:
                        if hypot(v.translation.width, v.translation.height) < 12 {
                            tapPoint = p; askText = true
                        }
                    case .arrow:
                        if let d = arrowDraft, hypot(v.translation.width, v.translation.height) > 8 {
                            remember()
                            seq += 1; arrows.append(ArrowItem(a: d.0, b: d.1, w: arrowW, ord: seq))
                        }
                        arrowDraft = nil
                    case .box:
                        if let r = draft, r.width > 0.01, r.height > 0.01 {
                            remember()
                            seq += 1; boxes.append(BoxItem(r: r, w: boxW, color: color, ord: seq))
                        }
                        draft = nil
                    case .mosaic:
                        if mosaicBox {
                            if let r = draft, r.width > 0.01, r.height > 0.01 {
                                remember()
                                seq += 1; mosaics.append(MosaicItem(r: r, ord: seq))
                            }
                            draft = nil
                        } else {
                            if brush.count > 1 { remember(); seq += 1; strokes.append((brush, seq)) }
                            brush.removeAll()
                        }
                    case .crop: break
                    case .browse: break
                    }
                })
    }

    // MARK: 裁剪层
    @ViewBuilder
    private func cropLayer(_ w: CGFloat, _ h: CGFloat) -> some View {
        let r = cropRect
        let box = CGRect(x: r.minX * w, y: r.minY * h, width: r.width * w, height: r.height * h)
        ZStack(alignment: .topLeading) {
            Path { p in
                p.addRect(CGRect(x: 0, y: 0, width: w, height: box.minY))
                p.addRect(CGRect(x: 0, y: box.maxY, width: w, height: h - box.maxY))
                p.addRect(CGRect(x: 0, y: box.minY, width: box.minX, height: box.height))
                p.addRect(CGRect(x: box.maxX, y: box.minY, width: w - box.maxX, height: box.height))
            }
            .fill(Color.black.opacity(0.45))
            .allowsHitTesting(false)
            Path { p in
                p.addRect(box)
                for k in 1..<3 {
                    p.move(to: CGPoint(x: box.minX + box.width * CGFloat(k) / 3, y: box.minY))
                    p.addLine(to: CGPoint(x: box.minX + box.width * CGFloat(k) / 3, y: box.maxY))
                    p.move(to: CGPoint(x: box.minX, y: box.minY + box.height * CGFloat(k) / 3))
                    p.addLine(to: CGPoint(x: box.maxX, y: box.minY + box.height * CGFloat(k) / 3))
                }
            }
            .stroke(Color.white, lineWidth: 1.2)
            .allowsHitTesting(false)
            ForEach(0..<4, id: \.self) { i in
                let px = (i % 2 == 0) ? box.minX + 12 : box.maxX - 12
                let py = (i < 2) ? box.minY + 12 : box.maxY - 12
                Circle().fill(Color.white).frame(width: 26, height: 26)
                    .position(x: px, y: py)
                    .gesture(DragGesture()
                        .onChanged { v in
                            var nr = cropRect
                            let dx = v.translation.width / max(w, 1)
                            let dy = v.translation.height / max(h, 1)
                            if i % 2 == 0 { nr.origin.x += dx; nr.size.width -= dx } else { nr.size.width += dx }
                            if i < 2 { nr.origin.y += dy; nr.size.height -= dy } else { nr.size.height += dy }
                            cropRect = clampRect(nr)
                        })
            }
        }
        .frame(width: w, height: h)
    }

    // MARK: 控制面板
    @ViewBuilder
    private var panel: some View {
        VStack(spacing: 8) {
            // 撤销 / 重做：醒目的独立按钮，避免藏在底部工具栏里找不到
            HStack(spacing: 10) {
                Button {
                    undo()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.uturn.backward.circle.fill")
                        Text("撤销上一步")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(undoStack.isEmpty)

                Button {
                    redo()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.uturn.forward.circle.fill")
                        Text("重做")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(redoStack.isEmpty)
            }
            .padding(.horizontal)
            .padding(.top, 4)

            Picker("", selection: $tool) {
                ForEach(Tool.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).padding(.horizontal)
            if tool == .sticker {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        PhotosPicker(selection: $stickerPick, matching: .images) {
                            Label("选择贴纸", systemImage: "face.smiling")
                        }
                        .onChange(of: stickerPick) { _, item in
                            guard let item else { return }
                            Task {
                                if let d = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: d) {
                                    await MainActor.run {
                                        remember()
                                        seq += 1
                                        let s = StickerItem(image: img, p: CGPoint(x: 0.5, y: 0.5), size: max(30, stickerSize), ord: seq)
                                        stickers.append(s)
                                        chosenSticker = s.id
                                        saveRecent(img)
                                        stickerPick = nil
                                    }
                                }
                            }
                        }
                        if !recentStickers.isEmpty {
                            DisclosureGroup("最近贴纸 (\(recentStickers.count))", isExpanded: $showRecent) {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(Array(recentStickers.enumerated()), id: \.offset) { idx, img in
                                            ZStack(alignment: .topTrailing) {
                                                Image(uiImage: img).resizable().scaledToFill()
                                                    .frame(width: 56, height: 56).clipped()
                                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.5)))
                                                    .onTapGesture {
                                                        remember()
                                                        seq += 1
                                                        let s = StickerItem(image: img, p: CGPoint(x: 0.5, y: 0.5), size: max(30, stickerSize), ord: seq)
                                                        stickers.append(s); chosenSticker = s.id
                                                    }
                                                    .onLongPressGesture { deleteRecent(idx) }
                                                Button { deleteRecent(idx) } label: {
                                                    Image(systemName: "xmark.circle.fill")
                                                        .font(.system(size: 14))
                                                        .foregroundStyle(.white, .red)
                                                }
                                                .buttonStyle(.plain)
                                                .offset(x: 5, y: -5)
                                            }
                                        }
                                    }.padding(.vertical, 4)
                                }.frame(height: 60)
                            }.font(.caption)
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("大小 \(Int(stickerSize))%").font(.caption2)
                        Slider(value: Binding(get: { stickerSize }, set: { v in
                            stickerSize = v
                            if let id = chosenSticker, let i = stickers.firstIndex(where: { $0.id == id }) {
                                rememberThrottled()
                                stickers[i].size = v
                            }
                        }), in: 1...100)
                    }
                    Spacer(minLength: 0)
                }.padding(.horizontal)
            }

            if tool == .crop {
                HStack(spacing: 20) {
                    Button("应用裁剪") {
                        remember()
                        guard let cg = base.cgImage?.cropping(to: CGRect(x: cropRect.minX * base.size.width,
                                                                         y: cropRect.minY * base.size.height,
                                                                         width: cropRect.width * base.size.width,
                                                                         height: cropRect.height * base.size.height)) else { return }
                        image = UIImage(cgImage: cg)
                        texts.removeAll(); arrows.removeAll(); boxes.removeAll(); mosaics.removeAll()
                        cropRect = CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
                    }
                    if image != nil { Button("还原裁剪") { remember(); image = nil; pix = EditorScreen.pixelate(base, 26) } }
                    Spacer()
                }.padding(.horizontal)
            }

            if tool == .mosaic {
                HStack(spacing: 10) {
                    Picker("", selection: $mosaicBox) { Text("手涂").tag(false); Text("方框").tag(true) }
                        .pickerStyle(.segmented).frame(width: 150)
                    Text("粗细").font(.caption)
                    Slider(value: $brushWRaw, in: 8...120)
                    Spacer()
                }.padding(.horizontal)
            }
            if tool == .arrow || tool == .box {
                HStack(spacing: 10) {
                    Text("粗细").font(.caption)
                    Slider(value: tool == .arrow ? $arrowWRaw : $boxWRaw, in: 1...24)
                        .onChange(of: arrowW) { _, v in rememberThrottled(); for i in arrows.indices { arrows[i].w = v } }
                        .onChange(of: boxW) { _, v in rememberThrottled(); for i in boxes.indices { boxes[i].w = v } }
                    Text("\(Int(tool == .arrow ? arrowW : boxW))").font(.caption2)
                }.padding(.horizontal)
            }

            HStack(spacing: 10) {
                if tool == .text {
                    Text("字号").font(.caption)
                    Slider(value: Binding(
                        get: {
                            if let id = chosen, let t = texts.first(where: { $0.id == id }) { return Double(t.size) }
                            return fontSizeRaw
                        },
                        set: { v in
                            fontSizeRaw = v                       // 始终记住默认字号
                            if let id = chosen, let i = texts.firstIndex(where: { $0.id == id }) {
                                rememberThrottled()
                                texts[i].size = CGFloat(v)        // 选中时同步改这段文字
                            }
                        }), in: 20...400)
                    Text("角度").font(.caption)
                    Slider(value: $angleRaw, in: 0...360).onChange(of: textAngle) { _, v in
                        if let id = chosen, let i = texts.firstIndex(where: { $0.id == id }) {
                            rememberThrottled()
                            texts[i].angle = v
                        }
                    }
                }
                ColorPicker("", selection: $color).labelsHidden()
            }.padding(.horizontal).padding(.bottom, 6)
        }
    }

    // MARK: 工具
    private func norm(_ p: CGPoint, _ w: CGFloat, _ h: CGFloat) -> CGPoint {
        CGPoint(x: min(max(p.x / max(w, 1), 0), 1), y: min(max(p.y / max(h, 1), 0), 1))
    }
    private func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
    private func clampRect(_ r: CGRect) -> CGRect {
        var x = max(0, min(1, r.minX)), y = max(0, min(1, r.minY))
        var w = max(0.04, r.width), h = max(0.04, r.height)
        if x + w > 1 { w = 1 - x }
        if y + h > 1 { h = 1 - y }
        return CGRect(x: x, y: y, width: w, height: h)
    }
    private func bounds(_ pts: [CGPoint]) -> CGRect? {
        guard let f = pts.first else { return nil }
        var r = CGRect(x: f.x, y: f.y, width: 0.01, height: 0.01)
        for p in pts { r = r.union(CGRect(x: p.x, y: p.y, width: 0.01, height: 0.01)) }
        return r
    }

    static func pixelate(_ image: UIImage, _ scale: CGFloat) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let f = CIFilter.pixellate()
        f.inputImage = CIImage(cgImage: cg)
        f.scale = Float(scale)
        f.center = CGPoint(x: CGFloat(cg.width) / 2, y: CGFloat(cg.height) / 2)
        guard let out = f.outputImage, let res = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: res)
    }

    private var stickerDir: URL? {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.appendingPathComponent("stickers")
        if let dir { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        return dir
    }

    private func loadRecentStickers() {
        guard let dir = stickerDir,
              let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return }
        recentStickers = names.sorted().compactMap { UIImage(contentsOfFile: dir.appendingPathComponent($0).path) }
    }

    private func saveRecent(_ image: UIImage) {
        guard let dir = stickerDir, let data = image.pngData() else { return }
        let name = String(format: "st_%.0f.png", Date().timeIntervalSince1970 * 1000)
        try? data.write(to: dir.appendingPathComponent(name))
        recentStickers.append(image)
        if recentStickers.count > 20 { recentStickers.removeFirst(recentStickers.count - 20) }
    }

    private func deleteRecent(_ index: Int) {
        guard let dir = stickerDir else { return }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path))?.sorted() ?? []
        if index < names.count { try? FileManager.default.removeItem(at: dir.appendingPathComponent(names[index])) }
        if index < recentStickers.count { recentStickers.remove(at: index) }
    }

    private func save() {
        let size = base.size
        let f = UIGraphicsImageRendererFormat.default(); f.scale = 1; f.opaque = true
        let out = UIGraphicsImageRenderer(size: size, format: f).image { ctx in
            base.draw(in: CGRect(origin: .zero, size: size))
            let pbase = Self.pixelate(base, 26) ?? base
            for m in mosaics {
                let r = CGRect(x: m.r.minX * size.width, y: m.r.minY * size.height,
                               width: m.r.width * size.width, height: m.r.height * size.height)
                if let cg = pbase.cgImage?.cropping(to: r) { UIImage(cgImage: cg).draw(in: r) }
            }
            for st in strokes {
                let pts = st.pts
                guard let first = pts.first else { continue }
                let path = UIBezierPath()
                path.move(to: CGPoint(x: first.x * size.width, y: first.y * size.height))
                for p in pts.dropFirst() { path.addLine(to: CGPoint(x: p.x * size.width, y: p.y * size.height)) }
                path.lineWidth = brushW; path.lineCapStyle = .round
                UIGraphicsGetCurrentContext()?.saveGState()
                path.addClip()
                pbase.draw(in: CGRect(origin: .zero, size: size))
                UIGraphicsGetCurrentContext()?.restoreGState()
            }
            for b in boxes {
                UIColor(b.color).setStroke()
                let p = UIBezierPath(rect: CGRect(x: b.r.minX * size.width, y: b.r.minY * size.height,
                                                  width: b.r.width * size.width, height: b.r.height * size.height))
                p.lineWidth = b.w; p.stroke()
            }
            for a in arrows {
                let s = CGPoint(x: a.a.x * size.width, y: a.a.y * size.height)
                let e = CGPoint(x: a.b.x * size.width, y: a.b.y * size.height)
                let ang = atan2(e.y - s.y, e.x - s.x)
                let head = max(12, a.w * 4)
                UIColor.red.setStroke(); UIColor.red.setFill()
                let p = UIBezierPath()
                p.move(to: s)
                p.addLine(to: CGPoint(x: e.x - head * 0.8 * cos(ang), y: e.y - head * 0.8 * sin(ang)))
                p.lineWidth = a.w; p.lineCapStyle = .round; p.stroke()
                let tri = UIBezierPath()
                tri.move(to: e)
                tri.addLine(to: CGPoint(x: e.x - head * cos(ang) + head * 0.5 * sin(ang),
                                        y: e.y - head * sin(ang) - head * 0.5 * cos(ang)))
                tri.addLine(to: CGPoint(x: e.x - head * cos(ang) - head * 0.5 * sin(ang),
                                        y: e.y - head * sin(ang) + head * 0.5 * cos(ang)))
                tri.close(); tri.fill()
            }
            for st in stickers.sorted(by: { $0.ord < $1.ord }) {
                let side = size.width * (st.size / 100)
                let ratio = st.image.size.height / max(st.image.size.width, 1)
                let r = CGRect(x: st.p.x * size.width - side / 2,
                               y: st.p.y * size.height - side * ratio / 2,
                               width: side, height: side * ratio)
                st.image.draw(in: r)
            }
            for t in texts {
                let ctx = UIGraphicsGetCurrentContext()
                ctx?.saveGState()
                ctx?.translateBy(x: t.p.x * size.width, y: t.p.y * size.height)
                ctx?.rotate(by: CGFloat(t.angle) * .pi / 180)
                (t.text as NSString).draw(at: .zero,
                                          withAttributes: [.font: UIFont.systemFont(ofSize: t.size),
                                                           .foregroundColor: UIColor(t.color)])
                ctx?.restoreGState()
            }
        }
        PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAsset(from: out)
        } completionHandler: { ok, err in
            DispatchQueue.main.async { msg = ok ? "已保存到相册" : "保存失败：\(err?.localizedDescription ?? "")" }
        }
    }
}


/// 覆盖整个工作区的裁剪拖拽层：可在图外起手，结果限制在图片内。
struct CropDragLayer: View {
    let frame: CGRect
    let onChange: (CGRect) -> Void
    @State private var start: CGPoint?

    var body: some View {
        Color.white.opacity(0.001)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4)
                .onChanged { v in
                    if start == nil { start = v.startLocation }
                    guard let s0 = start else { return }
                    let a = norm(s0), b = norm(v.location)
                    let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y),
                                   width: abs(a.x - b.x), height: abs(a.y - b.y))
                    if r.width > 0.02, r.height > 0.02 { onChange(clamp(r)) }
                }
                .onEnded { _ in start = nil })
    }

    private func norm(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max((p.x - frame.minX) / max(frame.width, 1), 0), 1),
                y: min(max((p.y - frame.minY) / max(frame.height, 1), 0), 1))
    }

    private func clamp(_ r: CGRect) -> CGRect {
        var x = max(0, min(1, r.minX)), y = max(0, min(1, r.minY))
        var w = max(0.04, r.width), h = max(0.04, r.height)
        if x + w > 1 { w = 1 - x }
        if y + h > 1 { h = 1 - y }
        return CGRect(x: x, y: y, width: w, height: h)
    }
}


extension UIColor {
    convenience init?(hexString: String) {
        var s = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(red: CGFloat((v >> 16) & 0xFF) / 255,
                  green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}
