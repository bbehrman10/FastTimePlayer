import AVFoundation
import CoreImage
import Foundation

/// One immutable instruction per edit. Preview and export use exactly the
/// same zoom path, click indicator and camera geometry.
final class StudioInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let screen: CMPersistentTrackID
    let camera: CMPersistentTrackID?
    let transform: CGAffineTransform
    let edits: EditRecipe
    let curve: ZoomCurve
    var requiredSourceTrackIDs: [NSValue]? {
        [screen, camera].compactMap { $0 }.map { NSNumber(value: $0) }
    }

    init(
        duration: CMTime, screen: CMPersistentTrackID, camera: CMPersistentTrackID?,
        transform: CGAffineTransform, edits: EditRecipe
    ) {
        self.timeRange = CMTimeRange(start: .zero, duration: duration)
        self.screen = screen
        self.camera = camera
        self.transform = transform
        self.edits = edits
        self.curve = ZoomCurve(edits)
    }
}

final class StudioCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    private let context = CIContext(options: [.cacheIntermediates: false, .workingColorSpace: NSNull()])
    private let outputSpace = CGColorSpace(name: CGColorSpace.itur_709)!
    private let jobs = DispatchQueue(label: "local.fasttime.compositor", qos: .userInitiated)
    private let lock = NSLock()
    private var generation = 0

    var sourcePixelBufferAttributes: [String: any Sendable]? {
        [
            kCVPixelBufferPixelFormatTypeKey as String:
                [
                    kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                    kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_32BGRA,
                ],
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
    }
    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
    }
    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func cancelAllPendingVideoCompositionRequests() {
        lock.withLock { generation &+= 1 }
    }

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        let current = lock.withLock { generation }
        jobs.async { [self] in
            guard current == lock.withLock({ generation }) else {
                request.finishCancelledRequest()
                return
            }
            autoreleasepool {
                guard let info = request.videoCompositionInstruction as? StudioInstruction,
                    let source = request.sourceFrame(byTrackID: info.screen),
                    let result = request.renderContext.newPixelBuffer()
                else {
                    request.finish(with: FastTimeError("Unable to render a movie frame."))
                    return
                }
                let bounds = CGRect(
                    x: 0, y: 0, width: CVPixelBufferGetWidth(result), height: CVPixelBufferGetHeight(result))
                let time = request.compositionTime.seconds
                let framing = info.curve.framing(at: time)
                let oriented = Self.orient(CIImage(cvPixelBuffer: source), transform: info.transform)
                let scale = framing.scale
                let transform = CGAffineTransform(
                    a: bounds.width * scale / oriented.extent.width, b: 0, c: 0,
                    d: bounds.height * scale / oriented.extent.height,
                    tx: -framing.x * bounds.width * scale,
                    ty: (1 - scale + framing.y * scale) * bounds.height)
                var screen = oriented.clampedToExtent().transformed(by: transform).cropped(to: bounds)
                if let ring = info.curve.ring(at: time) {
                    let point = framing.screenPoint(ring.point)
                    let center = CGPoint(x: point.x * bounds.width, y: (1 - point.y) * bounds.height)
                    screen = Self.clickRipple(at: center, progress: ring.progress, bounds: bounds).composited(
                        over: screen)
                }
                if let cameraID = info.camera, let camera = request.sourceFrame(byTrackID: cameraID) {
                    screen = Self.bubble(
                        CIImage(cvPixelBuffer: camera), over: screen, edits: info.edits, bounds: bounds)
                }
                context.render(screen, to: result, bounds: bounds, colorSpace: outputSpace)
                request.finish(withComposedVideoFrame: result)
            }
        }
    }

    /// AV tracks describe transforms in a top-left coordinate system. Core
    /// Image is y-up. Normalize the oriented extent to the origin as well.
    private static func orient(_ source: CIImage, transform t: CGAffineTransform) -> CIImage {
        if t.isIdentity { return source }
        let flipped = CGAffineTransform(a: t.a, b: -t.b, c: -t.c, d: t.d, tx: 0, ty: 0)
        let image = source.transformed(by: flipped)
        return image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
    }

    private static func radial(_ center: CGPoint, _ inner: Double, _ outer: Double, from: CIColor, to: CIColor)
        -> CIImage
    {
        CIFilter(
            name: "CIRadialGradient",
            parameters: [
                "inputCenter": CIVector(cgPoint: center), "inputRadius0": inner, "inputRadius1": outer,
                "inputColor0": from, "inputColor1": to,
            ])!.outputImage!
    }

    private static func clickRipple(at center: CGPoint, progress: Double, bounds: CGRect) -> CIImage {
        let unit = min(bounds.width, bounds.height)
        let radius = unit * (0.014 + 0.043 * (1 - pow(1 - progress, 2)))
        let thickness = max(1.5, unit * 0.0036)
        let ring = CIColor(red: 1, green: 0.72, blue: 0.18, alpha: 0.98 * (1 - progress))
        let rim = radial(center, radius - 1, radius, from: ring, to: .clear)
        let inside = radial(center, radius - thickness - 1, radius - thickness, from: .black, to: .white)
        let rect = CGRect(
            x: center.x - radius - 1, y: center.y - radius - 1, width: 2 * radius + 2, height: 2 * radius + 2)
        return rim.applyingFilter(
            "CIBlendWithMask",
            parameters: [
                kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: inside,
            ]
        ).cropped(to: rect)
    }

    private static func bubble(_ image: CIImage, over screen: CIImage, edits: EditRecipe, bounds: CGRect) -> CIImage
    {
        let size = min(bounds.width, bounds.height)
        let bubble = edits.bubble(in: bounds)
        let radius = bubble.width / 2
        let center = CGPoint(x: bubble.midX, y: bounds.maxY - bubble.midY)
        let scale = 2 * radius / min(image.extent.width, image.extent.height)
        let scaleX = edits.mirrorCamera ? -scale : scale
        let crop = image.transformed(
            by: CGAffineTransform(
                a: scaleX, b: 0, c: 0, d: scale,
                tx: center.x - image.extent.midX * scaleX, ty: center.y - image.extent.midY * scale))
        let edge = max(2, size * 0.0035)
        let shadowCenter = CGPoint(x: center.x, y: center.y - edge * 1.8)
        let shadow = radial(
            shadowCenter, radius - edge, radius + edge * 6,
            from: CIColor(red: 0, green: 0, blue: 0, alpha: 0.45), to: .clear
        ).cropped(to: bounds)
        let rim = radial(center, radius + edge - 1, radius + edge, from: .white, to: .clear).cropped(to: bounds)
        let mask = radial(center, radius - 1, radius, from: .white, to: .black)
        let backing = rim.composited(over: shadow.composited(over: screen))
        return crop.applyingFilter(
            "CIBlendWithMask",
            parameters: [
                kCIInputBackgroundImageKey: backing, kCIInputMaskImageKey: mask,
            ]
        ).cropped(to: bounds)
    }
}
