import AVFoundation
import SwiftUI

enum CaptureError: LocalizedError {
    case noFrame, noCalibration, noPoints
    var errorDescription: String? {
        switch self {
        case .noFrame: return "아직 프레임이 없습니다. 잠시 후 다시 시도하세요"
        case .noCalibration: return "카메라 보정 데이터가 없습니다"
        case .noPoints: return "유효한 포인트가 없습니다. 거리 범위를 늘려보세요"
        }
    }
}

final class TrueDepthCapture: NSObject, ObservableObject, AVCaptureDataOutputSynchronizerDelegate {
    let session = AVCaptureSession()

    @Published var message = "준비 중…"
    @Published var maxDistance: Float = 0.8   // 미터

    private let videoOutput = AVCaptureVideoDataOutput()
    private let depthOutput = AVCaptureDepthDataOutput()
    private var synchronizer: AVCaptureDataOutputSynchronizer?
    private let sessionQueue = DispatchQueue(label: "truedepth.session")
    private let dataQueue = DispatchQueue(label: "truedepth.data")
    private var configured = false

    private var latestDepth: AVDepthData?
    private var latestVideo: CVPixelBuffer?

    // MARK: 시작 / 정지

    func start() {
        sessionQueue.async {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized:
                self.configureAndRun()
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .video) { granted in
                    if granted {
                        self.sessionQueue.async { self.configureAndRun() }
                    } else {
                        self.setMessage("카메라 권한이 필요합니다 (설정 앱에서 허용)")
                    }
                }
            default:
                self.setMessage("카메라 권한이 필요합니다 (설정 앱에서 허용)")
            }
        }
    }

    func stop() {
        sessionQueue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func configureAndRun() {
        if !configured {
            guard configure() else { return }
            configured = true
        }
        if !session.isRunning { session.startRunning() }
        setMessage("얼굴/물체를 20~60cm 거리에 두고 촬영하세요")
    }

    private func configure() -> Bool {
        guard let device = AVCaptureDevice.default(.builtInTrueDepthCamera, for: .video, position: .front) else {
            setMessage("TrueDepth 카메라를 찾을 수 없습니다")
            return false
        }

        session.beginConfiguration()
        session.sessionPreset = .vga640x480

        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else { throw CaptureError.noFrame }
            session.addInput(input)
        } catch {
            session.commitConfiguration()
            setMessage("카메라 입력 오류")
            return false
        }

        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        guard session.canAddOutput(videoOutput) else {
            session.commitConfiguration(); setMessage("비디오 출력 오류"); return false
        }
        session.addOutput(videoOutput)

        guard session.canAddOutput(depthOutput) else {
            session.commitConfiguration(); setMessage("뎁스 출력 오류"); return false
        }
        session.addOutput(depthOutput)
        depthOutput.isFilteringEnabled = true
        depthOutput.connection(with: .depthData)?.isEnabled = true

        // 가장 해상도가 큰 Float32 깊이 포맷 선택
        let formats = device.activeFormat.supportedDepthDataFormats.filter {
            CMFormatDescriptionGetMediaSubType($0.formatDescription) == kCVPixelFormatType_DepthFloat32
        }
        if let best = formats.max(by: {
            CMVideoFormatDescriptionGetDimensions($0.formatDescription).width <
            CMVideoFormatDescriptionGetDimensions($1.formatDescription).width
        }) {
            do {
                try device.lockForConfiguration()
                device.activeDepthDataFormat = best
                device.unlockForConfiguration()
            } catch {
                // 기본 포맷으로 계속 진행
            }
        }

        synchronizer = AVCaptureDataOutputSynchronizer(dataOutputs: [videoOutput, depthOutput])
        synchronizer?.setDelegate(self, queue: dataQueue)

        session.commitConfiguration()
        return true
    }

    private func setMessage(_ text: String) {
        DispatchQueue.main.async { self.message = text }
    }

    // MARK: 프레임 수신

    func dataOutputSynchronizer(_ synchronizer: AVCaptureDataOutputSynchronizer,
                                didOutput collection: AVCaptureSynchronizedDataCollection) {
        guard
            let syncedDepth = collection.synchronizedData(for: depthOutput) as? AVCaptureSynchronizedDepthData,
            let syncedVideo = collection.synchronizedData(for: videoOutput) as? AVCaptureSynchronizedSampleBufferData,
            !syncedDepth.depthDataWasDropped,
            !syncedVideo.sampleBufferWasDropped
        else { return }

        latestDepth = syncedDepth.depthData
        latestVideo = CMSampleBufferGetImageBuffer(syncedVideo.sampleBuffer)
    }

    // MARK: 촬영 → PLY 저장

    func capturePLY() throws -> URL {
        var depthData: AVDepthData?
        var video: CVPixelBuffer?
        dataQueue.sync {
            depthData = latestDepth
            video = latestVideo
        }
        guard let depthData, let video else { throw CaptureError.noFrame }

        let depth = depthData.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
        guard let calib = depth.cameraCalibrationData else { throw CaptureError.noCalibration }

        let map = depth.depthDataMap
        let w = CVPixelBufferGetWidth(map)
        let h = CVPixelBufferGetHeight(map)
        let ref = calib.intrinsicMatrixReferenceDimensions
        let K = calib.intrinsicMatrix
        let sx = Float(w) / Float(ref.width)
        let sy = Float(h) / Float(ref.height)
        let fx = K[0][0] * sx
        let fy = K[1][1] * sy
        let cx = K[2][0] * sx
        let cy = K[2][1] * sy

        CVPixelBufferLockBaseAddress(map, .readOnly)
        CVPixelBufferLockBaseAddress(video, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(map, .readOnly)
            CVPixelBufferUnlockBaseAddress(video, .readOnly)
        }

        guard let depthBase = CVPixelBufferGetBaseAddress(map),
              let videoBase = CVPixelBufferGetBaseAddress(video) else { throw CaptureError.noFrame }

        let depthRowBytes = CVPixelBufferGetBytesPerRow(map)
        let iw = CVPixelBufferGetWidth(video)
        let ih = CVPixelBufferGetHeight(video)
        let videoRowBytes = CVPixelBufferGetBytesPerRow(video)
        let maxZ = maxDistance

        struct Point { var x: Float; var y: Float; var z: Float; var r: UInt8; var g: UInt8; var b: UInt8 }
        var points: [Point] = []
        points.reserveCapacity(w * h / 2)

        for y in 0..<h {
            let row = depthBase.advanced(by: y * depthRowBytes).assumingMemoryBound(to: Float32.self)
            for x in 0..<w {
                let z = row[x]
                guard z.isFinite, z > 0.1, z < maxZ else { continue }

                let X = (Float(x) - cx) * z / fx
                let Y = (Float(y) - cy) * z / fy

                let px = min(iw - 1, x * iw / w)
                let py = min(ih - 1, y * ih / h)
                let pixel = videoBase.advanced(by: py * videoRowBytes + px * 4).assumingMemoryBound(to: UInt8.self)
                // BGRA
                points.append(Point(x: X, y: -Y, z: -z, r: pixel[2], g: pixel[1], b: pixel[0]))
            }
        }

        guard !points.isEmpty else { throw CaptureError.noPoints }

        // 바이너리 PLY 작성
        var data = Data()
        let header = """
        ply
        format binary_little_endian 1.0
        comment TrueDepth capture (meters)
        element vertex \(points.count)
        property float x
        property float y
        property float z
        property uchar red
        property uchar green
        property uchar blue
        end_header

        """
        data.append(Data(header.utf8))
        data.reserveCapacity(data.count + points.count * 15)

        for p in points {
            var x = p.x, y = p.y, z = p.z
            withUnsafeBytes(of: &x) { data.append(contentsOf: $0) }
            withUnsafeBytes(of: &y) { data.append(contentsOf: $0) }
            withUnsafeBytes(of: &z) { data.append(contentsOf: $0) }
            data.append(contentsOf: [p.r, p.g, p.b])
        }

        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = docs.appendingPathComponent("TrueDepth_\(MeshExporter.timestamp()).ply")
        try data.write(to: url)
        return url
    }
}
