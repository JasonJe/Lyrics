import Foundation
import Combine
import SwiftUI

/// 同步歌词行
struct SyncedLyricLine: Identifiable, Hashable, Codable, Sendable {
    let id = UUID()
    let text: String      // 歌词文本
    let timestamp: TimeInterval  // 开始时间（秒）
    
    // 忽略 id 的编码，每次生成新的
    enum CodingKeys: String, CodingKey {
        case text, timestamp
    }
}

/// 歌词来源
enum LyricsSource: String, Sendable {
    case appleMusic = "AppleMusic"
    case vmyApi = "维梦API"
    case kugouApi = "酷狗音乐"
    case lrclib = "LRCLIB"
    case none = "无"
}

/// 缓存的歌词数据
struct CachedLyrics: Codable {
    let syncedLyrics: [SyncedLyricLine]
    let source: String
    let cacheTime: Date
    
    /// 检查缓存是否过期
    var isExpired: Bool {
        return Date().timeIntervalSince(cacheTime) > AppConstants.Cache.expirationInterval
    }
}

/// 歌词服务 - 从多个来源获取歌词
class LyricsService: ObservableObject {
    @Published var syncedLyrics: [SyncedLyricLine] = []
    @Published var isLoading: Bool = false
    @Published var lyricsSource: LyricsSource = .none
    @Published var errorMessage: String?
    
    private var currentSearchTask: Task<Void, Never>?
    
    // 缓存过期天数
    private let cacheExpirationDays = 90
    
    // MARK: - 根据歌曲信息搜索歌词
    
    // MARK: - 根据歌曲信息搜索歌词
    func fetchLyrics(trackName: String, artistName: String, albumName: String? = nil) {
        // 生成缓存 key
        let cacheKey = makeCacheKey(trackName: trackName, artistName: artistName, albumName: albumName)
        
        // 取消之前的搜索
        currentSearchTask?.cancel()
        
        // 设置加载状态
        isLoading = true
        errorMessage = nil
        syncedLyrics = []
        lyricsSource = .none
        
        // 使用 Task.detached 在后台线程执行所有 I/O 和网络请求
        currentSearchTask = Task.detached { [weak self] in
            guard let self = self else { return }
            
            // 1. 后台读取缓存（避免主线程 I/O 阻塞）
            if let cached = self.loadFromCache(key: cacheKey) {
                print("📦 Using cached lyrics for: \(trackName) - \(artistName)")
                await MainActor.run {
                    self.isLoading = false
                    self.syncedLyrics = cached.syncedLyrics
                    self.lyricsSource = LyricsSource(rawValue: cached.source) ?? .none
                    self.errorMessage = nil
                }
                return
            }
            
            if Task.isCancelled { return }
            
            // 2. 构造当前设置快照（仅在必要时访问 MainActor）
            var settings: AppSettings? = nil
            await MainActor.run {
                settings = AppSettings()
            }
            
            // 3. 按顺序挂载各歌词源
            let providers: [LyricsSourceProvider] = [
                AppleMusicProvider(),
                LRCLIBProvider(),
                VmyAPIProvider(),
                KugouAPIProvider()
            ]
            
            // 4. 依次请求歌词
            for provider in providers {
                if Task.isCancelled { return }
                
                if let result = await provider.fetchLyrics(
                    trackName: trackName,
                    artistName: artistName,
                    albumName: albumName,
                    settings: settings
                ), !result.lyrics.isEmpty {
                    if Task.isCancelled { return }
                    await self.updateLyrics(result: result, cacheKey: cacheKey, trackName: trackName, artistName: artistName)
                    return
                }
            }
            
            // 5. 全部源均未找到歌词
            await MainActor.run {
                self.isLoading = false
                self.syncedLyrics = []
                self.lyricsSource = .none
                self.errorMessage = "未找到歌词"
            }
        }
    }
    
