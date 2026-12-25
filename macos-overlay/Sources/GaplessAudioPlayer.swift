import AVFoundation
import CoreMedia
import Foundation

struct TrimBounds {
    let url: URL
    let startSec: Double
    let endSec: Double
    let originalFrames: Int
    let trimmedFrames: Int
}

/// Non-exclusive AVPlayer-based playback engine.
/// Completely releases CoreAudio hardware when paused/stopped so dictation tools (e.g. 闪电说)
/// never suffer microphone or audio-channel interruption.
final class GaplessAudioPlayer {
    private var player: AVPlayer?
    private var endObserver: NSObjectProtocol?
    private var failObserver: NSObjectProtocol?
    private var activeGeneration = 0
    private var isPausedState = false
    private(set) var currentRate: Double = 1.5

    func setRate(_ rate: Double) {
        let clamped = max(0.75, min(2.5, rate))
        currentRate = clamped
        if !isPausedState, let player {
            player.rate = Float(clamped)
        }
    }

    func playTrimmed(_ bounds: TrimBounds, generation: Int, onEnded: @escaping () -> Void) {
        removeObservers()
        activeGeneration = generation
        isPausedState = false

        let item = AVPlayerItem(url: bounds.url)
        item.audioTimePitchAlgorithm = .timeDomain
        if bounds.endSec > bounds.startSec + 0.05 {
            item.forwardPlaybackEndTime = CMTime(seconds: bounds.endSec, preferredTimescale: 600)
        }

        let capturedGen = generation
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.activeGeneration == capturedGen, !self.isPausedState else { return }
            self.removeObservers()
            onEnded()
        }

        failObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.activeGeneration == capturedGen, !self.isPausedState else { return }
            self.removeObservers()
            onEnded()
        }

        if let existing = player {
            existing.replaceCurrentItem(with: item)
        } else {
            let p = AVPlayer(playerItem: item)
            p.automaticallyWaitsToMinimizeStalling = false
            self.player = p
        }

        guard let activePlayer = self.player else { return }
        activePlayer.automaticallyWaitsToMinimizeStalling = false

        if bounds.startSec > 0.005 {
            let targetTime = CMTime(seconds: bounds.startSec, preferredTimescale: 600)
            item.seek(to: targetTime, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self, self.activeGeneration == capturedGen, !self.isPausedState else { return }
                    self.player?.playImmediately(atRate: Float(self.currentRate))
                }
            }
        } else {
            activePlayer.playImmediately(atRate: Float(currentRate))
        }
    }

    func pause() {
        isPausedState = true
        player?.pause()
    }

    func resume() {
        guard isPausedState else { return }
        isPausedState = false
        player?.playImmediately(atRate: Float(currentRate))
    }

    func stop() {
        activeGeneration += 1
        isPausedState = false
        removeObservers()
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        // Release AVPlayer completely so CoreAudio returns to 100% idle for 闪电说 / dictation apps.
        player = nil
    }

    private func removeObservers() {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        if let failObserver {
            NotificationCenter.default.removeObserver(failObserver)
            self.failObserver = nil
        }
    }

    /// Analyze leading/trailing silence timestamps without keeping audio hardware open.
    static func computeTrimBounds(url: URL) throws -> TrimBounds {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let sampleRate = max(format.sampleRate, 1.0)
        let estimatedFrames = max(AVAudioFrameCount(1024), AVAudioFrameCount(max(file.length, 0)))

        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: estimatedFrames) else {
            throw NSError(domain: "ReadFlowAudio", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法分配音频分析缓冲"])
        }
        try file.read(into: buf)

        let totalFrames = Int(buf.frameLength)
        guard totalFrames > 0 else {
            throw NSError(domain: "ReadFlowAudio", code: -2, userInfo: [NSLocalizedDescriptionKey: "音频文件为空"])
        }

        guard let channelData = buf.floatChannelData else {
            return TrimBounds(
                url: url,
                startSec: 0,
                endSec: Double(totalFrames) / sampleRate,
                originalFrames: totalFrames,
                trimmedFrames: totalFrames
            )
        }

        let chCount = Int(format.channelCount)
        let threshold: Float = 0.008
        let padFrames = Int(sampleRate * 0.030)

        var firstNonSilent: Int?
        var lastNonSilent: Int?

        for i in 0..<totalFrames {
            var peak: Float = 0
            for ch in 0..<chCount {
                let v = abs(channelData[ch][i])
                if v > peak { peak = v }
            }
            if peak >= threshold {
                firstNonSilent = i
                break
            }
        }
        if firstNonSilent != nil {
            for i in stride(from: totalFrames - 1, through: 0, by: -1) {
                var peak: Float = 0
                for ch in 0..<chCount {
                    let v = abs(channelData[ch][i])
                    if v > peak { peak = v }
                }
                if peak >= threshold {
                    lastNonSilent = i
                    break
                }
            }
        }

        guard let first = firstNonSilent, let last = lastNonSilent, last >= first else {
            return TrimBounds(
                url: url,
                startSec: 0,
                endSec: Double(totalFrames) / sampleRate,
                originalFrames: totalFrames,
                trimmedFrames: totalFrames
            )
        }

        let start = max(0, first - padFrames)
        let end = min(totalFrames - 1, last + padFrames)
        let trimmedLen = max(1, end - start + 1)
        return TrimBounds(
            url: url,
            startSec: Double(start) / sampleRate,
            endSec: Double(end + 1) / sampleRate,
            originalFrames: totalFrames,
            trimmedFrames: trimmedLen
        )
    }
}
