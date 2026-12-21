import ReplayKit
import UIKit
import Photos
import CoreImage

/// 回到已验证可用的配置：每 0.8 秒采一帧，每 4 帧拼一张存相册（不删除）。
class SampleHandler: RPBroadcastSampleHandler {
    private let ctx = CIContext()
    private var frames: [UIImage] = []
    private var last = Date.distantPast
    private let interval: TimeInterval = 0.5
    private var maxFrames = 12
    private var target = 12
    private var saved = false

    override func broadcastStarted(withSetupInfo: [String : NSObject]?) {
        frames = []
        last = .distantPast
        saved = false
        if let text = UIPasteboard.general.string, text.hasPrefix("longshot.frames="),
           let n = Double(text.replacingOccurrences(of: "longshot.frames=", with: "")), n > 0 {
            target = max(1, min(25, Int(n.rounded())))
            maxFrames = max(target * 3, 12)      // 多采再均匀取，贴近导入逻辑
        }
        log("start target=\(target)")
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video, frames.count < maxFrames else { return }
        let now = Date()
        guard now.timeIntervalSince(last) > interval else { return }
        last = now
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let ci = CIImage(cvImageBuffer: buffer)
        guard let cg = ctx.createCGImage(ci, from: ci.extent) else { return }
        let full = UIImage(cgImage: cg)
        let w: CGFloat = 640
        let h = (full.size.height * w / max(full.size.width, 1)).rounded()
        let f = UIGraphicsImageRendererFormat.default(); f.scale = 1; f.opaque = true
        let small = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: f).image { c in
            UIColor.white.setFill(); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            full.draw(in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        // 跳过与上一帧几乎相同的画面（没滑动或滑动很小）
        if let prev = frames.last, let a = sig(prev), let b = sig(small) {
            var diff = 0
            for i in 0..<a.count { diff += abs(Int(a[i]) - Int(b[i])) }
            if diff / a.count < 3 { return }
        }
        frames.append(small)
        log("frame \(frames.count)")

        if frames.count % 6 == 0, let long = compose(frames) {
            log("save \(Int(long.size.height))")
            save(long)
        }
    }

    override func broadcastFinished() {
        log("finish frames=\(frames.count) saved=\(saved)")
        guard !saved, let long = compose(frames) else { return }
        saved = true
        save(long)
    }

    private func sig(_ image: UIImage) -> [UInt8]? {
        guard let cg = image.cgImage else { return nil }
        let w = 48, h = 48
        var buf = [UInt8](repeating: 0, count: w * h)
        guard let c = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8,
                                bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        c.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buf
    }

    private func compose(_ all: [UIImage]) -> UIImage? {
        guard let first = all.first else { return nil }
        // 一维亮度剖面做滚动对齐，抗动态内容干扰
        var parts: [(UIImage, Int)] = []
        var prevProfile: [Float]? = nil
        for img in all {
            var cut = 0
            if let pp = prevProfile, let cp = profile(img) {
                cut = bestOverlap(pp, cp, prevH: Int(img.size.height))
            }
            parts.append((img, cut))
            prevProfile = profile(img)
        }
        let width = first.size.width
        let total = parts.reduce(CGFloat(0)) { $0 + max(1, $1.0.size.height - CGFloat($1.1)) }
        guard total > 1 else { return nil }
        let f = UIGraphicsImageRendererFormat.default(); f.scale = 1; f.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: total), format: f).image { c in
            UIColor.white.setFill(); c.fill(CGRect(x: 0, y: 0, width: width, height: total))
            var y: CGFloat = 0
            for (img, cut) in parts {
                let h = max(1, img.size.height - CGFloat(cut))
                if let cg = img.cgImage, let cropped = cg.cropping(to: CGRect(x: 0, y: cut, width: cg.width, height: Int(h))) {
                    UIImage(cgImage: cropped).draw(in: CGRect(x: 0, y: y, width: width, height: h))
                }
                y += h
            }
        }
    }

    /// 每行平均亮度（宽度 20 采样）
    private func profile(_ image: UIImage) -> [Float]? {
        guard let cg = image.cgImage else { return nil }
        let w = 20
        let h = max(1, Int(CGFloat(cg.height) * CGFloat(w) / CGFloat(cg.width)))
        var buf = [UInt8](repeating: 0, count: w * h)
        guard let c = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8,
                                bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        c.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (0..<h).map { y in
            var sum = 0
            for x in 0..<w { sum += Int(buf[y * w + x]) }
            return Float(sum) / Float(w)
        }
    }

    /// 在上一张的行剖面里找与当前张开头最匹配的偏移（即重叠行数）
    private func bestOverlap(_ prev: [Float], _ cur: [Float], prevH: Int) -> Int {
        let maxK = min(prev.count, cur.count, max(1, Int(Double(prevH) * 0.9)))
        guard maxK > 30, cur.count > 30 else { return 0 }
        var bestK = 0
        var bestScore = Float.greatestFiniteMagnitude
        var k = 20
        while k < maxK {
            let band = min(80, k)
            var sum: Float = 0
            var i = 0
            while i < band {
                // 重叠 k 行：上一张末尾 k 行 == 当前张开头 k 行
                let a = prev[prev.count - k + i]
                let b = cur[i]
                sum += abs(a - b)
                i += 1
            }
            let score = sum / Float(band)
            if score < bestScore { bestScore = score; bestK = k }
            k += 2
        }
        return bestK
    }

    private func save(_ image: UIImage) {
        PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAsset(from: image)
        } completionHandler: { ok, err in
            self.log("save ok=\(ok) err=\(err?.localizedDescription ?? "-") h=\(Int(image.size.height))")
        }
    }

    private func log(_ text: String) {
        guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let url = dir.appendingPathComponent("ext.log")
        let line = "\(Date()) \(text)\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else { try? Data(line.utf8).write(to: url) }
    }

    override func broadcastPaused() {}
    override func broadcastResumed() {}
}