    private func updateLyrics(result: LyricsResult, cacheKey: String, trackName: String, artistName: String) async {
        // 先在后台保存缓存（避免文件写入阻塞主线程）
        saveToCache(key: cacheKey, lyrics: result.lyrics, source: result.source.rawValue)
        print("💾 Lyrics cached for: \(trackName) - \(artistName)")
        
        // 再切回主线程更新 UI 状态
        await MainActor.run {
            self.isLoading = false
            self.syncedLyrics = result.lyrics
            self.lyricsSource = result.source
        }
    }
    
    // MARK: - 后台获取歌词方法（返回结果，不直接更新状态）
    

    
    // MARK: - Apple Music API
    // 已迁移到 LyricsParser 和各个 Provider 类中
    
    // MARK: - 缓存相关方法
    
    /// 默认缓存目录
    private var defaultCacheDirectory: URL {
        let cacheDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        return cacheDir.appendingPathComponent("LyricsCache", isDirectory: true)
    }
    
    /// 获取缓存目录路径
    private func getCacheDirectory() -> URL {
        // 读取用户配置的路径
        let customPath = UserDefaults.standard.string(forKey: "customCachePath")
        
        let cacheDir: URL
        if let path = customPath, !path.isEmpty {
            cacheDir = URL(fileURLWithPath: path)
            print("📁 Using custom cache path: \(path)")
        } else {
            cacheDir = defaultCacheDirectory
            print("📁 Using default cache path: \(cacheDir.path)")
        }
        
        // 如果目录不存在，创建它
        if !FileManager.default.fileExists(atPath: cacheDir.path) {
            do {
                try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
                print("📁 Created cache directory: \(cacheDir.path)")
            } catch {
                print("🔴 Failed to create cache directory: \(error.localizedDescription)")
            }
        }
        
        return cacheDir
    }
    
    /// 获取当前缓存路径
    func getCurrentCachePath() -> String {
        return UserDefaults.standard.string(forKey: "customCachePath") ?? defaultCacheDirectory.path
    }
    
    /// 设置缓存路径
    func setCachePath(_ path: String) {
        UserDefaults.standard.set(path, forKey: "customCachePath")
        print("📁 Cache path set to: \(path)")
    }
    
    /// 重置为默认缓存路径
    func resetCachePath() {
        UserDefaults.standard.removeObject(forKey: "customCachePath")
        print("📁 Cache path reset to default")
    }
    
    /// 是否使用自定义缓存路径
    func isUsingCustomCachePath() -> Bool {
        guard let path = UserDefaults.standard.string(forKey: "customCachePath") else {
            return false
        }
        return !path.isEmpty
    }
    
    /// 生成缓存文件名（格式：歌名 - 歌手.lrc）
    private func makeCacheKey(trackName: String, artistName: String, albumName: String?) -> String {
        // 清理文件名中的非法字符
        let invalidChars = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let safeTrackName = trackName.components(separatedBy: invalidChars).joined(separator: "_")
        let safeArtistName = artistName.components(separatedBy: invalidChars).joined(separator: "_")
        
        // 文件名格式：歌名 - 歌手.lrc
        return "\(safeTrackName) - \(safeArtistName).lrc"
    }
    
    /// 从缓存加载歌词
    private func loadFromCache(key: String) -> CachedLyrics? {
        let fileURL = getCacheDirectory().appendingPathComponent(key)
        
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return nil
        }
        
        // 读取 LRC 文件
        guard let lrcContent = try? String(contentsOf: fileURL, encoding: .utf8) else {
            return nil
        }
        
        // 解析元数据
        var source: String = "unknown"
        var cacheTime: Date?
        
        let lines = lrcContent.components(separatedBy: .newlines)
        for line in lines {
            // 解析来源: [source:LRCLIB]
            if line.hasPrefix("[source:") {
                let start = line.index(line.startIndex, offsetBy: 8)
                let end = line.firstIndex(of: "]") ?? line.endIndex
                source = String(line[start..<end])
            }
            // 解析缓存时间: [cacheTime:2024-01-01T00:00:00Z]
            if line.hasPrefix("[cacheTime:") {
                let start = line.index(line.startIndex, offsetBy: 11)
                let end = line.firstIndex(of: "]") ?? line.endIndex
                let timeString = String(line[start..<end])
                let formatter = ISO8601DateFormatter()
                cacheTime = formatter.date(from: timeString)
            }
        }
        
