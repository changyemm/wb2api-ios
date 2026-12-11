import AVFoundation
import AVKit
import CoreMedia
import CoreVideo
import UIKit

@MainActor
final class MediaKeepAlive: NSObject, AVAudioPlayerDelegate {
    private let onState: (String, String) -> Void
    private let onAudioInterrupted: () -> Void
    private let session = AVAudioSession.sharedInstance()
    private var player: AVAudioPlayer?
    private var video: LivePictureInPicture?
    private weak var host: UIView?
    private var audioEnabled = false
    private var pipEnabled = false
    private var sessionActive = false
    private var interrupted = false
    private var pipClosed = false
    private var userRequestedPiP = false

    init(onState: @escaping (String, String) -> Void, onAudioInterrupted: @escaping () -> Void) {
        self.onState = onState
        self.onAudioInterrupted = onAudioInterrupted
        super.init()
        let notifications = NotificationCenter.default
        notifications.addObserver(self, selector: #selector(sessionInterrupted(_:)),
                                  name: AVAudioSession.interruptionNotification, object: session)
        notifications.addObserver(self, selector: #selector(mediaReset(_:)),
                                  name: AVAudioSession.mediaServicesWereResetNotification, object: session)
        notifications.addObserver(self, selector: #selector(routeChanged(_:)),
                                  name: AVAudioSession.routeChangeNotification, object: session)
    }

    func attach(to view: UIView) {
        let replacingHost = host !== view
        host = view
        if replacingHost { video?.stop() }
        startPiPIfNeeded()
    }

    func setAudioEnabled(_ enabled: Bool) {
        audioEnabled = enabled
        if enabled {
            startAudioIfNeeded()
        } else {
            player?.stop()
            player = nil
            releaseUnusedSession()
            onState("audio", "已停止")
        }
    }

    func setPiPEnabled(_ enabled: Bool, userInitiated: Bool = false) {
        pipEnabled = enabled
        pipClosed = false
        userRequestedPiP = enabled && userInitiated
        if enabled {
            startPiPIfNeeded()
        } else {
            video?.stop()
            onState("pip", "已停止")
        }
    }

    func foreground() {
        // A suspension can lose the end-of-interruption event. Recheck on user return.
        interrupted = false
        startAudioIfNeeded()
        startPiPIfNeeded()
        video?.updatePlayback()
    }

    func background() { video?.updatePlayback() }

    func refreshAudio() {
        startAudioIfNeeded()
    }

    private func activateSession() throws {
        guard !sessionActive else { return }
        try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try session.setActive(true)
        sessionActive = true
    }

    private func releaseUnusedSession() {
        guard sessionActive, player == nil, video == nil else { return }
        // The system can deactivate the session during a route change.
        try? session.setActive(false, options: [.notifyOthersOnDeactivation])
        sessionActive = false
    }

    private func startAudioIfNeeded() {
        guard audioEnabled else { return }
        guard !interrupted else {
            onState("audio", "已停止（音频中断）")
            return
        }
        guard player?.isPlaying != true else { return }
        do {
            try activateSession()
            let loop = try AVAudioPlayer(data: Self.silence)
            loop.numberOfLoops = -1
            loop.delegate = self
            guard loop.prepareToPlay(), loop.play() else {
                audioFailed("播放器未能开始播放")
                return
            }
            player = loop
            onState("audio", "运行中")
        } catch {
            audioFailed(error.localizedDescription)
        }
    }

    private func audioFailed(_ reason: String) {
        player?.stop()
        player = nil
        releaseUnusedSession()
        onState("audio", "失败（\(reason)）")
        onAudioInterrupted()
    }

    // One second of zero-valued 16-bit mono PCM in a WAVE container.
    private static let silence: Data = {
        var data = Data()
        func append<T: FixedWidthInteger>(_ field: T) {
            withUnsafeBytes(of: field.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8)
        append(UInt32(16_036))
        data.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(8_000))
        append(UInt32(16_000))
        append(UInt16(2))
        append(UInt16(16))
        data.append(contentsOf: "data".utf8)
        append(UInt32(16_000))
        data.append(Data(count: 16_000))
        return data
    }()

