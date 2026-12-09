import AVFoundation
import Foundation

// 录播变声：系统 AVAudioUnitTimePitch（phase vocoder）离线渲染。
// 只改音高不改时长，非越狱可用，不需要 ORT / 模型。
enum AudioProcessorError: LocalizedError {
    case badSource
    case emptySource
    case renderFailed(String)

    var errorDescription: String? {
        switch self {
        case .badSource: return "源音频无法读取"
        case .emptySource: return "源音频没有内容（0 帧）"
        case .renderFailed(let s): return "渲染失败：\(s)"
        }
    }
}

final class AudioProcessor {
    // semitones: -24 ~ +24，正数女声向、负数男声向
    static func pitchShift(source: URL, semitones: Float) throws -> URL {
        guard FileManager.default.fileExists(atPath: source.path) else {
            throw AudioProcessorError.badSource
        }

        let srcFile = try AVAudioFile(forReading: source)
        let format = srcFile.processingFormat
        let totalFrames = srcFile.length
        guard totalFrames > 0 else { throw AudioProcessorError.emptySource }

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let timePitch = AVAudioUnitTimePitch()
        timePitch.pitch = semitones * 100   // cents
        timePitch.rate = 1.0                // 只变调不变速
        // 提高 FFT 质量，减少金属音（对短人声更干净）
        timePitch.overlap = 8

        engine.attach(player)
        engine.attach(timePitch)
        engine.connect(player, to: timePitch, format: format)
        engine.connect(timePitch, to: engine.mainMixerNode, format: format)

        try engine.enableManualRenderingMode(.offline, format: format,
                                             maximumFrameCount: 4096)
        try engine.start()
        player.scheduleFile(srcFile, at: nil)
        player.play()   // 关键：先 play 再渲染，否则前几帧可能拉不到数据

        let outURL = FileManager.default.urls(for: .documentDirectory,
                                              in: .userDomainMask)[0]
            .appendingPathComponent("micmask_out_\(Int(Date().timeIntervalSince1970)).m4a")
        // 输出用 AAC .m4a，微信/系统分享面板普遍支持
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVEncoderBitRateKey: 128000
        ]
        let outFile = try AVAudioFile(forWriting: outURL, settings: settings)

        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else {
            throw AudioProcessorError.renderFailed("无法分配缓冲")
        }

        // renderOffline 没有 .completed；靠连续空帧判断结束。
        // 引擎刚启动 / player 刚拉流时前几次渲染可能是 0 帧，
        // 不能一见 0 帧就 break（否则导出的是静音空文件）。
        var rendered: Int64 = 0
        var consecutiveEmpty = 0
        let maxFrames = Int64(totalFrames) + 65536   // 余量吃掉 TimePitch 尾部延迟
        while rendered < maxFrames {
            let status = try engine.renderOffline(4096, to: buffer)
            switch status {
            case .error:
                throw AudioProcessorError.renderFailed("引擎渲染错误")
            case .cannotDoInCurrentContext:
                continue   // 引擎暂时没数据，下一轮再拉
            default:
                break
            }
            if buffer.frameLength == 0 {
                consecutiveEmpty += 1
                if consecutiveEmpty >= 20 { break }   // 连续 20 次空帧 = 真正结束
                continue
            }
            consecutiveEmpty = 0
            try outFile.write(from: buffer)
            rendered += Int64(buffer.frameLength)
        }
        guard rendered > 0 else {
            throw AudioProcessorError.renderFailed("没有渲染出任何音频（源文件可能损坏）")
        }

        engine.stop()
        return outURL
    }
}
