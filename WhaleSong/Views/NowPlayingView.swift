import AppKit
import SwiftUI

/// 占满窗口的「正在播放」界面：点击底部播放条封面进入
struct NowPlayingView: View {
    @Environment(PlayerController.self) private var player
    @Binding var isPresented: Bool
    @State private var showQueue = false

    @State private var auroraPalette = ArtworkPalette.fallback
    @State private var escapeMonitor: Any?
    @State private var clickMonitor: Any?
    @State private var closeVisible = false
    @State private var isFullscreen = false
    @State private var fullscreenObservers: [NSObjectProtocol] = []
    @State private var closeHideTask: Task<Void, Never>?
    @State private var controlsVisible = true
    @State private var controlsHideTask: Task<Void, Never>?
    @AppStorage(SpectrumStyle.defaultsKey) private var spectrumStyleRaw = SpectrumStyle.defaultStyle.rawValue
    @AppStorage(ArtworkPlaceholderStyle.defaultsKey) private var placeholderStyleRaw =
        ArtworkPlaceholderStyle.defaultStyle.rawValue

    private var accentColor: Color {
        auroraPalette.first ?? .accentColor
    }

    /// 有封面时取封面主色；没有封面且用首字符占位时，用同一套占位色做极光
    private func updateAuroraPalette() {
        guard let track = player.currentTrack else {
            auroraPalette = ArtworkPalette.fallback
            return
        }
        if let data = track.artworkData, !data.isEmpty {
            auroraPalette = ArtworkPalette.palette(for: data)
        } else if ArtworkPlaceholderStyle(rawValue: placeholderStyleRaw) == .initial {
            auroraPalette = ArtworkPlaceholder.colors(for: track.artworkPlaceholderSeed)
        } else {
            auroraPalette = ArtworkPalette.fallback
        }
    }

