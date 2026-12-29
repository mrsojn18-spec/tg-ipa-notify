import SwiftUI
import UIKit

/// 悬浮胶囊的统一玻璃：全 App 的搜索框都走这里。
/// iOS 26 用系统 glassEffect（有折射和亮边，和分段条/底栏同一套玻璃），
/// 低版本才退回超薄材质。
extension View {
    @ViewBuilder
    func glassCapsule() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            self.background(.ultraThinMaterial, in: Capsule(style: .continuous))
        }
    }
}

/// 应用页三段标题。
let appSegmentTitles = ["未签名", "已签名", "批量"]

/// 顶部分类栏：Telegram 文件夹栏风格。
/// 一条玻璃胶囊轨道，选中项是一块独立胶囊背景，切换时用
/// matchedGeometryEffect 连续滑动；文字颜色/字重随选中状态过渡。
/// 分类多时横向滚动，选中项自动滚入可视区，文字不挤压不重叠。
struct GlassSegmentPicker: View {
    @Binding var selection: Int
    let titles: [String]
    @AppStorage("accent") private var accent = "red"
    @State private var frames: [Int: CGRect] = [:]
    @State private var pill = PillGeometry(centerX: 0, width: 0, height: 34,
                                          lead: 0, trail: 0)
    @State private var pillReady = false
    @State private var generation = 0

    var body: some View {
        GeometryReader { geo in
          ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
              ZStack(alignment: .leading) {
                if pillReady {
                    LiquidPill(geometry: pill)
                        .fill(Color.primary.opacity(0.10))
                        .frame(width: geo.size.width, height: 40)
                }
                HStack(spacing: 2) {
                    ForEach(Array(titles.enumerated()), id: \.offset) { index, title in
                        tab(title: title, index: index,
                            width: max((geo.size.width - 6) / CGFloat(max(titles.count, 1)) - 2, 72))
                            .id(index)
                            .background(GeometryReader { g in
                                Color.clear.preference(
                                    key: TabFrameKey.self,
                                    value: [index: g.frame(in: .named("segmentBar"))])
                            })
                    }
                }
                .padding(3)
              }
            }
            .coordinateSpace(name: "segmentBar")
            .onPreferenceChange(TabFrameKey.self) { value in
                frames = value
                if !pillReady, let f = value[selection] {
                    pill = PillGeometry(centerX: f.midX, width: f.width,
                                        height: 34, lead: 0, trail: 0)
                    pillReady = true
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .background { track }
            .clipShape(Capsule(style: .continuous))
            .onChange(of: selection) { _, newValue in
                withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
                    proxy.scrollTo(newValue, anchor: .center)
                }
            }
          }
        }
        .frame(height: 40)
    }

    @ViewBuilder
    private var track: some View {
        if #available(iOS 26.0, *) {
            Capsule(style: .continuous)
                .fill(.clear)
                .glassEffect(.regular, in: Capsule())
        } else {
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
        }
    }

    private func tab(title: String, index: Int, width: CGFloat) -> some View {
        let selected = selection == index
        return Button {
            guard selection != index else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            selection = index
            animatePill(to: index)
        } label: {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected
                                 ? AccentColor.color(accent)
                                 : Color.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(width: width)
                .frame(height: 34)
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    /// 三段式几何动画，全部从当前显示几何出发，中途改目标不跳位：
    /// 1 按压压缩 2 向目标移动且前端拉伸/后端拖尾 3 收回形变弹簧回弹。
    private func animatePill(to index: Int) {
        guard let target = frames[index] else { return }
        generation += 1
        let gen = generation
        let direction: CGFloat = target.midX >= pill.centerX ? 1 : -1
        let distance = abs(target.midX - pill.centerX)
        // 1 按压压缩
        withAnimation(.easeOut(duration: 0.09)) {
            pill.width -= 10
            pill.height += 3
        }
        // 2 移动 + 非对称拉伸拖尾
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
            guard gen == generation else { return }
            withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) {
                pill.centerX = target.midX
                pill.width = target.width + min(distance * 0.45, 64)
                pill.height = 28
                pill.lead = direction * min(distance * 0.22, 30)
                pill.trail = -direction * min(distance * 0.16, 22)
            }
            // 3 收回形变、回弹稳定（弹簧允许越界，不截断）
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) {
                guard gen == generation else { return }
                withAnimation(.spring(response: 0.38, dampingFraction: 0.62)) {
                    pill.centerX = target.midX
                    pill.width = target.width
                    pill.height = 34
                    pill.lead = 0
                    pill.trail = 0
                }
            }
        }
    }
}

private struct TabFrameKey: PreferenceKey {
    static var defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect],
                       nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// 胶囊几何的独立可动画参数：中心、宽、高、前端拉伸、后端拖尾。
private struct PillGeometry: Equatable {
    var centerX: CGFloat
    var width: CGFloat
    var height: CGFloat
    var lead: CGFloat
    var trail: CGFloat
}

