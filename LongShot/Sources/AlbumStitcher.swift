import UIKit
import Photos

/// 读取「长截图录制」相簿（或最近 15 分钟的截图），拼成一张长图存相册。
enum AlbumStitcher {
    static func log(_ text: String) {
        guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let url = dir.appendingPathComponent("stitch.log")
        let line = "\(Date()) \(text)\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else { try? Data(line.utf8).write(to: url) }
    }

    static func run() async -> String {
        let auth = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        log("auth=\(auth.rawValue)")
        var list: [PHAsset] = []
        let opt = PHFetchOptions()
        opt.predicate = NSPredicate(format: "title = %@", "长截图录制")
        if let album = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: opt).firstObject {
            PHAsset.fetchAssets(in: album, options: nil).enumerateObjects { a, _, _ in list.append(a) }
        }
        log("album=\(list.count)")
        if list.isEmpty {
            let recent = PHFetchOptions()
            recent.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
            let cutoff = Date().addingTimeInterval(-15 * 60)
            PHAsset.fetchAssets(with: .image, options: recent).enumerateObjects { a, _, _ in
                if let d = a.creationDate, d > cutoff { list.append(a) }
            }
        }
        log("candidates=\(list.count)")
        guard !list.isEmpty else { return "没有找到录屏帧" }
        list.sort { ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast) }
        var images: [UIImage] = []
        let mgr = PHImageManager.default()
        let req = PHImageRequestOptions(); req.isSynchronous = true; req.deliveryMode = .highQualityFormat
        req.isNetworkAccessAllowed = true
        // 不压缩：要原始尺寸。PHImageManagerMaximumSize 会返回照片的完整分辨率，
        // 以前写死 900x4000 会把 1080 宽的截图先降到 900 宽，后面怎么拼都糊。
        for a in list {
            mgr.requestImage(for: a, targetSize: PHImageManagerMaximumSize, contentMode: .default, options: req) { img, _ in
                if let img { images.append(img) }
            }
        }
        log("loaded=\(images.count)")
        guard let long = Stitcher.stitch(images) else { return "拼接失败" }
        var ok = false
        // 用无损 PNG 数据入库，绕开 UIImage 直接保存时系统默认的 JPEG(~0.8) 有损压缩。
        let payload = long.pngData() ?? long.jpegData(compressionQuality: 1)
        PHPhotoLibrary.shared().performChanges({
            if let payload {
                let req = PHAssetCreationRequest.forAsset()
                req.addResource(with: .photo, data: payload, options: nil)
            }
            PHAssetChangeRequest.deleteAssets(list as NSArray)
        }) { done, _ in ok = done }
        log("saved ok=\(ok) images=\(images.count)")
        return ok ? "已拼接 \(images.count) 张并保存" : "保存失败"
    }
}
