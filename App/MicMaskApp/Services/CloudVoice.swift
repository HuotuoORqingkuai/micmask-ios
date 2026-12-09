import AVFoundation
import Foundation

// 云端 AI 变声：录音转 16k 单声道 WAV 上传服务器，服务器 RVC 换声后返回 WAV
final class CloudVoice: ObservableObject {
    @Published var serverURL: String {
        didSet { UserDefaults.standard.set(serverURL, forKey: "micmask_server") }
    }
    @Published var busy = false
    @Published var status = ""

    static let defaultURL = "http://192.168.1.2:8790"

    init() {
        let saved = UserDefaults.standard.string(forKey: "micmask_server")
        _serverURL = Published(initialValue: saved ?? CloudVoice.defaultURL)
    }

    // 任意音频 → 16k 单声道 Int16 WAV（标准 wav，服务端 PyAV 稳定解码）
    static func toWav16k(source: URL) throws -> URL {
        let src = try AVAudioFile(forReading: source)
        let srcFormat = src.processingFormat
        guard let dstFormat = AVAudioFormat(commonFormat: .pcmFormatInt16,
                                            sampleRate: 16000,
                                            channels: 1,
                                            interleaved: true) else {
            throw NSError(domain: "MicMask", code: -2,
                          userInfo: [NSLocalizedDescriptionKey: "无法创建 WAV 目标格式"])
        }
        let outURL = FileManager.default.urls(for: .documentDirectory,
                                              in: .userDomainMask)[0]
            .appendingPathComponent("micmask_up_\(Int(Date().timeIntervalSince1970)).wav")
        let outFile = try AVAudioFile(forWriting: outURL, settings: dstFormat.settings)

        guard let converter = AVAudioConverter(from: srcFormat, to: dstFormat) else {
            throw NSError(domain: "MicMask", code: -7,
                          userInfo: [NSLocalizedDescriptionKey: "无法创建音频转换器"])
        }
        var readDone = false
        let inputBlock: AVAudioConverterInputBlock = { _, outStatus in
            if readDone {
                outStatus.pointee = .endOfStream
                return nil
            }
            let buf = AVAudioPCMBuffer(pcmFormat: srcFormat,
                                       frameCapacity: 8192)!
            try? src.read(into: buf)
            if buf.frameLength == 0 {
                readDone = true
                outStatus.pointee = .endOfStream
                return nil
            }
            outStatus.pointee = .haveData
            return buf
        }

        var wroteFrames = 0
        var iterations = 0
        while true {
            iterations += 1
            if iterations > 20000 { break }   // 安全阀
            let outBuf = AVAudioPCMBuffer(pcmFormat: dstFormat, frameCapacity: 16384)!
            var err: NSError?
            let status = try converter.convert(to: outBuf, error: &err,
                                               withInputFrom: inputBlock)
            if let e = err { throw e }
            if outBuf.frameLength > 0 {
                try outFile.write(from: outBuf)
                wroteFrames += Int(outBuf.frameLength)
            }
            if status == .endOfStream { break }
            if status == .error {
                throw NSError(domain: "MicMask", code: -3,
                              userInfo: [NSLocalizedDescriptionKey: "音频转换失败"])
            }
            if status == .haveData && outBuf.frameLength == 0 && wroteFrames > 0 {
                break
            }
        }
        guard wroteFrames > 0 else {
            throw NSError(domain: "MicMask", code: -4,
                          userInfo: [NSLocalizedDescriptionKey: "音频没有内容"])
        }
        return outURL
    }

    // 上传换声。完成回调主线程。
    func convert(source: URL, voice: String, upKey: Int,
                 completion: @escaping (Result<URL, Error>) -> Void) {
        guard !busy else { return }
        busy = true
        status = "准备音频…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            do {
                let wavURL = try Self.toWav16k(source: source)
                let data = try Data(contentsOf: wavURL)
                try? FileManager.default.removeItem(at: wavURL)
                self.status = "上传中（\(data.sizeKB()) KB）…"
                let payload: [String: Any] = [
                    "audio_data": data.base64EncodedString(),
                    "voice": voice,
                    "f0up_key": upKey
                ]
                guard let url = URL(string: self.serverURL + "/convert") else {
                    throw NSError(domain: "MicMask", code: -5,
                                  userInfo: [NSLocalizedDescriptionKey: "服务器地址无效"])
                }
                var req = URLRequest(url: url, timeoutInterval: 600)
                req.httpMethod = "POST"
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = try JSONSerialization.data(withJSONObject: payload)
                let (respData, resp) = try URLSession.shared.syncSend(req)
                guard let http = resp as? HTTPURLResponse else {
                    throw NSError(domain: "MicMask", code: -6,
                                  userInfo: [NSLocalizedDescriptionKey: "无响应"])
                }
                guard http.statusCode == 200 else {
                    let msg = String(data: respData, encoding: .utf8) ?? ""
                    throw NSError(domain: "MicMask", code: http.statusCode,
                                  userInfo: [NSLocalizedDescriptionKey:
                                        "服务器错误 \(http.statusCode) \(msg.prefix(120))"])
                }
                self.status = "下载完成，保存中…"
                let outURL = FileManager.default.urls(for: .documentDirectory,
                                                      in: .userDomainMask)[0]
                    .appendingPathComponent("micmask_ai_\(Int(Date().timeIntervalSince1970)).wav")
                try respData.write(to: outURL)
                DispatchQueue.main.async {
                    self.busy = false
                    completion(.success(outURL))
                }
            } catch {
                DispatchQueue.main.async {
                    self.busy = false
                    completion(.failure(error))
                }
            }
        }
    }
}

private extension Data {
    func sizeKB() -> Int { count / 1024 }
}

private extension URLSession {
    // URLSession 同步请求（后台线程用）
    func syncSend(_ request: URLRequest) throws -> (Data, URLResponse?) {
        var result: Result<(Data, URLResponse?), Error>!
        let sem = DispatchSemaphore(value: 0)
        dataTask(with: request) { data, resp, err in
            if let err = err {
                result = .failure(err)
            } else {
                result = .success((data ?? Data(), resp))
            }
            sem.signal()
        }.resume()
        sem.wait()
        return try result.get()
    }
}
