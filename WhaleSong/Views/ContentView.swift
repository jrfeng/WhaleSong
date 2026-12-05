import AppKit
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

    /// 结束搜索框编辑前先丢弃 IME 的未上屏标记文本，避免 SearchTextView
    /// 在 resignFirstResponder / 窗口关闭时抛出 NSRangeException。
    private func discardSearchComposition(in window: NSWindow) {
        guard let textView = window.firstResponder as? NSTextView else { return }
        textView.inputContext?.discardMarkedText()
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
            // 搜索框仍在编辑时直接移除工具栏，AppKit 会在 endEditing
            // 过程中抛 NSRangeException；先结束编辑再隐藏工具栏。
            if window.firstResponder is NSTextView {
                discardSearchComposition(in: window)
                window.makeFirstResponder(nil)
            }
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
            case .library(.artists):
                ArtistBrowserView { artist in
                    selection = .artist(artist)
                }
            default:
                TrackListView(
                    selection: sel,
                    onOpenPlaylist: { playlistID in
                        selection = .playlist(playlistID)
                    },
                    onBack: {
                        switch sel {
                        case .album: selection = .library(.albums)
                        case .artist: selection = .library(.artists)
                        default: break
                        }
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

    /// 队列展开/收起会触发布局和工具栏更新；搜索框仍在编辑时先让搜索框退出编辑。
    /// 如果和布局变化放在同一个 runloop，AppKit 的 NSSearchField endEditing 会抛 NSRangeException；
    /// 因此把退出编辑和切换拆到后续两个 runloop。
    private func setQueueVisibility(_ newValue: Bool) {
        guard newValue != showQueue else { return }
        let window = NSApp.keyWindow
            ?? NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }
        guard let window, window.firstResponder is NSTextView else {
            showQueue = newValue
            return
        }

        DispatchQueue.main.async {
            if window.firstResponder is NSTextView {
                discardSearchComposition(in: window)
                window.makeFirstResponder(nil)
            }
            DispatchQueue.main.async {
                showQueue = newValue
            }
        }
    }

    private var queueBinding: Binding<Bool> {
        Binding(
            get: { showQueue },
            set: { setQueueVisibility($0) }
        )
    }

    var body: some View {
        NavigationSplitView {
            SidebarView(selection: $selection)
        } detail: {
            HStack(spacing: 0) {
                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if showQueue {
                    QueueView(isPresented: queueBinding)
                        .frame(width: 300)
                        .transition(.move(edge: .trailing))
                }
            }
            .animation(.snappy(duration: 0.28), value: showQueue)
        }
        .environment(\.playbackOverlayVisible, showNowPlaying)
        // 队列侧栏没有系统分隔线，这里用 1pt 覆盖层补一条。
        // 300 必须与下方 QueueView.frame(width:) 一致，否则线会偏离队列左边缘。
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
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                ImportProgressOverlay()
                PlayerBarView(showQueue: queueBinding, showNowPlaying: $showNowPlaying)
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
        .onReceive(NotificationCenter.default.publisher(for: .toggleQueueSidebar)) { _ in
            queueBinding.wrappedValue.toggle()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { notification in
            guard let window = notification.object as? NSWindow,
                  window.identifier?.rawValue.hasPrefix("main") == true else { return }
            discardSearchComposition(in: window)
        }
        .onReceive(NotificationCenter.default.publisher(for: .showAllTracks)) { _ in
            selection = .library(.all)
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
        .task {
            // 首次界面出现后再做全库丢失扫描和封面补齐，避免阻塞启动首帧；
            // 窗口重建时不再重复执行。
            await importer.runStartupMaintenance()
        }
        .onAppear {
            // 窗口关闭后从 Dock 重新打开时，SwiftUI 会保留 showNowPlaying，
            // 但新窗口的工具栏是显示的；这里重新应用播放界面的 chrome 状态。
            guard showNowPlaying else { return }
            DispatchQueue.main.async {
                setPlaybackChromeHidden(true)
            }
        }
        .onChange(of: showNowPlaying) { _, showing in
            setPlaybackChromeHidden(showing)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
            guard showNowPlaying,
                  let window = notification.object as? NSWindow,
                  window.identifier?.rawValue.hasPrefix("main") == true else { return }
            setPlaybackChromeHidden(true)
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
