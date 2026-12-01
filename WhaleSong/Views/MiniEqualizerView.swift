import SwiftUI

/// 队列里“正在播放”的小频谱动画（纯装饰，不接真实音频数据）
struct MiniEqualizerView: View {
    var barCount: Int = 3
    /// 播放中才动，暂停时冻结在当前帧
    var isActive: Bool = true

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isActive)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 1.5) {
                ForEach(0..<barCount, id: \.self) { index in
                    let phase = time * (5.2 + Double(index) * 1.3) + Double(index) * 1.7
                    let level = 0.25 + 0.75 * (0.5 + 0.5 * sin(phase))
                    Capsule()
                        .fill(.tint)
                        .frame(width: 2.5, height: 9 * level + 2)
                }
            }
            .frame(width: 14, height: 12, alignment: .bottom)
        }
        .frame(width: 16, height: 12)
        .allowsHitTesting(false)
    }
}

#Preview("迷你频谱") {
    MiniEqualizerView()
        .padding()
        .tint(.pink)
}
