import Foundation
import Combine
import SwiftUI

/// 同步歌词行
struct SyncedLyricLine: Identifiable, Hashable, Codable {
    let id = UUID()
    let text: String      // 歌词文本
    let timestamp: TimeInterval  // 开始时间（秒）
    
    // 忽略 id 的编码，每次生成新的
    enum CodingKeys: String, CodingKey {
        case text, timestamp
    }
}

/// 歌词来源
enum LyricsSource: String {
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
    
    /// 检查缓存是否过期（90天）
    var isExpired: Bool {
        let expirationInterval: TimeInterval = 90 * 24 * 60 * 60  // 90天的秒数
        return Date().timeIntervalSince(cacheTime) > expirationInterval
    }
}

/// 歌词服务 - 从多个来源获取歌词
class LyricsService: ObservableObject {
    @Published var syncedLyrics: [SyncedLyricLine] = []
    @Published var isLoading: Bool = false
    @Published var lyricsSource: LyricsSource = .none
    @Published var errorMessage: String?
    
    private var currentSearchTask: Task<Void, Never>?
    
    // 缓存相关
    private let cacheKeyPrefix = "lyrics_cache_"
    private let cacheExpirationDays = 90
    
    // MARK: - 根据歌曲信息搜索歌词
    func fetchLyrics(trackName: String, artistName: String, albumName: String? = nil) {
        // 生成缓存 key
        let cacheKey = makeCacheKey(trackName: trackName, artistName: artistName, albumName: albumName)
        
        // 检查缓存
        if let cached = loadFromCache(key: cacheKey) {
            print("📦 Using cached lyrics for: \(trackName) - \(artistName)")
            syncedLyrics = cached.syncedLyrics
            lyricsSource = LyricsSource(rawValue: cached.source) ?? .none
            errorMessage = nil
            return
        }
        
        // 取消之前的搜索
        currentSearchTask?.cancel()
        
        currentSearchTask = Task { @MainActor in
            isLoading = true
            errorMessage = nil
            syncedLyrics = []
            lyricsSource = .none
            
            // 1. 先尝试 LRCLIB 精确匹配
            print("🎤 Trying LRCLIB exact match...")
            await fetchFromLRCLIB(trackName: trackName, artistName: artistName, albumName: albumName)
            
            // 2. 如果 LRCLIB 没找到，尝试维梦API（网易云源）
            if syncedLyrics.isEmpty {
                print("🎵 Trying VmyAPI...")
                await fetchFromVmyAPI(trackName: trackName, artistName: artistName)
            }
            
            // 3. 如果维梦API也没找到，尝试酷狗音乐API
            if syncedLyrics.isEmpty {
                print("🎤 Trying KugouAPI...")
                await fetchFromKugouAPI(trackName: trackName, artistName: artistName)
            }
            
            isLoading = false
            
            // 如果找到歌词，保存到缓存
            if !syncedLyrics.isEmpty {
                saveToCache(key: cacheKey, lyrics: syncedLyrics, source: lyricsSource.rawValue)
                print("💾 Lyrics cached for: \(trackName) - \(artistName)")
            }
        }
    }
    
    // MARK: - 缓存相关方法
    
    /// 生成缓存 key
    private func makeCacheKey(trackName: String, artistName: String, albumName: String?) -> String {
        var key = "\(cacheKeyPrefix)\(trackName)_\(artistName)"
        if let album = albumName {
            key += "_\(album)"
        }
        // 使用 MD5 哈希来避免特殊字符问题
        return key.data(using: .utf8)?.base64EncodedString() ?? key
    }
    
    /// 从缓存加载歌词
    private func loadFromCache(key: String) -> CachedLyrics? {
        guard let data = UserDefaults.standard.data(forKey: key),
              let cached = try? JSONDecoder().decode(CachedLyrics.self, from: data) else {
            return nil
        }
        
        // 检查是否过期
        if cached.isExpired {
            print("⏰ Cache expired for key: \(key)")
            UserDefaults.standard.removeObject(forKey: key)
            return nil
        }
        
        return cached
    }
    
