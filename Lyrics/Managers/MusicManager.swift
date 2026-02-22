import SwiftUI
import Combine

// 歌词数据模型（用于 UI 显示）
struct LyricLine: Identifiable, Hashable {
    let id = UUID()
    let text: String
    let timestamp: TimeInterval
}

// 音乐状态管理 - 整合 Apple Music 和歌词服务
class MusicManager: ObservableObject {
    // Apple Music 数据
    @Published var currentSongTitle: String = "等待播放..."
    @Published var currentArtist: String = "Apple Music"
    @Published var currentAlbum: String = ""
    @Published var artwork: NSImage?
    @Published var isPlaying: Bool = false
    @Published var isAppleMusicRunning: Bool = false
    
    // 歌词相关
    @Published var lyrics: [LyricLine] = []
    @Published var currentLyricIndex: Int = 0
    @Published var lyricsSource: String = ""
    @Published var lyricsNotFound: Bool = false
    @Published var isLoadingLyrics: Bool = false
    
    // 服务
    let appleMusicManager = AppleMusicManager()
    let lyricsService = LyricsService()
    
    private var cancellables = Set<AnyCancellable>()
    private var lastTrackName: String = ""
    private var updateTimerCancellable: AnyCancellable?
    private var lastFontOption: String = UserDefaults.standard.string(forKey: "lyricsFontOption") ?? "简体"
    
    // 原始的歌词数据（未转换的同步格式）
    private var rawLyrics: [SyncedLyricLine] = []
    
    // 异步转换任务
    private var conversionTask: Task<Void, Never>?
    
    init() {
        setupBindings()
        startUpdateTimer()
    }
    
    // MARK: - 绑定 Apple Music 和歌词服务
    private func setupBindings() {
        // 监听 Apple Music 播放信息变化
        appleMusicManager.$currentTrack
            .receive(on: DispatchQueue.main)
            .sink { [weak self] track in
                self?.handleTrackChange(track)
            }
            .store(in: &cancellables)
        
        // 监听 Apple Music 运行状态
        appleMusicManager.$isAppleMusicRunning
            .receive(on: DispatchQueue.main)
            .assign(to: &$isAppleMusicRunning)
        
        // 监听歌词变化
        lyricsService.$syncedLyrics
            .receive(on: DispatchQueue.main)
            .sink { [weak self] syncedLines in
                guard let self = self else { return }
                self.rawLyrics = syncedLines
                self.convertLyrics()
            }
            .store(in: &cancellables)
        
        // 监听歌词来源
        lyricsService.$lyricsSource
            .receive(on: DispatchQueue.main)
            .map { source in
                switch source {
                case .appleMusic: return "Apple Music"
                case .vmyApi: return "维梦API"
                case .kugouApi: return "酷狗音乐"
                case .lrclib: return "LRCLIB"
                case .none: return ""
                }
            }
            .assign(to: &$lyricsSource)
        
        // 监听歌词错误
        lyricsService.$errorMessage
            .receive(on: DispatchQueue.main)
            .map { $0 != nil }
            .assign(to: &$lyricsNotFound)
            
        // 监听加载状态
        lyricsService.$isLoading
            .receive(on: DispatchQueue.main)
            .assign(to: &$isLoadingLyrics)
            
        // 监听系统设置 UserDefaults 的变化来做简繁重定向转换
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self = self else { return }
                let currentFont = UserDefaults.standard.string(forKey: "lyricsFontOption") ?? "简体"
                if self.lastFontOption != currentFont {
                    self.lastFontOption = currentFont
                    self.convertLyrics()
                }
            }
            .store(in: &cancellables)
    }
    
    // MARK: - 启动定时更新
    private func startUpdateTimer() {
        // 使用 Combine 定时器更新歌词位置
        updateTimerCancellable = Timer.publish(every: AppConstants.Music.lyricsUpdateInterval, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.updateCurrentLyricIndex()
            }
    }
    
    // MARK: - 处理歌曲变化
    private func handleTrackChange(_ track: AppleMusicTrack?) {
        guard let track = track else {
            // 没有播放
            currentSongTitle = "等待播放..."
            currentArtist = "Apple Music"
            currentAlbum = ""
            artwork = nil
            isPlaying = false
            lyrics = []
            lastTrackName = ""
            return
        }
        
        // 更新基本信息
        currentSongTitle = track.name
        currentArtist = track.artist
        currentAlbum = track.album
        artwork = track.artwork
        isPlaying = track.isPlaying
        
        // 如果歌曲变化，获取新歌词
        if track.name != lastTrackName {
            lastTrackName = track.name
            currentLyricIndex = 0
            
            // 获取歌词
            lyricsService.fetchLyrics(
                trackName: track.name,
                artistName: track.artist,
                albumName: track.album
            )
        }
    }
    
    // MARK: - 更新当前歌词索引
    private func updateCurrentLyricIndex() {
        guard let track = appleMusicManager.currentTrack,
              !lyrics.isEmpty,
              track.isPlaying || track.currentPosition > 0 else {
            return
        }
        
        let position = track.currentPosition
        
        // 找到当前应该显示的歌词
        var newIndex = 0
        for (index, line) in lyrics.enumerated() {
            if line.timestamp <= position {
                newIndex = index
            } else {
                break
            }
        }
        
        // 只有变化时才更新（避免不必要的重绘）
        if newIndex != currentLyricIndex {
            currentLyricIndex = newIndex
        }
    }
    
    // MARK: - 执行全量简繁转换
    private func convertLyrics() {
        conversionTask?.cancel()
        
        let linesToConvert = self.rawLyrics
        let targetFont = self.lastFontOption
        
        if linesToConvert.isEmpty {
            self.lyrics = []
            return
        }
        
        conversionTask = Task.detached { [weak self] in
            guard let self = self else { return }
            var convertedLines: [LyricLine] = []
            
            // 如果选项是“原始”,就不做转换，直接返回
            if targetFont == "原始" {
                convertedLines = linesToConvert.map { LyricLine(text: $0.text, timestamp: $0.timestamp) }
            } else {
                for line in linesToConvert {
                    if Task.isCancelled { return }
                    
                    let convertedText: String
                    if targetFont == "简体" {
                        convertedText = await ChineseTextConverterActor.shared.toSimplified(line.text)
                    } else if targetFont == "繁体" {
                        convertedText = await ChineseTextConverterActor.shared.toTraditional(line.text)
                    } else {
                        convertedText = line.text
                    }
                    
                    convertedLines.append(LyricLine(text: convertedText, timestamp: line.timestamp))
                }
            }
            
            if Task.isCancelled { return }
            
            // 在主线程更新数组
            let finalLines = convertedLines
            await MainActor.run {
                self.lyrics = finalLines
            }
        }
    }
    
    // MARK: - 播放控制
    func togglePlayPause() {
        appleMusicManager.playPause()
    }
    
    func nextTrack() {
        appleMusicManager.nextTrack()
    }
    
    func previousTrack() {
        appleMusicManager.previousTrack()
    }
    
    // MARK: - 获取当前歌词文本
    var currentLyricText: String {
        if lyrics.isEmpty {
            if isLoadingLyrics {
                return ""  // 加载中，交由 UI 层绘制动画
            }
            return lyricsNotFound ? "" : "" // 未找到歌词，交由 UI 弱化显示
        }
        
        guard currentLyricIndex < lyrics.count else {
            return ""
        }
        
        return lyrics[currentLyricIndex].text
    }
}