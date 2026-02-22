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
    
    // 上次同步的真实播放位置及同步时刻
    private let _position: TimeInterval
    private let syncedAt: Date
    
    init(name: String, artist: String, album: String, artwork: NSImage?,
         isPlaying: Bool, duration: TimeInterval, currentPosition: TimeInterval) {
        self.name = name
        self.artist = artist
        self.album = album
        self.artwork = artwork
        self.isPlaying = isPlaying
        self.duration = duration
        self._position = currentPosition
        self.syncedAt = Date()
    }
    
    /// 本地推算的当前播放位置（播放中则推算，暂停则返回快照值）
    var currentPosition: TimeInterval {
        guard isPlaying else { return _position }
        let elapsed = Date().timeIntervalSince(syncedAt)
        return min(_position + elapsed, duration)
    }
    
    // Hashable：忽略 id 和时间字段，仅比对核心内容
    static func == (lhs: AppleMusicTrack, rhs: AppleMusicTrack) -> Bool {
        lhs.name == rhs.name && lhs.artist == rhs.artist && lhs.isPlaying == rhs.isPlaying
    }
    func hash(into hasher: inout Hasher) {
        hasher.combine(name)
        hasher.combine(artist)
        hasher.combine(isPlaying)
    }
}

/// Apple Music 管理器 - 通过 AppleScript 获取播放信息
class AppleMusicManager: ObservableObject {
    @Published var currentTrack: AppleMusicTrack?
    @Published var isAppleMusicRunning: Bool = false
    
    private var timerCancellable: AnyCancellable?
    private var isFetching: Bool = false  // 防止重复获取
    private var notificationObserver: NSObjectProtocol?
    private var workspaceObserver: NSObjectProtocol?
    
    // 心跳轮询间隔（秒）：仅用于防止进度漂移，无需高频
    private let heartbeatInterval: TimeInterval = 8.0
    
    init() {
        // 1. 监听 Apple Music 分布式通知（切歌、播放/暂停时立即触发）
        startListeningToDistributedNotifications()
        
        // 2. 监听 Apple Music 应用退出（即时清空状态，不等心跳）
        startListeningToAppTermination()
        
        // 3. 启动低频心跳轮询（对齐真实位置，防止推算漂移）
        startHeartbeat()
        
        // 4. 立即获取一次初始状态
        fetchNowPlaying()
    }
    
    deinit {
        timerCancellable?.cancel()
        if let observer = notificationObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
        if let observer = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }
    
    // MARK: - 监听 Apple Music 应用退出
    private func startListeningToAppTermination() {
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == "com.apple.Music" else { return }
            // Apple Music 已退出，立即清空状态
            self?.isAppleMusicRunning = false
            self?.currentTrack = nil
        }
    }
    
    // MARK: - 监听系统分布式通知（切歌/播放/暂停事件）
    private func startListeningToDistributedNotifications() {
        notificationObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.Music.playerInfo"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // 收到通知立即同步一次真实状态（比轮询响应更快）
            self?.fetchNowPlaying()
        }
    }
    
    // MARK: - 低频心跳（防止本地推算漂移）
    private func startHeartbeat() {
        timerCancellable = Timer.publish(every: heartbeatInterval, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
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
                
                -- 获取封面（尝试多种方式）
                set artworkData to ""
                try
                    -- 方式1: 直接获取第一个封面
                    set artworkData to data of artwork 1 of current track
                on error
                    try
                        -- 方式2: 获取原始格式的封面数据
                        set artworkData to raw data of artwork 1 of current track
                    on error
                        try
                            -- 方式3: 获取所有封面，选择第一个
                            set allArtworks to artworks of current track
                            if (count of allArtworks) > 0 then
                                set artworkData to data of item 1 of allArtworks
                            end if
                        on error
                            -- 无法获取封面，返回空
                            set artworkData to ""
                        end try
                    end try
                end try
                
                return {trackName, trackArtist, trackAlbum, trackDuration, playerPos, playerState, artworkData}
            on error errMsg
                return {"ERROR", errMsg}
            end try
        end tell
        """
        
        let result = runAppleScriptWithTimeout(script, timeout: AppConstants.Music.appleScriptTimeout)
        
        // 检查结果是否为列表类型 (typeList = 'list' = 0x6C697374)
        guard let resultList = result, resultList.descriptorType == DescType(bitPattern: 0x6C697374) else {
            // 检查 Music 是否在运行
            let isRunning = checkMusicRunning()
            self.isAppleMusicRunning = isRunning
            // 不立即清空 currentTrack，保持上一个有效状态
            // 只有在 Music 不运行时才清空
            if !isRunning {
                self.currentTrack = nil
            }
            return
        }
        
        // 检查是否是错误响应
        if resultList.atIndex(1)?.stringValue == "ERROR" {
            // 切换歌曲时的瞬时错误，不清空当前曲目，保持上一个有效状态
            self.isAppleMusicRunning = true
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
        
        guard let result = runAppleScriptWithTimeout(script, timeout: AppConstants.Music.appleScriptShortTimeout),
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
            _ = self.runAppleScriptWithTimeout("tell application \"Music\" to playpause", timeout: AppConstants.Music.appleScriptShortTimeout)
        }
    }
    
    func nextTrack() {
        Task.detached {
            _ = self.runAppleScriptWithTimeout("tell application \"Music\" to next track", timeout: AppConstants.Music.appleScriptShortTimeout)
        }
    }
    
    func previousTrack() {
        Task.detached {
            _ = self.runAppleScriptWithTimeout("tell application \"Music\" to previous track", timeout: AppConstants.Music.appleScriptShortTimeout)
        }
    }
}
