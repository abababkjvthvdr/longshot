import SwiftUI
import PhotosUI
import AVFoundation
import Photos

/// 录屏转长图：从视频里按时间均匀抽帧，再交给拼接算法。
struct VideoStitchView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var item: PhotosPickerItem?
    @State private var frames: [UIImage] = []
    @State private var result: UIImage?
    @State private var busy = false
    @State private var showPreview = false
    @State private var alert: String?
    @State private var editing: UIImage?
    @AppStorage("importFrames") private var count: Double = 8
    @AppStorage("broadcastFrames") private var bcFrames: Double = 8
    @State private var autoTried = false
    @State private var status = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    PhotosPicker(selection: $item, matching: .videos) {
                        Label("选择屏幕录制", systemImage: "record.circle")
                    }
                    HStack(spacing: 10) {
                        Text("抽帧数量").font(.caption)
                        Slider(value: $count, in: 0.1...60)
                        Text(String(format: "%.1f 帧", count)).font(.caption2).frame(width: 54)
                    }
                    Text("从整段录屏里均匀取帧拼成长图；正常滑动建议 10–14 帧。")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if let result {
                    Section("预览") {
                        Button { showPreview = true } label: {
                            Label("查看长图预览", systemImage: "photo")
                        }
                        Button { save(result) } label: {
                            Label("保存到相册", systemImage: "square.and.arrow.down")
                        }
                    }
                }
                Section {
                    Button { Task { await run() } } label: {
                        Label(busy ? "处理中…" : "抽帧并拼接", systemImage: "wand.and.stars")
                    }
                    .disabled(item == nil || busy)
                }
            }
            .alert(alert ?? "", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) {
                Button("好", role: .cancel) { alert = nil }
            }
            .sheet(isPresented: $showPreview) {
                if let result {
                    NavigationStack {
                        ScrollView { Image(uiImage: result).resizable().scaledToFit() }
                            .toolbar {
                                ToolbarItem(placement: .confirmationAction) {
                                    HStack {
                                        Button("编辑") { editing = result; showPreview = false }
                                        Button("保存") { save(result) }
                                    }
                                }
                                ToolbarItem(placement: .cancellationAction) { Button("关闭") { showPreview = false } }
                            }
                            .navigationTitle("长图预览")
                    }
                }
            }
            .sheet(item: Binding(get: { editing.map(EditableImage.init) }, set: { editing = $0?.image }),
                   onDismiss: { editing = nil }) { wrap in
                EditorScreen(source: wrap.image)
            }
            .navigationTitle("录屏拼接")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } } }
        }
    }

    private func save(_ image: UIImage) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { alert = "没有相册写入权限，请到设置里允许" }
                return
            }
            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            } completionHandler: { ok, err in
                DispatchQueue.main.async {
                    alert = ok ? "已保存到相册" : "保存失败：\(err?.localizedDescription ?? "未知错误")"
                }
            }
        }
    }

    /// 读取"长截图录制"相簿里的帧，拼成一张长图
    private func run() async {
        guard let item else { return }
        busy = true; defer { busy = false }
        guard let data = try? await item.loadTransferable(type: Data.self) else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("clip.mov")
        try? data.write(to: url)
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        let duration = (try? await asset.load(.duration))?.seconds ?? 0
        guard duration > 0 else { return }
        var picked: [UIImage] = []
        let n = max(1, min(60, Int(count.rounded())))
        for i in 0..<n {
            let t = duration * Double(i) / Double(n)
            if let cg = try? gen.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil) {
                picked.append(UIImage(cgImage: cg))
            }
        }
        frames = picked
        result = Stitcher.stitchAligned(picked)
    }
}