        // 如果没有缓存时间，使用文件修改时间
        if cacheTime == nil {
            if let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
               let modDate = attrs[.modificationDate] as? Date {
                cacheTime = modDate
            } else {
                cacheTime = Date()
            }
        }
        
        // 解析歌词
        let lyrics = LyricsParser.shared.parseLRC(lrc: lrcContent)
        
        let cached = CachedLyrics(syncedLyrics: lyrics, source: source, cacheTime: cacheTime!)
        
        // 检查是否过期
        if cached.isExpired {
            print("⏰ Cache expired: \(key)")
            try? FileManager.default.removeItem(at: fileURL)
            return nil
        }
        
        return cached
    }
    
    /// 保存歌词到缓存（LRC 格式）
    private func saveToCache(key: String, lyrics: [SyncedLyricLine], source: String) {
        // 生成 LRC 格式内容
        var lrcContent = ""
        
        // 添加元数据
        let formatter = ISO8601DateFormatter()
        lrcContent += "[source:\(source)]\n"
        lrcContent += "[cacheTime:\(formatter.string(from: Date()))]\n"
        lrcContent += "\n"
        
        // 添加歌词行
        for line in lyrics {
            let minutes = Int(line.timestamp / 60)
            let seconds = Int(line.timestamp) % 60
            let milliseconds = Int((line.timestamp.truncatingRemainder(dividingBy: 1)) * 100)
            lrcContent += String(format: "[%02d:%02d.%02d]%@\n", minutes, seconds, milliseconds, line.text)
        }
        
        do {
            let cacheDir = getCacheDirectory()
            let fileURL = cacheDir.appendingPathComponent(key)
            
            // 确保目录存在
            if !FileManager.default.fileExists(atPath: cacheDir.path) {
                try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
                print("📁 Created cache directory: \(cacheDir.path)")
            }
            
            try lrcContent.write(to: fileURL, atomically: true, encoding: .utf8)
            print("💾 Saved to cache: \(fileURL.path)")
        } catch {
            print("🔴 Failed to save cache: \(error.localizedDescription)")
        }
    }
    
    /// 获取缓存大小（字节）
    func getCacheSize() -> Int64 {
        let cacheDir = getCacheDirectory()
        guard let files = try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        
        var totalSize: Int64 = 0
        for file in files {
            if let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                totalSize += Int64(size)
            }
        }
        return totalSize
    }
    
    /// 获取缓存数量
    func getCacheCount() -> Int {
        let cacheDir = getCacheDirectory()
        guard let files = try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil) else {
            return 0
        }
        return files.filter { $0.pathExtension == "lrc" }.count
    }
    
    /// 清除所有过期缓存
    func clearExpiredCache() {
        let cacheDir = getCacheDirectory()
        guard let files = try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil) else {
            return
        }
        
        var removedCount = 0
        for file in files where file.pathExtension == "lrc" {
            // 使用文件修改时间判断过期
            if let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
               let modDate = attrs[.modificationDate] as? Date {
                let expirationInterval: TimeInterval = 90 * 24 * 60 * 60
                if Date().timeIntervalSince(modDate) > expirationInterval {
                    try? FileManager.default.removeItem(at: file)
                    removedCount += 1
                }
            }
        }
        
        if removedCount > 0 {
            print("🗑️ Cleared \(removedCount) expired cache entries")
        }
    }
    
    /// 清除所有歌词缓存
    func clearAllCache() {
        let cacheDir = getCacheDirectory()
        guard let files = try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil) else {
            return
        }
        
        var count = 0
        for file in files where file.pathExtension == "lrc" {
            try? FileManager.default.removeItem(at: file)
            count += 1
        }
        print("🗑️ Cleared all lyrics cache (\(count) entries)")
    }
    
    // MARK: - 根据播放位置获取当前歌词索引
    func getCurrentLyricIndex(at position: TimeInterval) -> Int? {
        guard !syncedLyrics.isEmpty else { return nil }
        
        // 找到最后一个时间戳小于等于当前位置的歌词
        var currentIndex: Int?
        
        for (index, line) in syncedLyrics.enumerated() {
            if line.timestamp <= position {
                currentIndex = index
            } else {
                break
            }
        }
        
        return currentIndex
    }
    
    // MARK: - 清除歌词
    func clear() {
        currentSearchTask?.cancel()
        syncedLyrics = []
        lyricsSource = .none
        errorMessage = nil
    }
}

