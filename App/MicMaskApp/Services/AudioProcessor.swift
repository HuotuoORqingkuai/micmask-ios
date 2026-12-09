import AVFoundation
import Foundation

// 录播变声：系统 AVAudioUnitTimePitch（phase vocoder）离线渲染。
// 只改音高不改时长，非越狱可用，不需要 ORT / 模型。
enum AudioProcessorError: LocalizedError {
    case badSource
    case renderFailed(String)

    var errorDescription: String? {
        switch self {
        case .badSource: return "源音频无法读取"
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

        var rendered: AVAudioFrameCount = 0
        let maxFrames = AVAudioFrameCount(min(Int64(UINT32_MAX), Int64(totalFrames) + 4096))
        while rendered < maxFrames {
            let status = try engine.renderOffline(4096, to: buffer)
            if buffer.frameLength > 0 {
                try outFile.write(from: buffer)
            }
            rendered += buffer.frameLength
            switch status {
            case .success:
                continue
            case .completed:
                break
            case .cannotDoInCurrentContext:
                throw AudioProcessorError.renderFailed("引擎忙")
            case .insufficientDataFromInputNode:
                throw AudioProcessorError.renderFailed("输入节点数据不足")
            @unknown default:
                break
            }
            if status != .success { break }
        }

        engine.stop()
        return outURL
    }
}