    private func startPiPIfNeeded() {
        guard pipEnabled, !pipClosed, !interrupted, video == nil else { return }
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            onState("pip", "失败（设备不支持画中画）")
            return
        }
        guard let host, host.window?.windowScene?.activationState == .foregroundActive else {
            onState("pip", "等待前台面板")
            return
        }
        do {
            try activateSession()
        } catch {
            onState("pip", "失败（\(error.localizedDescription)）")
            return
        }
        let run = LivePictureInPicture(status: { [weak self] in self?.onState("pip", $0) },
                                       finished: { [weak self] result, requestedStop in
            guard let self else { return }
            self.video = nil
            self.releaseUnusedSession()
            self.pipClosed = !requestedStop
            if self.pipEnabled {
                if requestedStop {
                    if !self.interrupted { self.startPiPIfNeeded() }
                } else {
                    self.onState("pip", result)
                }
            }
        })
        video = run
        let startNow = userRequestedPiP
        userRequestedPiP = false
        run.begin(in: host, userInitiated: startNow)
    }

    // Audio session notifications can be posted off the main thread.
    @objc private nonisolated func sessionInterrupted(_ note: Notification) {
        let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
        DispatchQueue.main.async { [weak self] in
            guard let self, let raw, let kind = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            switch kind {
            case .began:
                self.interrupted = true
                self.sessionActive = false
                self.player?.stop()
                self.player = nil
                self.video?.stop()
                if self.pipEnabled { self.onState("pip", "已停止（音频中断）") }
                if self.audioEnabled {
                    self.onState("audio", "已停止（音频中断）")
                    self.onAudioInterrupted()
                }
            case .ended:
                let mayResume = AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
                self.interrupted = !mayResume
                if mayResume {
                    self.startAudioIfNeeded()
                    self.startPiPIfNeeded()
                }
            @unknown default:
                break
            }
        }
    }

    @objc private nonisolated func mediaReset(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.sessionActive = false
            self.interrupted = false
            self.player = nil
            self.video?.stop()
            self.startAudioIfNeeded()
            self.startPiPIfNeeded()
        }
    }

    @objc private nonisolated func routeChanged(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in self?.startAudioIfNeeded() }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        if player === self.player { audioFailed("无声循环已结束") }
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        if player === self.player { audioFailed(error?.localizedDescription ?? "音频解码错误") }
    }
}

private final class LiveVideoView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    var displayLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
}

