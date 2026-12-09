import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var recorder = AudioRecorder()
    @State private var pitch: Float = 0
    @State private var resultURL: URL?
    @State private var status = "① 点「开始录音」说话 → ② 停止 → ③ 选音色 → ④ 生成变声"
    @State private var busy = false
    @State private var showShare = false
    @State private var showImport = false
    @State private var audioPlayer: AVAudioPlayer?

    private let presets: [(String, Float, String)] = [
        ("原声", 0, "speaker.wave.2"),
        ("萝莉", 10, "face.smiling"),
        ("女声", 6, "person.crop.circle"),
        ("大叔", -6, "person.crop.square"),
        ("低沉", -10, "waveform"),
    ]

    var body: some View {
        NavigationView {
            Form {
                Section("① 录音 / 导入") {
                    HStack {
                        Button {
                            if recorder.isRecording { recorder.stopRecording() }
                            else { recorder.requestPermission { ok in
                                DispatchQueue.main.async {
                                    if ok { recorder.startRecording() }
                                    else { status = "⚠️ 需要麦克风权限：iOS 设置 → 隐私与安全性 → 麦克风 → 打开 MicMaskApp" }
                                }
                            } }
                        } label: {
                            Label(recorder.isRecording ? "停止录音" : "开始录音",
                                  systemImage: recorder.isRecording ? "stop.circle.fill" : "mic.circle.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        Spacer()
                        Text(String(format: "%.1f 秒", recorder.duration))
                            .monospacedDigit()
                    }
                    if recorder.isRecording {
                        // 输入电平条：说话时跳动的绿条 = 麦克风确实在收声
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.gray.opacity(0.3))
                                Capsule().fill(Color.green)
                                    .frame(width: max(6, geo.size.width * CGFloat(recorder.level)))
                            }
                        }
                        .frame(height: 10)
                        Text("● 录音中… 对着手机说话，绿色电平条应跳动")
                            .font(.caption).foregroundColor(.red)
                    }
                    if recorder.recordedURL != nil && !recorder.isRecording {
                        Button("▶ 试听原声录音") {
                            recorder.activatePlaybackSession()
                            play(recorder.recordedURL!)
                        }
                        .font(.subheadline)
                    }
                    Button("从文件导入音频变声") { showImport = true }
                        .font(.subheadline)
                    if let err = recorder.errorMessage {
                        Text("⚠️ \(err)").font(.caption).foregroundColor(.red)
                    }
                }

                Section("② 选音色 / 调音") {
                    HStack {
                        ForEach(presets, id: \.0) { p in
                            Button {
                                pitch = p.1
                                status = "已选「\(p.0)」（\(p.1 >= 0 ? "+" : "")\(Int(p.1)) 半音），点下方「生成变声音频」。"
                            } label: {
                                VStack(spacing: 4) {
                                    Image(systemName: p.2).font(.body)
                                    Text(p.0).font(.caption2)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .tint(pitch == p.1 ? .blue : .gray)
                        }
                    }
                    HStack {
                        Text("微调").font(.caption)
                        Slider(value: $pitch, in: -24 ... 24, step: 1)
                        Text("\(Int(pitch))").font(.caption).monospacedDigit()
                            .frame(width: 32)
                    }
                    Text("正数偏高（女声向），负数偏低（男声向），0 为原声。")
                        .font(.caption).foregroundColor(.secondary)
                }

                Section {
                    Button("③ 生成变声音频") { generate() }
                        .disabled(busy || recorder.recordedURL == nil)
                    if busy { ProgressView() }
                }

                if let url = resultURL {
                    Section("④ 结果") {
                        Button("▶ 试听变声") {
                            recorder.activatePlaybackSession()
                            play(url)
                        }
                        Button("📤 分享到微信 / 存文件") { showShare = true }
                        Text(url.lastPathComponent)
                            .font(.caption).foregroundColor(.secondary)
                    }
                }

                Section("状态") {
                    Text(status).font(.footnote)
                }
            }
            .navigationTitle("MicMask 变声")
            .sheet(isPresented: $showShare) {
                if let url = resultURL { ShareSheet(items: [url]) }
            }
            .sheet(isPresented: $showImport) {
                AudioFilePicker { url in
                    recorder.recordedURL = url
                    status = "已导入 \(url.lastPathComponent)，选音色后点「生成变声音频」。"
                }
            }
        }
    }

    private func generate() {
        guard let src = recorder.recordedURL else { return }
        busy = true
        status = "处理中…"
        // 离线渲染放后台线程，别卡 UI
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let out = try AudioProcessor.pitchShift(source: src, semitones: pitch)
                DispatchQueue.main.async {
                    resultURL = out
                    status = "✓ 已生成（\(Int(pitch)) 半音），点「试听变声」确认有声音，再分享。"
                    busy = false
                }
            } catch {
                DispatchQueue.main.async {
                    status = "✗ \(error.localizedDescription)"
                    busy = false
                }
            }
        }
    }

    private func play(_ url: URL) {
        do {
            audioPlayer = try AVAudioPlayer(contentsOf: url)
            audioPlayer?.volume = 1.0
            audioPlayer?.play()
        } catch {
            status = "播放失败：\(error.localizedDescription)"
        }
    }
}

// 系统分享面板：把 m4a 送进微信「文件」或保存到「文件」App
private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// 从「文件」App 选现成音频做变声
private struct AudioFilePicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let vc = UIDocumentPickerViewController(forOpeningContentTypes: [.audio], asCopy: true)
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }
        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { onPick(url) }
        }
    }
}
