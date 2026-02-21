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
    
    // MARK: - 复用 URLSession
    /// 普通 API 请求的 Session
    private let urlSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }()
    
    /// Apple Music API 专用 Session（无缓存、无 Cookie）
    private let appleMusicSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.urlCache = nil
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }()
    
    // MARK: - 根据歌曲信息搜索歌词
    func fetchLyrics(trackName: String, artistName: String, albumName: String? = nil) {
        // 生成缓存 key
        let cacheKey = makeCacheKey(trackName: trackName, artistName: artistName, albumName: albumName)
        
        // 检查缓存 - 在主线程立即返回
        if let cached = loadFromCache(key: cacheKey) {
            print("📦 Using cached lyrics for: \(trackName) - \(artistName)")
            syncedLyrics = cached.syncedLyrics
            lyricsSource = LyricsSource(rawValue: cached.source) ?? .none
            errorMessage = nil
            return
        }
        
        // 取消之前的搜索
        currentSearchTask?.cancel()
        
        // 在主线程设置初始状态
        isLoading = true
        errorMessage = nil
        syncedLyrics = []
        lyricsSource = .none
        
        // 使用 Task.detached 在后台线程执行网络请求，避免阻塞主线程
        currentSearchTask = Task.detached { [weak self] in
            guard let self = self else { return }
            
            // 检查任务是否已被取消
            if Task.isCancelled { return }
            
            // 0. 如果配置了 Apple Music API，优先使用
            let bearerToken = (UserDefaults.standard.string(forKey: "appleMusicBearerToken") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let mediaUserToken = (UserDefaults.standard.string(forKey: "appleMusicMediaUserToken") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let storefront = (UserDefaults.standard.string(forKey: "appleMusicStorefront") ?? "cn").trimmingCharacters(in: .whitespacesAndNewlines)
            
            if !bearerToken.isEmpty && !mediaUserToken.isEmpty {
                print("🍎 Trying Apple Music API...")
                if let result = await self.fetchFromAppleMusicBackground(
                    trackName: trackName,
                    artistName: artistName,
                    bearerToken: bearerToken,
                    mediaUserToken: mediaUserToken,
                    storefront: storefront
                ) {
                    if Task.isCancelled { return }
                    await self.updateLyrics(result: result, cacheKey: cacheKey, trackName: trackName, artistName: artistName)
                    return
                }
            }

            // 1. 先尝试 LRCLIB 精确匹配
            print("🎤 Trying LRCLIB exact match...")
            if let result = await self.fetchFromLRCLIBBackground(trackName: trackName, artistName: artistName, albumName: albumName) {
                if Task.isCancelled { return }
                await self.updateLyrics(result: result, cacheKey: cacheKey, trackName: trackName, artistName: artistName)
                return
            }
            
            // 2. 如果 LRCLIB 没找到，尝试维梦API（网易云源）
            print("🎵 Trying VmyAPI...")
            if let result = await self.fetchFromVmyAPIBackground(trackName: trackName, artistName: artistName) {
                if Task.isCancelled { return }
                await self.updateLyrics(result: result, cacheKey: cacheKey, trackName: trackName, artistName: artistName)
                return
            }
            
            // 3. 如果维梦API也没找到，尝试酷狗音乐API
            print("🎤 Trying KugouAPI...")
            if let result = await self.fetchFromKugouAPIBackground(trackName: trackName, artistName: artistName) {
                if Task.isCancelled { return }
                await self.updateLyrics(result: result, cacheKey: cacheKey, trackName: trackName, artistName: artistName)
                return
            }
            
            // 没有找到歌词
            await MainActor.run {
                self.isLoading = false
                self.syncedLyrics = []
                self.lyricsSource = .none
                self.errorMessage = "未找到歌词"
            }
        }
    }
    
    private func updateLyrics(result: LyricsResult, cacheKey: String, trackName: String, artistName: String) async {
        await MainActor.run {
            self.isLoading = false
            self.syncedLyrics = result.lyrics
            self.lyricsSource = result.source
            // 保存到缓存
            self.saveToCache(key: cacheKey, lyrics: result.lyrics, source: result.source.rawValue)
            print("💾 Lyrics cached for: \(trackName) - \(artistName)")
        }
    }
    
    // MARK: - 后台获取歌词方法（返回结果，不直接更新状态）
    
    private struct LyricsResult: Sendable {
        let lyrics: [SyncedLyricLine]
        let source: LyricsSource
    }
    
    // MARK: - Apple Music API
    private func fetchFromAppleMusicBackground(
        trackName: String,
        artistName: String,
        bearerToken: String,
        mediaUserToken: String,
        storefront: String
    ) async -> LyricsResult? {
        print("🍎 Apple Music API: Searching for \(trackName) - \(artistName)")
        
        // 1. 搜索歌曲获取 song_id
        guard let songId = await searchAppleMusicSong(
            trackName: trackName,
            artistName: artistName,
            bearerToken: bearerToken,
            mediaUserToken: mediaUserToken,
            storefront: storefront
        ) else {
            print("🔴 Apple Music API: Song not found")
            return nil
        }
        
        print("🍎 Apple Music API: Found song ID: \(songId)")
        
        // 2. 获取歌词
        guard let ttml = await fetchAppleMusicLyrics(
            songId: songId,
            bearerToken: bearerToken,
            mediaUserToken: mediaUserToken,
            storefront: storefront
        ) else {
            print("🔴 Apple Music API: No lyrics found")
            return nil
        }
        
        // 3. 解析 TTML
        let lyrics = parseTTML(ttml)
        if lyrics.isEmpty {
            print("🔴 Apple Music API: Failed to parse TTML")
            return nil
        }
        
        print("🟢 Apple Music API: Found \(lyrics.count) lyrics lines")
        return LyricsResult(lyrics: lyrics, source: .appleMusic)
    }
    
    private func searchAppleMusicSong(
        trackName: String,
        artistName: String,
        bearerToken: String,
        mediaUserToken: String,
        storefront: String
    ) async -> String? {
        let query = "\(trackName) \(artistName)"
        guard let encodedQuery = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return nil
        }
        
        let urlString = "https://amp-api.music.apple.com/v1/catalog/\(storefront)/search?term=\(encodedQuery)&types=songs&limit=5"
        guard let url = URL(string: urlString) else { return nil }
        
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        request.setValue(mediaUserToken, forHTTPHeaderField: "media-user-token")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36", forHTTPHeaderField: "User-Agent")
        request.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        
        do {
            let (data, response) = try await appleMusicSession.data(for: request)
            
            guard let httpResponse = response as? HTTPURLResponse else { return nil }
            
            if httpResponse.statusCode == 401 {
                print("🔴 Apple Music API: Authentication failed (401)")
                return nil
            }
            
            guard httpResponse.statusCode == 200 else {
                print("🔴 Apple Music API: Search failed with status \(httpResponse.statusCode)")
                return nil
            }
            
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = json["results"] as? [String: Any],
                  let songs = results["songs"] as? [String: Any],
                  let data = songs["data"] as? [[String: Any]],
                  !data.isEmpty else {
                return nil
            }
            
            // 查找最匹配的歌曲（优先匹配歌曲名+歌手名）
            var bestMatch: (id: String, score: Int)? = nil
            
            for song in data {
                guard let attrs = song["attributes"] as? [String: Any],
                      let songName = attrs["name"] as? String,
                      let songArtist = attrs["artistName"] as? String else {
                    continue
                }
                
                let songNameLower = songName.lowercased()
                let songArtistLower = songArtist.lowercased()
                let trackNameLower = trackName.lowercased()
                let artistNameLower = artistName.lowercased()
                
                var score = 0
                
                // 完全匹配歌曲名
                if songNameLower == trackNameLower {
                    score += 100
                } else if songNameLower.contains(trackNameLower) || trackNameLower.contains(songNameLower) {
                    score += 50
                }
                
                // 完全匹配歌手名
                if songArtistLower == artistNameLower {
                    score += 100
                } else if songArtistLower.contains(artistNameLower) || artistNameLower.contains(songArtistLower) {
                    score += 50
                }
                
                // 更新最佳匹配
                if score > (bestMatch?.score ?? 0) {
                    bestMatch = (song["id"] as? String ?? "", score)
                }
            }
            
            // 返回最佳匹配（得分 >= 100 才算有效）
            if let match = bestMatch, match.score >= 100 {
                print("🍎 Apple Music API: Best match score: \(match.score)")
                return match.id
            }
            
            // 如果没有好的匹配，返回第一个结果
            return data.first?["id"] as? String
            
        } catch {
            print("🔴 Apple Music API: Search error - \(error.localizedDescription)")
            return nil
        }
    }
    
    private func fetchAppleMusicLyrics(
        songId: String,
        bearerToken: String,
        mediaUserToken: String,
        storefront: String
    ) async -> String? {
        // 添加本地化参数以提高歌词获取成功率
        let urlString = "https://amp-api.music.apple.com/v1/catalog/\(storefront)/songs/\(songId)/syllable-lyrics?l%5Blyrics%5D=zh-hans-cn&l%5Bscript%5D=zh-Hans&extend=ttmlLocalizations"
        guard let url = URL(string: urlString) else { return nil }
        
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        request.setValue(mediaUserToken, forHTTPHeaderField: "media-user-token")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36", forHTTPHeaderField: "User-Agent")
        request.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        
        do {
            let (data, response) = try await appleMusicSession.data(for: request)
            
            guard let httpResponse = response as? HTTPURLResponse else { return nil }
            
            if httpResponse.statusCode == 404 {
                print("🔴 Apple Music API: No syllable lyrics available (404)")
                return nil
            }
            
            if httpResponse.statusCode == 401 {
                print("🔴 Apple Music API: Authentication failed (401)")
                return nil
            }
            
            guard httpResponse.statusCode == 200 else {
                print("🔴 Apple Music API: Lyrics fetch failed with status \(httpResponse.statusCode)")
                return nil
            }
            
            // 解析响应，支持两种格式
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let dataArray = json["data"] as? [[String: Any]],
                  let firstData = dataArray.first,
                  let attrs = firstData["attributes"] as? [String: Any] else {
                return nil
            }
            
            // 尝试获取 TTML，优先使用 ttmlLocalizations
            var ttml: String? = nil
            
            // ttmlLocalizations 可能是字符串（直接包含 TTML）
            if let localizedTtml = attrs["ttmlLocalizations"] as? String, !localizedTtml.isEmpty {
                ttml = localizedTtml
            }
            
            // 回退到直接的 ttml 字段
            if ttml == nil {
                ttml = attrs["ttml"] as? String
            }
            
            return ttml
            
        } catch {
            print("🔴 Apple Music API: Lyrics fetch error - \(error.localizedDescription)")
            return nil
        }
    }
    
    private func parseTTML(_ ttml: String) -> [SyncedLyricLine] {
        var lines: [SyncedLyricLine] = []
        
        // 检查是否有内嵌的简体中文翻译
        var workingTtml = ttml
        if ttml.contains("<translation") && ttml.contains("zh-Hans") {
            // 尝试提取简体中文翻译
            // 格式: <translation type="replacement" xml:lang="zh-Hans">...</translation>
            let translationPattern = #"<translation[^>]*xml:lang="zh-Hans"[^>]*>(.*?)</translation>"#
            if let translationRegex = try? NSRegularExpression(pattern: translationPattern, options: [.dotMatchesLineSeparators]),
               let match = translationRegex.firstMatch(in: ttml, range: NSRange(ttml.startIndex..., in: ttml)),
               let translationRange = Range(match.range(at: 1), in: ttml) {
                // 找到简体中文翻译，需要将其应用到原始歌词
                // 翻译格式: <text for="L1"><span>简体</span>...</text>
                let translationContent = String(ttml[translationRange])
                workingTtml = applyTranslations(to: ttml, translations: translationContent)
            }
        }
        
        // 检测 timing 类型：Word-level 有 span 标签，Line-level 没有
        let isWordLevel = workingTtml.contains("itunes:timing=\"Word\"")
        
        // Apple Music TTML 有两种格式:
        // 1. Line-level timing: <p begin="10.108" end="15.160">歌詞文字</p>
        // 2. Word-level timing: <p begin="23.406" end="26.344"><span begin="23.406">世界太細</span>...</p>
        
        // 匹配 <p> 标签及其内容
        let pPattern = #"<p\s+begin="([0-9.:]+)"[^>]*>(.*?)</p>"#
        
        guard let pRegex = try? NSRegularExpression(pattern: pPattern, options: [.dotMatchesLineSeparators]) else {
            return lines
        }
        
        let ttmlRange = NSRange(workingTtml.startIndex..., in: workingTtml)
        let pMatches = pRegex.matches(in: workingTtml, range: ttmlRange)
        
        for pMatch in pMatches {
            guard let timeRange = Range(pMatch.range(at: 1), in: workingTtml),
                  let contentRange = Range(pMatch.range(at: 2), in: workingTtml) else {
                continue
            }
            
            let timeString = String(workingTtml[timeRange])
            let pContent = String(workingTtml[contentRange])
            
            var lineText = ""
            
            if isWordLevel {
                // Word-level timing: 移除 span 标签，保留文本和标签之间的空格
                // 例如: <span>You</span> <span>hold</span> -> You hold
                lineText = pContent
                    .replacingOccurrences(of: #"<span[^>]*>"#, with: "", options: .regularExpression)
                    .replacingOccurrences(of: #"</span>"#, with: "", options: .regularExpression)
                    .replacingOccurrences(of: #"<ttm:role[^>]*>"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                // Line-level timing: 直接提取文本内容，移除嵌套标签
                lineText = pContent
                    // 移除所有嵌套标签（如 <span>, <ttm:role> 等）
                    .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            
            // 清理文本
            lineText = lineText
                .replacingOccurrences(of: "\n", with: "")
                .replacingOccurrences(of: "\t", with: "")
                .trimmingCharacters(in: .whitespaces)
            
            if !lineText.isEmpty {
                let timestamp = parseTTMLTime(timeString)
                lines.append(SyncedLyricLine(text: lineText, timestamp: timestamp))
            }
        }
        
        return lines.sorted { $0.timestamp < $1.timestamp }
    }
    
    private func parseTTMLTime(_ timeString: String) -> TimeInterval {
        // TTML 时间格式: "1:23.456" 或 "83.456s" 或 "1:23:45.456"
        let time = timeString.replacingOccurrences(of: "s", with: "")
        
        // 处理 "1:23.456" 格式 (分:秒.毫秒)
        if time.contains(":") {
            let parts = time.components(separatedBy: ":")
            if parts.count == 2 {
                let minutes = Double(parts[0]) ?? 0
                let seconds = Double(parts[1]) ?? 0
                return minutes * 60 + seconds
            } else if parts.count == 3 {
                let hours = Double(parts[0]) ?? 0
                let minutes = Double(parts[1]) ?? 0
                let seconds = Double(parts[2]) ?? 0
                return hours * 3600 + minutes * 60 + seconds
            }
        }
        
        // 处理 "83.456" 格式 (秒.毫秒)
        return Double(time) ?? 0
    }
    
    /// 将内嵌的简体中文翻译应用到原始歌词
    private func applyTranslations(to ttml: String, translations: String) -> String {
        // 翻译格式: <text for="L1"><span>简体歌词</span>...</text>
        // 原始格式: <p xml:id="L1" begin="..." end="...">原文</p>
        
        // 提取所有翻译映射
        var translationMap: [String: String] = [:]
        let textPattern = #"<text\s+for="([^"]+)"[^>]*>(.*?)</text>"#
        
        guard let textRegex = try? NSRegularExpression(pattern: textPattern, options: [.dotMatchesLineSeparators]) else {
            return ttml
        }
        
        let transRange = NSRange(translations.startIndex..., in: translations)
        let textMatches = textRegex.matches(in: translations, range: transRange)
        
        for match in textMatches {
            guard let idRange = Range(match.range(at: 1), in: translations),
                  let contentRange = Range(match.range(at: 2), in: translations) else {
                continue
            }
            
            let lineId = String(translations[idRange])
            var content = String(translations[contentRange])
            
            // 移除 span 标签，只保留文本
            content = content
                .replacingOccurrences(of: #"<span[^>]*>"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "</span>", with: "")
                .replacingOccurrences(of: "\n", with: "")
                .trimmingCharacters(in: .whitespaces)
            
            if !content.isEmpty {
                translationMap[lineId] = content
            }
        }
        
        // 替换原始歌词中的文本
        var result = ttml
        for (lineId, translatedText) in translationMap {
            // 查找并替换对应的 <p> 标签内容
            // 匹配 <p xml:id="L1" ...>原始文本</p>
            let pPattern = #"<p\s+xml:id="\#(lineId)"([^>]*)>.*?</p>"#
            if let pRegex = try? NSRegularExpression(pattern: pPattern, options: [.dotMatchesLineSeparators]) {
                let resultRange = NSRange(result.startIndex..., in: result)
                if let pMatch = pRegex.firstMatch(in: result, range: resultRange) {
                    if let fullMatchRange = Range(pMatch.range(at: 0), in: result),
                       let attrRange = Range(pMatch.range(at: 1), in: result) {
                        let attrs = String(result[attrRange])
                        let newP = "<p xml:id=\"\(lineId)\"\(attrs)>\(translatedText)</p>"
                        result = result.replacingCharacters(in: fullMatchRange, with: newP)
                    }
                }
            }
        }
        
        return result
    }
    
    private func fetchFromLRCLIBBackground(trackName: String, artistName: String, albumName: String?) async -> LyricsResult? {
        print("🎤 Fetching lyrics for: \(trackName) - \(artistName)")
        
        guard let encodedTrack = trackName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let encodedArtist = artistName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            print("🔴 Invalid parameters for LRCLIB")
            return nil
        }
        
        var urlString = "https://lrclib.net/api/get?track_name=\(encodedTrack)&artist_name=\(encodedArtist)"
        
        if let album = albumName, let encodedAlbum = album.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            urlString += "&album_name=\(encodedAlbum)"
        }
        
        print("🌐 LRCLIB URL: \(urlString)")
        
        guard let url = URL(string: urlString) else {
            print("🔴 Invalid URL for LRCLIB")
            return nil
        }
        
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            
            if Task.isCancelled { return nil }
            
            guard let httpResponse = response as? HTTPURLResponse else {
                print("🔴 Invalid HTTP response for LRCLIB")
                return nil
            }
            
            print("📡 LRCLIB HTTP Status: \(httpResponse.statusCode)")
            
            if httpResponse.statusCode == 200 {
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    print("📦 LRCLIB JSON keys: \(json.keys)")
                    
                    if let lyrics = json["syncedLyrics"] as? String, !lyrics.isEmpty {
                        print("🟢 Found synced lyrics from LRCLIB")
                        let parsed = parseLRCBackground(lyrics)
                        return LyricsResult(lyrics: parsed, source: .lrclib)
                    } else if let plainLyrics = json["plainLyrics"] as? String, !plainLyrics.isEmpty {
                        print("🟡 Found plain lyrics from LRCLIB")
                        let parsed = parsePlainLyricsBackground(plainLyrics)
                        return LyricsResult(lyrics: parsed, source: .lrclib)
                    }
                }
            }
            
            print("🔴 No lyrics found from LRCLIB")
            return nil
            
        } catch {
            if !Task.isCancelled {
                print("🔴 LRCLIB Error: \(error.localizedDescription)")
            }
            return nil
        }
    }
    
    private func fetchFromVmyAPIBackground(trackName: String, artistName: String) async -> LyricsResult? {
        let searchQuery = "\(trackName) \(artistName)"
        guard let encodedQuery = searchQuery.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            print("🔴 Invalid parameters for VmyAPI")
            return nil
        }
        
        let urlString = "https://api.52vmy.cn/api/music/lrc?msg=\(encodedQuery)&n=1"
        print("🎵 VmyAPI URL: \(urlString)")
        
        guard let url = URL(string: urlString) else {
            print("🔴 Invalid URL for VmyAPI")
            return nil
        }
        
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            
            if Task.isCancelled { return nil }
            
            guard let httpResponse = response as? HTTPURLResponse,
                  httpResponse.statusCode == 200 else {
                print("🔴 VmyAPI request failed")
                return nil
            }
            
            if let lyricText = String(data: data, encoding: .utf8), !lyricText.isEmpty {
                if lyricText.contains("[") && lyricText.contains("]") {
                    print("🟢 Found VmyAPI lyrics (\(lyricText.count) chars)")
                    let parsed = parseLRCBackground(lyricText)
                    return LyricsResult(lyrics: parsed, source: .vmyApi)
                }
            }
            
            print("🔴 No valid lyrics found from VmyAPI")
            return nil
            
        } catch {
            if !Task.isCancelled {
                print("🔴 VmyAPI error: \(error.localizedDescription)")
            }
            return nil
        }
    }
    
    private func fetchFromKugouAPIBackground(trackName: String, artistName: String) async -> LyricsResult? {
        let searchQuery = "\(trackName) \(artistName)"
        guard let encodedQuery = searchQuery.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            print("🔴 Invalid parameters for KugouAPI")
            return nil
        }
        
        let urlString = "https://api.suyanw.cn/api/kggc.php?msg=\(encodedQuery)&n=1"
        print("🎤 KugouAPI URL: \(urlString)")
        
        guard let url = URL(string: urlString) else {
            print("🔴 Invalid URL for KugouAPI")
            return nil
        }
        
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            
            if Task.isCancelled { 
                print("🔴 KugouAPI task cancelled")
                return nil 
            }
            
            guard let httpResponse = response as? HTTPURLResponse,
                  httpResponse.statusCode == 200 else {
                print("🔴 KugouAPI request failed - status: \((response as? HTTPURLResponse)?.statusCode ?? -1)")
                return nil
            }
            
            // 打印原始响应用于调试
            if let responseString = String(data: data, encoding: .utf8) {
                print("📥 KugouAPI response length: \(responseString.count) chars")
            }
            
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                print("📦 KugouAPI JSON keys: \(json.keys)")
                if let code = json["code"] as? Int {
                    print("📦 KugouAPI code: \(code)")
                }
                if let dataDict = json["data"] as? [String: Any] {
                    print("📦 KugouAPI data keys: \(dataDict.keys)")
                    if let content = dataDict["content"] as? String {
                        print("🟢 KugouAPI content length: \(content.count) chars")
                        let parsed = parseLRCBackground(content)
                        print("🟢 KugouAPI parsed \(parsed.count) lines")
                        if !parsed.isEmpty {
                            return LyricsResult(lyrics: parsed, source: .kugouApi)
                        }
                    } else {
                        print("🔴 KugouAPI no content field")
                    }
                } else {
                    print("🔴 KugouAPI no data field")
                }
            } else {
                print("🔴 KugouAPI JSON parse failed")
            }
            
            print("🔴 No valid lyrics found from KugouAPI")
            return nil
            
        } catch {
            if !Task.isCancelled {
                print("🔴 KugouAPI error: \(error.localizedDescription)")
            }
            return nil
        }
    }
    
    // MARK: - 后台解析方法（不更新 @Published 属性）
    
    private func parseLRCBackground(_ lrcText: String) -> [SyncedLyricLine] {
        var lines: [SyncedLyricLine] = []
        let pattern = #"\[(\d{2}):(\d{2})\.(\d{2,3})\](.*)"#
        
        // 打印前200个字符用于调试
        print("📝 LRC parse input (first 200 chars): \(String(lrcText.prefix(200)))")
        
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            print("🔴 Failed to create LRC regex")
            return lines
        }
        
        let range = NSRange(lrcText.startIndex..., in: lrcText)
        let matches = regex.matches(in: lrcText, range: range)
        print("📝 LRC parse: found \(matches.count) matches in \(lrcText.count) chars")
        
        for match in matches {
            guard let minuteRange = Range(match.range(at: 1), in: lrcText),
                  let secondRange = Range(match.range(at: 2), in: lrcText),
                  let millisecondRange = Range(match.range(at: 3), in: lrcText),
                  let textRange = Range(match.range(at: 4), in: lrcText) else {
                print("🔴 LRC parse: range extraction failed")
                continue
            }
            
            let minutes = Double(lrcText[minuteRange]) ?? 0
            let seconds = Double(lrcText[secondRange]) ?? 0
            var milliseconds = Double(lrcText[millisecondRange]) ?? 0
            
            // 处理毫秒位数不一致的问题
            if lrcText[millisecondRange].count == 2 {
                milliseconds *= 10  // 2位毫秒，需要乘以10
            }
            
            let timestamp = minutes * 60 + seconds + milliseconds / 1000
            let text = String(lrcText[textRange].trimmingCharacters(in: .whitespaces))
            
            if !text.isEmpty {
                lines.append(SyncedLyricLine(text: text, timestamp: timestamp))
            }
        }
        
        print("📝 LRC parse: \(lines.count) valid lines")
        return lines.sorted { $0.timestamp < $1.timestamp }
    }
    
    private func parsePlainLyricsBackground(_ plainText: String) -> [SyncedLyricLine] {
        var lines: [SyncedLyricLine] = []
        var currentTime: TimeInterval = 0
        
        for line in plainText.components(separatedBy: .newlines) {
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)
            if !trimmedLine.isEmpty {
                lines.append(SyncedLyricLine(text: trimmedLine, timestamp: currentTime))
                currentTime += 3.0
            }
        }
        
        return lines
    }
    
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
        let lyrics = parseLRCBackground(lrcContent)
        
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