    private var currentStyle: SpectrumStyle {
        SpectrumStyle(rawValue: spectrumStyleRaw) ?? SpectrumStyle.defaultStyle
    }
    @State private var breathingIntensity: Double = 1

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                if player.currentTrack == nil {
                    emptyState
                } else {
                    content
                        .overlay(alignment: .top) {
                            // MARK: - 关闭按钮
                            closeButton
                                // 非全屏时内容已在标题栏下方，不需要额外留白；全屏时贴屏幕顶边，留出一点间距
                                .padding(.top, isFullscreen ? 16 : 0)
                                .animation(.easeInOut(duration: 0.28), value: isFullscreen)
                                .opacity(closeVisible ? 1 : 0)
                                .allowsHitTesting(closeVisible)
                        }
                }
                if showQueue {
                    NowPlayingQueueView(isPresented: $showQueue)
                        .frame(width: 320)
                        .transition(.move(edge: .trailing))
                }
            }
            .animation(.snappy(duration: 0.28), value: showQueue)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(accentColor)
        .background {
            background
                .ignoresSafeArea()
        }
        .overlay(alignment: .trailing) {
            Group {
                if showQueue {
                    Button {
                        showQueue = false
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 18, height: 52)
                            .modifier(GlassPanelSurface(cornerRadius: 9, interactive: true))
                    }
                    .buttonStyle(.plain)
                    .help("收起播放列表")
                    .accessibilityLabel("收起播放列表")
                    .padding(.trailing, 327)
                    .transition(.move(edge: .trailing))
                }
            }
            .animation(.snappy(duration: 0.28), value: showQueue)
        }
        .overlay(alignment: .topTrailing) {
            Group {
                if showQueue {
                    Rectangle()
                        .fill(Color(nsColor: .separatorColor))
                        .frame(width: 1)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(.trailing, 320)
                        .ignoresSafeArea(.container, edges: .top)
                        .allowsHitTesting(false)
                        .transition(.move(edge: .trailing))
                }
            }
            // 和面板使用同一条曲线/时长，保证线条与面板同步滑入滑出
            .animation(.snappy(duration: 0.28), value: showQueue)
        }
        .onContinuousHover { phase in
            guard case .active = phase else { return }
            revealCloseButton()
            revealControls()
        }
        .onChange(of: player.currentTrack?.uid) { _, _ in
            updateAuroraPalette()
        }
        .onChange(of: placeholderStyleRaw) { _, _ in
            updateAuroraPalette()
        }
        .onAppear {
            updateAuroraPalette()
            breathingIntensity = player.isPlaying ? 1 : 0

            let mainWindow = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }
            mainWindow?.acceptsMouseMovedEvents = true
            isFullscreen = mainWindow?.styleMask.contains(.fullScreen) == true
            if let mainWindow {
                for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
                    let token = NotificationCenter.default.addObserver(forName: name, object: mainWindow, queue: .main) { _ in
                        Task { @MainActor in
                            isFullscreen = mainWindow.styleMask.contains(.fullScreen)
                        }
                    }
                    fullscreenObservers.append(token)
                }
            }

            escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard event.keyCode == 53 else { return event }
                if let window = NSApp.keyWindow, window.styleMask.contains(.fullScreen) {
                    window.toggleFullScreen(nil)
                    return nil
                }
                if showQueue {
                    showQueue = false
                } else {
                    isPresented = false
                }
                return nil
            }
            clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { event in
                if let mainWindow, event.window === mainWindow {
                    revealCloseButton()
                    revealControls()
                }
                return event
            }

            revealCloseButton()
            revealControls()
        }
        .onDisappear {
            escapeMonitor.map { NSEvent.removeMonitor($0) }
            escapeMonitor = nil
            clickMonitor.map { NSEvent.removeMonitor($0) }
            clickMonitor = nil
            closeHideTask?.cancel()
            closeHideTask = nil
            controlsHideTask?.cancel()
            controlsHideTask = nil
            fullscreenObservers.forEach { NotificationCenter.default.removeObserver($0) }
            fullscreenObservers.removeAll()
        }
        .onChange(of: player.isPlaying) { _, playing in
            withAnimation(.easeInOut(duration: 1.2)) {
                breathingIntensity = playing ? 1 : 0
            }
        }
        .onTapGesture {
            showQueue = false
        }
    }

    private var closeButton: some View {
        Button {
            isPresented = false
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .modifier(GlassCircleButton())
        }
        .buttonStyle(.plain)
        .help("关闭播放界面")
        .accessibilityLabel("关闭")
    }

    /// 鼠标移动时显示关闭按钮，停止移动 1 秒后自动隐藏
    private func revealCloseButton() {
        closeHideTask?.cancel()
        if !closeVisible {
            withAnimation(.easeInOut(duration: 0.18)) { closeVisible = true }
        }
        closeHideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.3)) { closeVisible = false }
        }
    }

    /// 鼠标停止移动 5 秒后隐藏进度条和播放控制；再次移动时恢复
    private func revealControls() {
        controlsHideTask?.cancel()
        if !controlsVisible {
            withAnimation(.easeInOut(duration: 0.28)) { controlsVisible = true }
        }
        controlsHideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.32)) { controlsVisible = false }
        }
    }

    // MARK: - 背景

    private var background: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            if let data = player.currentTrack?.artworkData, let image = NSImage(data: data) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 80)
                    .opacity(0.35)
            }
            Rectangle()
                .fill(.ultraThinMaterial)
            auroraGlow
            breathingGlow
        }
    }

    /// 双层反向旋转的极光，让背景持续流动
    private var auroraGlow: some View {
        ZStack {
            TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { context in
                let time = context.date.timeIntervalSinceReferenceDate
                let angle = Angle.degrees((time * 9).truncatingRemainder(dividingBy: 360))
                AngularGradient(
                    colors: [
                        auroraPalette[0].opacity(0.95),
                        auroraPalette[1].opacity(0.75),
                        auroraPalette[2].opacity(0.90),
                        auroraPalette[0].opacity(0.95)
                    ],
                    center: .center,
                    angle: angle
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .blur(radius: 70)
                .scaleEffect(1.4)
                .opacity(0.55)
            }

            TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { context in
                let time = context.date.timeIntervalSinceReferenceDate
                let angle = Angle.degrees(-(time * 5).truncatingRemainder(dividingBy: 360))
                AngularGradient(
                    colors: [
                        auroraPalette[2].opacity(0.65),
                        Color.clear,
                        auroraPalette[1].opacity(0.60),
                        Color.clear,
                        auroraPalette[2].opacity(0.65)
                    ],
                    center: .center,
                    angle: angle
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .blur(radius: 100)
                .scaleEffect(1.8)
                .opacity(0.4)
            }
        }
        .compositingGroup()
        .allowsHitTesting(false)
    }

    /// 随播放状态呼吸的径向光：播放时脉动，暂停时保持低亮度
    private var breathingGlow: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let pulse = 0.5 + 0.5 * sin(time * 1.6)
            let wave = (0.35 + 0.65 * pulse) * breathingIntensity
            RadialGradient(
                colors: [
                    auroraPalette[2].opacity(0.55),
                    auroraPalette[0].opacity(0.35),
                    Color.clear
                ],
                center: UnitPoint(x: 0.5, y: 0.62),
                startRadius: 0,
                endRadius: 520
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .blur(radius: 50)
            .scaleEffect(0.9 + 0.14 * wave)
            .opacity(0.06 + 0.32 * wave)
            .compositingGroup()
            .allowsHitTesting(false)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Spacer()
            ContentUnavailableView {
                Label("未在播放", systemImage: "music.note")
            } description: {
                Text("双击歌曲开始播放后，这里会显示正在播放的内容。")
            }
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 主体

    private var content: some View {
        GeometryReader { proxy in
            let artSide = min(300, max(140, proxy.size.height * 0.42))
            VStack(spacing: 18) {
                Spacer(minLength: 0)
                ArtworkImage(data: player.currentTrack?.artworkData, size: artSide, title: player.currentTrack?.artworkPlaceholderSeed ?? "")
                    // 先裁剪封面，再挂背景，否则外圈的环形频谱会被一起裁进封面区域
                    // 环形频谱样式下封面也改成圆形，和射线呼应
                    .clipShape(
                        currentStyle == .radial
                            ? AnyShape(Circle())
                            : AnyShape(RoundedRectangle(cornerRadius: artSide * 0.12, style: .continuous))
                    )
                    .background {
                        ZStack {
                            artworkHalo(side: artSide)
                            if currentStyle == .radial {
                                RadialSpectrumView(
                                    analyzer: player.spectrum,
                                    palette: auroraPalette,
                                    side: artSide
                                )
                            }
                        }
                    }
                    .shadow(color: .black.opacity(0.25), radius: 30, y: 12)
                titles
                    // 环形频谱会向封面外扩散，标题区域多留一点呼吸空间
                    .padding(.top, currentStyle == .radial ? 44 : 0)
                    .padding(.bottom, currentStyle == .radial ? 22 : 0)
                if currentStyle != .radial {
                    SpectrumView(
                        analyzer: player.spectrum,
                        palette: auroraPalette,
                        style: currentStyle
                    )
                    .frame(maxWidth: 520)
                    .padding(.top, 4)
                }
                if controlsVisible {
                    VStack(spacing: 18) {
                        progressBar
                        transport
                    }
                    // 控制区退出布局后，上方的封面/信息/频谱会重新居中
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 40)
            .padding(.vertical, 16)
            .animation(.easeInOut(duration: 0.32), value: controlsVisible)
            .contextMenu {
                Picker("频谱样式", selection: $spectrumStyleRaw) {
                    ForEach(SpectrumStyle.allCases) { style in
                        Label(style.label, systemImage: style.symbol).tag(style.rawValue)
                    }
                }
            }
        }
    }

    /// 封面背后的呼吸光晕
    private func artworkHalo(side: CGFloat) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let pulse = 0.5 + 0.5 * sin(time * 1.2)
            // 光晕本身持续呼吸，播放/暂停只平滑地改变强度，避免相位跳变导致颜色突变
            let intensity = 0.45 + 0.55 * breathingIntensity
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color.pink.opacity(0.55), Color.purple.opacity(0.25), .clear],
                        center: .center,
                        startRadius: 0,
                        endRadius: side * 0.9
                    )
                )
                .frame(width: side * 1.6, height: side * 1.6)
                .blur(radius: 40)
                .scaleEffect(0.95 + 0.10 * pulse * intensity)
                .opacity((0.35 + 0.30 * pulse) * intensity)
                .blendMode(.plusLighter)
        }
        .compositingGroup()
        .allowsHitTesting(false)
    }

    private var titles: some View {
        VStack(spacing: 4) {
            Text(player.currentTrack?.displayTitle ?? "")
                .font(.title2)
                .fontWeight(.semibold)
                .lineLimit(1)
            Text(player.currentTrack?.displayArtist ?? "")
                .font(.title3)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if let album = player.currentTrack?.album, !album.isEmpty {
                Text(album)
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 520)
    }

    private var progressBar: some View {
        HStack(spacing: 10) {
            Text(TimeFormatting.string(player.currentTime))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)

            Slider(
                value: Binding(
                    get: { player.currentTime },
                    set: { player.seek($0) }
                ),
                in: 0...max(player.duration, 1)
            )

            Text(TimeFormatting.string(player.duration))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
        }
        .frame(maxWidth: 520)
    }
    
    // MARK: - 播放控制按钮

    private var transport: some View {
        HStack(spacing: 12) {
            
            // MARK: - 收藏
            Button(action: player.toggleFavorite) {
                Image(systemName: isFavorite ? "heart.fill" : "heart")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isFavorite ? AnyShapeStyle(.pink) : AnyShapeStyle(.secondary))
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
                    .modifier(GlassCircleButton())
            }
            .buttonStyle(.plain)
            .help(String(localized: isFavorite ? "取消收藏" : "收藏"))
            .accessibilityLabel(isFavorite ? "取消收藏" : "收藏")

            // MARK: - 随机播放
            Button(action: player.toggleShuffle) {
                Image(systemName: "shuffle")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(player.isShuffled ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
                    .modifier(GlassCircleButton())
            }
            .buttonStyle(.plain)
            .help("随机播放")

            // MARK: - 上一首
            Button(action: player.playPrevious) {
                Image(systemName: "backward.fill")
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 46, height: 46)
                    .contentShape(Circle())
                    .modifier(GlassCircleButton())
            }
            .buttonStyle(.plain)
            .help("上一首")

            // MARK: - 播放/暂停
            Button(action: player.togglePlay) {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 32, weight: .medium))
                    .frame(width: 64, height: 64)
                    .contentShape(Circle())
                    .modifier(GlassCircleButton())
            }
            .buttonStyle(.plain)
            .help("播放 / 暂停")

            // MARK: - 下一首
            Button(action: player.playNext) {
                Image(systemName: "forward.fill")
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 46, height: 46)
                    .contentShape(Circle())
                    .modifier(GlassCircleButton())
            }
            .buttonStyle(.plain)
            .help("下一首")

            // MARK: - 循环模式
            Button(action: player.cycleRepeat) {
                Image(systemName: player.repeatMode.symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(player.repeatMode == .none ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
                    .modifier(GlassCircleButton())
            }
            .buttonStyle(.plain)
            .help("循环模式")

            // MARK: - 播放列表
            Button {
                showQueue.toggle()
            } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
                    .modifier(GlassCircleButton())
            }
            .buttonStyle(.plain)
            .help(String(localized: showQueue ? "隐藏播放列表" : "显示播放列表"))
            .accessibilityLabel("播放列表")
        }
    }

    private var isFavorite: Bool {
        player.currentTrack?.isFavorite == true
    }
}

#Preview("播放界面") {
    NowPlayingView(isPresented: .constant(true))
        .previewEnvironment(currentTrack: true)
        .frame(width: 1000, height: 700)
}

/// 关闭按钮的液态玻璃圆形外观（旧系统回退到系统材质）
private struct GlassCircleButton: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: .circle)
        } else {
            content.background(.regularMaterial, in: Circle())
        }
    }
}
