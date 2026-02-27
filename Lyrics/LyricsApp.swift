import SwiftUI

@main
struct LyricsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var appSettings = AppSettings()
    
    // 共享的 MusicManager 实例
    @StateObject private var musicManager = MusicManager()
    
    var body: some Scene {
        // 主歌词窗口 - 仅在悬浮模式下显示
        WindowGroup {
            if appSettings.displayMode == "floating" {
                LyricsView()
                    .frame(width: AppConstants.UI.defaultWindowWidth, height: AppConstants.UI.defaultWindowHeight)
                    .ignoresSafeArea()
                    .background(WindowAccessor())
                    .environmentObject(musicManager)
                    .environmentObject(appSettings)
            } else {
                Color.clear
                    .frame(width: AppConstants.UI.defaultWindowWidth, height: AppConstants.UI.defaultWindowHeight)
            }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultSize(width: AppConstants.UI.defaultWindowWidth, height: AppConstants.UI.defaultWindowHeight)
        
        // 设置窗口 - 使用单例模式避免多开
        Window("设置", id: "settings") {
            SettingsView()
                .environmentObject(musicManager)
                .environmentObject(appSettings)
        }
        .windowStyle(.titleBar)
        .defaultSize(width: AppConstants.UI.settingsWindowWidth, height: AppConstants.UI.settingsWindowHeight)
        .windowResizability(.contentSize)
        
        // 菜单栏 - 始终显示
        MenuBarExtra {
            MenuBarContentView()
                .environmentObject(musicManager)
                .environmentObject(appSettings)
        } label: {
            MenuBarLabelView()
                .environmentObject(musicManager)
                .environmentObject(appSettings)
        }
        .menuBarExtraStyle(.menu)
    }
}

// MARK: - 窗口访问器，用于设置窗口标识符
struct WindowAccessor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                window.identifier = NSUserInterfaceItemIdentifier("lyrics-main-window")
            }
        }
        return view
    }
    
    func updateNSView(_ nsView: NSView, context: Context) {}
}

// MARK: - 菜单栏标签视图
struct MenuBarLabelView: View {
    @EnvironmentObject var musicManager: MusicManager
    @EnvironmentObject var appSettings: AppSettings
    
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "music.note")
            if appSettings.displayMode == "menubar" {
                let text = musicManager.currentLyricText.isEmpty ? musicManager.currentSongTitle : musicManager.currentLyricText
                // 应用繁简转换
                let convertedText = ChineseTextConverter.convert(text, to: appSettings.lyricsFontOption)
                Text(convertedText)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - 菜单栏歌词标签（使用 ObservedObject 确保正确更新）
struct MenuBarLyricsLabel: View {
    @ObservedObject var musicManager: MusicManager
    @EnvironmentObject var appSettings: AppSettings
    
    private let menuBarArtworkSize: CGFloat = 18
    private let maxMenuBarWidth: CGFloat = 280
    
    var body: some View {
        HStack(spacing: 6) {
            let text = musicManager.currentLyricText
            if musicManager.isAppleMusicRunning && !text.isEmpty && text != "等待歌词..." && text != "未找到歌词" {
                // 有歌词时显示歌词+封面
                let convertedText = ChineseTextConverter.convert(text, to: appSettings.lyricsFontOption)
                Text(convertedText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                
                albumArtwork
            } else if musicManager.isAppleMusicRunning {
                // Apple Music 运行中但无歌词，显示歌曲名+封面
                Text(musicManager.currentSongTitle)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                
                albumArtwork
            } else {
                // Apple Music 未运行
                Image(systemName: "music.note")
            }
        }
        .frame(maxWidth: maxMenuBarWidth)
    }
    
    @ViewBuilder
    private var albumArtwork: some View {
        if let artwork = musicManager.artwork {
            Image(nsImage: artwork)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: menuBarArtworkSize, height: menuBarArtworkSize)
                .cornerRadius(3)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.gray.opacity(0.3))
                    .frame(width: menuBarArtworkSize, height: menuBarArtworkSize)
                Image(systemName: "music.note")
                    .font(.system(size: 8))
                    .foregroundColor(.white.opacity(0.5))
            }
        }
    }
}