// MARK: - Lyrics Provider Architecture

/// 统一所有歌词请求结果
struct LyricsResult: Sendable {
    let lyrics: [SyncedLyricLine]
    let source: LyricsSource
}

/// 所有第三方歌词服务源都必须实现的协议
protocol LyricsSourceProvider: Sendable {
    var sourceName: LyricsSource { get }
    
    /// 获取歌词。如果失败返回 nil
    func fetchLyrics(trackName: String, artistName: String, albumName: String?, settings: AppSettings?) async -> LyricsResult?
}

// MARK: - Lyrics Parser Utils

class LyricsParser {
    static let shared = LyricsParser()
    
    private init() {}
    
    /// 解析标准的 LRC 格式字符串
    func parseLRC(lrc: String) -> [SyncedLyricLine] {
        var lines: [SyncedLyricLine] = []
        let components = lrc.components(separatedBy: .newlines)
        // 支持 [00:00.0] [00:00.00] [00:00.000] 甚至 [00:00] 格式
        let lrcPattern = #"\[(\d{2}):(\d{2})(?:\.(\d{1,3}))?\](.*)"#
        
        guard let regex = try? NSRegularExpression(pattern: lrcPattern, options: []) else {
            return []
        }
        
        for line in components {
            let lineRange = NSRange(line.startIndex..., in: line)
            
            if let match = regex.firstMatch(in: line, range: lineRange) {
                if let minRange = Range(match.range(at: 1), in: line),
                   let secRange = Range(match.range(at: 2), in: line),
                   let contentRange = Range(match.range(at: 4), in: line) {
                    
                    let minStr = String(line[minRange])
                    let secStr = String(line[secRange])
                    
                    var msValue: TimeInterval = 0
                    if match.range(at: 3).location != NSNotFound,
                       let msRange = Range(match.range(at: 3), in: line) {
                        let msStr = String(line[msRange])
                        if let ms = TimeInterval(msStr) {
                            if msStr.count == 1 {
                                msValue = ms * 100
                            } else if msStr.count == 2 {
                                msValue = ms * 10
                            } else {
                                msValue = ms
                            }
                        }
                    }
                    
                    let content = String(line[contentRange])
                        .replacingOccurrences(of: "\r", with: "")
                        .trimmingCharacters(in: .whitespaces)
                    
                    if let min = TimeInterval(minStr),
                       let sec = TimeInterval(secStr) {
                        
                        let timestamp = min * 60 + sec + msValue / 1000.0
                        
                        lines.append(SyncedLyricLine(text: content, timestamp: timestamp))
                    }
                }
            }
        }
        
        return lines.sorted { $0.timestamp < $1.timestamp }
    }
    
    /// 解析没有时间戳的纯文本歌词
    func parsePlainLyrics(lyrics: String) -> [SyncedLyricLine] {
        var lines: [SyncedLyricLine] = []
        let components = lyrics.components(separatedBy: .newlines)
        
        var currentTime: TimeInterval = 0
        for line in components {
            let cleanLine = line
                .replacingOccurrences(of: "\r", with: "")
                .trimmingCharacters(in: .whitespaces)
            
            if !cleanLine.isEmpty {
                lines.append(SyncedLyricLine(text: cleanLine, timestamp: currentTime))
                currentTime += 3.0
            }
        }
        
        return lines
    }
}

// MARK: - Apple Music Provider

