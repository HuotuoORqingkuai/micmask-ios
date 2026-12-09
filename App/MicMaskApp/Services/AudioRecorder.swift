import AVFoundation
import Combine
import Foundation

// 非越狱录播：用系统 AVAudioEngine 采集麦克风 PCM，直接写 caf 文件。
// 不做实时送麦（iOS 沙盒不允许），只生成可导出的音频文件。
final class AudioRecorder: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var duration: TimeInterval = 0
    @Published var errorMessage: String?

    var recordedURL: URL?

    private let engine = AVAudioEngine()
    private var file: AVAudioFile?
    private var timer: Timer?
    private var startDate: Date?

    var permissionGranted: Bool {
        AVAudioSession.sharedInstance().recordPermission == .granted
    }

    func requestPermission(_ completion: @escaping (Bool) -> Void) {
        let session = AVAudioSession.sharedInstance()
        switch session.recordPermission {
        case .granted: completion(true)
        case .denied: completion(false)
        case .undetermined: session.requestRecordPermission(completion)
        @unknown default: completion(false)
        }
    }

    func startRecording() {
        guard !isRecording else { return }
        errorMessage = nil
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default,
                                    options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0 else {
                throw NSError(domain: "MicMask", code: -1,
                              userInfo: [NSLocalizedDescriptionKey: "麦克风格式不可用"])
            }

            let docs = FileManager.default.urls(for: .documentDirectory,
                                                in: .userDomainMask)[0]
            let url = docs.appendingPathComponent(
                "micmask_rec_\(Int(Date().timeIntervalSince1970)).caf")
            file = try AVAudioFile(forWriting: url, settings: format.settings)
            recordedURL = url

            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                try? self?.file?.write(from: buffer)
            }
            engine.prepare()
            try engine.start()

            isRecording = true
            startDate = Date()
            duration = 0
            DispatchQueue.main.async {
                self.timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                    guard let self = self, let start = self.startDate else { return }
                    self.duration = Date().timeIntervalSince(start)
                }
            }
        } catch {
            errorMessage = "录音启动失败：\(error.localizedDescription)"
        }
    }

    func stopRecording() {
        guard isRecording else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        file = nil
        isRecording = false
        timer?.invalidate()
        timer = nil
    }

    deinit {
        stopRecording()
    }
}
