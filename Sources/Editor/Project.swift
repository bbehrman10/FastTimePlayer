import AVFoundation
import Foundation

struct MovieProject {
    let files: TakeFiles
    let asset: AVURLAsset
    let editAsset: AVMutableComposition
    let audioTracks: [Lane: AVCompositionTrack]
    let duration: CMTime
    let videoID: CMPersistentTrackID?
    let webcamID: CMPersistentTrackID?
    let orientation: CGAffineTransform
    let size: CGSize
    let initial: EditRecipe
    let allowsEditSaving: Bool
    let warning: String?

    static func open(_ url: URL) async throws -> MovieProject {
        let files = TakeFiles(movie: url)
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard try await asset.load(.isPlayable) else {
            throw FastTimeError(
                "This file isn’t playable by macOS. Try an MP4, MOV, M4A, or another compatible format.")
        }
        let duration = try await asset.load(.duration)
        guard duration.seconds.isFinite, duration.seconds > 0 else { throw FastTimeError("This file is empty.") }
        let editAsset = AVMutableComposition()
        var audioTracks = [Lane: AVCompositionTrack]()
        var videoID: CMPersistentTrackID?
        var webcamID: CMPersistentTrackID?
        var orientation = CGAffineTransform.identity
        var size = CGSize(width: 16, height: 9)
        var edits: EditRecipe?
        var warnings = [String]()
        var editsReadable = true
        var allowsEditSaving = files.movie.lastPathComponent.hasPrefix("FastTime ")
        do {
            edits = try EditRecipe.load(from: files)
            if edits != nil { allowsEditSaving = true }
        } catch {
            // A damaged sidecar must never stop playback or be overwritten by
            // our recovery defaults. Only include the camera after an opt-in.
            allowsEditSaving = false
            editsReadable = false
            warnings.append(
                "Couldn’t read the saved edits. The full original is open. Use Export copy to keep any new edits.")
        }
        if let video = try await asset.loadTracks(withMediaType: .video).first {
            let (natural, transform, rate) = try await video.load(
                .naturalSize, .preferredTransform, .nominalFrameRate)
            orientation = transform
            let rect = CGRect(origin: .zero, size: natural).applying(transform)
            size = CGSize(width: max(2, ceil(rect.width / 2) * 2), height: max(2, ceil(rect.height / 2) * 2))
            if edits == nil {
                edits = EditRecipe()
                edits?.fps = rate > 31 ? 60 : (rate >= 23 && rate < 25 ? 24 : 30)
            }
            let range = CMTimeRange(start: .zero, duration: duration)
            guard
                let screen = editAsset.addMutableTrack(
                    withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
            else {
                throw FastTimeError("Couldn’t load the screen track.")
            }
            try screen.insertTimeRange(range, of: video, at: .zero)
            videoID = screen.trackID
            if edits?.audio != nil {
                do {
                    for lane in Lane.allCases {
                        let separate = AVURLAsset(url: files.audio(lane))
                        let length = try await separate.load(.duration)
                        guard abs(length.seconds - duration.seconds) < 0.1,
                            let input = try await separate.loadTracks(withMediaType: .audio).first,
                            let output = editAsset.addMutableTrack(
                                withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                        else { throw FastTimeError("Missing or incomplete audio file.") }
                        audioTracks[lane] = output
                        try output.insertTimeRange(
                            CMTimeRange(start: .zero, duration: min(length, duration)), of: input, at: .zero)
                    }
                } catch {
                    for track in audioTracks.values { editAsset.removeTrack(track) }
                    audioTracks.removeAll()
                    edits?.audio = nil
                    allowsEditSaving = false
                    warnings.append(
                        "Separate audio is unavailable. Playback and export will use the original mix. Saved edits will stay unchanged."
                    )
                }
            }
            if audioTracks.isEmpty {
                for audio in try await asset.loadTracks(withMediaType: .audio) {
                    let out = editAsset.addMutableTrack(
                        withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                    try out?.insertTimeRange(range, of: audio, at: .zero)
                }
            }
            if FileManager.default.fileExists(atPath: files.camera.path) {
                do {
                    let cam = AVURLAsset(url: files.camera)
                    guard let source = try await cam.loadTracks(withMediaType: .video).first,
                        let target = editAsset.addMutableTrack(
                            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
                    else {
                        throw FastTimeError("No webcam track found.")
                    }
                    let length = try await cam.load(.duration)
                    try target.insertTimeRange(
                        CMTimeRange(start: .zero, duration: min(length, duration)), of: source, at: .zero)
                    webcamID = target.trackID
                } catch {
                    warnings.append(
                        "The webcam track couldn’t be read. The original screen recording is available.")
                }
            }
        } else if try await asset.loadTracks(withMediaType: .audio).isEmpty {
            throw FastTimeError("This file contains no playable audio or video.")
        }
        var recipe = edits ?? EditRecipe()
        recipe.validate(duration: duration.seconds)
        if webcamID == nil || !editsReadable { recipe.cameraEnabled = false }
        return MovieProject(
            files: files, asset: asset, editAsset: editAsset, audioTracks: audioTracks, duration: duration,
            videoID: videoID,
            webcamID: webcamID, orientation: orientation, size: size, initial: recipe,
            allowsEditSaving: allowsEditSaving,
            warning: warnings.isEmpty ? nil : warnings.joined(separator: "\n"))
    }

    func composition(for edits: EditRecipe) -> AVVideoComposition? {
        // A remix uses editAsset, which may contain the camera even when hidden.
        // Always select the screen explicitly rather than exporting both videos.
        guard let videoID,
            (edits.zoomEnabled && !edits.points.isEmpty)
                || (webcamID != nil && (edits.cameraEnabled || !audioTracks.isEmpty))
        else { return nil }
        let instruction = StudioInstruction(
            duration: duration, screen: videoID,
            camera: edits.cameraEnabled ? webcamID : nil, transform: orientation, edits: edits)
        let comp = AVMutableVideoComposition()
        comp.instructions = [instruction]
        comp.frameDuration = CMTime(value: 1, timescale: CMTimeScale(edits.fps))
        comp.renderSize = size
        comp.customVideoCompositorClass = StudioCompositor.self
        return comp
    }

    func audioMix(for edits: EditRecipe) -> AVAudioMix? {
        guard !audioTracks.isEmpty, let levels = edits.audio else { return nil }
        let mix = AVMutableAudioMix()
        mix.inputParameters = audioTracks.map { lane, track in
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.setVolume(Float(lane == .system ? levels.system : levels.mic), at: .zero)
            return parameters
        }
        return mix
    }

    func playerItem(for edits: EditRecipe) -> AVPlayerItem {
        let render = composition(for: edits)
        let item = AVPlayerItem(asset: render == nil && audioTracks.isEmpty ? asset : editAsset)
        item.videoComposition = render
        item.audioMix = audioMix(for: edits)
        item.audioTimePitchAlgorithm = .spectral
        return item
    }

    func exporter(for edits: EditRecipe) throws -> AVAssetExportSession {
        let render = composition(for: edits)
        let source: AVAsset = render == nil && audioTracks.isEmpty ? asset : editAsset
        let preset = videoID == nil ? AVAssetExportPresetAppleM4A : AVAssetExportPresetHighestQuality
        guard let session = AVAssetExportSession(asset: source, presetName: preset) else {
            throw FastTimeError("The original format can’t be exported on this Mac.")
        }
        session.videoComposition = render
        session.audioMix = audioMix(for: edits)
        session.timeRange = CMTimeRange(
            start: videoTime(edits.trimStart), end: edits.trimEnd.map(videoTime) ?? duration)
        session.shouldOptimizeForNetworkUse = true
        return session
    }
}
