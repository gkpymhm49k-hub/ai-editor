import Foundation

public struct Candidate: Codable, Sendable, Hashable {
    public let url: URL
    public let start: Double
    public let duration: Double
    public let score: Double
    public let fingerprint: UInt64
    public let labels: [String]

    public init(url: URL, start: Double, duration: Double, score: Double, fingerprint: UInt64, labels: [String]) {
        self.url = url
        self.start = start
        self.duration = duration
        self.score = score
        self.fingerprint = fingerprint
        self.labels = labels
    }
}

public struct Cut: Codable, Sendable, Hashable {
    public let url: URL
    public let start: Double
    public let duration: Double
    public let score: Double
}

public enum Aspect: String, Codable, CaseIterable, Identifiable, Sendable {
    case horizontal = "16:9"
    case vertical = "9:16"
    case square = "1:1"
    case cinema = "2,39:1"
    public var id: Self { self }
}

public struct ExportOptions: Sendable {
    public let aspect: Aspect
    public let resolution: Int
    public let fps: Int

    public init(aspect: Aspect, resolution: Int, fps: Int) {
        self.aspect = aspect
        self.resolution = resolution
        self.fps = fps
    }
}

public enum EditingStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case cinematic = "Cinematográfico"
    case travel = "Viagem"
    case nature = "Natureza"
    case adventure = "Aventura"
    case documentary = "Documentário"
    case dynamic = "Dinâmico"
    case relaxing = "Relaxante"
    case reels = "Instagram Reels"
    case shorts = "YouTube Shorts"
    case youtube = "YouTube tradicional"
    case custom = "Personalizado"
    public var id: Self { self }

    var shotSeconds: Double {
        switch self {
        case .reels, .shorts: 2
        case .dynamic, .adventure: 2.75
        case .travel: 3.5
        case .cinematic, .youtube, .custom: 4.5
        case .nature, .documentary: 5.5
        case .relaxing: 7
        }
    }
}

public enum Planner {
    public static func makeCuts(
        from candidates: [Candidate], seconds: Double, style: EditingStyle,
        rejected: Set<Candidate> = [], customShotSeconds: Double = 4.5
    ) -> [Cut] {
        guard seconds.isFinite, seconds >= 1.0 / 24 else { return [] }
        let ranked = candidates.filter {
            !rejected.contains($0) && $0.start.isFinite && $0.start >= 0 &&
            $0.duration.isFinite && $0.duration >= 1.0 / 24 && $0.score.isFinite
        }.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.url.path != $1.url.path { return $0.url.path < $1.url.path }
            return $0.start < $1.start
        }
        let preferredLength = style == .custom && customShotSeconds.isFinite
            ? min(30, max(1, customShotSeconds)) : style.shotSeconds
        var chosen: [(candidate: Candidate, length: Double)] = []
        var remaining = seconds
        for allowSimilar in [false, true] {
            for candidate in ranked {
                guard remaining >= 1.0 / 24 else { break }
                let overlaps = chosen.contains { selection in
                    let previous = selection.candidate
                    return previous.url == candidate.url &&
                        previous.start < candidate.start + candidate.duration &&
                        candidate.start < previous.start + previous.duration
                }
                guard !overlaps else { continue }
                if !allowSimilar && chosen.contains(where: {
                    ($0.candidate.fingerprint ^ candidate.fingerprint).nonzeroBitCount <= 5
                }) { continue }
                let length = min(remaining, candidate.duration, preferredLength)
                chosen.append((candidate, length))
                remaining -= length
            }
        }
        for index in chosen.indices where remaining > 0 {
            let available = chosen[index].candidate.duration - chosen[index].length
            let extensionLength = min(available, remaining)
            chosen[index].length += extensionLength
            remaining -= extensionLength
        }
        return chosen.map { candidate, length in
            let start = candidate.start + (candidate.duration - length) / 2
            return Cut(url: candidate.url, start: start, duration: length, score: candidate.score)
        }.sorted {
            $0.url.path == $1.url.path ? $0.start < $1.start : $0.url.path < $1.url.path
        }
    }
}
