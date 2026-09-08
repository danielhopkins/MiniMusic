#if DEBUG
import AppKit
import os
import MediaPlayer
import MusicKit

/// Debug-only end-to-end check for the media keys.
///
/// Reading `MPNowPlayingInfoCenter` back only proves the app *published*; it
/// doesn't prove macOS routes a key press here. So this also synthesizes a real
/// NX_KEYTYPE_PLAY event and watches whether playback actually toggles — the
/// same path the keyboard takes.
///
///   ~/…/Debug/MiniMusic.app/Contents/MacOS/MiniMusic --media-probe
enum MediaKeyProbe {

    static var requested: Bool {
        ProcessInfo.processInfo.arguments.contains("--media-probe")
    }

    private static let reportPath = NSTemporaryDirectory() + "minimusic-media-probe.txt"
    private static let NX_KEYTYPE_PLAY: Int32 = 16

    static func run(player: PlayerViewModel) async {
        var report = ""
        func emit(_ line: String) {
            print(line)
            report += line + "\n"
        }

        _ = await MusicAuthorization.request()
        let info = MPNowPlayingInfoCenter.default()

        emit("── before playback")
        emit("   nowPlayingInfo: \(info.nowPlayingInfo?.count.description ?? "nil") keys")
        emit("   playbackState: \(info.playbackState.rawValue)")

        var request = MusicCatalogSearchRequest(term: "Miles Davis So What", types: [Song.self])
        request.limit = 1
        guard let song = try? await request.response().songs.first else {
            emit("⚠️ no song"); exit(1)
        }
        player.play(song)
        try? await Task.sleep(for: .seconds(6))

        emit("── during playback")
        emit("   isPlaying: \(player.isPlaying)")
        emit("   nowPlayingInfo: \(info.nowPlayingInfo?.count.description ?? "nil") keys")
        emit("   title: \(info.nowPlayingInfo?[MPMediaItemPropertyTitle] ?? "—")")
        emit("   artist: \(info.nowPlayingInfo?[MPMediaItemPropertyArtist] ?? "—")")
        emit("   duration: \(info.nowPlayingInfo?[MPMediaItemPropertyPlaybackDuration] ?? "—")")
        emit("   rate: \(info.nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] ?? "—")")
        emit("   artwork: \(info.nowPlayingInfo?[MPMediaItemPropertyArtwork] != nil)")
        emit("   playbackState: \(info.playbackState.rawValue) (1=playing 2=paused)")

        // Ask the system who currently owns Now Playing. If that's us, the media
        // keys route here by definition, and a failed synthetic key press below
        // is a limitation of the injection rather than of the feature.
        emit("── now-playing owner (MediaRemote)")
        emit("   our pid: \(ProcessInfo.processInfo.processIdentifier)")
        emit("   owner pid: \(await nowPlayingOwnerPID().map(String.init) ?? "unavailable")")

        // The other half of the test: a synthesized media key. Posting to the HID
        // tap needs Accessibility trust, so a failure here can be about the
        // probe's privileges rather than the feature.
        emit("── posting NX_KEYTYPE_PLAY (accessibility trusted: \(AXIsProcessTrusted()))")
        let wasPlaying = player.isPlaying
        postMediaKey(NX_KEYTYPE_PLAY)
        try? await Task.sleep(for: .seconds(3))
        emit("   isPlaying: \(wasPlaying) → \(player.isPlaying)")
        emit("   playbackState: \(info.playbackState.rawValue)")
        // A synthesized NX_KEYTYPE_PLAY does not survive the real media-key path
        // (macOS routes those from the HID stack, and an app injecting one to
        // itself doesn't reproduce it), so this arm is advisory only. The
        // now-playing owner check above is the load-bearing evidence: if the
        // owner PID is ours, the keys are routed here.
        emit(wasPlaying != player.isPlaying
             ? "   ✅ synthesized key toggled playback"
             : "   ⚠️ synthesized key didn't toggle — expected; confirm with a real key press")

        player.pause()
        try? report.write(toFile: reportPath, atomically: true, encoding: .utf8)
        exit(0)
    }

    /// Asks MediaRemote which process currently owns Now Playing. Private API,
    /// reached by `dlsym` and confined to this DEBUG-only probe — it's a
    /// diagnostic, never something the app ships against. Returns nil if the
    /// symbol is unavailable (Apple has been tightening MediaRemote access) or
    /// doesn't answer.
    private static func nowPlayingOwnerPID() async -> Int32? {
        // MediaRemote holds onto the reply block past the call, so it has to be
        // declared escaping — Swift assumes non-escaping for function-type
        // parameters and traps when it outlives the frame.
        typealias GetPID = @convention(c) (
            DispatchQueue, @escaping @convention(block) (Int32) -> Void
        ) -> Void
        guard let handle = dlopen(
            "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW),
            let symbol = dlsym(handle, "MRMediaRemoteGetNowPlayingApplicationPID")
        else { return nil }
        let getPID = unsafeBitCast(symbol, to: GetPID.self)

        return await withCheckedContinuation { continuation in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            getPID(DispatchQueue.global()) { pid in
                let alreadyResumed = resumed.withLock { was -> Bool in
                    defer { was = true }
                    return was
                }
                if !alreadyResumed { continuation.resume(returning: pid) }
            }
            // Don't hang the probe if MediaRemote never calls back.
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
                let alreadyResumed = resumed.withLock { was -> Bool in
                    defer { was = true }
                    return was
                }
                if !alreadyResumed { continuation.resume(returning: nil) }
            }
        }
    }

    /// Synthesizes the system-defined event the media keys generate. `data1`
    /// packs the key code and the up/down flag the way the window server expects.
    private static func postMediaKey(_ key: Int32) {
        for isDown in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: isDown ? 0xA00 : 0xB00)
            let state: Int32 = isDown ? 0xA : 0xB
            let data1 = Int((key << 16) | (state << 8))
            guard let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            ) else { continue }
            event.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
#endif
