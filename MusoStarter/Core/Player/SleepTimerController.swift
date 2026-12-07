import Foundation
import Combine

enum SleepTimerMode: Equatable {
    case off
    case countdown(targetDate: Date)
    case endOfTrack
    case endOfQueue
}

@MainActor
final class SleepTimerController: ObservableObject {
    static let fadeOutWindowSeconds: Double = 10.0

    @Published private(set) var mode: SleepTimerMode = .off
    @Published var fadeOutEnabled: Bool = true
    @Published private(set) var remainingSeconds: TimeInterval?

    var onVolumeScaleChange: ((Float) -> Void)?
    var onTimerFired: (() -> Void)?

    nonisolated(unsafe) private var timer: Timer?

    var isActive: Bool { mode != .off }

    var statusLabel: String? {
        switch mode {
        case .off:
            return nil
        case .countdown:
            guard let remaining = remainingSeconds else { return nil }
            let total = Int(max(0, remaining.rounded(.up)))
            let hours = total / 3600
            let minutes = (total % 3600) / 60
            let seconds = total % 60
            if hours > 0 {
                return String(format: "%d:%02d:%02d", hours, minutes, seconds)
            }
            return String(format: "%d:%02d", minutes, seconds)
        case .endOfTrack:
            return "End of song"
        case .endOfQueue:
            return "End of queue"
        }
    }

    deinit {
        timer?.invalidate()
    }

    func start(minutes: Int, now: Date = Date()) {
        guard minutes > 0 else { cancel(); return }
        start(until: now.addingTimeInterval(TimeInterval(minutes * 60)), now: now)
    }

    func start(until targetDate: Date, now: Date = Date()) {
        var resolved = targetDate
        if resolved <= now {
            // If a chosen clock time is earlier today, schedule it for tomorrow.
            resolved = resolved.addingTimeInterval(24 * 3600)
        }
        mode = .countdown(targetDate: resolved)
        remainingSeconds = resolved.timeIntervalSince(now)
        onVolumeScaleChange?(1.0)
        startTicker()
    }

    func startEndOfTrack() {
        stopTicker()
        mode = .endOfTrack
        remainingSeconds = nil
        onVolumeScaleChange?(1.0)
    }

    func startEndOfQueue() {
        stopTicker()
        mode = .endOfQueue
        remainingSeconds = nil
        onVolumeScaleChange?(1.0)
    }

    func addMinutes(_ extra: Int, now: Date = Date()) {
        guard extra > 0 else { return }
        switch mode {
        case .countdown(let targetDate):
            let updated = max(targetDate, now).addingTimeInterval(TimeInterval(extra * 60))
            mode = .countdown(targetDate: updated)
            remainingSeconds = updated.timeIntervalSince(now)
            onVolumeScaleChange?(Self.fadeVolumeScale(remainingSeconds: remainingSeconds ?? 0, fadeOutEnabled: fadeOutEnabled))
            startTicker()
        case .off, .endOfTrack, .endOfQueue:
            start(minutes: extra, now: now)
        }
    }

    func cancel() {
        stopTicker()
        mode = .off
        remainingSeconds = nil
        onVolumeScaleChange?(1.0)
    }

    func tick(now: Date = Date()) {
        guard case .countdown(let targetDate) = mode else { return }
        let remaining = targetDate.timeIntervalSince(now)
        if remaining <= 0 {
            stopTicker()
            mode = .off
            remainingSeconds = nil
            onTimerFired?()
            onVolumeScaleChange?(1.0)
            return
        }
        remainingSeconds = remaining
        let scale = Self.fadeVolumeScale(remainingSeconds: remaining, fadeOutEnabled: fadeOutEnabled)
        onVolumeScaleChange?(scale)
    }

    func shouldStopOnTrackEnd(hasMoreTracksInQueue: Bool) -> Bool {
        switch mode {
        case .endOfTrack:
            cancel()
            return true
        case .endOfQueue:
            if !hasMoreTracksInQueue {
                cancel()
                return true
            }
            return false
        case .off, .countdown:
            return false
        }
    }

    static func fadeVolumeScale(remainingSeconds: TimeInterval, fadeOutEnabled: Bool) -> Float {
        guard fadeOutEnabled, remainingSeconds.isFinite, remainingSeconds < fadeOutWindowSeconds else {
            return 1.0
        }
        let ratio = max(0.0, min(1.0, remainingSeconds / fadeOutWindowSeconds))
        return Float(max(0.05, ratio))
    }

    private func startTicker() {
        stopTicker()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
    }

    private func stopTicker() {
        timer?.invalidate()
        timer = nil
    }
}
