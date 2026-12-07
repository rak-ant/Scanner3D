import SwiftUI
import ARKit
import SceneKit

// MARK: - 스캐너 (ARKit 세션 관리)

final class LiDARScanner: NSObject, ObservableObject, ARSessionDelegate {
    let sceneView = ARSCNView(frame: .zero)

    @Published var isRunning = false
    @Published var triangleCount = 0
    @Published var message = "시작 버튼을 눌러 스캔을 시작하세요"

    private var frameCounter = 0

    static var isSupported: Bool {
        ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)
    }

    override init() {
        super.init()
        sceneView.session.delegate = self
        sceneView.automaticallyUpdatesLighting = true
    }

    func start(reset: Bool = false) {
        guard Self.isSupported else {
            message = "이 기기는 LiDAR 스캔을 지원하지 않습니다"
            return
        }
        let config = ARWorldTrackingConfiguration()
        config.sceneReconstruction = .mesh
        config.environmentTexturing = .none

        // ARKit이 제공하는 메쉬 시각화
        sceneView.debugOptions = [.showSceneUnderstanding]

        var options: ARSession.RunOptions = []
        if reset { options = [.resetTracking, .removeExistingAnchors] }
        sceneView.session.run(config, options: options)

        isRunning = true
        message = "물체 주변을 천천히 돌며 스캔하세요"
    }

    func pause() {
        sceneView.session.pause()
        isRunning = false
    }

    func reset() {
        triangleCount = 0
        start(reset: true)
    }

    var meshAnchors: [ARMeshAnchor] {
        sceneView.session.currentFrame?.anchors.compactMap { $0 as? ARMeshAnchor } ?? []
    }

    // 약 0.3초마다 삼각형 수 갱신
    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        frameCounter += 1
        guard frameCounter % 20 == 0 else { return }
        let total = frame.anchors
            .compactMap { $0 as? ARMeshAnchor }
            .reduce(0) { $0 + $1.geometry.faces.count }
        DispatchQueue.main.async { self.triangleCount = total }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        DispatchQueue.main.async {
            self.message = "오류: \(error.localizedDescription)"
            self.isRunning = false
        }
    }
}

// MARK: - SwiftUI 래퍼

struct ARSceneContainer: UIViewRepresentable {
    let scanner: LiDARScanner

    func makeUIView(context: Context) -> ARSCNView { scanner.sceneView }
    func updateUIView(_ uiView: ARSCNView, context: Context) {}
}

// MARK: - 화면

struct LiDARScanView: View {
    @StateObject private var scanner = LiDARScanner()
    @State private var shareItem: ShareItem?
    @State private var isExporting = false

    var body: some View {
        ZStack {
            ARSceneContainer(scanner: scanner)
                .ignoresSafeArea()

            VStack {
                VStack(spacing: 4) {
                    Text(scanner.message).font(.footnote)
                    Text("삼각형 \(scanner.triangleCount.formatted())개")
                        .font(.caption.monospacedDigit())
                }
                .padding(8)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                .padding(.top, 8)

                Spacer()

                HStack(spacing: 12) {
                    Button(scanner.isRunning ? "일시정지" : "시작") {
                        scanner.isRunning ? scanner.pause() : scanner.start()
                    }
                    .buttonStyle(.borderedProminent)

                    Button("초기화", role: .destructive) { scanner.reset() }
                        .buttonStyle(.bordered)

                    Button {
                        export()
                    } label: {
                        if isExporting { ProgressView() } else { Text("OBJ 저장") }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .disabled(isExporting || scanner.triangleCount == 0)
                }
                .padding()
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                .padding(.bottom, 8)
            }
        }
        .sheet(item: $shareItem) { item in
            ShareSheet(url: item.url)
        }
        .onAppear { if !scanner.isRunning && LiDARScanner.isSupported { /* 수동 시작 */ } }
        .onDisappear { if scanner.isRunning { scanner.pause() } }
    }

    private func export() {
        let anchors = scanner.meshAnchors
        guard !anchors.isEmpty else { return }
        scanner.pause()
        isExporting = true
        scanner.message = "내보내는 중…"

        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try MeshExporter.exportOBJ(anchors: anchors) }
            DispatchQueue.main.async {
                isExporting = false
                switch result {
                case .success(let url):
                    scanner.message = "저장 완료: \(url.lastPathComponent)"
                    shareItem = ShareItem(url: url)
                case .failure(let error):
                    scanner.message = "저장 실패: \(error.localizedDescription)"
                }
            }
        }
    }
}
