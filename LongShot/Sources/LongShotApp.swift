import SwiftUI
import Photos
import PhotosUI

@main
struct LongShotApp: App {
    var body: some Scene {
        WindowGroup {
            HomeView()
                .onAppear {

                    // 提前拿到相册写入授权，录屏扩展沿用这份授权
                    PHPhotoLibrary.requestAuthorization(for: .readWrite) { _ in }
                }
        }
    }
}

struct HomeView: View {
    @State private var mode: Mode?
    enum Mode: String, Identifiable { case album, video, web, edit; var id: String { rawValue } }

    var body: some View {
        NavigationStack {
            List {
                Section("长截图") {
                    Button { mode = .album } label: { Label("相册多图拼接", systemImage: "photo.on.rectangle.angled") }
                    Button { mode = .video } label: { Label("录屏转长图", systemImage: "record.circle") }
                    Button { mode = .web } label: { Label("网页长截图", systemImage: "safari") }
                    Button { mode = .edit } label: { Label("图片编辑", systemImage: "pencil.tip.crop.circle") }
                }
                Section {
                    Text("所有拼接都在本机完成，不上传任何图片。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("长截图")
            .sheet(item: $mode) { m in
                switch m {
                case .album: AlbumStitchView()
                case .video: VideoStitchView()
                case .web: WebShotView()
                case .edit: PhotoEditorEntry()
                }
            }
        }
    }
}


/// 选择一张图片直接进编辑器
struct PhotoEditorEntry: View {
    @Environment(\.dismiss) private var dismiss
    @State private var item: PhotosPickerItem?
    @State private var image: UIImage?
    var body: some View {
        NavigationStack {
            List {
                Section {
                    PhotosPicker(selection: $item, matching: .images) {
                        Label("选择一张图片", systemImage: "photo")
                    }
                }
                Section {
                    Text("选好后直接进入编辑：文字、箭头、框选、马赛克，可双指缩放。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("图片编辑")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .onChange(of: item) { _, _ in
                Task {
                    if let data = try? await item?.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                        image = img
                    }
                }
            }
            .sheet(item: Binding(get: { image.map(EditableImage.init) }, set: { image = $0?.image }),
                   onDismiss: { image = nil; item = nil }) { w in
                EditorScreen(source: w.image)
            }
        }
    }
}
