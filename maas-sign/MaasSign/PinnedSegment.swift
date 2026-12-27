import SwiftUI

/// 应用页三段标题。
let appSegmentTitles = ["未签名", "已签名", "批量"]

/// 由两个测量值推出「是否已吸顶」；缺值时保持原状态。
func segmentPinned(_ metrics: [Int: CGFloat], fallback: Bool) -> Bool {
    guard let bottom = metrics[0], let top = metrics[1] else { return fallback }
    return top < bottom - 0.5
}

/// 吸顶判断用：0 = 分段条下沿（全局坐标），1 = 1pt 哨兵的位置（全局坐标）。
/// 哨兵跑到分段条下沿之上，说明内容已经开始从条下面穿过去，即已吸顶。
struct SegmentMetricsKey: PreferenceKey {
    static var defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// 上报分段条自身的下沿位置。
private struct SegmentHeaderProbe: View {
    var body: some View {
        GeometryReader { geo in
            Color.clear.preference(key: SegmentMetricsKey.self,
                                   value: [0: geo.frame(in: .global).maxY])
        }
    }
}

/// 列表第一行位置的哨兵：1pt、透明、不画分隔线，只负责上报自己的位置。
struct SegmentSentinel: View {
    var body: some View {
        Color.clear
            .frame(height: 1)
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .background {
                GeometryReader { geo in
                    Color.clear.preference(key: SegmentMetricsKey.self,
                                           value: [1: geo.frame(in: .global).minY])
                }
            }
    }
}

/// 分段条：跟着内容一起滚，贴到导航栏下沿停住；
/// 吸顶后换成和底栏同一档的超薄玻璃，内容从它下面磨砂穿过。
struct PinnedSegmentHeader: View {
    @Binding var selection: Int
    let titles: [String]
    let pinned: Bool

    var body: some View {
        Picker("", selection: $selection) {
            ForEach(Array(titles.enumerated()), id: \.offset) { index, title in
                Text(title).tag(index)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background {
            if pinned {
                // 向上多铺 1pt 压到导航栏边缘，避免交界处露出细缝。
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .padding(.top, -1)
            }
        }
        .background(SegmentHeaderProbe())
    }
}
