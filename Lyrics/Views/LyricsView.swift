import SwiftUI
import Combine
import AppKit

struct LyricsView: View {
    @EnvironmentObject var musicManager: MusicManager
    @State private var isHovering = false
    @AppStorage("windowOpacity") private var windowOpacity: Double = 0.6
    @AppStorage("fontSize") private var fontSize: Double = 20.0
    @AppStorage("lyricsFontOption") private var lyricsFontOption: String = "简体"
    @Environment(\.openWindow) private var openWindow
    
    // 可用宽度（用于动态调整字体）
    @State private var availableWidth: CGFloat = 300
    
    var body: some View {
        ZStack {
            // 背景层 - 占满整个窗口
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.black.opacity(windowOpacity))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.white.opacity(0.1), lineWidth: 0.5)
                )
            
            // 内容层 - 使用 HStack 布局
            HStack(spacing: 12) {
                // 专辑封面
                albumCover
                    .frame(width: 44, height: 44)
                
                // 歌曲信息和歌词
                VStack(alignment: .leading, spacing: 2) {
                    songInfo
                    currentLyric
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                
                // 右侧功能按钮区域
                rightControls
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            GeometryReader { geometry in
                Color.clear.onAppear {
                    // 计算歌词可用宽度：总宽度 - 封面 - padding - 按钮
                    availableWidth = geometry.size.width - 44 - 12 - 32 - 100
                }
                .onChange(of: geometry.size.width) { _, newWidth in
                    availableWidth = newWidth - 44 - 12 - 32 - 100
                }
            }
        )
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.2)) {
                self.isHovering = hovering
            }
        }
    }
    
    // MARK: - 动态计算字体大小
    private var dynamicFontSize: CGFloat {
        let lyricText = musicManager.currentLyricText
        let baseFontSize = fontSize
        
        // 使用系统方法计算文本宽度
        let font = NSFont.systemFont(ofSize: baseFontSize, weight: .bold)
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let textSize = (lyricText as NSString).size(withAttributes: attributes)
        
        // 如果文本宽度超过可用宽度，按比例缩小
        if textSize.width > availableWidth && availableWidth > 0 {
            let scale = availableWidth / textSize.width
            return max(baseFontSize * scale, 12) // 最小 12pt
        }
        
        return baseFontSize
    }
    
    // MARK: - 专辑封面组件
    private var albumCover: some View {
        Group {
            if let artwork = musicManager.artwork {
                Image(nsImage: artwork)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                // 默认封面或加载中
                ZStack {
                    Color.gray.opacity(0.3)
                    Image(systemName: "music.note")
                        .foregroundColor(.white.opacity(0.5))
                        .font(.system(size: 16))
                }
            }
        }
        .cornerRadius(8)
        .shadow(color: .black.opacity(0.3), radius: 2, x: 0, y: 1)
    }
    
    // MARK: - 歌曲信息组件
    private var songInfo: some View {
        Group {
            if musicManager.isAppleMusicRunning {
                Text("\(musicManager.currentSongTitle) - \(musicManager.currentArtist)")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.6))
                    .lineLimit(1)
            } else {
                Text("等待 Apple Music 播放...")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.4))
                    .lineLimit(1)
            }
        }
    }
    
    // MARK: - 当前歌词组件
    private var currentLyric: some View {
        Text(convertedLyric)
            .font(.system(size: dynamicFontSize, weight: .bold, design: .rounded))
            .foregroundColor(.white)
            .shadow(color: .black.opacity(0.5), radius: 2, x: 0, y: 1)
            .lineLimit(1)
            .truncationMode(.tail)
            .id(musicManager.currentLyricIndex)
            .animation(.easeInOut(duration: 0.3), value: musicManager.currentLyricIndex)
    }
    
    // MARK: - 转换后的歌词
    private var convertedLyric: String {
        let originalLyric = musicManager.currentLyricText
        return ChineseTextConverter.convert(originalLyric, to: lyricsFontOption)
    }
    
    // MARK: - 右侧控制按钮组件
    @ViewBuilder
    private var rightControls: some View {
        if isHovering {
            HStack(spacing: 12) {
                // 播放控制按钮（带图标切换动画）
                PlayPauseButton(
                    isPlaying: musicManager.isPlaying,
                    action: musicManager.togglePlayPause
                )
                
                // 下一首按钮
                ControlButton(
                    iconName: "forward.fill",
                    action: musicManager.nextTrack
                )
                
                Divider()
                    .frame(height: 16)
                    .background(Color.white.opacity(0.3))
                
                // 设置按钮
                ControlButton(
                    iconName: "gearshape.fill",
                    size: 12,
                    opacity: 0.6,
                    action: openSettings
                )
                
                // 关闭按钮
                ControlButton(
                    iconName: "xmark",
                    size: 10,
                    weight: .bold,
                    opacity: 0.5,
                    action: closeApp
                )
            }
            .transition(.opacity)
        }
    }
    
    // MARK: - 打开设置
    private func openSettings() {
        print("⚙️ Opening settings...")
        
        // 检查设置窗口是否已经打开
        if let settingsWindow = NSApplication.shared.windows.first(where: { 
            $0.identifier?.rawValue.contains("settings") == true 
        }) {
            // 如果已打开，将其置前
            settingsWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            // 否则打开新窗口
            openWindow(id: "settings")
        }
    }
    
    // MARK: - 关闭应用
    private func closeApp() {
        NSApplication.shared.terminate(nil)
    }
}

