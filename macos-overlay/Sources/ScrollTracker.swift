import AppKit
import CoreGraphics
import Foundation

struct NCCResult {
    let dyPixels: Int
    let dyNorm: CGFloat
    let score: Float
}

final class ScrollTracker {
    var onTrackingUpdate: ((_ dyNorm: CGFloat, _ score: Float, _ isOffscreen: Bool, _ settledAfterScroll: Bool) -> Void)?

    private var refGray: GrayBuffer?
    private var activeZone: CGRect?
    private var activeBandTopNorm: CGFloat = 0
    private var activeBandBottomNorm: CGFloat = 0
    private var isActive = false
    private(set) var lastUserScrollTime: Date = .distantPast
    private(set) var currentDyNorm: CGFloat = 0
    private(set) var isOffscreen: Bool = false
    private(set) var didScrollSinceLastScan: Bool = false

    private var scrollMonitor: Any?
    private var lastCorrelateDispatch: Date = .distantPast
    private var isCorrelating = false
    private var settleWorkItem: DispatchWorkItem?
    private var trackingGeneration = 0

    func startMonitoring() {
        stopMonitoring()
        scrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self else { return }
            self.handleScrollWheel(event)
        }
    }

    func stopMonitoring() {
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
            self.scrollMonitor = nil
        }
        settleWorkItem?.cancel()
        settleWorkItem = nil
    }

    func updateReference(gray: GrayBuffer, zone: CGRect) {
        self.refGray = gray
        self.activeZone = zone
        self.currentDyNorm = 0
        self.isOffscreen = false
        self.didScrollSinceLastScan = false
    }

    func setActiveBand(rects: [[Double]], enabled: Bool) {
        trackingGeneration += 1
        self.isActive = enabled && !rects.isEmpty
        guard !rects.isEmpty else { return }
        let minY = rects.compactMap { $0.count == 4 ? CGFloat($0[1]) : nil }.min() ?? 0
        let maxY = rects.compactMap { $0.count == 4 ? CGFloat($0[3]) : nil }.max() ?? 0.1
        self.activeBandTopNorm = minY
        self.activeBandBottomNorm = maxY
    }

    func resetOffset() {
        currentDyNorm = 0
        isOffscreen = false
    }

    private func handleScrollWheel(_ event: NSEvent) {
        guard isActive, let zone = activeZone else { return }
        let mousePt = NSEvent.mouseLocation
        guard zone.insetBy(dx: -40, dy: -40).contains(mousePt) else { return }

        lastUserScrollTime = Date()
        didScrollSinceLastScan = true

        // Stage 1: Synchronous 120Hz raw trackpad delta update (0ms visual lag!).
        let deltaPts: CGFloat = event.hasPreciseScrollingDeltas
            ? event.scrollingDeltaY
            : (event.scrollingDeltaY * 14.0)
        if abs(deltaPts) > 0.01 {
            currentDyNorm += deltaPts / max(zone.height, 100.0)
            onTrackingUpdate?(currentDyNorm, 1.0, isOffscreen, false)
        }

        // Stage 2: Background NCC drift correction (~11 Hz while scrolling + 140ms settle snap).
        let now = Date()
        if !isCorrelating && now.timeIntervalSince(lastCorrelateDispatch) >= 0.090 {
            lastCorrelateDispatch = now
            runCorrelation(settledAfterScroll: false)
        }

        settleWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.runCorrelation(settledAfterScroll: true)
        }
        settleWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
    }

    private func runCorrelation(settledAfterScroll: Bool) {
        guard isActive,
              let ref = refGray,
              let zone = activeZone
        else { return }

        let gen = trackingGeneration
        let topN = activeBandTopNorm
        let botN = activeBandBottomNorm
        let predicted = currentDyNorm
        isCorrelating = true

        Task { [weak self] in
            defer {
                DispatchQueue.main.async { [weak self] in
                    self?.isCorrelating = false
                }
            }
            guard let cur = try? await VisionScanner.captureGray(in: zone, targetWidth: ref.width) else {
                return
            }
            let result = ScrollTracker.findVerticalShift(
                ref: ref,
                cur: cur,
                bandTopNorm: topN,
                bandBottomNorm: botN,
                predictedDyNorm: predicted
            )
            await MainActor.run { [weak self] in
                guard let self, gen == self.trackingGeneration, self.isActive else { return }
                if result.score >= 0.58 {
                    self.currentDyNorm = result.dyNorm
                    self.isOffscreen = false
                    self.onTrackingUpdate?(result.dyNorm, result.score, false, settledAfterScroll)
                } else if result.score < 0.38 {
                    self.isOffscreen = true
                    self.onTrackingUpdate?(self.currentDyNorm, result.score, true, settledAfterScroll)
                } else {
                    self.onTrackingUpdate?(self.currentDyNorm, result.score, self.isOffscreen, settledAfterScroll)
                }
            }
        }
    }

    /// 1D vertical Normalized Cross-Correlation on downsampled grayscale buffers.
    /// Positive dyPixels means the template moved DOWN in `cur` relative to `ref`.
    static func findVerticalShift(
        ref: GrayBuffer,
        cur: GrayBuffer,
        bandTopNorm: CGFloat,
        bandBottomNorm: CGFloat,
        predictedDyNorm: CGFloat? = nil
    ) -> NCCResult {
        guard ref.width == cur.width, ref.width >= 16, ref.height >= 16, cur.height >= 16 else {
            return NCCResult(dyPixels: 0, dyNorm: 0, score: 0)
        }
        let w = ref.width
        let hRef = ref.height
        let hCur = cur.height

        let padRows = max(6, min(16, hRef / 12))
        var y0 = Int(floor(bandTopNorm * CGFloat(hRef))) - padRows
        var y1 = Int(ceil(bandBottomNorm * CGFloat(hRef))) + padRows
        y0 = max(0, min(hRef - 1, y0))
        y1 = max(y0 + 1, min(hRef, y1))

        if y1 - y0 < 12 {
            let need = 12 - (y1 - y0)
            y0 = max(0, y0 - need / 2)
            y1 = min(hRef, y0 + 12)
        }
        let bandH = y1 - y0
        guard bandH >= 4, bandH <= hCur else {
            return NCCResult(dyPixels: 0, dyNorm: 0, score: 0)
        }

        let count = w * bandH
        let refStart = y0 * w
        var refMean: Float = 0
        for i in 0..<count {
            refMean += ref.pixels[refStart + i]
        }
        refMean /= Float(count)

        var refCentered = [Float](repeating: 0, count: count)
        var refEnergy: Float = 0
        for i in 0..<count {
            let v = ref.pixels[refStart + i] - refMean
            refCentered[i] = v
            refEnergy += v * v
        }

        let refStd = sqrt(refEnergy / Float(count))
        if refStd < 0.012 {
            return NCCResult(dyPixels: 0, dyNorm: 0, score: 0)
        }

        let maxCurY0 = hCur - bandH
        func evalShift(_ curY0: Int) -> Float {
            let curStart = curY0 * w
            var curMean: Float = 0
            for i in 0..<count {
                curMean += cur.pixels[curStart + i]
            }
            curMean /= Float(count)

            var dot: Float = 0
            var curEnergy: Float = 0
            for i in 0..<count {
                let cv = cur.pixels[curStart + i] - curMean
                dot += refCentered[i] * cv
                curEnergy += cv * cv
            }
            let denom = sqrt(refEnergy * curEnergy)
            if denom < 1e-6 { return 0 }
            return dot / denom
        }

        func guidedScore(_ curY0: Int, rawScore: Float) -> Float {
            guard let pred = predictedDyNorm else { return rawScore }
            let candNorm = CGFloat(curY0 - y0) / CGFloat(hCur)
            let bonus = 0.03 * Float(max(0, 1.0 - abs(candNorm - pred) * 4.0))
            return rawScore + bonus
        }

        var bestCurY0 = max(0, min(maxCurY0, y0))
        var bestGuided: Float = -2.0
        var bestRaw: Float = 0.0

        var cy = 0
        while cy <= maxCurY0 {
            let raw = evalShift(cy)
            let g = guidedScore(cy, rawScore: raw)
            if g > bestGuided + 1e-4 {
                bestGuided = g
                bestRaw = raw
                bestCurY0 = cy
            }
            cy += 2
        }

        let refineStart = max(0, bestCurY0 - 3)
        let refineEnd = min(maxCurY0, bestCurY0 + 3)
        for ry in refineStart...refineEnd {
            let raw = evalShift(ry)
            let g = guidedScore(ry, rawScore: raw)
            if g > bestGuided {
                bestGuided = g
                bestRaw = raw
                bestCurY0 = ry
            }
        }

        let dyPx = bestCurY0 - y0
        let dyNorm = CGFloat(dyPx) / CGFloat(hCur)
        return NCCResult(dyPixels: dyPx, dyNorm: dyNorm, score: max(0, bestRaw))
    }
}
