import AVFoundation
import Combine
import Foundation

// 非越狱录播：用系统 AVAudioEngine 采集麦克风 PCM，直接写 caf 文件。
// 不做实时送麦（iOS 沙盒不允许），只生成可导出的音频文件。
final class AudioRecorder: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var level: Float = 0      // 0~1 输入电平，用于确认麦在收声
    @Published var errorMessage: String?
    @Published private(set) var wroteFrames: Int64 = 0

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
        level = 0
        wroteFrames = 0
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default,
                                    options: [.defaultToSpeaker, .allowBluetooth])
            try session.setPreferredSampleRate(44100)
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                throw NSError(domain: "MicMask", code: -1,
                              userInfo: [NSLocalizedDescriptionKey: "麦克风不可用（格式获取失败）"])
            }

            let docs = FileManager.default.urls(for: .documentDirectory,
                                                in: .userDomainMask)[0]
            let url = docs.appendingPathComponent(
                "micmask_rec_\(Int(Date().timeIntervalSince1970)).caf")
            file = try AVAudioFile(forWriting: url, settings: format.settings)
            recordedURL = url

            input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
                guard let self = self, let file = self.file else { return }
                do {
                    try file.write(from: buffer)
                    self.wroteFrames += Int64(buffer.frameLength)
                } catch {
                    DispatchQueue.main.async {
                        self.errorMessage = "写入音频失败：\(error.localizedDescription)"
                    }
                }
                // RMS 电平，主线程刷新（节流：每帧都算，但 UI 更新轻量）
                if let channel = buffer.floatChannelData?[0] {
                    let n = Int(buffer.frameLength)
                    var sum: Float = 0
                    for i in 0..<n { sum += channel[i] * channel[i] }
                    let rms = sqrt(sum / Float(max(n, 1)))
                    let v = min(1.0, rms * 8)
                    DispatchQueue.main.async { self.level = v }
                }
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
        file = nil   // 关闭文件，落盘
        isRecording = false
        timer?.invalidate()
        timer = nil
    }

    /// 录完后把 session 切回纯播放，保证试听有声音
    func activatePlaybackSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.defaultToSpeaker])
        try? session.setActive(true)
    }

    deinit {
        stopRecording()
    }
}
