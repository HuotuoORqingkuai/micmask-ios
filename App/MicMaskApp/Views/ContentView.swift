import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

struct PresetItem: Identifiable {
    let id: String
    let name: String
    let icon: String
    let desc: String
    let preset: VoicePreset
}

struct ContentView: View {
    @StateObject private var recorder = AudioRecorder()
    @StateObject private var cloud = CloudVoice()
    @State private var presetItems: [PresetItem] = [
        PresetItem(id: "original", name: "原声", icon: "speaker.wave.2",
                   desc: "不做处理，用于对比", preset: .original),
        PresetItem(id: "female", name: "女声", icon: "person.crop.circle",
                   desc: "男→女：音高+3，压胸声提共鸣，最常用", preset: .female),
        PresetItem(id: "loli", name: "萝莉", icon: "face.smiling",
                   desc: "偏高偏亮，音高+5.5，适合卡通感", preset: .loli),
        PresetItem(id: "boy", name: "少年", icon: "figure.child",
                   desc: "轻度偏亮，音高+2，自然日常", preset: .boy),
        PresetItem(id: "uncle", name: "大叔", icon: "person.crop.square",
                   desc: "女→男：音高-2.5，加厚胸声", preset: .uncle),
        PresetItem(id: "mature", name: "御姐", icon: "moon.stars",
                   desc: "低沉磁性，胸声+7", preset: .mature),
        PresetItem(id: "ethereal", name: "空灵", icon: "sparkles",
                   desc: "原音高+大混响，太空感", preset: .ethereal),
    ]
    @State private var selectedID = "female"
    @State private var extraSemitones: Float = 0
    @State private var aiUpKey: Float = 4
    @State private var resultURL: URL?
    @State private var status = "① 开始录音说话 → ② 停止 → ③ 选音色 → ④ 生成变声"
    @State private var busy = false
    @State private var showShare = false
    @State private var showImport = false
    @State private var audioPlayer: AVAudioPlayer?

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

                Section("② 选音色（点选后生成）") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(presetItems) { item in
                                Button {
                                    selectedID = item.id
                                    status = "已选「\(item.name)」：\(item.desc)"
                                } label: {
                                    VStack(spacing: 4) {
                                        Image(systemName: item.icon).font(.body)
                                        Text(item.name).font(.caption)
                                    }
                                    .padding(.vertical, 8)
                                    .frame(width: 72)
                                }
                                .buttonStyle(.bordered)
                                .tint(selectedID == item.id ? .blue : .gray)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    if let item = presetItems.first(where: { $0.id == selectedID }) {
                        Text("\(item.name)：\(item.desc)")
                            .font(.caption).foregroundColor(.secondary)
                    }
                    HStack {
                        Text("微调").font(.caption)
                        Slider(value: $extraSemitones, in: -6 ... 6, step: 0.5)
                        Text(extraSemitones >= 0 ? "+\(String(format: "%.1f", extraSemitones))" : String(format: "%.1f", extraSemitones))
                            .font(.caption).monospacedDigit().frame(width: 40)
                    }
                    Text("微调是在音色基础上加/减音高（半音）。音高偏移越大越假，±3 内最自然。")
                        .font(.caption).foregroundColor(.secondary)
                }

                Section {
                    Button("③ 生成变声音频（本机 DSP）") { generate() }
                        .disabled(busy || recorder.recordedURL == nil)
                    if busy { ProgressView() }
                }

                // ---------- 云端 AI 变声 ----------
                Section("③+ AI 变声（云端 RVC，效果最佳）") {
                    HStack {
                        Text("服务器").font(.caption)
                        TextField("http://192.168.1.2:8790", text: $cloud.serverURL)
                            .keyboardType(.URL)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                            .font(.caption)
                    }
                    HStack {
                        Text("音调").font(.caption)
                        Slider(value: $aiUpKey, in: -12 ... 12, step: 1)
                        Text("\(Int(aiUpKey))").font(.caption).monospacedDigit()
                            .frame(width: 32)
                    }
                    Text("男→女用女声模型通常填 +2 ~ +6；0 为原音调。")
                        .font(.caption).foregroundColor(.secondary)
                    Button("AI 生成变声（上传到服务器）") { generateAI() }
                        .disabled(cloud.busy || recorder.recordedURL == nil)
                    if cloud.busy {
                        HStack { ProgressView(); Text(cloud.status).font(.footnote) }
                    }
                    Text("需手机与换声服务器同一网络；首次使用前先启动 PC 上的服务。")
                        .font(.caption).foregroundColor(.secondary)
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
        let item = presetItems.first(where: { $0.id == selectedID })!
        let fine = extraSemitones
        busy = true
        status = "处理中…（\(item.name)）"
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let out = try AudioProcessor.process(source: src,
                                                     preset: item.preset,
                                                     extraSemitones: fine)
                DispatchQueue.main.async {
                    resultURL = out
                    status = "✓ 已生成（\(item.name)），试听对比原声，满意后分享。"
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

    private func generateAI() {
        guard let src = recorder.recordedURL else { return }
        let key = Int(aiUpKey)
        cloud.convert(source: src, voice: "Female", upKey: key) { result in
            switch result {
            case .success(let url):
                resultURL = url
                status = "✓ AI 变声完成（\(key >= 0 ? "+" : "")\(key) 半音），试听后可分享。"
            case .failure(let err):
                status = "✗ AI 变声失败：\(err.localizedDescription)"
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
