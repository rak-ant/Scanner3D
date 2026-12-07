import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            LiDARScanView()
                .tabItem { Label("LiDAR 스캔", systemImage: "cube.transparent") }

            TrueDepthView()
                .tabItem { Label("TrueDepth", systemImage: "faceid") }
        }
    }
}

// MARK: - 공유 시트 (파일 앱 저장, AirDrop 등)

struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