// MARK: - 带动画效果的控制按钮
struct ControlButton: View {
    let iconName: String
    var size: CGFloat = 14
    var weight: Font.Weight = .regular
    var opacity: Double = 0.8
    let action: () -> Void
    
    @State private var isPressed = false
    @State private var isHovered = false
    
    var body: some View {
        Button(action: {
            // 点击动画
            withAnimation(.easeInOut(duration: 0.1)) {
                isPressed = true
            }
            
            // 延迟执行动作
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                action()
                withAnimation(.easeInOut(duration: 0.1)) {
                    isPressed = false
                }
            }
        }) {
            Image(systemName: iconName)
                .font(.system(size: size, weight: weight))
                .foregroundColor(.white.opacity(isHovered ? 1.0 : opacity))
                .scaleEffect(isPressed ? 0.8 : (isHovered ? 1.1 : 1.0))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
    }
}

// MARK: - 播放状态按钮（带图标切换动画）
struct PlayPauseButton: View {
    let isPlaying: Bool
    let action: () -> Void
    
    @State private var isPressed = false
    @State private var isHovered = false
    @State private var currentIcon: String = "play.fill"
    
    var body: some View {
        Button(action: {
            // 点击动画
            withAnimation(.easeInOut(duration: 0.1)) {
                isPressed = true
            }
            
            // 延迟执行动作
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                action()
                withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) {
                    isPressed = false
                    currentIcon = isPlaying ? "pause.fill" : "play.fill"
                }
            }
        }) {
            ZStack {
                // 播放图标
                Image(systemName: "play.fill")
                    .font(.system(size: 14))
                    .foregroundColor(.white.opacity(isHovered ? 1.0 : 0.8))
                    .scaleEffect(currentIcon == "play.fill" ? 1.0 : 0.0)
                    .opacity(currentIcon == "play.fill" ? 1.0 : 0.0)
                
                // 暂停图标
                Image(systemName: "pause.fill")
                    .font(.system(size: 14))
                    .foregroundColor(.white.opacity(isHovered ? 1.0 : 0.8))
                    .scaleEffect(currentIcon == "pause.fill" ? 1.0 : 0.0)
                    .opacity(currentIcon == "pause.fill" ? 1.0 : 0.0)
            }
            .scaleEffect(isPressed ? 0.8 : (isHovered ? 1.1 : 1.0))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
        .onAppear {
            currentIcon = isPlaying ? "pause.fill" : "play.fill"
        }
        .onChange(of: isPlaying) { _, newValue in
            withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) {
                currentIcon = newValue ? "pause.fill" : "play.fill"
            }
        }
    }
}

#Preview {
    LyricsView()
        .frame(width: 420, height: 68)
        .background(Color.blue.opacity(0.3))
}