class AppleMusicProvider: LyricsSourceProvider {
    let sourceName: LyricsSource = .appleMusic
    
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.urlCache = nil
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }()
    
    func fetchLyrics(trackName: String, artistName: String, albumName: String?, settings: AppSettings?) async -> LyricsResult? {
        guard let settings = settings else { return nil }
        
        let bearerToken = settings.appleMusicBearerToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let mediaUserToken = settings.appleMusicMediaUserToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let storefront = settings.appleMusicStorefront.trimmingCharacters(in: .whitespacesAndNewlines)
        
        if bearerToken.isEmpty || mediaUserToken.isEmpty {
            return nil
        }
        
        print("🍎 Trying Apple Music API...")
        
        guard let songId = await searchAppleMusicSong(
            trackName: trackName,
            artistName: artistName,
            bearerToken: bearerToken,
            mediaUserToken: mediaUserToken,
            storefront: storefront
        ) else {
            return nil
        }
        
        guard let ttml = await fetchAppleMusicLyrics(
            songId: songId,
            bearerToken: bearerToken,
            mediaUserToken: mediaUserToken,
            storefront: storefront
        ) else {
            return nil
        }
        
        let lyrics = parseTTML(ttml)
        if lyrics.isEmpty {
            return nil
        }
        
        return LyricsResult(lyrics: lyrics, source: sourceName)
    }
    
    private func searchAppleMusicSong(trackName: String, artistName: String, bearerToken: String, mediaUserToken: String, storefront: String) async -> String? {
        let query = "\(trackName) \(artistName)"
        guard let encodedQuery = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return nil }
        let urlString = "https://amp-api.music.apple.com/v1/catalog/\(storefront)/search?term=\(encodedQuery)&types=songs&limit=5"
        guard let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        request.setValue(mediaUserToken, forHTTPHeaderField: "media-user-token")
        request.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
        do {
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let results = json["results"] as? [String: Any],
               let songs = results["songs"] as? [String: Any],
               let dataArray = songs["data"] as? [[String: Any]] {
                var bestMatchId: String?
                var highestScore = 0
                let cleanTrackName = trackName.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanArtistName = artistName.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                for songData in dataArray {
                    guard let id = songData["id"] as? String,
                          let attributes = songData["attributes"] as? [String: Any],
                          let apiName = attributes["name"] as? String,
                          let apiArtist = attributes["artistName"] as? String else { continue }
                    let cleanApiName = apiName.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                    let cleanApiArtist = apiArtist.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                    var score = 0
                    if cleanApiName == cleanTrackName { score += 100 }
                    else if cleanApiName.contains(cleanTrackName) || cleanTrackName.contains(cleanApiName) { score += 50 }
                    if cleanApiArtist.contains(cleanArtistName) || cleanArtistName.contains(cleanApiArtist) { score += 80 }
                    if score > highestScore && score >= 80 {
                        highestScore = score
                        bestMatchId = id
                    }
                }
                return bestMatchId
            }
        } catch { return nil }
        return nil
    }
    
    private func fetchAppleMusicLyrics(songId: String, bearerToken: String, mediaUserToken: String, storefront: String) async -> String? {
        let urlString = "https://amp-api.music.apple.com/v1/catalog/\(storefront)/songs/\(songId)/lyrics"
        guard let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        request.setValue(mediaUserToken, forHTTPHeaderField: "media-user-token")
        request.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
        do {
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let dataArray = json["data"] as? [[String: Any]],
               let firstResult = dataArray.first,
               let attributes = firstResult["attributes"] as? [String: Any],
               let ttml = attributes["ttml"] as? String {
                return ttml
            }
        } catch { return nil }
        return nil
    }
    
    private func parseTTML(_ ttml: String) -> [SyncedLyricLine] {
        var lines: [SyncedLyricLine] = []
        
        // 尝试解析带有时间戳的节点 <p begin="...">
        let pPattern = #"<p[^>]*begin="([^"]+)"[^>]*>(.*?)</p>"#
        if let pRegex = try? NSRegularExpression(pattern: pPattern, options: [.dotMatchesLineSeparators]) {
            let ttmlRange = NSRange(ttml.startIndex..., in: ttml)
            let matches = pRegex.matches(in: ttml, range: ttmlRange)
            for match in matches {
                if let timeRange = Range(match.range(at: 1), in: ttml),
                   let contentRange = Range(match.range(at: 2), in: ttml) {
                    let time = String(ttml[timeRange]).replacingOccurrences(of: "s", with: "")
                    var content = String(ttml[contentRange]).replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                    content = content.replacingOccurrences(of: "\n", with: "").trimmingCharacters(in: .whitespaces)
                    if !content.isEmpty {
                        lines.append(SyncedLyricLine(text: content, timestamp: parseTime(time)))
                    }
                }
            }
        }
        
        return lines.sorted { $0.timestamp < $1.timestamp }
    }
    
    private func parseTime(_ string: String) -> TimeInterval {
        if string.contains(":") {
            let parts = string.components(separatedBy: ":")
            if parts.count == 2 { return (Double(parts[0]) ?? 0) * 60 + (Double(parts[1]) ?? 0) }
            else if parts.count == 3 { return (Double(parts[0]) ?? 0) * 3600 + (Double(parts[1]) ?? 0) * 60 + (Double(parts[2]) ?? 0) }
        }
        return Double(string) ?? 0
    }
}

