import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation

enum Renderer {
    static func render(_ cuts: [Cut], options: ExportOptions) async throws -> URL {
        guard !cuts.isEmpty else { throw RenderError.emptyTimeline }
        guard [1080, 2160].contains(options.resolution), (1...120).contains(options.fps) else {
            throw RenderError.invalidOptions
        }

        let canvas = renderSize(options)
        let composition = AVMutableComposition()
        guard let video = composition.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid
        ), let audio = composition.addMutableTrack(
            withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw RenderError.cannotCreateTrack
        }

        var sources: [URL: Source] = [:]
        var instructions: [AVMutableVideoCompositionInstruction] = []
        var position = CMTime.zero
        var audioEnd = CMTime.zero

        for cut in cuts {
            try Task.checkCancellation()
            let source: Source
            if let cached = sources[cut.url] {
                source = cached
            } else {
                source = try await loadSource(cut.url)
                sources[cut.url] = source
            }
            guard cut.start.isFinite, cut.start >= 0, cut.duration.isFinite, cut.duration > 0 else {
                throw RenderError.invalidCut(cut.url.lastPathComponent)
            }
            let requested = CMTimeRange(
                start: CMTime(seconds: cut.start, preferredTimescale: 60_000),
                duration: CMTime(seconds: cut.duration, preferredTimescale: 60_000)
            )
            let selected = requested.intersection(source.videoRange)
            guard selected.isValid, !selected.isEmpty else {
                throw RenderError.invalidCut(cut.url.lastPathComponent)
            }

            try video.insertTimeRange(selected, of: source.video, at: position)
            if let sourceAudio = source.audio, let audioRange = source.audioRange {
                let audible = selected.intersection(audioRange)
                if audible.isValid, !audible.isEmpty {
                    let audioStart = position + (audible.start - selected.start)
                    if audioStart > audioEnd {
                        audio.insertEmptyTimeRange(CMTimeRange(start: audioEnd, end: audioStart))
                    }
                    try audio.insertTimeRange(audible, of: sourceAudio, at: audioStart)
                    audioEnd = audioStart + audible.duration
                }
            }

            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: video)
            layer.setTransform(try fillTransform(source, canvas: canvas), at: position)
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: position, duration: selected.duration)
            instruction.layerInstructions = [layer]
            instructions.append(instruction)
            position = position + selected.duration
        }

        if audioEnd == .zero {
            composition.removeTrack(audio)
        }

        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = canvas
        videoComposition.frameDuration = CMTime(value: 1, timescale: Int32(options.fps))
        videoComposition.instructions = instructions

        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality),
              session.supportedFileTypes.contains(.mp4) else {
            throw RenderError.cannotExport
        }
        session.videoComposition = videoComposition
        session.shouldOptimizeForNetworkUse = true
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("AI-Editor-\(UUID().uuidString).mp4")
        do {
            try await session.export(to: output, as: .mp4)
            try Task.checkCancellation()
            return output
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw error
        }
    }

    private struct Source {
        let asset: AVURLAsset
        let video: AVAssetTrack
        let videoRange: CMTimeRange
        let naturalSize: CGSize
        let transform: CGAffineTransform
        let audio: AVAssetTrack?
        let audioRange: CMTimeRange?
    }

    private static func loadSource(_ url: URL) async throws -> Source {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let video = try await asset.loadTracks(withMediaType: .video).first else {
            throw RenderError.invalidCut(url.lastPathComponent)
        }
        let audio = try await asset.loadTracks(withMediaType: .audio).first
        let audioRange = try await audio?.load(.timeRange)
        let (range, size, transform) = try await video.load(.timeRange, .naturalSize, .preferredTransform)
        return Source(
            asset: asset, video: video, videoRange: range, naturalSize: size, transform: transform,
            audio: audio, audioRange: audioRange
        )
    }

    private static func renderSize(_ options: ExportOptions) -> CGSize {
        let shortSide = CGFloat(options.resolution)
        let longSide = shortSide * 16 / 9
        switch options.aspect {
        case .horizontal: return CGSize(width: longSide, height: shortSide)
        case .vertical: return CGSize(width: shortSide, height: longSide)
        case .square: return CGSize(width: shortSide, height: shortSide)
        case .cinema:
            let evenHeight = (longSide / 2.39 / 2).rounded() * 2
            return CGSize(width: longSide, height: evenHeight)
        }
    }

    private static func fillTransform(_ source: Source, canvas: CGSize) throws -> CGAffineTransform {
        let bounds = CGRect(origin: .zero, size: source.naturalSize).applying(source.transform)
        guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0 else {
            throw RenderError.invalidFrame
        }
        let scale = max(canvas.width / bounds.width, canvas.height / bounds.height)
        let offset = CGPoint(
            x: (canvas.width - bounds.width * scale) / 2,
            y: (canvas.height - bounds.height * scale) / 2
        )
        return source.transform
            .concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: offset.x, y: offset.y))
    }

    private enum RenderError: LocalizedError {
        case emptyTimeline
        case invalidOptions
        case cannotCreateTrack
        case invalidCut(String)
        case invalidFrame
        case cannotExport

        var errorDescription: String? {
            switch self {
            case .emptyTimeline: return "A edição ainda não tem cenas."
            case .invalidOptions: return "A resolução ou a taxa de quadros não é compatível."
            case .cannotCreateTrack: return "Não foi possível criar as faixas da edição."
            case .invalidCut(let name): return "Não foi possível usar o trecho de \(name)."
            case .invalidFrame: return "Uma das gravações tem dimensões de vídeo inválidas."
            case .cannotExport: return "Este dispositivo não conseguiu iniciar a exportação em MP4."
            }
        }
    }
}
