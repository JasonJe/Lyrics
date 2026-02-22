import SwiftUI
import Combine
import AppKit

struct LyricsView: View {
    @EnvironmentObject var musicManager: MusicManager
    @EnvironmentObject var appSettings: AppSettings
    @State private var isHovering = false
    @Environment(\.openWindow) private var openWindow
    
    // 可用宽度（用于动态调整字体）
    @State private var availableWidth: CGFloat = 300
    
    var body: some View {
        ZStack {
            // 背景层 - 占满整个窗口
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.black.opacity(appSettings.opacity))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.white.opacity(0.1), lineWidth: 0.5)
                )
            
            // 内容层 - 使用 HStack 布局
            HStack(spacing: 8) {
                // 左侧隐式握把（拖拽区）
                DragHandleView()
                
                // 专辑封面
                albumCover
                    .frame(width: AppConstants.UI.artworkSize, height: AppConstants.UI.artworkSize)
                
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
            .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            GeometryReader { geometry in
                Color.clear.onAppear {
                    // 计算歌词可用宽度：总宽度 - 封面 - padding - 按钮
                    availableWidth = geometry.size.width - AppConstants.UI.artworkSize - 12 - 32 - 100
                }
                .onChange(of: geometry.size.width) { _, newWidth in
                    availableWidth = newWidth - AppConstants.UI.artworkSize - 12 - 32 - 100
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
        let baseFontSize = appSettings.fontSize
        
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
    @ViewBuilder
    private var currentLyric: some View {
        if musicManager.isLoadingLyrics {
            // 加载中动画（骨架屏带文字）
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.white.opacity(0.1))
                    .frame(width: 160, height: dynamicFontSize * 1.2)
                    .shimmering()
                Text("正在加载歌词...")
                    .font(.system(size: dynamicFontSize * 0.7, weight: .medium, design: .rounded))
                    .foregroundColor(.white.opacity(0.6))
            }
        } else if musicManager.currentLyricText.isEmpty {
            // 没有歌词并且也没有在加载，显示弱化的默认文本
            Text(musicManager.lyricsNotFound ? "未找到歌词" : "享受音乐...")
                .font(.system(size: dynamicFontSize, weight: .regular, design: .rounded))
                .foregroundColor(.white.opacity(0.4))
                .lineLimit(1)
        } else {
            // 正常显示歌词（已经过后台线程简繁转换）
            Text(musicManager.currentLyricText)
                .font(.system(size: dynamicFontSize, weight: .bold, design: .rounded))
                .foregroundColor(.white)
                .shadow(color: .black.opacity(0.5), radius: 2, x: 0, y: 1)
                .lineLimit(1)
                .truncationMode(.tail)
                .id(musicManager.currentLyricIndex)
                .animation(.easeInOut(duration: 0.3), value: musicManager.currentLyricIndex)
        }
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
    
    @State private var isHovered = false
    @State private var isProcessing = false
    
    var body: some View {
        Button(action: {
            guard !isProcessing else { return }
            isProcessing = true
            action()
            // 防抖延迟
            DispatchQueue.main.asyncAfter(deadline: .now() + AppConstants.Debounce.controlDebounceInterval) {
                isProcessing = false
            }
        }) {
            Image(systemName: iconName)
                .font(.system(size: size, weight: weight))
                .foregroundColor(.white.opacity(isHovered ? 1.0 : opacity))
                .scaleEffect(isHovered ? 1.1 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(isProcessing)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: AppConstants.Animation.fastDuration)) {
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
            action()
            withAnimation(.easeInOut(duration: 0.15)) {
                currentIcon = isPlaying ? "pause.fill" : "play.fill"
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
            .scaleEffect(isHovered ? 1.1 : 1.0)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.1)) {
                isHovered = hovering
            }
        }
        .onAppear {
            currentIcon = isPlaying ? "pause.fill" : "play.fill"
        }
        .onChange(of: isPlaying) { _, newValue in
            withAnimation(.easeInOut(duration: 0.15)) {
                currentIcon = newValue ? "pause.fill" : "play.fill"
            }
        }
    }
}

// MARK: - 隐形拖拽握把视图
struct DragHandleView: View {
    @State private var isHovering = false

    var body: some View {
        ZStack {
            // 大一点的触控区
            Rectangle()
                .fill(Color.clear)
                .contentShape(Rectangle())
            
            // 握把图标
            Image(systemName: "line.3.horizontal")
                .rotationEffect(.degrees(90))
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(.white.opacity(isHovering ? 0.6 : 0.0))
        }
        .frame(width: 10)
        // 允许通过此视图拖动窗口
        .gesture(
            DragGesture()
                .onChanged { _ in
                    if let window = NSApplication.shared.windows.first(where: { $0.identifier?.rawValue == "lyrics-main-window" }) {
                        window.performDrag(with: NSApp.currentEvent!)
                    }
                }
        )
        .onHover { hovering in
            withAnimation(.easeInOut) {
                isHovering = hovering
            }
        }
    }
}

// MARK: - 呼吸加载动画 Extension
extension View {
    func shimmering() -> some View {
        self.modifier(ShimmerModifier())
    }
}

struct ShimmerModifier: ViewModifier {
    @State private var phase: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .overlay(
                GeometryReader { geometry in
                    LinearGradient(
                        gradient: Gradient(stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .white.opacity(0.2), location: 0.5),
                            .init(color: .clear, location: 1)
                        ]),
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: geometry.size.width * 2)
                    .offset(x: -geometry.size.width + geometry.size.width * phase)
                }
            )
            .mask(content)
            .onAppear {
                withAnimation(Animation.linear(duration: 1.5).repeatForever(autoreverses: false)) {
                    phase = 1
                }
            }
    }
}

#Preview {
    LyricsView()
        .frame(width: AppConstants.UI.defaultWindowWidth, height: AppConstants.UI.defaultWindowHeight)
        .background(Color.blue.opacity(0.3))
}
