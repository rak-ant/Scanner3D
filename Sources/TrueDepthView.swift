import SwiftUI
import AVFoundation

// MARK: - 카메라 미리보기

final class PreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {}
}

// MARK: - 화면

struct TrueDepthView: View {
    @StateObject private var capture = TrueDepthCapture()
    @State private var shareItem: ShareItem?
    @State private var isSaving = false

    var body: some View {
        ZStack {
            CameraPreview(session: capture.session)
                .ignoresSafeArea()

            VStack {
                Text(capture.message)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .padding(8)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .padding(.top, 8)

                Spacer()

                VStack(spacing: 10) {
                    HStack {
                        Text("최대 거리 \(String(format: "%.2f", capture.maxDistance)) m")
                            .font(.caption.monospacedDigit())
                        Slider(value: $capture.maxDistance, in: 0.2...1.5)
                    }

                    Button {
                        save()
                    } label: {
                        if isSaving { ProgressView() } else { Text("촬영하고 PLY 저장") }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSaving)
                }
                .padding()
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
        }
        .sheet(item: $shareItem) { item in
            ShareSheet(url: item.url)
        }
        .onAppear { capture.start() }
        .onDisappear { capture.stop() }
    }

    private func save() {
        isSaving = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try capture.capturePLY() }
            DispatchQueue.main.async {
                isSaving = false
                switch result {
                case .success(let url):
                    capture.message = "저장 완료: \(url.lastPathComponent)"
                    shareItem = ShareItem(url: url)
                case .failure(let error):
                    capture.message = "저장 실패: \(error.localizedDescription)"
                }
            }
        }
    }
}
