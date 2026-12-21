import UIKit
import CoreGraphics

/// 拼接：按行对齐裁掉相邻帧的重叠部分，实现接近无缝的长图。
enum Stitcher {
    /// 普通竖向拼接（无对齐）
    /// 完全不压缩：每张图按自己的原始像素宽度原样贴下去，宽窄不一时居中、两侧补白。
    /// 以前取「第一张图的宽度」当统一宽度，会让 1080 宽的截图被第一张 175 宽的小图
    /// 拖成 175 宽，文字全糊；现在任何图都不会被缩小。
    static func stitch(_ images: [UIImage]) -> UIImage? {
        guard !images.isEmpty else { return nil }
        let sized = images.map { ($0, pixelSize($0)) }
        let width = sized.map { $0.1.width }.max() ?? 1
        let total = sized.reduce(CGFloat(0)) { $0 + $1.1.height }
        guard total > 1 else { return nil }
        return renderRaw(sized, width: max(1, width), total: total)
    }

    /// 图片的真实像素尺寸（UIImage.size 带 scale，直接用来算画布会算错）
    private static func pixelSize(_ image: UIImage) -> CGSize {
        if let cg = image.cgImage {
            return CGSize(width: CGFloat(cg.width), height: CGFloat(cg.height))
        }
        return image.size
    }

    /// 原样直出：不做任何缩放，每张图直接画进画布，宽度不足的左右补白。
    private static func renderRaw(_ parts: [(UIImage, CGSize)], width: CGFloat, total: CGFloat) -> UIImage? {
        diagnose("raw parts=\(parts.count) canvas=\(Int(width))x\(Int(total)) sizes=\(parts.map { "\(Int($0.1.width))x\(Int($0.1.height))" })")
        let outSize = CGSize(width: width, height: total)
        let f = UIGraphicsImageRendererFormat.default(); f.scale = 1; f.opaque = true
        f.preferredRange = .standard
        return UIGraphicsImageRenderer(size: outSize, format: f).image { c in
            UIColor.white.setFill(); c.fill(CGRect(origin: .zero, size: outSize))
            var y: CGFloat = 0
            for (img, ps) in parts {
                guard let cg = img.cgImage else { continue }
                // 1:1 原像素落位，没有任何重采样
                UIImage(cgImage: cg, scale: 1, orientation: img.imageOrientation)
                    .draw(in: CGRect(x: (width - ps.width) / 2, y: y, width: ps.width, height: ps.height))
                y += ps.height
            }
        }
    }

    /// 逐帧对齐拼接：估计滚动量，裁掉重复的顶部。对齐计算只在小的灰度高上做，
    /// 真正落图仍是原始像素，不做任何缩放。
    static func stitchAligned(_ images: [UIImage]) -> UIImage? {
        guard images.count > 1 else { return stitch(images) }
        let sized = images.map { ($0, pixelSize($0)) }
        let rows = images.map { rowSignatures($0) }          // 缩略签名仅用于算偏移
        var cutsBytes: [Int] = [0]                           // 每帧要裁掉的高度（原始像素）
        for i in 1..<images.count {
            let h = Int(sized[i].1.height)
            let sigH = max(1, rows[i].count)
            let unit = Double(h) / Double(sigH)              // 签名行 -> 原图像素 的换算
            var cut = 0
            if let s = bestShift(rows[i-1], rows[i]) {
                cut = Int((Double(s) * unit).rounded())
            }
            cutsBytes.append(max(0, min(h - 1, cut)))
        }
        let total = zip(sized, cutsBytes).reduce(CGFloat(0)) { $0 + $1.0.1.height - CGFloat($1.1) }
        guard total > 1 else { return stitch(images) }
        return renderCropped(zip(sized, cutsBytes).map { ($0.0.0, $0.0.1, $0.1) })
    }

    /// 按原始像素裁掉顶部 cut 行后逐张下排，宽度取最大者，窄图居中补白。
    private static func renderCropped(_ parts: [(UIImage, CGSize, Int)]) -> UIImage? {
        let width = parts.map { $0.1.width }.max() ?? 1
        let total = parts.reduce(CGFloat(0)) { $0 + $1.1.height - CGFloat($1.2) }
        guard total > 1 else { return nil }
        diagnose("cropped parts=\(parts.count) canvas=\(Int(width))x\(Int(total)) cuts=\(parts.map { $0.2 })")
        let outSize = CGSize(width: width, height: total)
        let f = UIGraphicsImageRendererFormat.default(); f.scale = 1; f.opaque = true
        f.preferredRange = .standard
        return UIGraphicsImageRenderer(size: outSize, format: f).image { c in
            UIColor.white.setFill(); c.fill(CGRect(origin: .zero, size: outSize))
            var y: CGFloat = 0
            for (img, ps, cut) in parts {
                guard let cg = img.cgImage else { continue }
                let cutC = max(0, min(cut, cg.height - 1))
                guard let crop = cg.cropping(to: CGRect(x: 0, y: cutC, width: cg.width, height: cg.height - cutC)) else { continue }
                let w = CGFloat(crop.width), h = CGFloat(crop.height)
                UIImage(cgImage: crop, scale: 1, orientation: img.imageOrientation)
                    .draw(in: CGRect(x: (width - w) / 2, y: y, width: w, height: h))
                y += h
            }
        }
    }

    // MARK: - helpers

    private static func rowSignatures(_ image: UIImage) -> [[UInt8]] {
        guard let cg = image.cgImage else { return [] }
        let w = 90
        let h = max(1, Int(CGFloat(cg.height) * CGFloat(w) / CGFloat(cg.width)))
        var buf = [UInt8](repeating: 0, count: w * h)
        guard let c = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8,
                                bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return [] }
        c.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (0..<h).map { Array(buf[($0*w)..<(($0+1)*w)]) }
    }

    /// 上一帧与当前帧的行偏移（滚动量）
    private static func bestShift(_ prev: [[UInt8]], _ cur: [[UInt8]]) -> Int? {
        let h1 = prev.count, h2 = cur.count
        guard h1 > 40, h2 > 40 else { return nil }
        func same(_ a: [UInt8], _ b: [UInt8]) -> Bool {
            var d = 0, i = 0
            while i < a.count { d += abs(Int(a[i]) - Int(b[i])); i += 6 }
            return Double(d) / Double(max(a.count / 6, 1)) < 6
        }
        var best = 0, bestScore: Float = -1
        var s = 20
        while s < min(h1, h2) - 20 {
            let span = min(h1 - s, h2, 240)
            var hits = 0
            for i in 0..<span where same(prev[s + i], cur[i]) { hits += 1 }
            let score = Float(hits) / Float(span)
            if score > bestScore { bestScore = score; best = s }
            s += 1
        }
        return bestScore > 0.2 ? best : nil
    }

    static func diagnose(_ text: String) {
        guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let url = dir.appendingPathComponent("stitch.log")
        let line = "\(Date()) \(text)\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else { try? Data(line.utf8).write(to: url) }
    }
}
