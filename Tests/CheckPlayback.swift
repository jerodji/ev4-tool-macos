import AVFoundation
import Foundation

@main
struct CheckPlayback {
    static func main() async throws {
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let videos = try await asset.loadTracks(withMediaType: .video)
        let audios = try await asset.loadTracks(withMediaType: .audio)
        let playable = try await asset.load(.isPlayable)
        guard playable, duration.isFinite, duration > 0, let video = videos.first else {
            throw NSError(domain: "AVFoundation 无法播放此视频", code: 1)
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
        for factor in [0.0, 0.5, 0.99] {
            let (frame, time) = try await generator.image(at: CMTime(seconds: duration * factor, preferredTimescale: 600))
            print("AVFoundation \(String(format: "%.2f", time.seconds)) s — \(frame.width) × \(frame.height)")
        }
        let size = try await video.load(.naturalSize)
        print("可播放，视频 \(videos.count) 轨，音频 \(audios.count) 轨，画面 \(Int(size.width)) × \(Int(size.height))，\(String(format: "%.3f", duration)) s")
        if let audio = audios.first {
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: audio, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
            var samples = 0
            if #available(macOS 26.0, *) {
                let provider = reader.outputProvider(for: output)
                try reader.start()
                while let buffer = try await provider.next() { samples += buffer.sampleCount }
            } else {
                reader.add(output)
                guard reader.startReading() else { throw NSError(domain: "无法读取音轨", code: 2) }
                while let buffer = output.copyNextSampleBuffer() { samples += CMSampleBufferGetNumSamples(buffer) }
            }
            guard reader.status == .completed, samples > 0 else { throw NSError(domain: "音轨解码失败", code: 3) }
            print("完整读取音轨，共 \(samples) 个采样帧")
        }
    }
}
