import AVFoundation
import ScreenCaptureKit

struct CaptureStatus {
    let elapsed: Double
    let audio: AudioLevel
}

/// Dispatch all media callbacks on one queue to give every stream the same
/// pause boundaries. Never block that queue with AppKit or camera start/stop.
final class RecordingSession: NSObject, SCStreamOutput, SCStreamDelegate,
    AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable
{
    let plan: CapturePlan
    let inputs: Inputs
    let options: CaptureOptions
    let files: TakeFiles
    private let media = DispatchQueue(label: "local.fasttime.capture", qos: .userInteractive)
    private let cameraQueue = DispatchQueue(label: "local.fasttime.camera", qos: .userInitiated)
    private let writer: TakeWriter
    private let preview: AVSampleBufferVideoRenderer?
    private let onStop: (Error) -> Void

    private var stream: SCStream?
    private var cameraSession: AVCaptureSession?
    private var cameraClock: CMClock?
    private var screenClock = PacketClock()
    private var micClock = PacketClock()
    private var audioClock = PacketClock()
    private var running = false
    private var terminalError: Error?

    init(
        plan: CapturePlan, inputs: Inputs, options: CaptureOptions, files: TakeFiles,
        preview: AVSampleBufferVideoRenderer? = nil,
        onStop: @escaping (Error) -> Void
    ) throws {
        self.plan = plan
        self.inputs = inputs
        self.options = options
        self.files = files
        self.preview = preview
        self.onStop = onStop
        writer = try TakeWriter(files: files, size: plan.size, options: options, inputs: inputs)
    }

    func start() async throws {
        do {
            let stream = SCStream(filter: plan.filter, configuration: plan.config, delegate: self)
            self.stream = stream
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: media)
            if inputs.system { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: media) }
            if inputs.mic { try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: media) }
            if inputs.camera { try await startCamera() }
            media.sync { running = true }
            try await stream.startCapture()
            let deadline = hostTime() + 6
            while !media.sync(execute: { writer.clock.start != nil }) {
                if let error = media.sync(execute: { terminalError }) { throw error }
                guard hostTime() < deadline else {
                    throw FastTimeError("No video arrived. Make sure the source is visible.")
                }
                try await Task.sleep(nanoseconds: 25_000_000)
            }
            if let error = media.sync(execute: { terminalError }) { throw error }
        } catch {
            media.sync { running = false }
            await disconnect()
            writer.cancel()
            throw error
        }
    }

    func tick(_ receive: @escaping (CaptureStatus) -> Void) {
        let now = hostTime()
        media.async { [self] in
            guard running else { return }
            do {
                let level = try writer.tick(host: now)
                let duration = writer.clock.elapsed(at: now)
                receive(CaptureStatus(elapsed: duration, audio: level))
            } catch { failed(error) }
        }
    }

    func setPaused(_ value: Bool) {
        let now = hostTime()
        media.async { [self] in
            guard running else { return }
            if value { writer.pause(host: now) } else { writer.resume(host: now) }
        }
    }

    func mute(_ lane: Lane, _ value: Bool) {
        media.async { [self] in if running { writer.setMuted(value, for: lane) } }
    }

    func setVolume(_ percent: Int, for lane: Lane) {
        media.async { [self] in if running { writer.setVolume(percent, for: lane) } }
    }

    func click(_ point: CGPoint) {
        let now = hostTime()
        media.async { [self] in if running { writer.click(point, host: now) } }
    }

    func stop() async throws -> CaptureResult {
        let now = media.sync { () -> Double in
            running = false
            return hostTime()
        }
        await disconnect()
        return try await writer.finish(host: now)
    }

    private func failed(_ error: Error) {
        guard terminalError == nil, running else { return }
        terminalError = error
        running = false
        onStop(error)
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        media.async { [weak self] in self?.failed(error) }
    }

    func stream(
        _ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard running, buffer.isValid, buffer.dataReadiness == .ready else { return }
        let now = hostTime()
        let pts = buffer.presentationTimeStamp.seconds
        do {
            switch type {
            case .screen:
                if let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
                    as? [[SCStreamFrameInfo: Any]],
                    let status = attachments.first?[.status] as? Int,
                    status != SCFrameStatus.complete.rawValue && status != SCFrameStatus.started.rawValue
                {
                    return
                }
                guard let frame = buffer.imageBuffer else { return }
                try writer.image(frame, host: screenClock.host(pts, arrived: now))
            case .audio:
                try writer.audio(buffer, lane: .system, host: audioClock.host(pts, arrived: now))
            case .microphone:
                try writer.audio(buffer, lane: .mic, host: micClock.host(pts, arrived: now))
            @unknown default: break
            }
        } catch { failed(error) }
    }

    private func startCamera() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            cameraQueue.async { [self] in
                do {
                    let selected = options.cameraDevice
                    let device =
                        selected.isEmpty
                        ? AVCaptureDevice.default(for: .video) : AVCaptureDevice(uniqueID: selected)
                    guard let device, device.hasMediaType(.video) else {
                        throw FastTimeError("Choose an available webcam in Settings.")
                    }
                    let session = AVCaptureSession()
                    let input = try AVCaptureDeviceInput(device: device)
                    guard session.canAddInput(input) else { throw FastTimeError("This camera can’t be opened.") }
                    session.addInput(input)
                    if session.canSetSessionPreset(.hd1280x720) {
                        session.sessionPreset = .hd1280x720
                    } else if session.canSetSessionPreset(.medium) {
                        session.sessionPreset = .medium
                    }
                    let data = AVCaptureVideoDataOutput()
                    data.alwaysDiscardsLateVideoFrames = true
                    let format = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                    if data.availableVideoPixelFormatTypes.contains(format) {
                        data.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: format]
                    }
                    data.setSampleBufferDelegate(self, queue: media)
                    guard session.canAddOutput(data) else { throw FastTimeError("Can’t read camera frames.") }
                    session.addOutput(data)
                    if let link = data.connection(with: .video), link.isVideoMirroringSupported {
                        link.automaticallyAdjustsVideoMirroring = false
                        link.isVideoMirrored = false
                    }
                    session.startRunning()
                    guard session.isRunning else {
                        throw FastTimeError("The webcam didn’t start. Check its connection.")
                    }
                    cameraSession = session
                    media.sync { cameraClock = session.synchronizationClock }
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    func captureOutput(
        _ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection
    ) {
        guard running, let frame = buffer.imageBuffer else { return }
        if !writer.clock.paused, let preview, preview.isReadyForMoreMediaData {
            preview.enqueue(buffer)
        }
        var stamp = buffer.presentationTimeStamp
        if let cameraClock { stamp = CMSyncConvertTime(stamp, from: cameraClock, to: captureClock) }
        let now = hostTime()
        writer.camera(frame, host: abs(now - stamp.seconds) < 3 ? stamp.seconds : now)
    }

    private func disconnect() async {
        if let stream { try? await stream.stopCapture() }
        stream = nil
        if inputs.camera {
            await withCheckedContinuation { continuation in
                cameraQueue.async { [self] in
                    cameraSession?.stopRunning()
                    cameraSession = nil
                    continuation.resume()
                }
            }
            preview?.flush()
        }
    }
}
