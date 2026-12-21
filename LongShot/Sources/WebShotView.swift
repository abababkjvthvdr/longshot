import SwiftUI
import WebKit

/// 网页长截图：全屏浏览（和 Safari 一样），从页面最顶端截到你当前滑到的位置。
struct WebShotView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var url: URL?
    @State private var shot: UIImage?
    @State private var showShot = false
    @State private var busy = false
    @State private var webView: WKWebView?

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                if let url {
                    WebContainer(url: url, webView: $webView).ignoresSafeArea(edges: .bottom)
                } else {
                    Color(uiColor: .systemBackground)
                }
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        TextField("输入网址", text: $text)
                            .textFieldStyle(.roundedBorder)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("打开") { open() }
                    }
                    Button {
                        Task { await capture() }
                    } label: {
                        Label(busy ? "截图中…" : "截取整页（顶部到你当前位置）", systemImage: "camera.viewfinder")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(webView == nil || busy)
                }
                .padding(10)
                .background(.ultraThinMaterial)
            }
            .navigationTitle("网页长图")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } } }
            .sheet(isPresented: $showShot) {
                if let shot {
                    NavigationStack {
                        ScrollView { Image(uiImage: shot).resizable().scaledToFit() }
                            .toolbar {
                                ToolbarItem(placement: .confirmationAction) {
                                    Button("保存") { UIImageWriteToSavedPhotosAlbum(shot, nil, nil, nil); showShot = false }
                                }
                                ToolbarItem(placement: .cancellationAction) { Button("关闭") { showShot = false } }
                            }
                            .navigationTitle("长图预览")
                    }
                }
            }
        }
    }

    private func open() {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.lowercased().hasPrefix("http") { s = "https://" + s }
        guard let u = URL(string: s) else { return }
        url = u
    }

    /// 按屏幕一屏一屏滚动截图，再按滚动位置精确拼成一张（避免整页渲染导致内存爆掉）。
    @MainActor
    private func capture() async {
        guard let webView else { return }
        busy = true; defer { busy = false }
        let sv = webView.scrollView
        let oldOffset = sv.contentOffset
        let width = webView.bounds.width
        let vh = webView.bounds.height
        let contentH = max(sv.contentSize.height, vh)
        let endY = min(contentH, oldOffset.y + vh)

        var frames: [(CGFloat, UIImage)] = []
        var y: CGFloat = 0
        while y < endY - 1 {
            sv.setContentOffset(CGPoint(x: 0, y: y), animated: false)
            try? await Task.sleep(nanoseconds: 250_000_000)
            let cfg = WKSnapshotConfiguration()
            cfg.rect = CGRect(x: 0, y: 0, width: width, height: vh)
            if let img = try? await webView.takeSnapshot(configuration: cfg) {
                frames.append((y, img))
            }
            if y + vh >= endY { break }
            y += vh
        }
        sv.setContentOffset(oldOffset, animated: false)

        guard !frames.isEmpty else { return }
        let fmt = UIGraphicsImageRendererFormat.default(); fmt.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: endY), format: fmt)
        let composed = renderer.image { _ in
            for (offset, img) in frames {
                img.draw(in: CGRect(x: 0, y: offset, width: width, height: vh))
            }
        }
        shot = composed
        showShot = true
    }
}

private struct WebContainer: UIViewRepresentable {
    let url: URL
    @Binding var webView: WKWebView?

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let w = WKWebView(frame: .zero, configuration: config)
        w.allowsBackForwardNavigationGestures = true
        w.load(URLRequest(url: url))
        DispatchQueue.main.async { webView = w }
        return w
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