// MARK: - 菜单栏标题视图
struct MenuBarTitleView: View {
    @EnvironmentObject var musicManager: MusicManager
    @EnvironmentObject var appSettings: AppSettings
    
    // 菜单栏专辑图尺寸
    private let menuBarArtworkSize: CGFloat = 18
    // 固定菜单栏可用宽度
    private let maxMenuBarWidth: CGFloat = 280
    
    var body: some View {
        Group {
            if appSettings.displayMode == "menubar" {
                HStack(spacing: 6) {
                    // 歌词文本
                    let text = musicManager.currentLyricText
                    if musicManager.isAppleMusicRunning && !text.isEmpty && text != "等待歌词..." && text != "未找到歌词" {
                        // 有歌词时显示歌词+封面
                        let convertedText = ChineseTextConverter.convert(text, to: appSettings.lyricsFontOption)
                        Text(convertedText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                        
                        // 专辑封面
                        albumArtwork
                    } else if musicManager.isAppleMusicRunning {
                        // Apple Music 运行中但无歌词，显示歌曲名+封面
                        Text(musicManager.currentSongTitle)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                        
                        // 专辑封面
                        albumArtwork
                    } else {
                        // Apple Music 未运行
                        Image(systemName: "music.note")
                    }
                }
                .frame(maxWidth: maxMenuBarWidth)
            } else {
                Image(systemName: "music.note")
            }
        }
    }
    
    // MARK: - 专辑封面
    @ViewBuilder
    private var albumArtwork: some View {
        if let artwork = musicManager.artwork {
            Image(nsImage: artwork)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: menuBarArtworkSize, height: menuBarArtworkSize)
                .cornerRadius(3)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.gray.opacity(0.3))
                    .frame(width: menuBarArtworkSize, height: menuBarArtworkSize)
                Image(systemName: "music.note")
                    .font(.system(size: 8))
                    .foregroundColor(.white.opacity(0.5))
            }
        }
    }
}

// MARK: - 菜单栏内容视图
struct MenuBarContentView: View {
    @EnvironmentObject var musicManager: MusicManager
    @EnvironmentObject var appSettings: AppSettings
    @Environment(\.openWindow) private var openWindow
    
