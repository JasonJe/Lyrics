import SwiftUI
import ServiceManagement

// MARK: - 歌词字体选项
enum LyricsFontOption: String, CaseIterable {
    case simplified = "简体"
    case traditional = "繁体"
}

// MARK: - 显示模式选项
enum DisplayMode: String, CaseIterable {
    case floating = "floating"
    case menubar = "menubar"
    
    var displayName: String {
        switch self {
        case .floating: return "悬浮窗"
        case .menubar: return "菜单栏"
        }
    }
}

struct SettingsView: View {
    // MARK: - 设置存储
    @AppStorage("fontSize") private var fontSize: Double = 20.0
    @AppStorage("windowOpacity") private var windowOpacity: Double = 0.6
    @AppStorage("keepOnTop") private var keepOnTop: Bool = true
    @AppStorage("launchAtLogin") private var launchAtLogin: Bool = false
    @AppStorage("lyricsFontOption") private var lyricsFontOption: String = LyricsFontOption.simplified.rawValue
    @AppStorage("displayMode") private var displayMode: String = DisplayMode.floating.rawValue
    
    // 歌词服务（用于缓存管理）
    @EnvironmentObject var musicManager: MusicManager
    
    // 字体大小选项
    private let fontSizeOptions = [
        (label: "较小", value: 16.0),
        (label: "标准", value: 20.0),
        (label: "较大", value: 26.0)
    ]
    
    @State private var selectedFontSizeIndex: Int = 1
    @State private var selectedFontOption: LyricsFontOption = .simplified
    @State private var selectedDisplayMode: DisplayMode = .floating
    @State private var cacheSize: Int64 = 0
    @State private var cacheCount: Int = 0
    @State private var showClearCacheAlert: Bool = false
    @State private var cachePathDisplay: String = ""
    
    var body: some View {
        VStack(spacing: 0) {
            // 内容区域
            settingsContent
            
            // 底部版本信息
            footerView
        }
        .frame(width: 360, height: 420)
        .background(Color(NSColor.windowBackgroundColor))
        .onAppear {
            // 根据保存的字体大小设置选中索引
            if fontSize <= 16 {
                selectedFontSizeIndex = 0
            } else if fontSize <= 22 {
                selectedFontSizeIndex = 1
            } else {
                selectedFontSizeIndex = 2
            }
            
            // 检查当前登录启动状态
            launchAtLogin = SMAppService.mainApp.status == .enabled
            
            // 加载保存的歌词字体选项
            if let savedOption = LyricsFontOption(rawValue: lyricsFontOption) {
                selectedFontOption = savedOption
            }
            
            // 加载保存的显示模式
            if let savedMode = DisplayMode(rawValue: displayMode) {
                selectedDisplayMode = savedMode
            }
            
            // 加载缓存信息
            updateCacheInfo()
        }
        .onChange(of: launchAtLogin) { _, newValue in
            setLaunchAtLogin(newValue)
        }
        .alert("清除缓存", isPresented: $showClearCacheAlert) {
            Button("取消", role: .cancel) { }
            Button("确认", role: .destructive) {
                clearCache()
            }
        } message: {
            Text("确定要清除所有歌词缓存吗？")
        }
    }
    
