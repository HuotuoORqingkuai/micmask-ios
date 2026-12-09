import Foundation

// tweak 与宿主 App 共用同一份 plist 配置（见 Shared/MMSharedConfig.h）
final class AppConfig: ObservableObject {
    static let prefsPath = "/var/mobile/Library/Preferences/com.micmask.ios.plist"
    static let changedName = "com.micmask.configchanged"

    @Published var enabled: Bool = false
    @Published var pitch: Float = 12
    @Published var indexRate: Float = 0.5
    @Published var silenceGate: Float = -50
    @Published var targetBundle: String = "com.tencent.xin"
    @Published var modelDir: String = ""
    @Published var modelName: String = "未选择"
    @Published var useRVC: Bool = true

    func load() {
        guard let d = NSDictionary(contentsOfFile: Self.prefsPath) as? [String: Any] else { return }
        enabled = d["enabled"] as? Bool ?? false
        pitch = d["pitch"] as? Float ?? 12
        indexRate = d["indexRate"] as? Float ?? 0.5
        silenceGate = d["silenceGate"] as? Float ?? -50
        targetBundle = d["targetBundle"] as? String ?? "com.tencent.xin"
        modelDir = d["modelDir"] as? String ?? ""
        modelName = d["modelName"] as? String ?? "未选择"
        useRVC = d["useRVC"] as? Bool ?? true
    }

    // 越狱下 tweak 注入微信进程，读不到宿主 App 沙盒，也解不了 security bookmark。
    // 因此把模型文件复制到全局固定目录，并开放权限，再把固定路径写入 plist。
    static let sharedRoot = "/var/mobile/Library/MicMask/Models"
    private static let modelFiles = ["hubert.onnx", "generator.onnx", "index.bin", "spk.bin"]

    @discardableResult
    func importModels(from url: URL) -> Bool {
        guard url.startAccessingSecurityScopedResource() else { return false }
        defer { url.stopAccessingSecurityScopedResource() }

        let fm = FileManager.default
        let name = url.lastPathComponent
        let dest = URL(fileURLWithPath: "\(Self.sharedRoot)/\(name)")
        do {
            try fm.createDirectory(at: dest, withIntermediateDirectories: true, attributes: nil)
            var copied = 0
            for file in Self.modelFiles {
                let src = url.appendingPathComponent(file)
                if fm.fileExists(atPath: src.path) {
                    let target = dest.appendingPathComponent(file)
                    if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
                    try fm.copyItem(at: src, to: target)
                    copied += 1
                }
            }
            guard copied >= 2 else { return false }  // 至少 hubert + generator
            // 开放读权限给注入进程（微信身份），递归 755/644
            chmodTree(dest.path)
            modelDir = dest.path
            modelName = name
            useRVC = true
            save()
            return true
        } catch {
            print("[MicMask] import failed: \(error)")
            return false
        }
    }

    private func chmodTree(_ path: String) {
        // iOS 上 Process 不可用（私有 API），改用 FileManager 递归放宽权限。
        // 越狱下注入进程以目标 App 身份读文件，需模型目录对其他用户可读。
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return }
        func apply(_ dir: String) {
            if let e = fm.enumerator(atPath: dir) {
                for case let rel as String in e {
                    let p = (dir as NSString).appendingPathComponent(rel)
                    try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: p)
                }
            }
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir)
        }
        apply(path)
    }

    // 写 plist 后发 Darwin 通知，tweak 热更新，无需重启微信
    func save() {
        let d: [String: Any] = [
            "enabled": enabled, "pitch": pitch, "indexRate": indexRate,
            "silenceGate": silenceGate, "targetBundle": targetBundle,
            "modelDir": modelDir, "modelName": modelName, "useRVC": useRVC
        ]
        (d as NSDictionary).write(toFile: Self.prefsPath, atomically: true)
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(Self.changedName as CFString), nil, nil, true)
    }
}
