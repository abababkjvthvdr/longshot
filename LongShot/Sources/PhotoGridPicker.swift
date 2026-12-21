import SwiftUI
import Photos

/// 自建相册网格：不依赖系统 PHPicker（在部分系统上会显示 Unable to Load Photos）。
struct PhotoGridPicker: View {
    @Environment(\.dismiss) private var dismiss
    @State private var assets: [PHAsset] = []
    @State private var selected: [String] = []
    @State private var denied = false
    let onPick: ([UIImage]) -> Void

    private let manager = PHCachingImageManager()

    var body: some View {
        NavigationStack {
            Group {
                if denied {
                    VStack(spacing: 10) {
                        Text("没有相册访问权限").font(.headline)
                        Text("请到 设置 → 长截图 → 照片 里允许访问").font(.footnote).foregroundStyle(.secondary)
                    }
                } else {
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 4), spacing: 2) {
                            ForEach(assets, id: \.localIdentifier) { asset in
                                Cell(asset: asset, manager: manager, picked: selected.contains(asset.localIdentifier))
                                    .onTapGesture { toggle(asset) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("选择截图（按顺序点）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成(\(selected.count))") { finish() }.disabled(selected.isEmpty)
                }
            }
            .task { load() }
        }
    }

    private func toggle(_ asset: PHAsset) {
        if let idx = selected.firstIndex(of: asset.localIdentifier) { selected.remove(at: idx) }
        else { selected.append(asset.localIdentifier) }
    }

    private func load() {
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { denied = true }
                return
            }
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            let result = PHAsset.fetchAssets(with: .image, options: options)
            var list: [PHAsset] = []
            result.enumerateObjects { a, _, _ in list.append(a) }
            DispatchQueue.main.async { assets = list }
        }
    }

    private func finish() {
        let map = Dictionary(uniqueKeysWithValues: assets.map { ($0.localIdentifier, $0) })
        let ordered = selected.compactMap { map[$0] }
        var images: [UIImage] = []
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        options.resizeMode = .exact
        for asset in ordered {
            manager.requestImage(for: asset, targetSize: CGSize(width: 1400, height: 1400),
                                 contentMode: .aspectFit, options: options) { img, _ in
                if let img { images.append(img) }
            }
        }
        onPick(images)
        dismiss()
    }

    struct Cell: View {
        let asset: PHAsset
        let manager: PHCachingImageManager
        let picked: Bool
        @State private var image: UIImage?
        @State private var error = false

        var body: some View {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let image { Image(uiImage: image).resizable().scaledToFill() }
                    else if error { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
                    else { Color.secondary.opacity(0.2) }
                }
                .frame(height: 96).clipped()
                if picked {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.white, .blue)
                        .padding(4)
                }
            }
            .task {
                // 直接取原始数据自己解码，避免某些系统上 requestImage 返回空
                let o = PHImageRequestOptions()
                o.isNetworkAccessAllowed = true
                o.deliveryMode = .highQualityFormat
                PHImageManager.default().requestImageDataAndOrientation(for: asset, options: o) { data, _, _, _ in
                    guard let data, let full = UIImage(data: data) else {
                        DispatchQueue.main.async { self.error = true }
                        return
                    }
                    let size = CGSize(width: 200, height: 200)
                    let f = UIGraphicsImageRendererFormat.default(); f.scale = 1
                    let thumb = UIGraphicsImageRenderer(size: size, format: f).image { _ in
                        let scale = max(size.width / full.size.width, size.height / full.size.height)
                        let w = full.size.width * scale, h = full.size.height * scale
                        full.draw(in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h))
                    }
                    DispatchQueue.main.async { self.image = thumb }
                }
            }
        }
    }
}
