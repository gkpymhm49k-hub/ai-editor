import AVFoundation
import CoreGraphics
import Foundation
import Vision

enum Analyzer {
    private static let extensions: Set<String> = ["mp4", "mov"]
    private static let windowDuration = 5.0
    private static let gridSize = 96

    static func catalog(_ folder: URL) throws -> [URL] {
        var coordinationError: NSError?
        var scanResult: Result<[URL], Error>?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: folder, options: .withoutChanges,
                               error: &coordinationError) { directory in
            scanResult = Result { try scan(directory) }
        }
        if let coordinationError { throw coordinationError }
        guard let scanResult else { throw AnalysisError.folderUnavailable }
        return try scanResult.get()
    }

    private static func scan(_ directory: URL) throws -> [URL] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        var enumerationError: Error?
        guard let files = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, error in
                enumerationError = error
                return false
            }
        ) else { throw AnalysisError.folderUnavailable }

        var videos: [URL] = []
        for case let url as URL in files {
            try Task.checkCancellation()
            let values = try url.resourceValues(forKeys: keys)
            if values.isSymbolicLink == true {
                files.skipDescendants()
                continue
            }
            if values.isRegularFile == true && extensions.contains(url.pathExtension.lowercased()) {
                videos.append(url)
            }
        }
        if let enumerationError { throw enumerationError }
        return videos.sorted {
            let order = $0.path.localizedStandardCompare($1.path)
            return order == .orderedSame ? $0.path < $1.path : order == .orderedAscending
        }
    }

    static func analyze(_ url: URL) async throws -> [Candidate] {
        try Task.checkCancellation()
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw AnalysisError.noVideo
        }
        let assetDuration = try await asset.load(.duration).seconds
        let trackRange = try await track.load(.timeRange)
        let firstSecond = max(0, trackRange.start.seconds)
        let endSecond = min(assetDuration, CMTimeRangeGetEnd(trackRange).seconds)
        guard firstSecond.isFinite, endSecond.isFinite, endSecond > firstSecond else {
            throw AnalysisError.invalidDuration
        }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 384, height: 384)
        let tolerance = CMTime(seconds: 0.10, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        var candidates: [Candidate] = []
        var start = firstSecond
        while start < endSecond {
            try Task.checkCancellation()
            let duration = min(windowDuration, endSecond - start)
            if let candidate = try await inspect(
                url, start: start, duration: duration, generator: generator
            ) {
                candidates.append(candidate)
            }
            start += duration
        }
        guard !candidates.isEmpty else { throw AnalysisError.noDecodableFrames }
        return candidates
    }

    private static func inspect(_ url: URL, start: Double, duration: Double,
                                generator: AVAssetImageGenerator) async throws -> Candidate? {
        var frames: [PixelMetrics] = []
        var representativeImage: CGImage?
        var representativeHash: UInt64 = 0

        let offsets: [Double] = duration < 0.4 ? [0.50] : [0.20, 0.50, 0.80]
        for offset in offsets {
            try Task.checkCancellation()
            let time = CMTime(seconds: start + duration * offset, preferredTimescale: 60_000)
            do {
                let (image, _) = try await generator.image(at: time)
                try Task.checkCancellation()
                guard let metrics = measure(image) else { continue }
                frames.append(metrics)
                if offset == 0.50 || representativeImage == nil {
                    representativeImage = image
                    representativeHash = metrics.fingerprint
                }
            } catch {
                try Task.checkCancellation()
                // An isolated decode failure can leave usable samples in the same source range.
                continue
            }
        }

        guard let representativeImage else { return nil }
        let vision = describe(representativeImage)
        try Task.checkCancellation()
        let mean = frames.map(\.score).reduce(0, +) / Double(frames.count)
        let weakest = frames.map(\.score).min() ?? mean
        let visualQuality = 0.8 * mean + 0.2 * weakest
        let finalScore = vision.aesthetics.map { 0.75 * visualQuality + 0.25 * $0 } ?? visualQuality
        return Candidate(url: url, start: start, duration: duration,
                         score: finalScore * 100, fingerprint: representativeHash,
                         labels: vision.labels)
    }

    private struct PixelMetrics {
        let score: Double
        let fingerprint: UInt64
    }

    private static func measure(_ image: CGImage) -> PixelMetrics? {
        let side = gridSize
        var pixels = [UInt8](repeating: 0, count: side * side)
        guard pixels.withUnsafeMutableBytes({ buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }) else { return nil }

        var sum = 0.0
        var squaredSum = 0.0
        var clipped = 0
        for pixel in pixels {
            let value = Double(pixel) / 255
            sum += value
            squaredSum += value * value
            if pixel <= 8 || pixel >= 247 { clipped += 1 }
        }

        let count = Double(pixels.count)
        let mean = sum / count
        let deviation = sqrt(max(0, squaredSum / count - mean * mean))
        let extremeExposure = clamp((0.28 - min(mean, 1 - mean)) / 0.28)
        let exposure = clamp(1 - extremeExposure - 0.70 * Double(clipped) / count)

        var edgeEnergy = 0.0
        for y in 1..<(side - 1) {
            for x in 1..<(side - 1) {
                let index = y * side + x
                let center = Int(pixels[index]) * 4
                let horizontal = Int(pixels[index - 1]) + Int(pixels[index + 1])
                let vertical = Int(pixels[index - side]) + Int(pixels[index + side])
                let edge = Double(center - horizontal - vertical) / 255
                edgeEnergy += edge * edge
            }
        }
        let interiorCount = Double((side - 2) * (side - 2))
        let detail = clamp(sqrt(edgeEnergy / interiorCount) / 0.17)
        let contrast = clamp(deviation / 0.22)
        let score = 0.42 * detail + 0.38 * exposure + 0.20 * contrast
        return PixelMetrics(score: score, fingerprint: differenceHash(pixels))
    }

    private static func differenceHash(_ pixels: [UInt8]) -> UInt64 {
        let cellWidth = gridSize / 9
        let cellHeight = gridSize / 8
        var hash: UInt64 = 0
        for y in 0..<8 {
            var previous = 0
            for x in 0..<9 {
                var sum = 0
                for row in (y * cellHeight)..<((y + 1) * cellHeight) {
                    for column in (x * cellWidth)..<((x + 1) * cellWidth) {
                        sum += Int(pixels[row * gridSize + column])
                    }
                }
                if x > 0 {
                    hash <<= 1
                    if previous > sum { hash |= 1 }
                }
                previous = sum
            }
        }
        return hash
    }

    private static func describe(_ image: CGImage) -> (labels: [String], aesthetics: Double?) {
        autoreleasepool {
            let classifier = VNClassifyImageRequest()
            let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
            try? handler.perform([classifier])
            let confidentResults = (classifier.results ?? [])
                .filter { $0.confidence >= 0.25 }
                .sorted { $0.confidence > $1.confidence }
            let labels = confidentResults.prefix(4).map(\.identifier)

            var aestheticsScore: Double?
            if #available(iOS 18.0, macOS 15.0, *) {
                let aesthetics = VNCalculateImageAestheticsScoresRequest()
                try? handler.perform([aesthetics])
                if let score = aesthetics.results?.first?.overallScore, score.isFinite {
                    aestheticsScore = clamp((Double(score) + 1) / 2)
                }
            }
            return (labels, aestheticsScore)
        }
    }

    private static func clamp(_ value: Double) -> Double {
        min(1, max(0, value))
    }
}

private enum AnalysisError: LocalizedError {
    case folderUnavailable, noVideo, invalidDuration, noDecodableFrames

    var errorDescription: String? {
        switch self {
        case .folderUnavailable: "Não foi possível acessar a pasta selecionada."
        case .noVideo: "O arquivo não contém uma faixa de vídeo."
        case .invalidDuration: "A faixa de vídeo tem uma duração inválida."
        case .noDecodableFrames: "Não foi possível decodificar quadros deste vídeo."
        }
    }
}
