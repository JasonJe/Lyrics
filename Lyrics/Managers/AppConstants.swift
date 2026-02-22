import Foundation
import CoreGraphics

/// 应用常量
enum AppConstants {
    
    // MARK: - 缓存配置
    enum Cache {
        /// 缓存过期天数
        static let expirationDays = 90
        
        /// 缓存过期时间间隔（秒）
        static var expirationInterval: TimeInterval {
            TimeInterval(expirationDays * 24 * 60 * 60)
        }
    }
    
    // MARK: - UI 配置
    enum UI {
        /// 专辑封面尺寸
        static let artworkSize: CGFloat = 44
        
        /// 专辑封面圆角
        static let artworkCornerRadius: CGFloat = 8
        
        /// 窗口默认宽度
        static let defaultWindowWidth: CGFloat = 480
        
        /// 窗口默认高度
        static let defaultWindowHeight: CGFloat = 68
        
        /// 设置窗口宽度
        static let settingsWindowWidth: CGFloat = 360
        
        /// 设置窗口高度
        static let settingsWindowHeight: CGFloat = 520
        
        /// 菜单栏最大宽度
        static let maxMenuBarWidth: CGFloat = 250
        
        /// 控制按钮默认尺寸
        static let controlButtonSize: CGFloat = 14
        
        /// 关闭按钮尺寸
        static let closeButtonSize: CGFloat = 10
    }
    
    // MARK: - 音乐轮询配置
    enum Music {
        /// AppleScript 轮询间隔（秒）
        static let pollingInterval: TimeInterval = 1.0
        
        /// 歌词位置更新间隔（秒）
        static let lyricsUpdateInterval: TimeInterval = 0.5
        
        /// AppleScript 超时时间（秒）
        static let appleScriptTimeout: TimeInterval = 3.0
        
        /// AppleScript 短超时时间（秒）
        static let appleScriptShortTimeout: TimeInterval = 2.0
    }
    
    // MARK: - 网络配置
    enum Network {
        /// 请求超时时间（秒）
        static let requestTimeout: TimeInterval = 15
        
        /// 资源超时时间（秒）
        static let resourceTimeout: TimeInterval = 30
    }
    
    // MARK: - 动画配置
    enum Animation {
        /// 默认动画时长
        static let defaultDuration: Double = 0.2
        
        /// 快速动画时长
        static let fastDuration: Double = 0.1
        
        /// 图标切换动画时长
        static let iconTransitionDuration: Double = 0.15
        
        /// 歌词切换动画时长
        static let lyricsTransitionDuration: Double = 0.3
    }
    
    // MARK: - 防抖配置
    enum Debounce {
        /// 播放控制防抖间隔（秒）
        static let controlDebounceInterval: Double = 0.5
    }
}

// MARK: - AppSettings
import SwiftUI

/// 应用设置管理
class AppSettings: ObservableObject {
    @AppStorage("fontSize") var fontSize: Double = 20.0
    @AppStorage("windowOpacity") var opacity: Double = 0.6
    @AppStorage("lyricsFontOption") var lyricsFontOption: String = "简体"
    @AppStorage("displayMode") var displayMode: String = "floating"
    @AppStorage("keepOnTop") var keepOnTop: Bool = true
    @AppStorage("launchAtLogin") var launchAtLogin: Bool = false
    
    // Apple Music API 配置
    @AppStorage("appleMusicBearerToken") var appleMusicBearerToken: String = ""
    @AppStorage("appleMusicMediaUserToken") var appleMusicMediaUserToken: String = ""
    @AppStorage("appleMusicStorefront") var appleMusicStorefront: String = "cn"
}
