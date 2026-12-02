import AppKit
import AVFoundation
import Observation

/// Plays the sound at prayer time: a short Mac sound, or a whole recording such as an adhan,
/// which can be stopped from the notch.
@MainActor
@Observable
final class AlertPlayer {
    private(set) var isPlaying = false

    @ObservationIgnored private var audio: AVAudioPlayer?
    @ObservationIgnored private var sound: NSSound?
    @ObservationIgnored private var watcher: Timer?

    /// Where imported recordings are kept, so moving or deleting the original doesn't silence them.
    static let soundsFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(Brand.name, isDirectory: true)
        .appendingPathComponent("Sounds", isDirectory: true)

    func play(_ choice: AlertSound) {
        stop()
        switch choice {
        case .system(let name):
            sound = NSSound(named: NSSound.Name(name))
            sound?.play()
        case .file(let path):
            guard let player = try? AVAudioPlayer(contentsOf: URL(fileURLWithPath: path)) else {
                // The file is gone: a Mac sound is better than silence at prayer time.
                sound = NSSound(named: "Glass")
                sound?.play()
                return
            }
            audio = player
            player.play()
        }
        isPlaying = true
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.audio?.isPlaying != true, self.sound?.isPlaying != true { self.stop() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        watcher = timer
    }

    func stop() {
        audio?.stop()
        sound?.stop()
        audio = nil
        sound = nil
        watcher?.invalidate()
        watcher = nil
        isPlaying = false
    }

    /// Copies a chosen recording into the app's own folder and returns the copy.
    static func importSound(from url: URL) throws -> AlertSound {
        try FileManager.default.createDirectory(at: soundsFolder, withIntermediateDirectories: true)
        let destination = soundsFolder.appendingPathComponent(url.lastPathComponent)
        if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
        try FileManager.default.copyItem(at: url, to: destination)
        _ = try AVAudioPlayer(contentsOf: destination) // refuses files that won't play
        return .file(destination.path)
    }
}
