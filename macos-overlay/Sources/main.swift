import AppKit
import Foundation

@main
struct ReadFlowMain {
    static func main() {
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--self-test"), idx + 1 < args.count {
            let audioPath = args[idx + 1]
            let ok = runSelfTest(audioPath: audioPath)
            exit(ok ? 0 : 1)
        }
        if let idx = args.firstIndex(of: "--render-preview"), idx + 1 < args.count {
            let outDir = args[idx + 1]
            MainActor.assumeIsolated {
                do {
                    try MenuBarPopoverController.renderPreviewImages(to: outDir)
                    exit(0)
                } catch {
                    fputs("[preview] FAIL: \(error)\n", stderr)
                    exit(1)
                }
            }
        }

        let app = NSApplication.shared
        let coordinator = AppCoordinator()
        app.delegate = coordinator
        app.run()
    }

    private static func runSelfTest(audioPath: String) -> Bool {
        print("[self-test] 1. Testing GaplessAudioPlayer.computeTrimBounds on \(audioPath)")
        do {
            let bounds = try GaplessAudioPlayer.computeTrimBounds(url: URL(fileURLWithPath: audioPath))
            guard bounds.endSec > bounds.startSec, bounds.trimmedFrames > 0, bounds.trimmedFrames <= bounds.originalFrames else {
                print("[self-test] FAIL: unexpected trim bounds: \(bounds)")
                return false
            }
            print("[self-test] PASS audio trim: startSec=\(String(format: "%.3f", bounds.startSec)), endSec=\(String(format: "%.3f", bounds.endSec)), origFrames=\(bounds.originalFrames), trimmedFrames=\(bounds.trimmedFrames)")
        } catch {
            print("[self-test] FAIL audio trim: \(error)")
            return false
        }

        print("[self-test] 2. Testing ScrollTracker NCC vertical shift (+32 rows, 160w)")
        let w = 160
        let h = 200
        var refPixels = [Float](repeating: 1.0, count: w * h)
        var curPixels = [Float](repeating: 1.0, count: w * h)

        func drawTextPattern(into buf: inout [Float], yOffset: Int) {
            for row in 0..<h {
                let srcRow = row - yOffset
                if srcRow >= 40 && srcRow < 120 {
                    let linePhase = srcRow % 16
                    if linePhase >= 2 && linePhase <= 9 {
                        let lineIdx = srcRow / 16
                        for col in 10..<(w - 10) {
                            let pseudo = (col * 37 + lineIdx * 91 + srcRow * 13) % 17
                            buf[row * w + col] = pseudo < 7 ? 0.15 : 0.96
                        }
                    }
                }
            }
        }

        drawTextPattern(into: &refPixels, yOffset: 0)
        drawTextPattern(into: &curPixels, yOffset: 32)

        let ref = GrayBuffer(width: w, height: h, pixels: refPixels)
        let cur = GrayBuffer(width: w, height: h, pixels: curPixels)
        let ncc = ScrollTracker.findVerticalShift(
            ref: ref,
            cur: cur,
            bandTopNorm: CGFloat(48.0) / CGFloat(h),
            bandBottomNorm: CGFloat(78.0) / CGFloat(h)
        )
        print("[self-test] NCC result: dyPixels=\(ncc.dyPixels), dyNorm=\(ncc.dyNorm), score=\(ncc.score)")
        guard ncc.dyPixels == 32 && ncc.score > 0.95 else {
            print("[self-test] FAIL: expected dyPixels=32 and score>0.95")
            return false
        }
        print("[self-test] PASS NCC tracking!")
        return true
    }
}
