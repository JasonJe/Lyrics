import Foundation
import AppKit
import Combine

/// Apple Music 播放信息
struct AppleMusicTrack: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let artist: String
    let album: String
    let artwork: NSImage?
    let isPlaying: Bool
    let duration: TimeInterval
    let currentPosition: TimeInterval
}

/// Apple Music 管理器 - 通过 AppleScript 获取播放信息
class AppleMusicManager: ObservableObject {
    @Published var currentTrack: AppleMusicTrack?
    @Published var isAppleMusicRunning: Bool = false
    
    private var timer: Timer?
    
    init() {
        // 启动定时轮询
        startPolling()
    }
    
    deinit {
        timer?.invalidate()
    }
    
    // MARK: - 启动定时轮询
    private func startPolling() {
        // 立即获取一次
        fetchNowPlaying()
        // 每秒更新一次播放状态
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.fetchNowPlaying()
        }
    }
    
    // MARK: - 获取当前播放信息
    func fetchNowPlaying() {
        Task { @MainActor in
            await fetchNowPlayingAsync()
        }
    }
    
    private func fetchNowPlayingAsync() async {
        // 先检查 Music 是否在运行
        let isRunningScript = """
        tell application "System Events"
            return (name of processes) contains "Music"
        end tell
        """
        
        guard let isRunningResult = runAppleScript(isRunningScript),
              isRunningResult.booleanValue == true else {
            print("🔴 Music is not running")
            self.isAppleMusicRunning = false
            self.currentTrack = nil
            return
        }
        
        print("🟢 Music is running")
        self.isAppleMusicRunning = true
        
        // 获取播放状态
        let stateScript = """
        tell application "Music"
            return player state as string
        end tell
        """
        
        guard let stateResult = runAppleScript(stateScript),
              let stateString = stateResult.stringValue else {
            return
        }
        
        // 只有在播放或暂停时才获取信息
        guard stateString == "playing" || stateString == "paused" else {
            self.currentTrack = nil
            return
        }
        
        let isPlaying = (stateString == "playing")
        
        // 获取歌曲名称
        let nameScript = """
        tell application "Music"
            return name of current track
        end tell
        """
        let trackName = runAppleScript(nameScript)?.stringValue ?? "未知歌曲"
        
        // 获取艺术家
        let artistScript = """
        tell application "Music"
            return artist of current track
        end tell
        """
        let artistName = runAppleScript(artistScript)?.stringValue ?? "未知艺术家"
        
        // 获取专辑
        let albumScript = """
        tell application "Music"
            return album of current track
        end tell
        """
        let albumName = runAppleScript(albumScript)?.stringValue ?? "未知专辑"
        
        // 获取播放位置
        let positionScript = """
        tell application "Music"
            return player position
        end tell
        """
        let currentPosition = runAppleScript(positionScript)?.doubleValue ?? 0
        
        // 获取歌曲时长
        let durationScript = """
        tell application "Music"
            return duration of current track
        end tell
        """
        let duration = runAppleScript(durationScript)?.doubleValue ?? 0
        
        // 获取专辑封面
        let artworkScript = """
        tell application "Music"
            try
                return data of artwork 1 of current track
            on error
                return missing value
            end try
        end tell
        """
        var artwork: NSImage? = nil
        if let artworkResult = runAppleScript(artworkScript) {
            let artworkData = artworkResult.data
            if artworkData.count > 0 {
                artwork = NSImage(data: artworkData)
            }
        }
        
        let track = AppleMusicTrack(
            name: trackName,
            artist: artistName,
            album: albumName,
            artwork: artwork,
            isPlaying: isPlaying,
            duration: duration,
            currentPosition: currentPosition
        )
        
        print("🎵 Track: \(trackName) - \(artistName), Position: \(currentPosition)s, Playing: \(isPlaying)")
        self.currentTrack = track
    }
    
    // MARK: - 运行 AppleScript
    private func runAppleScript(_ source: String) -> NSAppleEventDescriptor? {
        guard let script = NSAppleScript(source: source) else { 
            print("🔴 Failed to create AppleScript")
            return nil 
        }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error = error {
            print("🔴 AppleScript error: \(error)")
            return nil
        }
        return result
    }
    
    // MARK: - 播放控制
    func playPause() {
        _ = runAppleScript("tell application \"Music\" to playpause")
    }
    
    func nextTrack() {
        _ = runAppleScript("tell application \"Music\" to next track")
    }
    
    func previousTrack() {
        _ = runAppleScript("tell application \"Music\" to previous track")
    }
}