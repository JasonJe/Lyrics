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
    private var isFetching: Bool = false  // 防止重复获取
    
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
        // 防止重复获取
        guard !isFetching else { return }
        isFetching = true
        
        Task { @MainActor [weak self] in
            await self?.fetchNowPlayingAsync()
            self?.isFetching = false
        }
    }
    
    private func fetchNowPlayingAsync() async {
        // 使用单个 AppleScript 获取所有信息，减少 IPC 开销
        let script = """
        tell application "Music"
            try
                set isRunning to true
                set trackName to name of current track
                set trackArtist to artist of current track
                set trackAlbum to album of current track
                set trackDuration to duration of current track
                set playerPos to player position
                set playerState to player state as string
                
                -- 获取封面
                try
                    set artworkData to data of artwork 1 of current track
                on error
                    set artworkData to ""
                end try
                
                return {trackName, trackArtist, trackAlbum, trackDuration, playerPos, playerState, artworkData}
            on error errMsg
                return {"ERROR", errMsg}
            end try
        end tell
        """
        
        let result = runAppleScriptWithTimeout(script, timeout: 3.0)
        
        // 检查结果是否为列表类型 (typeList = 'list' = 0x6C697374)
        guard let resultList = result, resultList.descriptorType == DescType(bitPattern: 0x6C697374) else {
            // 检查 Music 是否在运行
            let isRunning = checkMusicRunning()
            self.isAppleMusicRunning = isRunning
            if !isRunning {
                self.currentTrack = nil
            }
            return
        }
        
        // 检查是否是错误响应
        if resultList.atIndex(1)?.stringValue == "ERROR" {
            let errorMsg = resultList.atIndex(2)?.stringValue ?? "Unknown error"
            print("🔴 AppleScript error: \(errorMsg)")
            self.isAppleMusicRunning = false
            self.currentTrack = nil
            return
        }
        
        self.isAppleMusicRunning = true
        
        // 解析结果
        let trackName = resultList.atIndex(1)?.stringValue ?? "未知歌曲"
        let artistName = resultList.atIndex(2)?.stringValue ?? "未知艺术家"
        let albumName = resultList.atIndex(3)?.stringValue ?? "未知专辑"
        let duration = resultList.atIndex(4)?.doubleValue ?? 0
        let position = resultList.atIndex(5)?.doubleValue ?? 0
        let stateString = resultList.atIndex(6)?.stringValue ?? "stopped"
        
        // 解析封面
        var artwork: NSImage? = nil
        if let artworkData = resultList.atIndex(7)?.data, artworkData.count > 0 {
            artwork = NSImage(data: artworkData)
        }
        
        let isPlaying = (stateString == "playing")
        
        // 只有在播放或暂停时才更新
        guard stateString == "playing" || stateString == "paused" else {
            self.currentTrack = nil
            return
        }
        
        let track = AppleMusicTrack(
            name: trackName,
            artist: artistName,
            album: albumName,
            artwork: artwork,
            isPlaying: isPlaying,
            duration: duration,
            currentPosition: position
        )
        
        print("🎵 Track: \(trackName) - \(artistName), Position: \(position)s, Playing: \(isPlaying)")
        self.currentTrack = track
    }
    
    // MARK: - 检查 Music 是否运行
    private func checkMusicRunning() -> Bool {
        let script = """
        tell application "System Events"
            return (name of processes) contains "Music"
        end tell
        """
        
        guard let result = runAppleScriptWithTimeout(script, timeout: 2.0),
              result.booleanValue == true else {
            return false
        }
        return true
    }
    
    // MARK: - 运行 AppleScript（带超时）
    private func runAppleScriptWithTimeout(_ source: String, timeout: TimeInterval = 5.0) -> NSAppleEventDescriptor? {
        guard let script = NSAppleScript(source: source) else { 
            print("🔴 Failed to create AppleScript")
            return nil 
        }
        
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        
        if let error = error {
            let errorNumber = error["AppleScriptErrorNumber"] as? Int ?? 0
            // 忽略用户取消错误（-128）
            if errorNumber != -128 {
                print("🔴 AppleScript error: \(error)")
            }
            return nil
        }
        
        return result
    }
    
    // MARK: - 运行 AppleScript（简化版）
    private func runAppleScript(_ source: String) -> NSAppleEventDescriptor? {
        return runAppleScriptWithTimeout(source, timeout: 5.0)
    }
    
    // MARK: - 播放控制
    func playPause() {
        Task.detached {
            _ = self.runAppleScriptWithTimeout("tell application \"Music\" to playpause", timeout: 2.0)
        }
    }
    
    func nextTrack() {
        Task.detached {
            _ = self.runAppleScriptWithTimeout("tell application \"Music\" to next track", timeout: 2.0)
        }
    }
    
    func previousTrack() {
        Task.detached {
            _ = self.runAppleScriptWithTimeout("tell application \"Music\" to previous track", timeout: 2.0)
        }
    }
}
