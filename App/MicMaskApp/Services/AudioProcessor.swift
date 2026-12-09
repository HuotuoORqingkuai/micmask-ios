import AVFoundation
import Foundation

// 变声参数：音高偏移 + 三段均衡塑形音色 + 混响空间感
// 纯 pitch shift 听起来像卡通；加 EQ 把喉腔共鸣位置移动后，才会"像换个人"
struct VoicePreset {
    var semitones: Float = 0     // 音高偏移（半音）
    var lowDb: Float = 0         // 低频架式 @260Hz（胸声/喉音）
    var presenceDb: Float = 0    // 峰式 @2700Hz（齿音/明亮度）
    var highDb: Float = 0        // 高频架式 @3200Hz（女声共鸣区）
    var reverbMix: Float = 0     // 混响湿度 0~0.4
}

// 预设：音高只小偏移（±3~5st 内最自然），主要靠 EQ 改变音色感知
extension VoicePreset {
    static let original = VoicePreset(semitones: 0, lowDb: 0, presenceDb: 0, highDb: 0, reverbMix: 0)
    static let female   = VoicePreset(semitones: 3, lowDb: -5, presenceDb: 3, highDb: 4, reverbMix: 0.08)
    static let loli     = VoicePreset(semitones: 5.5, lowDb: -7, presenceDb: 4, highDb: 5, reverbMix: 0.10)
    static let boy      = VoicePreset(semitones: 2, lowDb: -3, presenceDb: 2, highDb: 2, reverbMix: 0)
    static let uncle    = VoicePreset(semitones: -2.5, lowDb: 5, presenceDb: -2, highDb: -2, reverbMix: 0)
    static let mature   = VoicePreset(semitones: -1, lowDb: 7, presenceDb: -1, highDb: -3, reverbMix: 0.12)
    static let ethereal = VoicePreset(semitones: 0, lowDb: -2, presenceDb: 0, highDb: 2, reverbMix: 0.35)
}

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
    // preset: 音色预设；extraSemitones: 用户微调（叠加在预设音高上）
    static func process(source: URL, preset: VoicePreset, extraSemitones: Float = 0) throws -> URL {
        guard FileManager.default.fileExists(atPath: source.path) else {
            throw AudioProcessorError.badSource
        }

        let srcFile = try AVAudioFile(forReading: source)
        let format = srcFile.processingFormat
        let totalFrames = srcFile.length
        guard totalFrames > 0 else { throw AudioProcessorError.emptySource }

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()

        // 1) 音高：小幅度偏移，overlap 拉满减少金属声
        let timePitch = AVAudioUnitTimePitch()
        timePitch.pitch = (preset.semitones + extraSemitones) * 100   // cents
        timePitch.rate = 1.0
        timePitch.overlap = 8

        // 2) 三段 EQ：移动喉腔共鸣位置 —— "像不像另一个人"的关键
        let eq = AVAudioUnitEQ(numberOfBands: 3)
        eq.globalGain = 0
        let b0 = eq.bands[0]
        b0.filterType = .lowShelf; b0.frequency = 260; b0.gain = preset.lowDb; b0.bypass = false
        let b1 = eq.bands[1]
        b1.filterType = .parametric; b1.frequency = 2700; b1.bandwidth = 1.2; b1.gain = preset.presenceDb; b1.bypass = false
        let b2 = eq.bands[2]
        b2.filterType = .highShelf; b2.frequency = 3200; b2.gain = preset.highDb; b2.bypass = false

        // 3) 混响：给声音加上空间感，破掉"干录音"的机器味
        let reverb = AVAudioUnitReverb()
        reverb.loadFactoryPreset(.smallRoom)
        reverb.wetDryMix = preset.reverbMix * 100   // wetDryMix 为 0~100 百分比

        engine.attach(player)
        engine.attach(timePitch)
        engine.attach(eq)
        engine.attach(reverb)
        engine.connect(player, to: timePitch, format: format)
        engine.connect(timePitch, to: eq, format: format)
        engine.connect(eq, to: reverb, format: format)
        engine.connect(reverb, to: engine.mainMixerNode, format: format)

        try engine.enableManualRenderingMode(.offline, format: format,
                                             maximumFrameCount: 4096)
        try engine.start()
        player.scheduleFile(srcFile, at: nil)
        player.play()   // 关键：先 play 再渲染，否则前几帧可能拉不到数据

        let outURL = FileManager.default.urls(for: .documentDirectory,
                                              in: .userDomainMask)[0]
            .appendingPathComponent("micmask_out_\(Int(Date().timeIntervalSince1970)).m4a")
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

        // 引擎刚启动时前几次渲染可能是 0 帧，连续 20 次空帧才算真正结束
        var rendered: Int64 = 0
        var consecutiveEmpty = 0
        let maxFrames = Int64(totalFrames) + 65536
        while rendered < maxFrames {
            let status = try engine.renderOffline(4096, to: buffer)
            switch status {
            case .error:
                throw AudioProcessorError.renderFailed("引擎渲染错误")
            case .cannotDoInCurrentContext:
                continue
            default:
                break
            }
            if buffer.frameLength == 0 {
                consecutiveEmpty += 1
                if consecutiveEmpty >= 20 { break }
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
