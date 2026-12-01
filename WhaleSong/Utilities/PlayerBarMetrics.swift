import SwiftUI

/// 底部悬浮播放条的高度（由 ContentView 测量后注入）。
/// 列表在末尾预留这段高度，最后一行就能滚动到播放条上方，同时内容仍然从玻璃下面滚过。
private struct PlayerBarHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat = 96
}

extension EnvironmentValues {
    var playerBarHeight: CGFloat {
        get { self[PlayerBarHeightKey.self] }
        set { self[PlayerBarHeightKey.self] = newValue }
    }
}

/// 测量播放条高度用的 PreferenceKey
struct PlayerBarHeightPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// 列表末尾的透明占位行：让最后几行可以滚到悬浮播放条上方
struct ListBottomSpacer: View {
    @Environment(\.playerBarHeight) private var playerBarHeight

    var body: some View {
        Color.clear
            .frame(height: playerBarHeight + 12)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .selectionDisabled()
            .accessibilityHidden(true)
    }
}

extension Notification.Name {
    /// 菜单命令：显示 / 隐藏右侧播放列表
    static let toggleQueueSidebar = Notification.Name("WhaleSong.toggleQueueSidebar")
}

extension Notification.Name {
    /// 菜单/空状态：切到「全部曲目」
    static let showAllTracks = Notification.Name("WhaleSong.showAllTracks")
}
