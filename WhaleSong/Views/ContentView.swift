import SwiftData
import SwiftUI

/// 主窗口：侧边栏 + 曲目列表 + 底部播放条（右侧可展开播放列表）
struct ContentView: View {
    @State private var selection: SidebarSelection? = .library(.all)
    @State private var isDropTargeted = false
    @State private var playerBarHeight: CGFloat = 96
    @State private var showQueue = false
    @State private var showNowPlaying = false
    @State private var savedChrome: (visibility: NSWindow.TitleVisibility, subtitle: String, toolbar: Bool)?
    @Environment(LibraryImporter.self) private var importer
    @Environment(PlayerController.self) private var player
    @Environment(NowPlayingController.self) private var nowPlaying
    @Environment(AudioSessionController.self) private var audioSession
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openWindow) private var openWindow


    /// 处理访达双击 / Open With 送进来的音频文件：导入后直接播放
    private func handleOpenedFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        Task { @MainActor in
            let tracks = await importer.importFiles(urls)
            guard !tracks.isEmpty else { return }
            player.play(list: tracks, startAt: 0)
        }
    }

    /// 进入播放界面时隐藏顶部工具栏、窗口标题和副标题，退出时恢复
    private func setPlaybackChromeHidden(_ hidden: Bool) {
        let window = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }
            ?? NSApp.keyWindow
        guard let window else { return }

        if hidden {
            if savedChrome == nil {
                savedChrome = (window.titleVisibility, window.subtitle, window.toolbar?.isVisible ?? true)
            }
            window.titleVisibility = .hidden
            window.subtitle = ""
            window.toolbar?.isVisible = false
        } else {
            if let saved = savedChrome {
                window.titleVisibility = saved.visibility
                window.subtitle = saved.subtitle
                window.toolbar?.isVisible = saved.toolbar
            }
            savedChrome = nil
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        if let sel = selection {
            switch sel {
            case .library(.albums):
                AlbumBrowserView { album in
                    selection = .album(album)
                }
                .id(sel.id)
            case .library(.artists):
                ArtistBrowserView { artist in
                    selection = .artist(artist)
                }
                .id(sel.id)
            default:
                TrackListView(
                    selection: sel,
                    onOpenPlaylist: { playlistID in
                        selection = .playlist(playlistID)
                    }
                )
                .id(sel.id)
            }
        } else {
            EmptyStateView(
                title: "选择左侧内容",
                message: "从「我的音乐」或歌单里选择要看的列表。",
                symbol: "sidebar.right",
                actionLabel: nil
            )
        }
    }

    var body: some View {
        NavigationSplitView {
            SidebarView(selection: $selection)
        } detail: {
            HStack(spacing: 0) {
                detailContent
                if showQueue {
                    QueueView(isPresented: $showQueue)
                        .frame(width: 300)
                        .transition(.move(edge: .trailing))
                }
            }
            .animation(.snappy(duration: 0.28), value: showQueue)
        }
        .environment(\.playbackOverlayVisible, showNowPlaying)
        .overlay(alignment: .topTrailing) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(width: 1)
                .frame(maxHeight: .infinity)
                .padding(.trailing, showQueue ? 300 : 0)
                .opacity(showQueue ? 1 : 0)
                .ignoresSafeArea(.container, edges: .top)
                .allowsHitTesting(false)
                .animation(.snappy(duration: 0.28), value: showQueue)
        }
        .overlay(alignment: .trailing) {
            Button {
                showQueue = false
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 52)
                    .modifier(GlassPanelSurface(cornerRadius: 9, interactive: true))
                    .shadow(color: .black.opacity(0.18), radius: 5, x: 0, y: 2)
            }
            .buttonStyle(.plain)
            .help("收起播放列表")
            .accessibilityLabel("收起播放列表")
            .padding(.trailing, showQueue ? 306 : 7)
            .opacity(showQueue ? 1 : 0)
            .allowsHitTesting(showQueue)
            .animation(.snappy(duration: 0.28), value: showQueue)
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                ImportProgressOverlay()
                PlayerBarView(showQueue: $showQueue, showNowPlaying: $showNowPlaying)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .preference(key: PlayerBarHeightPreferenceKey.self, value: proxy.size.height)
                }
            }
        }
        .environment(\.playerBarHeight, playerBarHeight)
        .onPreferenceChange(PlayerBarHeightPreferenceKey.self) { height in
            if height > 0 { playerBarHeight = height }
        }

        .dropDestination(for: URL.self) { urls, _ in
            importer.importURLs(urls)
            return true
        }
        .overlay {
            if isDropTargeted {
                Rectangle()
                    .fill(.tint.opacity(0.1))
                    .allowsHitTesting(false)
            }
        }
        .onAppear {
            // 供 AppDelegate 在「关闭所有窗口后点 Dock 图标」时重建主窗口
            WindowOpener.shared.openMainWindow = { openWindow(id: "main") }
            // 启动前缓存的「用本 App 打开」文件
            handleOpenedFiles(OpenFileCoordinator.shared.take())
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleQueueSidebar)) { _ in
            showQueue.toggle()
        }
        .onReceive(NotificationCenter.default.publisher(for: .showAllTracks)) { _ in
            selection = .library(.all)
        }
        .onReceive(NotificationCenter.default.publisher(for: .openAudioFiles)) { _ in
            handleOpenedFiles(OpenFileCoordinator.shared.take())
        }
        .overlay {
            ZStack {
                if showNowPlaying {
                    NowPlayingView(isPresented: $showNowPlaying)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.opacity)
                }
            }
            .animation(.snappy(duration: 0.25), value: showNowPlaying)
        }
        .onChange(of: showNowPlaying) { _, showing in
            setPlaybackChromeHidden(showing)
        }
        .onDisappear {
            if savedChrome != nil {
                setPlaybackChromeHidden(false)
            }
        }
    }

}

#Preview("主窗口") {
    ContentView()
        .previewEnvironment(currentTrack: true)
        .frame(width: 1100, height: 680)
}
