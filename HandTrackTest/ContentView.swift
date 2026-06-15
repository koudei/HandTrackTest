//
//  ContentView.swift
//  HandTrackTest
//
//  Created by 西室凱 on 2026/06/15.
//

import SwiftUI
import AVFoundation
import Vision
import VideoToolbox

//info plistからジェスチャーを無効化しないとピースなどした際に落ちる。これ以外の回避方法としてはスキームを編集してMetal Validationをoffにすることで回避できるが動きがかくついてしまうので推奨しない
// MARK: - Hand Tracking Manager
@Observable
class HandPoseManager: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    // 複数の手を管理するため、[CGPoint]（片手）から [[CGPoint]]（両手以上）の2次元配列に変更
    var handsPoints: [[CGPoint]] = []
    
    let session = AVCaptureSession()
    private let sequenceHandler = VNSequenceRequestHandler()
    
    func start() {
        Task {
            let authorized = await AVCaptureDevice.requestAccess(for: .video)
            guard authorized else {
                print("カメラへのアクセスが拒否されました")
                return
            }
            setupCamera()
        }
    }
    
    private func setupCamera() {
        session.beginConfiguration()
        session.sessionPreset = .high
        
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return }
        
        session.addInput(input)
        
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        let queue = DispatchQueue(label: "visionQueue", qos: .userInteractive)
        output.setSampleBufferDelegate(self, queue: queue)
        
        if session.canAddOutput(output) {
            session.addOutput(output)
            // 画面表示用に映像を左右反転（鏡面モード）
            if let connection = output.connection(with: .video), connection.isVideoMirroringSupported {
                connection.isVideoMirrored = true
            }
        }
        
        session.commitConfiguration()
        session.startRunning()
    }
    
    // 毎フレーム呼ばれるカメラのコールバック
    nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        
        let request = VNDetectHumanHandPoseRequest { [weak self] request, error in
            guard let observations = request.results as? [VNHumanHandPoseObservation], !observations.isEmpty else {
                Task { @MainActor in self?.handsPoints = [] }
                return
            }
            
            var allHands: [[CGPoint]] = []
            
            // 検出された全ての手（今回は最大2つ）をループ処理
            for observation in observations {
                guard let recognizedPoints = try? observation.recognizedPoints(.all) else { continue }
                var points: [CGPoint] = []
                
                for (_, point) in recognizedPoints {
                    // 信頼度が低いポイントは無視
                    guard point.confidence > 0.3 else { continue }
                    
                    // ★修正ポイント：座標の完全同期
                    // Vision(左下原点) → SwiftUI(左上原点) のためYを反転: 1.0 - y
                    // 映像のミラーリング(左右反転)に合わせるためXも反転: 1.0 - x
                    let mappedPoint = CGPoint(
                        x: 1.0 - point.location.x,
                        y: 1.0 - point.location.y
                    )
                    points.append(mappedPoint)
                }
                allHands.append(points)
            }
            
            Task { @MainActor in self?.handsPoints = allHands }
        }
        
        // ★修正ポイント：最大検出数を2（両手）に変更
        request.maximumHandCount = 2
        
        try? sequenceHandler.perform([request], on: sampleBuffer, orientation: .up)
    }
}

// MARK: - Camera Preview View (NSViewRepresentable)
class PreviewView: NSView {
    var previewLayer: AVCaptureVideoPreviewLayer?
    
    override func layout() {
        super.layout()
        previewLayer?.frame = bounds
    }
}

struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    
    func makeNSView(context: Context) -> PreviewView {
        let view = PreviewView()
        let previewLayer = AVCaptureVideoPreviewLayer(session: session)
        previewLayer.videoGravity = .resizeAspectFill
        
        if let connection = previewLayer.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
        
        view.layer = previewLayer
        view.wantsLayer = true
        view.previewLayer = previewLayer
        return view
    }
    
    func updateNSView(_ nsView: PreviewView, context: Context) {}
}

// MARK: - ContentView
// MARK: - ContentView の修正部分
struct ContentView: View {
    @State private var manager = HandPoseManager()
    
    var body: some View {
        GeometryReader { geo in
            ZStack {
                CameraPreview(session: manager.session)
                    .ignoresSafeArea()
                
                // ⚠️ 修正ポイント：インデックスでの参照をやめ、配列のスナップショットと要素(handPoints, point)を直接受け取る
                ForEach(Array(manager.handsPoints.enumerated()), id: \.offset) { handIndex, handPoints in
                    
                    ForEach(Array(handPoints.enumerated()), id: \.offset) { pointIndex, point in
                        
                        Circle()
                            .fill(Color.green)
                            .frame(width: 14, height: 14)
                            // point（CGPoint）をそのまま使うので、配列への直接アクセスが不要になり安全
                            .position(x: point.x * geo.size.width,
                                      y: point.y * geo.size.height)
                    }
                }
            }
        }
        .frame(minWidth: 640, minHeight: 480)
        .task {
            manager.start()
        }
    }
}
#Preview {
    ContentView()
}