    var body: some View {
        VStack(spacing: 0) {
            // 显示模式切换
            Button(action: {
                appSettings.displayMode = appSettings.displayMode == "menubar" ? "floating" : "menubar"
                NotificationCenter.default.post(name: NSNotification.Name("DisplayModeChanged"), object: nil)
            }) {
                HStack {
                    Image(systemName: appSettings.displayMode == "menubar" ? "rectangle" : "menubar.rectangle")
                    Text(appSettings.displayMode == "menubar" ? "切换到悬浮模式" : "切换到菜单栏模式")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            
            Divider()
                .padding(.leading, 16)
            
            // 设置
            Button(action: { openSettingsWindow() }) {
                HStack {
                    Image(systemName: "gearshape")
                    Text("设置")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            
            Divider()
                .padding(.leading, 16)
            
            // 退出
            Button(action: { NSApplication.shared.terminate(nil) }) {
                HStack {
                    Image(systemName: "xmark.circle")
                    Text("退出")
                    Spacer()
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: 280)
    }
    
    // MARK: - 打开设置窗口（单例模式，确保聚焦）
    private func openSettingsWindow() {
        // 先尝试查找已存在的设置窗口
        if let existingWindow = NSApplication.shared.windows.first(where: { 
            $0.identifier?.rawValue == "settings-window" 
        }) {
            // 窗口已存在，聚焦到前面
            existingWindow.makeKeyAndOrderFront(nil)
            existingWindow.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
        } else {
            // 窗口不存在，创建新窗口
            openWindow(id: "settings")
            
            // 延迟设置窗口标识符并确保聚焦
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                if let settingsWindow = NSApplication.shared.windows.first(where: { 
                    $0.identifier?.rawValue == "settings" 
                }) {
                    settingsWindow.identifier = NSUserInterfaceItemIdentifier("settings-window")
                    settingsWindow.makeKeyAndOrderFront(nil)
                    settingsWindow.orderFrontRegardless()
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
        }
    }
}

// MARK: - AppDelegate
class AppDelegate: NSObject, NSApplicationDelegate {
    @AppStorage("displayMode") private var displayMode: String = "floating"
    @AppStorage("keepOnTop") private var keepOnTop: Bool = true
    private var modeObserver: NSObjectProtocol?
    private var keepOnTopObserver: NSObjectProtocol?
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        // 延迟设置以确保窗口已创建
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            if self.displayMode == "menubar" {
                // 菜单栏模式：立即隐藏主窗口，防止启动时出现空白窗体
                self.findMainWindow()?.orderOut(nil)
            } else {
                self.setupFloatingWindow()
            }
        }
        
        // 监听显示模式变化
        modeObserver = NotificationCenter.default.addObserver(
            forName: NSNotification.Name("DisplayModeChanged"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleDisplayModeChange()
        }
        
        // 监听窗口置顶设置变化
        keepOnTopObserver = NotificationCenter.default.addObserver(
            forName: NSNotification.Name("KeepOnTopChanged"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.updateWindowLevel()
        }
    }
    
    deinit {
        if let observer = modeObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = keepOnTopObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }
    
    func handleDisplayModeChange() {
        if displayMode == "menubar" {
            // 隐藏主窗口
            if let window = findMainWindow() {
                window.orderOut(nil)
            }
        } else {
            // 显示主窗口
            if let window = findMainWindow() {
                window.makeKeyAndOrderFront(nil)
                // 延迟设置尺寸，确保窗口显示后再应用
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    self.setupFloatingWindow()
                }
            }
        }
    }
    
    func setupFloatingWindow() {
        guard displayMode == "floating", let window = findMainWindow() else { return }
        
        // 设置窗口样式
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        
        // 移除标题栏和所有按钮 - 纯无边框窗口
        window.styleMask = [.borderless]
        window.isMovableByWindowBackground = true // 开启背景拖拽支持
        
        // 禁止调整大小 - 设置相同的 minSize 和 maxSize
        let size = NSSize(width: AppConstants.UI.defaultWindowWidth, height: AppConstants.UI.defaultWindowHeight)
        window.setContentSize(size)
        window.minSize = size
        window.maxSize = size
        
        // 设置窗口置顶 - 根据 keepOnTop 设置
        updateWindowLevel()
        
        // 强制刷新窗口
        window.invalidateShadow()
        
        // 确保窗口在最前面
        window.makeKeyAndOrderFront(nil)
    }
    
    // MARK: - 更新窗口级别
    func updateWindowLevel() {
        guard let window = findMainWindow() else { return }
        
        if keepOnTop {
            // 置顶模式 - 使用最高级别
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)))
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            print("🪟 Window level set to floating (keep on top)")
        } else {
            // 普通模式
            window.level = .normal
            window.collectionBehavior = [.fullScreenAuxiliary]
            print("🪟 Window level set to normal")
        }
    }
    
    // MARK: - 查找主窗口
    private func findMainWindow() -> NSWindow? {
        // 优先通过标识符查找
        if let window = NSApplication.shared.windows.first(where: { 
            $0.identifier?.rawValue == "lyrics-main-window" 
        }) {
            return window
        }
        
        // 备选方案：查找没有标题栏且有 contentView 的窗口
        for window in NSApplication.shared.windows {
            if window.styleMask.contains(.borderless) && 
               window.contentView != nil &&
               !(window.identifier?.rawValue.contains("settings") ?? false) {
                return window
            }
        }
        
        // 最后备选：第一个窗口（通常是主窗口）
        return NSApplication.shared.windows.first
    }
}