@MainActor
private final class LivePictureInPicture: NSObject, AVPictureInPictureControllerDelegate,
                                         AVPictureInPictureSampleBufferPlaybackDelegate {
    private let status: (String) -> Void
    private let finished: (String, Bool) -> Void
    private let preview = LiveVideoView()
    private var controller: AVPictureInPictureController?
    private var frameTimer: Timer?
    // Only a foreground button press has a deadline. Inline playback may wait
    // indefinitely for the user to leave the app.
    private var startDeadline: CFTimeInterval?
    private var starting = false
    private var didStart = false
    private var stopping = false
    private var restoringInline = false
    private var paused = false
    private let clock: DateFormatter = {
        let clock = DateFormatter()
        clock.dateFormat = "HH:mm:ss"
        return clock
    }()

    init(status: @escaping (String) -> Void, finished: @escaping (String, Bool) -> Void) {
        self.status = status
        self.finished = finished
    }

    func begin(in host: UIView, userInitiated: Bool) {
        preview.isUserInteractionEnabled = false
        preview.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(preview)
        NSLayoutConstraint.activate([
            preview.widthAnchor.constraint(equalToConstant: 96),
            preview.heightAnchor.constraint(equalToConstant: 54),
            preview.trailingAnchor.constraint(equalTo: host.safeAreaLayoutGuide.trailingAnchor, constant: -8),
            preview.bottomAnchor.constraint(equalTo: host.safeAreaLayoutGuide.bottomAnchor, constant: -8)
        ])
        host.layoutIfNeeded()
        let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: preview.displayLayer,
                                                               playbackDelegate: self)
        let pip = AVPictureInPictureController(contentSource: source)
        pip.delegate = self
        pip.canStartPictureInPictureAutomaticallyFromInline = true
        pip.requiresLinearPlayback = true
        controller = pip
        if userInitiated { startDeadline = CACurrentMediaTime() + 15 }
        status(userInitiated ? "等待系统开启画中画" : "内嵌播放中，切到后台时可进入画中画")
        let timer = Timer(timeInterval: 1, target: self, selector: #selector(updateFrame(_:)), userInfo: nil, repeats: true)
        frameTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        tick()
    }

    @objc private func updateFrame(_ timer: Timer) { tick() }

    func updatePlayback() {
        guard controller != nil, !stopping else { return }
        if startDeadline != nil { startDeadline = CACurrentMediaTime() + 15 }
        tick()
    }

    private func tick() {
        guard let controller, !stopping else { return }
        let layer = preview.displayLayer
        if layer.requiresFlushToResumeDecoding { layer.flush() }
        if layer.status == .failed {
            end("失败（\(layer.error?.localizedDescription ?? "视频渲染失败")）")
            return
        }
        if !paused && layer.isReadyForMoreMediaData {
            guard let sample = makeFrame() else {
                end("失败（无法生成视频帧）")
                return
            }
            layer.enqueue(sample)
        }
        guard let startDeadline, !didStart, !controller.isPictureInPictureActive,
              UIApplication.shared.applicationState == .active else { return }
        if CACurrentMediaTime() >= startDeadline {
            end("失败（系统未启动画中画，请在前台重新打开开关）")
        } else if !starting && controller.isPictureInPicturePossible {
            starting = true
            controller.startPictureInPicture()
        }
    }

    func stop() {
        guard let controller, !stopping else { return }
        stopping = true
        controller.canStartPictureInPictureAutomaticallyFromInline = false
        frameTimer?.invalidate()
        if controller.isPictureInPictureActive || starting {
            controller.stopPictureInPicture()
            // Keep AVKit's source alive until its stop animation completes.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.end("已停止") }
        } else {
            end("已停止")
        }
    }

    private func end(_ result: String) {
        guard let controller else { return }
        self.controller = nil
        controller.delegate = nil
        if controller.isPictureInPictureActive || starting { controller.stopPictureInPicture() }
        frameTimer?.invalidate()
        frameTimer = nil
        preview.displayLayer.flushAndRemoveImage()
        preview.removeFromSuperview()
        finished(result, stopping)
    }

    // Without a custom timebase AVSampleBufferDisplayLayer uses the host clock.
    private func makeFrame() -> CMSampleBuffer? {
        let width = 256, height = 144
        let attributes: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [String: Any](),
                                           kCVPixelBufferCGBitmapContextCompatibilityKey: true]
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                                  attributes as CFDictionary, &buffer) == kCVReturnSuccess, let buffer,
              CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return nil }
        let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height,
                                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue |
                                            CGImageAlphaInfo.premultipliedFirst.rawValue)
        if let context {
            context.setFillColor(UIColor(white: 0.1, alpha: 1).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(context)
            ("WB2API" as NSString).draw(at: CGPoint(x: 16, y: 19), withAttributes: [
                .foregroundColor: UIColor.lightGray, .font: UIFont.boldSystemFont(ofSize: 24)
            ])
            (clock.string(from: Date()) as NSString).draw(at: CGPoint(x: 16, y: 63), withAttributes: [
                .foregroundColor: UIColor.white, .font: UIFont.monospacedDigitSystemFont(ofSize: 43, weight: .medium)
            ])
            UIGraphicsPopContext()
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        guard context != nil else { return nil }
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer,
                                                           formatDescriptionOut: &format) == noErr, let format else { return nil }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 1),
                                        presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: buffer,
                                                       formatDescription: format, sampleTiming: &timing,
                                                       sampleBufferOut: &sample) == noErr else { return nil }
        return sample
    }

    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        guard controller === self.controller else { return }
        starting = true
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        guard controller === self.controller else { return }
        starting = false
        didStart = true
        startDeadline = nil
        if stopping { controller.stopPictureInPicture() }
        else { status(paused ? "已停止（画中画已暂停）" : "运行中") }
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    failedToStartPictureInPictureWithError error: Error) {
        starting = false
        end(stopping ? "已停止" : "失败（\(error.localizedDescription)）")
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        restoringInline = controller === self.controller && !stopping && preview.window != nil
        completionHandler(restoringInline)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        guard controller === self.controller else { return }
        if restoringInline && !stopping {
            restoringInline = false
            didStart = false
            starting = false
            status(paused ? "内嵌播放已暂停" : "内嵌播放中，切到后台时可进入画中画")
            tick()
            return
        }
        end(stopping ? "已停止" : "已停止（画中画已关闭，可重新打开开关）")
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
        guard controller === self.controller, !stopping else { return }
        paused = !playing
        controller.invalidatePlaybackState()
        if controller.isPictureInPictureActive {
            status(playing ? "运行中" : "已停止（画中画已暂停）")
        }
    }

    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool { paused }

    func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .zero, duration: .positiveInfinity)
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

    func pictureInPictureController(_ controller: AVPictureInPictureController, skipByInterval interval: CMTime,
                                    completion completionHandler: @escaping @Sendable () -> Void) {
        completionHandler()
    }
}
