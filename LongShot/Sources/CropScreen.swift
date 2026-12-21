import SwiftUI

/// 裁剪界面：拖动四角调整裁剪框，确定后返回裁好的图。
struct CropScreen: View {
    @Environment(\.dismiss) private var dismiss
    let image: UIImage
    let onDone: (UIImage) -> Void

    @State private var rect: CGRect = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
    @State private var startRect: CGRect = .zero
    @State private var rotate: Double = 0

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let fit = fitted(geo.size)
                ZStack(alignment: .topLeading) {
                    Image(uiImage: image)
                        .resizable()
                        .rotationEffect(.degrees(rotate))
                        .frame(width: fit.width, height: fit.height)
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)

                    let box = CGRect(x: rect.minX * fit.width, y: rect.minY * fit.height,
                                     width: rect.width * fit.width, height: rect.height * fit.height)
                    // 四角把手
                    ForEach(0..<4, id: \.self) { i in
                        let x = (i % 2 == 0) ? box.minX : box.maxX
                        let y = (i < 2) ? box.minY : box.maxY
                        Circle().fill(Color.white).frame(width: 28, height: 28)
                            .position(x: x, y: y)
                            .gesture(DragGesture()
                                .onChanged { v in
                                    if startRect == .zero { startRect = rect }
                                    var r = startRect
                                    let dx = v.translation.width / fit.width
                                    let dy = v.translation.height / fit.height
                                    if i % 2 == 0 { r.origin.x += dx; r.size.width -= dx }
                                    else { r.size.width += dx }
                                    if i < 2 { r.origin.y += dy; r.size.height -= dy }
                                    else { r.size.height += dy }
                                    rect = clamp(r)
                                }
                                .onEnded { _ in startRect = .zero })
                    }
                    // 网格与边框
                    Path { p in
                        p.addRect(box)
                        for k in 1..<3 {
                            p.move(to: CGPoint(x: box.minX + box.width * CGFloat(k) / 3, y: box.minY))
                            p.addLine(to: CGPoint(x: box.minX + box.width * CGFloat(k) / 3, y: box.maxY))
                            p.move(to: CGPoint(x: box.minX, y: box.minY + box.height * CGFloat(k) / 3))
                            p.addLine(to: CGPoint(x: box.maxX, y: box.minY + box.height * CGFloat(k) / 3))
                        }
                    }
                    .stroke(Color.white.opacity(0.9), lineWidth: 1)
                    .allowsHitTesting(false)
                }
            }
            .background(Color.black)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("确定") { apply() } }
                ToolbarItem(placement: .bottomBar) {
                    HStack(spacing: 30) {
                        Button("还原") { rect = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8); rotate = 0 }
                        Button("旋转") { rotate += 90 }
                    }
                }
            }
        }
    }

    private func clamp(_ r: CGRect) -> CGRect {
        var x = max(0, min(1, r.origin.x))
        var y = max(0, min(1, r.origin.y))
        var w = max(0.02, r.width)
        var h = max(0.02, r.height)
        if x + w > 1 { w = 1 - x }
        if y + h > 1 { h = 1 - y }
        if w < 0.02 { w = 0.02; x = min(x, 1 - w) }
        if h < 0.02 { h = 0.02; y = min(y, 1 - h) }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    private func fitted(_ box: CGSize) -> CGSize {
        let ratio = image.size.width / max(image.size.height, 1)
        var w = box.width, h = w / ratio
        if h > box.height { h = box.height; w = h * ratio }
        return CGSize(width: w, height: h)
    }

    private func apply() {
        let w = image.size.width, h = image.size.height
        let r = CGRect(x: rect.minX * w, y: rect.minY * h, width: rect.width * w, height: rect.height * h)
        if let cg = image.cgImage?.cropping(to: r) { onDone(UIImage(cgImage: cg)) }
        dismiss()
    }
}