    // MARK: - 设置内容
    private var settingsContent: some View {
        VStack(spacing: 16) {
            // MARK: - 通用配置
            Group {
                // 登录时启动
                settingRow(title: "登录时启动") {
                    CustomToggle(isOn: $launchAtLogin)
                }
                
                // 歌词字体
                settingRow(title: "歌词字体") {
                    Picker("", selection: $selectedFontOption) {
                        ForEach(LyricsFontOption.allCases, id: \.self) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 120)
                    .onChange(of: selectedFontOption) { _, newValue in
                        lyricsFontOption = newValue.rawValue
                    }
                }
                
                // 歌词字体大小
                settingRow(title: "歌词字体大小") {
                    Picker("", selection: $selectedFontSizeIndex) {
                        Text("较小").tag(0)
                        Text("标准").tag(1)
                        Text("较大").tag(2)
                    }
                    .pickerStyle(.menu)
                    .frame(width: 80)
                    .onChange(of: selectedFontSizeIndex) { _, newValue in
                        fontSize = fontSizeOptions[newValue].value
                    }
                }
            }
            
            Divider()
                .padding(.horizontal, -20)
            
            // MARK: - 显示模式配置
            // 显示模式
            settingRow(title: "显示模式") {
                Picker("", selection: $selectedDisplayMode) {
                    ForEach(DisplayMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 140)
                .onChange(of: selectedDisplayMode) { _, newValue in
                    displayMode = newValue.rawValue
                    // 切换显示模式
                    NotificationCenter.default.post(name: NSNotification.Name("DisplayModeChanged"), object: nil)
                }
            }
            
            // 悬浮模式专属配置
            if selectedDisplayMode == .floating {
                // 窗口置顶
                settingRow(title: "窗口置顶") {
                    CustomToggle(isOn: $keepOnTop)
                        .onChange(of: keepOnTop) { _, newValue in
                            // 通知 AppDelegate 更新窗口级别
                            NotificationCenter.default.post(name: NSNotification.Name("KeepOnTopChanged"), object: nil)
                        }
                }
                
                // 背景透明度
                settingRow(title: "背景透明度") {
                    HStack(spacing: 8) {
                        Slider(value: $windowOpacity, in: 0.1...1.0)
                            .frame(width: 120)
                            .tint(.blue)
                        Text("\(Int(windowOpacity * 100))%")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .frame(width: 35, alignment: .trailing)
                    }
                }
            }
            
            Divider()
                .padding(.horizontal, -20)
            
            // MARK: - 缓存管理
            VStack(alignment: .leading, spacing: 8) {
                settingRow(title: "歌词缓存") {
                    HStack(spacing: 12) {
                        Text("\(cacheCount) 条 · \(formatCacheSize(cacheSize))")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                        
                        Button("清除") {
                            showClearCacheAlert = true
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(.red)
                        .font(.system(size: 12))
                    }
                }
                
                // 缓存路径配置
                VStack(alignment: .leading, spacing: 4) {
                    Text("存储路径")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    
                    HStack {
                        Text(cachePathDisplay)
                            .font(.system(size: 11))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        
                        Spacer()
                        
                        Button("选择...") {
                            selectCachePath()
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(.blue)
                        .font(.system(size: 11))
                        
                        if musicManager.lyricsService.isUsingCustomCachePath() {
                            Button("重置") {
                                resetCachePath()
                            }
                            .buttonStyle(.plain)
                            .foregroundColor(.orange)
                            .font(.system(size: 11))
                        }
                    }
                }
            }
            
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
    }
    
    // MARK: - 底部版本信息
    private var footerView: some View {
        Text("悬浮歌词 v1.0.0")
            .font(.system(size: 10))
            .foregroundColor(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 16)
    }
    
    // MARK: - 设置行辅助视图
    @ViewBuilder
    private func settingRow<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13))
                .foregroundColor(.primary)
            Spacer()
            content()
        }
    }
    
    // MARK: - 关闭窗口
    private func closeWindow() {
        NSApplication.shared.keyWindow?.close()
    }
    
    // MARK: - 设置登录启动
    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            print("Failed to set launch at login: \(error)")
        }
    }
    
    // MARK: - 缓存管理
    private func updateCacheInfo() {
        cacheSize = musicManager.lyricsService.getCacheSize()
        cacheCount = musicManager.lyricsService.getCacheCount()
        cachePathDisplay = musicManager.lyricsService.getCurrentCachePath()
    }
    
    private func clearCache() {
        musicManager.lyricsService.clearAllCache()
        updateCacheInfo()
    }
    
    private func selectCachePath() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "选择歌词缓存存储位置"
        panel.prompt = "选择"
        
        if panel.runModal() == .OK, let url = panel.url {
            musicManager.lyricsService.setCachePath(url.path)
            updateCacheInfo()
        }
    }
    
    private func resetCachePath() {
        musicManager.lyricsService.resetCachePath()
        updateCacheInfo()
    }
    
    private func formatCacheSize(_ bytes: Int64) -> String {
        if bytes < 1024 {
            return "\(bytes) B"
        } else if bytes < 1024 * 1024 {
            return String(format: "%.1f KB", Double(bytes) / 1024.0)
        } else {
            return String(format: "%.1f MB", Double(bytes) / (1024.0 * 1024.0))
        }
    }
}

// MARK: - 自定义开关组件
struct CustomToggle: View {
    @Binding var isOn: Bool
    
    var body: some View {
        ZStack {
            Capsule()
                .fill(isOn ? Color.green : Color(NSColor.separatorColor))
                .frame(width: 36, height: 20)
            
            Circle()
                .fill(Color.white)
                .frame(width: 16, height: 16)
                .shadow(color: .black.opacity(0.2), radius: 1, x: 0, y: 1)
                .offset(x: isOn ? 8 : -8)
        }
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.2)) {
                isOn.toggle()
            }
        }
    }
}

#Preview {
    SettingsView()
}