// MARK: - LRCLIB Provider

class LRCLIBProvider: LyricsSourceProvider {
    let sourceName: LyricsSource = .lrclib
    func fetchLyrics(trackName: String, artistName: String, albumName: String?, settings: AppSettings?) async -> LyricsResult? {
        guard let encodedTrack = trackName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let encodedArtist = artistName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return nil }
        var urlString = "https://lrclib.net/api/get?track_name=\(encodedTrack)&artist_name=\(encodedArtist)"
        if let album = albumName, let encodedAlbum = album.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            urlString += "&album_name=\(encodedAlbum)"
        }
        guard let url = URL(string: urlString) else { return nil }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            if (response as? HTTPURLResponse)?.statusCode == 200 {
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    if let lyrics = json["syncedLyrics"] as? String, !lyrics.isEmpty {
                        return LyricsResult(lyrics: LyricsParser.shared.parseLRC(lrc: lyrics), source: sourceName)
                    }
                }
            }
        } catch { return nil }
        return nil
    }
}

// MARK: - VmyAPI Provider

class VmyAPIProvider: LyricsSourceProvider {
    let sourceName: LyricsSource = .vmyApi
    func fetchLyrics(trackName: String, artistName: String, albumName: String?, settings: AppSettings?) async -> LyricsResult? {
        let query = "\(trackName) \(artistName)"
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return nil }
        guard let url = URL(string: "https://api.52vmy.cn/api/music/lrc?msg=\(encoded)&n=1") else { return nil }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            if (response as? HTTPURLResponse)?.statusCode == 200,
               let text = String(data: data, encoding: .utf8), !text.isEmpty {
                return LyricsResult(lyrics: LyricsParser.shared.parseLRC(lrc: text), source: sourceName)
            }
        } catch { return nil }
        return nil
    }
}

// MARK: - KugouAPI Provider

class KugouAPIProvider: LyricsSourceProvider {
    let sourceName: LyricsSource = .kugouApi
    func fetchLyrics(trackName: String, artistName: String, albumName: String?, settings: AppSettings?) async -> LyricsResult? {
        let query = "\(trackName) \(artistName)"
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return nil }
        guard let url = URL(string: "https://api.suyanw.cn/api/kggc.php?msg=\(encoded)&n=1") else { return nil }
        do {
            let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url))
            if (response as? HTTPURLResponse)?.statusCode == 200,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let dataDict = json["data"] as? [String: Any],
               let content = dataDict["content"] as? String {
                return LyricsResult(lyrics: LyricsParser.shared.parseLRC(lrc: content), source: sourceName)
            }
        } catch { return nil }
        return nil
    }
}