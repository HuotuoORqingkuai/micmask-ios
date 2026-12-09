import SwiftUI

struct ContentView: View {
    @StateObject private var cfg = AppConfig()
    @State private var showPicker = false
    @State private var importMessage = ""

    var body: some View {
        NavigationView {
            Form {
                Section("运行状态") {
                    Toggle("启用实时变声", isOn: $cfg.enabled)
                        .onChange(of: cfg.enabled) { _ in cfg.save() }
                    Text("目标应用：\(cfg.targetBundle)")
                        .font(.caption).foregroundColor(.secondary)
                }

                Section("音色") {
                    HStack {
                        Text(cfg.modelName)
                        Spacer()
                        Button("选择模型目录") { showPicker = true }
                    }
                    if !importMessage.isEmpty {
                        Text(importMessage).font(.caption)
                            .foregroundColor(importMessage.hasPrefix("✓") ? .green : .red)
                    }
                    Toggle("使用 RVC 推理", isOn: $cfg.useRVC)
                        .onChange(of: cfg.useRVC) { _ in cfg.save() }
                    Text("目录需含 hubert.onnx + generator.onnx，可选 index.bin / spk.bin")
                        .font(.caption).foregroundColor(.secondary)
                    Text("关闭则用 DSP 变调降级，无需模型")
                        .font(.caption).foregroundColor(.secondary)
                }

                Section("参数") {
                    Slider(value: $cfg.pitch, in: -24 ... 24, step: 1) {
                        Text("半音偏移 \(Int(cfg.pitch))")
                    }.onChange(of: cfg.pitch) { _ in cfg.save() }
                    Slider(value: $cfg.indexRate, in: 0...1, step: 0.05) {
                        Text("检索比例 \(cfg.indexRate, specifier: "%.2f")")
                    }.onChange(of: cfg.indexRate) { _ in cfg.save() }
                    Slider(value: $cfg.silenceGate, in: -70 ... -20, step: 1) {
                        Text("静音门限 \(Int(cfg.silenceGate)) dBFS")
                    }.onChange(of: cfg.silenceGate) { _ in cfg.save() }
                }

                Section {
                    Button("保存并通知注入进程") { cfg.save() }
                }
            }
            .navigationTitle("MicMask")
        }
        .sheet(isPresented: $showPicker) {
            ModelFolderPicker { url in
                let ok = cfg.importModels(from: url)
                importMessage = ok ? "✓ 已导入 \(url.lastPathComponent)" : "✗ 导入失败：目录需含 hubert.onnx + generator.onnx"
            }
        }
        .onAppear { cfg.load() }
    }
}