    /// 保存歌词到缓存
    private func saveToCache(key: String, lyrics: [SyncedLyricLine], source: String) {
        let cached = CachedLyrics(syncedLyrics: lyrics, source: source, cacheTime: Date())
        
        if let data = try? JSONEncoder().encode(cached) {
            UserDefaults.standard.set(data, forKey: key)
            print("💾 Saved to cache: \(key)")
        }
    }
    
    /// 清除所有过期缓存
    func clearExpiredCache() {
        let keys = UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.hasPrefix(cacheKeyPrefix) }
        var removedCount = 0
        
        for key in keys {
            if let data = UserDefaults.standard.data(forKey: key),
               let cached = try? JSONDecoder().decode(CachedLyrics.self, from: data),
               cached.isExpired {
                UserDefaults.standard.removeObject(forKey: key)
                removedCount += 1
            }
        }
        
        if removedCount > 0 {
            print("🗑️ Cleared \(removedCount) expired cache entries")
        }
    }
    
    /// 清除所有歌词缓存
    func clearAllCache() {
        let keys = UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.hasPrefix(cacheKeyPrefix) }
        for key in keys {
            UserDefaults.standard.removeObject(forKey: key)
        }
        print("🗑️ Cleared all lyrics cache (\(keys.count) entries)")
    }
    
    // MARK: - 从维梦API获取歌词（网易云源）
    private func fetchFromVmyAPI(trackName: String, artistName: String) async {
        // 编码参数
        // 组合歌名和歌手名进行搜索
        let searchQuery = "\(trackName) \(artistName)"
        guard let encodedQuery = searchQuery.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return
        }
        
        // 使用维梦API
        let urlString = "https://api.52vmy.cn/api/music/lrc?msg=\(encodedQuery)&n=1"
        
        print("🎵 VmyAPI URL: \(urlString)")
        
        guard let url = URL(string: urlString) else { return }
        
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            
            guard let httpResponse = response as? HTTPURLResponse,
                  httpResponse.statusCode == 200 else {
                print("🔴 VmyAPI request failed")
                return
            }
            
            // API 返回 LRC 格式文本
            if let lyricText = String(data: data, encoding: .utf8), !lyricText.isEmpty {
                // 检查是否是有效的LRC格式（包含时间戳）
                if lyricText.contains("[") && lyricText.contains("]") {
                    print("🟢 Found VmyAPI lyrics (\(lyricText.count) chars)")
                    parseLRC(lyricText)
                    lyricsSource = .vmyApi
                    return
                }
            }
            
            print("🔴 No valid lyrics found from VmyAPI")
            
        } catch {
            print("🔴 VmyAPI error: \(error.localizedDescription)")
        }
    }
    
    // MARK: - 从酷狗音乐API获取歌词
    private func fetchFromKugouAPI(trackName: String, artistName: String) async {
        // 组合歌名和歌手名进行搜索
        let searchQuery = "\(trackName) \(artistName)"
        guard let encodedQuery = searchQuery.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return
        }
        
        // 使用酷狗音乐API
        let urlString = "https://api.suyanw.cn/api/kggc.php?msg=\(encodedQuery)&n=1"
        
        print("🎤 KugouAPI URL: \(urlString)")
        
        guard let url = URL(string: urlString) else { return }
        
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            
            guard let httpResponse = response as? HTTPURLResponse,
                  httpResponse.statusCode == 200 else {
                print("🔴 KugouAPI request failed")
                return
            }
            
            // 解析 JSON 响应
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                // code == 1 表示成功
                if let code = json["code"] as? Int, code == 1 {
                    if let dataDict = json["data"] as? [String: Any],
                       let content = dataDict["content"] as? String, !content.isEmpty {
                        print("🟢 Found KugouAPI lyrics (\(content.count) chars)")
                        parseLRC(content)
                        lyricsSource = .kugouApi
                        return
                    }
                }
            }
            
            print("🔴 No valid lyrics found from KugouAPI")
            
        } catch {
            print("🔴 KugouAPI error: \(error.localizedDescription)")
        }
    }
    
    // MARK: - 从 LRCLIB 获取歌词
    private func fetchFromLRCLIB(trackName: String, artistName: String, albumName: String?) async {
        print("🎤 Fetching lyrics for: \(trackName) - \(artistName)")
        
        // 编码搜索参数
        guard let encodedTrack = trackName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let encodedArtist = artistName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            errorMessage = "无效的参数"
            print("🔴 Invalid parameters")
            return
        }
        
        var urlString = "https://lrclib.net/api/get?track_name=\(encodedTrack)&artist_name=\(encodedArtist)"
        
        if let album = albumName, let encodedAlbum = album.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            urlString += "&album_name=\(encodedAlbum)"
        }
        
        print("🌐 URL: \(urlString)")
        
        guard let url = URL(string: urlString) else {
            errorMessage = "无效的 URL"
            print("🔴 Invalid URL")
            return
        }
        
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            
            guard let httpResponse = response as? HTTPURLResponse else {
                errorMessage = "无效的响应"
                print("🔴 Invalid response")
                return
            }
            
            print("📡 HTTP Status: \(httpResponse.statusCode)")
            
            if httpResponse.statusCode == 200 {
                // 解析 JSON 响应
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    print("📦 JSON keys: \(json.keys)")
                    
                    if let lyrics = json["syncedLyrics"] as? String, !lyrics.isEmpty {
                        // 解析 LRC 格式歌词
                        print("🟢 Found synced lyrics")
                        parseLRC(lyrics)
                        lyricsSource = .lrclib
                        return
                    } else if let plainLyrics = json["plainLyrics"] as? String, !plainLyrics.isEmpty {
                        // 没有同步歌词，使用纯文本
                        print("🟡 Found plain lyrics")
                        parsePlainLyrics(plainLyrics)
                        lyricsSource = .lrclib
                        return
                    }
                }
            }
            
            // 没有找到歌词
            print("🔴 No lyrics found")
            errorMessage = "未找到歌词"
            
        } catch {
            if !Task.isCancelled {
                print("🔴 Error: \(error.localizedDescription)")
                errorMessage = "获取歌词失败: \(error.localizedDescription)"
            }
        }
    }
    
    // MARK: - 解析 LRC 格式歌词
    private func parseLRC(_ lrcText: String) {
        var lines: [SyncedLyricLine] = []
        let pattern = #"\[(\d{2}):(\d{2})\.(\d{2,3})\](.+)"#
        
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
        
        let range = NSRange(lrcText.startIndex..., in: lrcText)
        let matches = regex.matches(in: lrcText, range: range)
        
        for match in matches {
            guard let minutesRange = Range(match.range(at: 1), in: lrcText),
                  let secondsRange = Range(match.range(at: 2), in: lrcText),
                  let millisecondsRange = Range(match.range(at: 3), in: lrcText),
                  let textRange = Range(match.range(at: 4), in: lrcText) else { continue }
            
            let minutes = Double(lrcText[minutesRange]) ?? 0
            let seconds = Double(lrcText[secondsRange]) ?? 0
            let milliseconds = Double(lrcText[millisecondsRange]) ?? 0
            
            // 处理不同精度的毫秒
            let ms: Double
            if lrcText[millisecondsRange].count == 2 {
                ms = milliseconds * 10
            } else {
                ms = milliseconds
            }
            
            let timestamp = minutes * 60 + seconds + ms / 1000
            let text = String(lrcText[textRange]).trimmingCharacters(in: .whitespaces)
            
            if !text.isEmpty {
                lines.append(SyncedLyricLine(text: text, timestamp: timestamp))
            }
        }
        
        // 按时间排序
        lines.sort { $0.timestamp < $1.timestamp }
        syncedLyrics = lines
    }
    
    // MARK: - 解析纯文本歌词
    private func parsePlainLyrics(_ text: String) {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        
        // 纯文本没有时间戳，创建占位符
        syncedLyrics = lines.enumerated().map { index, line in
            SyncedLyricLine(text: line, timestamp: TimeInterval(index) * 3)  // 假设每行3秒
        }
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