/// 非对称液体胶囊：前端边缘按 lead 向外鼓、后端按 trail 拖尾，
/// 上下边缘曲率随高度连续变化，不是圆角矩形平移。
private struct LiquidPill: Shape, Animatable {
    var geometry: PillGeometry
    var animatableData: AnimatablePair<CGFloat,
        AnimatablePair<CGFloat, AnimatablePair<CGFloat,
        AnimatablePair<CGFloat, CGFloat>>>> {
        get {
            AnimatablePair(geometry.centerX,
                AnimatablePair(geometry.width,
                    AnimatablePair(geometry.height,
                        AnimatablePair(geometry.lead, geometry.trail))))
        }
        set {
            geometry.centerX = newValue.first
            geometry.width = newValue.second.first
            geometry.height = newValue.second.second.first
            geometry.lead = newValue.second.second.second.first
            geometry.trail = newValue.second.second.second.second
        }
    }
    func path(in rect: CGRect) -> Path {
        let cy = rect.midY
        let halfW = max(geometry.width / 2, 8)
        let halfH = max(geometry.height / 2, 6)
        let left = geometry.centerX - halfW + geometry.trail
        let right = geometry.centerX + halfW + geometry.lead
        var path = Path()
        path.move(to: CGPoint(x: left + halfH, y: cy - halfH))
        path.addLine(to: CGPoint(x: right - halfH, y: cy - halfH))
        path.addCurve(to: CGPoint(x: right - halfH, y: cy + halfH),
                      control1: CGPoint(x: right + halfH * 0.55, y: cy - halfH),
                      control2: CGPoint(x: right + halfH * 0.55, y: cy + halfH))
        path.addLine(to: CGPoint(x: left + halfH, y: cy + halfH))
        path.addCurve(to: CGPoint(x: left + halfH, y: cy - halfH),
                      control1: CGPoint(x: left - halfH * 0.55, y: cy + halfH),
                      control2: CGPoint(x: left - halfH * 0.55, y: cy - halfH))
        path.closeSubpath()
        return path
    }
}

/// UISegmentedControl 的 SwiftUI 包装：只做主题色与字重的补充，外观交给系统。
private struct NativeSegmented: UIViewRepresentable {
    @Binding var selection: Int
    let titles: [String]
    let accent: UIColor

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    func makeUIView(context: Context) -> UISegmentedControl {
        let control = UISegmentedControl(items: titles)
        control.selectedSegmentIndex = selection
        control.addTarget(context.coordinator,
                          action: #selector(Coordinator.valueChanged(_:)),
                          for: .valueChanged)
        // 让控件按 SwiftUI 给的宽度铺开，各段等宽。
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return control
    }

    func updateUIView(_ control: UISegmentedControl, context: Context) {
        if control.numberOfSegments != titles.count {
            control.removeAllSegments()
            for (index, title) in titles.enumerated() {
                control.insertSegment(withTitle: title, at: index, animated: false)
            }
        }
        for (index, title) in titles.enumerated()
        where control.titleForSegment(at: index) != title {
            control.setTitle(title, forSegmentAt: index)
        }
        if control.selectedSegmentIndex != selection {
            control.selectedSegmentIndex = selection
        }
        control.setTitleTextAttributes([
            .font: UIFont.systemFont(ofSize: 15, weight: .regular),
            .foregroundColor: UIColor.secondaryLabel
        ], for: .normal)
        control.setTitleTextAttributes([
            .font: UIFont.systemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: accent
        ], for: .selected)
    }

    final class Coordinator: NSObject {
        private let selection: Binding<Int>
        init(selection: Binding<Int>) { self.selection = selection }
        @objc func valueChanged(_ sender: UISegmentedControl) {
            selection.wrappedValue = sender.selectedSegmentIndex
        }
    }
}

/// 跟随内容滚动、吸到导航栏下沿就停住的分段条。
/// 只管控件这一层，四周留白透明，卡片会从它两侧和上下穿过去。
struct FloatingSegmentHeader: View {
    @Binding var selection: Int
    let titles: [String]
    /// 控件上沿到导航栏/搜索框玻璃下沿的留白。默认 0：贴住上方玻璃，滚动时内容从控件下穿过，
    /// 不会在控件上方留下一条清晰的卡片边，也不会显得“贴在卡片上”。
    var topPadding: CGFloat = 0
    /// 控件下沿留白。默认 0，让下面的卡片紧贴控件，看起来是浮在内容上的一层。
    var bottomPadding: CGFloat = 0

    var body: some View {
        GlassSegmentPicker(selection: $selection, titles: titles)
            .padding(.horizontal, 16)
            .padding(.top, topPadding)
            .padding(.bottom, bottomPadding)
            .frame(maxWidth: .infinity)
            .listRowInsets(EdgeInsets())
    }
}
