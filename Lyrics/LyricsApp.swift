import SwiftUI

@main
struct LyricsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @AppStorage("displayMode") private var displayMode: String = "floating" // floating 或 menubar
    
    // 共享的 MusicManager 实例
    @StateObject private var musicManager = MusicManager()
    
    var body: some Scene {
        // 主歌词窗口 - 仅在悬浮模式下显示
        WindowGroup {
            if displayMode == "floating" {
                LyricsView()
                    .ignoresSafeArea()
                    .background(WindowAccessor())
                    .environmentObject(musicManager)
            } else {
                EmptyView()
            }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultSize(width: 630, height: 68)
        
        // 设置窗口
        WindowGroup(id: "settings") {
            SettingsView()
                .environmentObject(musicManager)
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 360, height: 300)
        .windowResizability(.contentSize)
        
        // 菜单栏模式 - 根据模式显示不同内容
        MenuBarExtra {
            MenuBarContentView()
                .environmentObject(musicManager)
        } label: {
            MenuBarTitleView()
                .environmentObject(musicManager)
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

// MARK: - 菜单栏标题视图
struct MenuBarTitleView: View {
    @EnvironmentObject var musicManager: MusicManager
    @AppStorage("displayMode") private var displayMode: String = "floating"
    @AppStorage("lyricsFontOption") private var lyricsFontOption: String = "简体"
    
    // 固定菜单栏可用宽度
    private let maxMenuBarWidth: CGFloat = 250
    
    var body: some View {
        Group {
            if displayMode == "menubar" {
                let text = musicManager.currentLyricText
                if text.isEmpty || text == "等待歌词..." || text == "未找到歌词" {
                    Image(systemName: "music.note")
                } else {
                    // 简繁转换
                    let convertedText = ChineseTextConverter.convert(text, to: lyricsFontOption)
                    Text(convertedText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .frame(maxWidth: maxMenuBarWidth)
                }
            } else {
                Image(systemName: "music.note")
            }
        }
    }
}

// MARK: - 菜单栏内容视图
struct MenuBarContentView: View {
    @EnvironmentObject var musicManager: MusicManager
    @AppStorage("displayMode") private var displayMode: String = "floating"
    @Environment(\.openWindow) private var openWindow
    
    var body: some View {
        VStack(spacing: 0) {
            // 显示模式切换
            Button(action: {
                displayMode = displayMode == "menubar" ? "floating" : "menubar"
                NotificationCenter.default.post(name: NSNotification.Name("DisplayModeChanged"), object: nil)
            }) {
                HStack {
                    Image(systemName: displayMode == "menubar" ? "rectangle" : "menubar.rectangle")
                    Text(displayMode == "menubar" ? "切换到悬浮模式" : "切换到菜单栏模式")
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
            Button(action: { openWindow(id: "settings") }) {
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
}

// MARK: - AppDelegate
class AppDelegate: NSObject, NSApplicationDelegate {
    @AppStorage("displayMode") private var displayMode: String = "floating"
    @AppStorage("keepOnTop") private var keepOnTop: Bool = true
    private var modeObserver: NSObjectProtocol?
    private var keepOnTopObserver: NSObjectProtocol?
    
    // 固定窗口尺寸
    private let windowWidth: CGFloat = 630
    private let windowHeight: CGFloat = 68
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        // 延迟设置以确保窗口已创建
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            self.setupFloatingWindow()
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
        window.isMovableByWindowBackground = true
        
        // 禁止调整大小 - 设置相同的 minSize 和 maxSize
        let size = NSSize(width: windowWidth, height: windowHeight)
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