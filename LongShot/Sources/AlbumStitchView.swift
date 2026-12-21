import SwiftUI
import PhotosUI
import Photos

struct AlbumStitchView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var items: [PhotosPickerItem] = []
    @State private var images: [UIImage] = []
    @State private var result: UIImage?
    @State private var busy = false
    @State private var showPreview = false
    @State private var showGrid = false
    @State private var alert: String?
    @State private var editing: UIImage?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    PhotosPicker(selection: $items, maxSelectionCount: 30, matching: .images) {
                        Label("选择截图（按从上到下顺序）", systemImage: "photo.stack")
                    }
                    if !images.isEmpty {
                        Text("已选 \(images.count) 张，长图高度 \(Int(result?.size.height ?? 0))").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if result != nil {
                    Section("预览") {
                        Button {
                            showPreview = true
                        } label: {
                            Label("查看长图预览", systemImage: "photo")
                        }
                        if let result {
                            Button { editing = result } label: {
                                Label("编辑图片", systemImage: "pencil.tip.crop.circle")
                            }
                            Button { save(result) } label: {
                                Label("保存到相册", systemImage: "square.and.arrow.down")
                            }
                        }
                    }
                }
                Section {
                    Button {
                        Task { await stitch() }
                    } label: {
                        Label(busy ? "拼接中…" : "开始拼接", systemImage: "wand.and.stars")
                    }
                    .disabled(images.count < 2 || busy)
                }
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
            .alert(alert ?? "", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) {
                Button("好", role: .cancel) { alert = nil }
            }
            .sheet(item: Binding(get: { editing.map(EditableImage.init) }, set: { editing = $0?.image }),
                   onDismiss: { editing = nil }) { wrap in
                EditorScreen(source: wrap.image)
            }
            .navigationTitle("相册拼接")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } } }
            .onChange(of: items) { _, _ in Task { await load() } }
        }
    }

    private func load() async {
        var out: [UIImage] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                out.append(img)
            }
        }
        images = out; result = nil
    }

    private func save(_ image: UIImage) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { alert = "没有相册写入权限，请到 设置 → 长截图 → 照片 允许" }
                return
            }
            // 无损入库：PNG 数据绕开系统对 UIImage 默认的 JPEG 有损压缩
            let payload = image.pngData() ?? image.jpegData(compressionQuality: 1)
            PHPhotoLibrary.shared().performChanges {
                if let payload {
                    PHAssetCreationRequest.forAsset().addResource(with: .photo, data: payload, options: nil)
                }
            } completionHandler: { ok, err in
                DispatchQueue.main.async {
                    alert = ok ? "已保存到相册" : "保存失败：\(err?.localizedDescription ?? "未知错误")"
                }
            }
        }
    }

    private func stitch() async {
        busy = true
        defer { busy = false }
        let out = Stitcher.stitch(images)
        result = out
        // 调试：把拼接结果原样写到沙盒，方便取证
        if let out, let data = out.pngData(),
           let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            try? data.write(to: dir.appendingPathComponent("stitch.png"))
        }
    }
}
