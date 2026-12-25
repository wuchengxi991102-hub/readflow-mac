import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit
import Vision

struct GrayBuffer {
    let width: Int
    let height: Int
    let pixels: [Float] // 0..1 luminance, row-major top-to-bottom
}

struct ScanResult {
    let lines: [OCRLinePayload]
    let grayBuffer: GrayBuffer
}

enum VisionScanner {
    static func hasScreenRecordingPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    static func requestScreenRecordingPermission() {
        _ = CGRequestScreenCaptureAccess()
    }

    static func probeCapturePermission() async -> Bool {
        do {
            _ = try await SCScreenshotManager.captureImage(in: CGRect(x: 0, y: 0, width: 16, height: 16))
            return true
        } catch {
            return false
        }
    }

    /// Official ScreenCaptureKit registration path (called ONLY when user clicks "去开启").
    static func registerAndCheckScreenCapture() async -> Bool {
        do {
            _ = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            _ = try await SCScreenshotManager.captureImage(in: CGRect(x: 0, y: 0, width: 16, height: 16))
            return true
        } catch {
            _ = CGRequestScreenCaptureAccess()
            return false
        }
    }

    static func isPermissionError(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain.contains("SCStreamErrorDomain") || ns.code == -3801 {
            return true
        }
        return !CGPreflightScreenCaptureAccess()
    }

    static func captureImage(in appKitZone: CGRect) async throws -> CGImage {
        let cgRect = ScreenCoords.appKitToCG(appKitZone)
        guard cgRect.width >= 8, cgRect.height >= 8 else {
            throw NSError(domain: "ReadFlow", code: -1, userInfo: [NSLocalizedDescriptionKey: "阅读区太小"])
        }
        return try await SCScreenshotManager.captureImage(in: cgRect)
    }

    static func downsampleToGray(_ image: CGImage, targetWidth: Int = 160) -> GrayBuffer {
        let srcW = max(1, image.width)
        let srcH = max(1, image.height)
        let dstW = max(16, min(targetWidth, srcW))
        let dstH = max(16, Int(round(Double(srcH) * Double(dstW) / Double(srcW))))

        var rgba = [UInt8](repeating: 255, count: dstW * dstH * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        if let ctx = CGContext(
            data: &rgba,
            width: dstW,
            height: dstH,
            bitsPerComponent: 8,
            bytesPerRow: dstW * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) {
            ctx.interpolationQuality = .low
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: dstW, height: dstH))
        }

        // CoreGraphics bitmap buffer memory layout row 0 is top row of image.
        var gray = [Float](repeating: 1.0, count: dstW * dstH)
        for i in 0..<(dstW * dstH) {
            let base = i * 4
            let r = Float(rgba[base])
            let g = Float(rgba[base + 1])
            let b = Float(rgba[base + 2])
            gray[i] = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0
        }
        return GrayBuffer(width: dstW, height: dstH, pixels: gray)
    }

    static func captureGray(in appKitZone: CGRect, targetWidth: Int = 160) async throws -> GrayBuffer {
        let img = try await captureImage(in: appKitZone)
        return downsampleToGray(img, targetWidth: targetWidth)
    }

    static func scan(zone appKitZone: CGRect, excludeAppKitRects: [CGRect] = []) async throws -> ScanResult {
        let img = try await captureImage(in: appKitZone)
        let gray = downsampleToGray(img, targetWidth: 160)

        let excludedNorm: [CGRect] = excludeAppKitRects.compactMap { exRect in
            let inter = appKitZone.intersection(exRect)
            guard !inter.isNull, inter.width > 1, inter.height > 1 else { return nil }
            let nx0 = (inter.minX - appKitZone.minX) / appKitZone.width
            let ny0 = (appKitZone.maxY - inter.maxY) / appKitZone.height
            let nx1 = (inter.maxX - appKitZone.minX) / appKitZone.width
            let ny1 = (appKitZone.maxY - inter.minY) / appKitZone.height
            return CGRect(x: nx0, y: ny0, width: nx1 - nx0, height: ny1 - ny0)
        }

        let lines: [OCRLinePayload] = try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let req = VNRecognizeTextRequest()
                    req.recognitionLevel = .accurate
                    req.recognitionLanguages = ["zh-Hans", "en-US"]
                    req.usesLanguageCorrection = true

                    let handler = VNImageRequestHandler(cgImage: img, options: [:])
                    try handler.perform([req])

                    var results: [OCRLinePayload] = []
                    for obs in req.results ?? [] {
                        guard let cand = obs.topCandidates(1).first else { continue }
                        let str = cand.string
                        if str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            continue
                        }

                        // Skip rotated vertical text (e.g., 90° Y-axis labels on scientific charts).
                        let horizDX = abs(obs.topRight.x - obs.topLeft.x)
                        let horizDY = abs(obs.topRight.y - obs.topLeft.y)
                        if horizDY > horizDX * 0.65 {
                            continue
                        }

                        let vb = obs.boundingBox
                        let nx0 = Double(vb.minX)
                        let ny0 = Double(1.0 - vb.maxY)
                        let nx1 = Double(vb.maxX)
                        let ny1 = Double(1.0 - vb.minY)
                        let lineW = max(0.0, nx1 - nx0)
                        let lineH = max(0.0, ny1 - ny0)

                        // Reject abnormally tall multi-block OCR artifacts.
                        if lineH > 0.16 {
                            continue
                        }

                        let center = CGPoint(x: (nx0 + nx1) * 0.5, y: (ny0 + ny1) * 0.5)
                        if excludedNorm.contains(where: { $0.contains(center) }) {
                            continue
                        }

                        var charBoxes: [[Double]] = []
                        charBoxes.reserveCapacity(str.count)
                        var idx = str.startIndex
                        while idx < str.endIndex {
                            let nextIdx = str.index(after: idx)
                            let ch = str[idx]
                            if ch.isWhitespace {
                                // Whitespace sentinel so spaces never inflate highlight boxes.
                                charBoxes.append([0.0, 0.0, 0.0, 0.0])
                            } else if let box = try? cand.boundingBox(for: idx..<nextIdx)?.boundingBox {
                                let bx0 = Double(box.minX)
                                let by0 = max(ny0, Double(1.0 - box.maxY))
                                let bx1 = Double(box.maxX)
                                let by1 = min(ny1, Double(1.0 - box.minY))
                                let cw = bx1 - bx0
                                // Reject Vision fallback where a single char gets the full line box.
                                if cw <= 0 || (str.count >= 4 && cw > max(0.22, lineW * 0.72)) {
                                    charBoxes.removeAll()
                                    break
                                }
                                charBoxes.append([bx0, by0, bx1, max(by0, by1)])
                            } else {
                                charBoxes.removeAll()
                                break
                            }
                            idx = nextIdx
                        }

                        results.append(
                            OCRLinePayload(
                                text: str,
                                bbox: [nx0, ny0, nx1, ny1],
                                char_boxes: charBoxes
                            )
                        )
                    }
                    cont.resume(returning: results)
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }

        return ScanResult(lines: lines, grayBuffer: gray)
    }
}
