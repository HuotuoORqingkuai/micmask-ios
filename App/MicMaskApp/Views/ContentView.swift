import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var recorder = AudioRecorder()
    @State private var pitch: Float = 12
    @State private var resultURL: URL?
    @State private var status = "就绪。点「开始录音」说话，说完停止，再点「生成变声」。"
    @State private var busy = false
    @State private var showShare = false
    @State private var showImport = false
    @State private var audioPlayer: AVAudioPlayer?

    var body: some View {
        NavigationView {
            Form {
                Section("录播变声（无需越狱）") {
                    HStack {
                        Button {
                            if recorder.isRecording { recorder.stopRecording() }
                            else { recorder.requestPermission { ok in
                                DispatchQueue.main.async {
                                    if ok { recorder.startRecording() }
                                    else { status = "需要麦克风权限，去设置里打开。" }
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
                        Text("● 录音中…").foregroundColor(.red)
                    }
                    Button("从文件导入音频变声") { showImport = true }
                        .font(.subheadline)
                }

                Section("变音参数") {
                    Slider(value: $pitch, in: -24 ... 24, step: 1) {
                        Text("半音偏移 \(Int(pitch))")
                    }
                    Text("正数偏高（女声向），负数偏低（男声向）。0 为原声。")
                        .font(.caption).foregroundColor(.secondary)
                }

                Section {
                    Button("生成变声音频") { generate() }
                        .disabled(busy || recorder.recordedURL == nil)
                    if busy { ProgressView() }
                }

                if let url = resultURL {
                    Section("结果") {
                        Button("试听变声") { play(url) }
                        Button("分享到微信 / 存文件") { showShare = true }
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
                    status = "已导入 \(url.lastPathComponent)，点「生成变声音频」。"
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
                    status = "✓ 已生成，可试听或分享。"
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
