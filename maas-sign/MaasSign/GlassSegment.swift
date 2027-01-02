import SwiftUI
import UIKit

// MARK: - Shared Glass

/// 搜索框统一玻璃样式。
/// 只有实际调用 .glassCapsule() 的视图才会应用此样式。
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


// MARK: - Glass Segment Picker

struct GlassSegmentPicker: View {
    @Binding var selection: Int
    let titles: [String]

    @AppStorage("accent") private var accent = "red"

    @State private var frames: [Int: CGRect] = [:]
    @State private var pill: PillGeometry?
    @State private var animFrom: PillGeometry?
    @State private var animPeak: PillGeometry?
    @State private var animTrigger = false
    /// 内容相对可视区的横向偏移（负值表示已向左滚动），用于最小滚动判断。
    @State private var contentMinX: CGFloat = 0
    /// titles/容器宽度变化后，等新 frames 到达再把胶囊重定位到选中项。
    @State private var needsRelayout = false
    /// 按住轨道/左右滑动选项时轨道稍稍变大（像系统底栏）。
    @State private var isPressing = false

    // 静止几何严格同心：外框高 40、半径 20；胶囊静止高 34、半径 17，
    // 四周内距恒为 3。动画几何在此基础上叠加液态形变，不裁剪、不取消。
    private let containerHeight: CGFloat = 40
    private let trackInset: CGFloat = 3
    private var segmentHeight: CGFloat { containerHeight - trackInset * 2 }
    private let horizontalSpacing: CGFloat = 2
    private let horizontalPadding: CGFloat = 3
    /// 滚动可视区与轨道左右边之间留的距离：滚动时选项在距轨道边
    /// 这么远处就被裁掉，不紧贴轨道边消失。
    private let viewportInset: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            let metrics = layoutMetrics(container: geo.size.width - viewportInset * 2)

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    ZStack(alignment: .leading) {
                        Group {
                        if let pill {
                            KeyframeAnimator(
                                initialValue: animFrom ?? pill,
                                trigger: animTrigger
                            ) { geometry in
                                pillView(
                                    geometry: geometry,
                                    contentWidth: metrics.contentWidth
                                )
                            } keyframes: { _ in
                                let peak = animPeak ?? pill
                                KeyframeTrack(\.centerX) {
                                    SpringKeyframe(pill.centerX, duration: 0.46, spring: .snappy)
                                }
                                KeyframeTrack(\.width) {
                                    CubicKeyframe(peak.width, duration: 0.18)
                                    CubicKeyframe(pill.width, duration: 0.28)
                                }
                                KeyframeTrack(\.height) {
                                    CubicKeyframe(peak.height, duration: 0.18)
                                    CubicKeyframe(pill.height, duration: 0.28)
                                }
                                KeyframeTrack(\.leftExtension) {
                                    CubicKeyframe(peak.leftExtension, duration: 0.18)
                                    CubicKeyframe(0, duration: 0.28)
                                }
                                KeyframeTrack(\.rightExtension) {
                                    CubicKeyframe(peak.rightExtension, duration: 0.18)
                                    CubicKeyframe(0, duration: 0.28)
                                }
                                KeyframeTrack(\.leftBulge) {
                                    CubicKeyframe(peak.leftBulge, duration: 0.18)
                                    CubicKeyframe(0, duration: 0.28)
                                }
                                KeyframeTrack(\.rightBulge) {
                                    CubicKeyframe(peak.rightBulge, duration: 0.18)
                                    CubicKeyframe(0, duration: 0.28)
                                }
                                KeyframeTrack(\.topCurve) {
                                    CubicKeyframe(peak.topCurve, duration: 0.18)
                                    CubicKeyframe(0, duration: 0.28)
                                }
                                KeyframeTrack(\.bottomCurve) {
                                    CubicKeyframe(peak.bottomCurve, duration: 0.18)
                                    CubicKeyframe(0, duration: 0.28)
                                }
                            }
                        }
                        }
                        // 胶囊按加高版轨道胶囊裁：左右贴轨道边走弧线，
                        // 上下留足涨大空间，不冲出轨道、不切缺口。
                        .clipShape(
                            ViewportCapsuleClip(
                                xOffset: -contentMinX,
                                viewportWidth: geo.size.width,
                                height: containerHeight + 12
                            )
                        )

                        HStack(spacing: horizontalSpacing) {
                            ForEach(Array(titles.enumerated()), id: \.offset) { index, title in
                                tab(
                                    title: title,
                                    index: index,
                                    width: metrics.widths[index],
                                    onReveal: {
                                        minimalScroll(
                                            proxy: proxy,
                                            to: index,
                                            containerWidth: geo.size.width - viewportInset * 2,
                                            contentWidth: metrics.contentWidth
                                        )
                                    }
                                )
                                .id(index)
                                .background {
                                    GeometryReader { itemGeometry in
                                        Color.clear.preference(
                                            key: TabFrameKey.self,
                                            value: [
                                                index: itemGeometry.frame(
                                                    in: .named("segmentContent")
                                                )
                                            ]
                                        )
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, horizontalPadding)
                        // 只裁文字层：弧线位置按滚动偏移对齐可视区，
                        // 胶囊层不裁，涨大完整露出、不被交界切缺口。
                        .clipShape(
                            EndArcClip(
                                height: segmentHeight,
                                inset: viewportInset,
                                xOffset: -contentMinX,
                                viewportWidth: geo.size.width
                            )
                        )
                    }
                    .frame(
                        width: metrics.contentWidth,
                        height: containerHeight + 12,
                        alignment: .leading
                    )
                    .coordinateSpace(name: "segmentContent")
                    .background {
                        GeometryReader { contentGeometry in
                            Color.clear.preference(
                                key: SegmentScrollOffsetKey.self,
                                value: contentGeometry.frame(
                                    in: .named("segmentViewport")
                                ).minX
                            )
                        }
                    }
                }
                .coordinateSpace(name: "segmentViewport")
                .contentMargins(
                    .horizontal, horizontalPadding, for: .scrollContent
                )
                .scrollBounceBehavior(.basedOnSize)
                .scrollOffsetTracking { offset in
                    if abs(contentMinX - offset) > 0.5 {
                        contentMinX = offset
                    }
                }
                // 不禁用滚动裁切：选项与选中胶囊必须被轨道可视区裁切，
                // 横向滚动时不能越出外层轨道。胶囊上下形变在内容
                // 高度 containerHeight+12 内，不受横向裁切影响。
                .frame(height: containerHeight + 12)
                .scrollClipDisabled()
                .background {
                    // 轨道按容器全宽画，不用负 padding 撑大：
                    // 负 padding 会让玻璃效果采样错位、轨道发白。
                    track
                        .frame(width: geo.size.width, height: containerHeight)
                }
                .frame(height: containerHeight)
                // 不再整器胶囊裁切：它会把切换时胶囊上下冲出
                // 轨道的形变切掉。左右消失已由 EndArcClip 裁。
                .scaleEffect(isPressing ? 1.03 : 1)
                .animation(.snappy(duration: 0.25), value: isPressing)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            if !isPressing { isPressing = true }
                        }
                        .onEnded { _ in isPressing = false }
                )
                .onPreferenceChange(TabFrameKey.self) { newFrames in
                    frames = newFrames
                    // 只重定位胶囊，绝不在这里自动滚动：frames 在
                    // 手指滑动/按压放大时也会变化，这里一滚就会把
                    // 用户滑走的位置弹回选中项，等于滑不了。
                    // 自动滚动只发生在选中变化、点已选中项、首次出现。
                    relayoutPillIfNeeded()
                }
                .onPreferenceChange(SegmentScrollOffsetKey.self) { newValue in
                    contentMinX = newValue
                }
                .onChange(of: selection) { _, newValue in
                    animatePill(to: newValue)
                    // 等一帧让滚动偏移更新后再判断，首项被遮一半时
                    // 也能正确滚回完整显示。
                    DispatchQueue.main.async {
                        minimalScroll(
                            proxy: proxy,
                            to: newValue,
                            containerWidth: geo.size.width - viewportInset * 2,
                            contentWidth: metrics.contentWidth
                        )
                    }
                }
                .onChange(of: titles) { _, _ in
                    // 数量/标题变化：保留胶囊，等新 frames 到达后重定位，
                    // 不销毁重建，避免闪烁与动画状态丢失。
                    needsRelayout = true
                }
                .onChange(of: geo.size.width) { oldWidth, newWidth in
                    if abs(newWidth - oldWidth) > 1 {
                        needsRelayout = true
                    }
                }
                .onAppear {
                    DispatchQueue.main.async {
                        initializePillIfNeeded()
                        minimalScroll(
                            proxy: proxy,
                            to: validSelection,
                            containerWidth: geo.size.width - viewportInset * 2,
                            contentWidth: metrics.contentWidth
                        )
                    }
                }
            }
        }
        .frame(height: containerHeight)
        .sensoryFeedback(.selection, trigger: selection)
    }

    // MARK: Layout

    private func layoutMetrics(
        container: CGFloat
    ) -> (widths: [CGFloat], contentWidth: CGFloat) {
        guard !titles.isEmpty else {
            return ([], container)
        }

        let regularFont = UIFont.preferredFont(forTextStyle: .subheadline)
        let semiboldFont = UIFont.systemFont(
            ofSize: regularFont.pointSize,
            weight: .semibold
        )

        let measuredWidths = titles.map { title -> CGFloat in
            let text = title as NSString

            let regularWidth = text.size(
                withAttributes: [.font: regularFont]
            ).width

            let selectedWidth = text.size(
                withAttributes: [.font: semiboldFont]
            ).width

            return ceil(max(regularWidth, selectedWidth)) + 36
        }

        let spacingWidth = CGFloat(max(titles.count - 1, 0))
            * horizontalSpacing

        let fixedWidth = measuredWidths.reduce(0, +)
            + spacingWidth
            + horizontalPadding * 2

        let extraPerItem = fixedWidth < container
            ? (container - fixedWidth) / CGFloat(titles.count)
            : 0

        let widths = measuredWidths.map {
            max($0 + extraPerItem, 64)
        }

        let contentWidth = widths.reduce(0, +)
            + spacingWidth
            + horizontalPadding * 2

        return (
            widths,
            max(container, contentWidth)
        )
    }

    /// 仅当选中项（连同左右 3pt 内距）超出可视范围时做最小滚动，
    /// 且不带动画，避免滚动动画冲掉胶囊的液态形变动画。放得下时不滚动。
    private func minimalScroll(
        proxy: ScrollViewProxy,
        to index: Int,
        containerWidth: CGFloat,
        contentWidth: CGFloat
    ) {
        guard contentWidth > containerWidth + 0.5 else {
            return
        }

        // 实测：靠滚动偏移判断「左半边被遮」永远不触发（偏移量
        // 不更新），所以第1、2个被遮点不回来，第4、5个靠右边
        // 判断能回来。改法：不判断遮没遮，点中就滚到位——
        // 首项锚左、末项锚右、中间锚中，系统自动夹在两头，
        // 保证完整显示。
        let anchor: UnitPoint
        if index == 0 {
            anchor = .leading
        } else if index == titles.count - 1 {
            anchor = .trailing
        } else {
            anchor = .center
        }
        withAnimation(.snappy(duration: 0.38)) {
            proxy.scrollTo(index, anchor: anchor)
        }
        // 首项一次 scrollTo 实测滚不到位（右边可以、左边不行），
        // 胶囊动画结束后补滚一次，确保完整显示。
        if index == 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                withAnimation(.snappy(duration: 0.3)) {
                    proxy.scrollTo(index, anchor: .leading)
                }
            }
        }
    }

    /// titles/宽度变化后新 frames 到达时，把胶囊静止几何重定位到选中项。
    private func relayoutPillIfNeeded() {
        guard needsRelayout else {
            initializePillIfNeeded()
            return
        }
        guard let frame = frames[validSelection] else { return }

        let resting = PillGeometry(
            centerX: frame.midX,
            width: frame.width,
            height: segmentHeight
        )
        pill = resting
        animFrom = resting
        animPeak = resting
        needsRelayout = false
    }

    private func initializePillIfNeeded() {
        guard pill == nil,
              !titles.isEmpty,
              let frame = frames[validSelection]
        else {
            return
        }

        pill = PillGeometry(
            centerX: frame.midX,
            width: frame.width,
            height: segmentHeight
        )
    }

    private var validSelection: Int {
        guard !titles.isEmpty else { return 0 }
        return min(max(selection, 0), titles.count - 1)
    }

    // MARK: Segment Button

    private func tab(
        title: String,
        index: Int,
        width: CGFloat,
        onReveal: @escaping () -> Void
    ) -> some View {
        let selected = selection == index

        return Button {
            if selection != index {
                selection = index
                onReveal()
            } else {
                // 点的是已选中项：不切换选中，只把它滚进完整可视区。
                onReveal()
            }
        } label: {
            Text(title)
                .font(
                    .subheadline.weight(
                        selected ? .semibold : .medium
                    )
                )
                .foregroundStyle(
                    selected
                    ? AccentColor.color(accent)
                    : Color.secondary
                )
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(width: width)
                .frame(height: segmentHeight)
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(
            selected ? [.isButton, .isSelected] : .isButton
        )
    }

    // MARK: Glass Track

    @ViewBuilder
    private var track: some View {
        if #available(iOS 26.0, *) {
            Capsule()
                .fill(.clear)
                .glassEffect(.regular.tint(.white.opacity(0.45)), in: Capsule())
                .frame(height: containerHeight)
                .overlay { trackOutline }
                .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
        } else {
            Capsule()
                .fill(.ultraThinMaterial)
                .frame(height: containerHeight)
                .overlay { trackOutline }
                .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
        }
    }

    /// 系统玻璃边缘不是描黑线：是方向性高光 + 内侧暗轮廓，
    /// 两端弧线中段最深、向上下两头渐隐，没有硬端点。
    /// 整圈只留极淡打底，两端弧用竖直渐变描边。
    private var trackOutline: some View {
        ZStack {
            Capsule(style: .continuous)
                .strokeBorder(Color.black.opacity(0.05), lineWidth: 0.8)
            endArcs
        }
    }

    private var endArcGradient: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: .black.opacity(0), location: 0),
                .init(color: .black.opacity(0.10), location: 0.25),
                .init(color: .black.opacity(0.20), location: 0.5),
                .init(color: .black.opacity(0.10), location: 0.75),
                .init(color: .black.opacity(0), location: 1)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// 只描左右两个半圆弧，上下直边不描黑（像系统底栏两端）。
    /// 两个半圆必须分开两条 Path 画：同一条 Path 里画第二个弧，
    /// 系统会自动连一条直线把两个弧接起来，上下就又黑了。
    private var endArcs: some View {
        GeometryReader { geo in
            let r = geo.size.height / 2
            ZStack {
                Path { path in
                    path.addArc(
                        center: CGPoint(x: r, y: r), radius: r - 0.5,
                        startAngle: .degrees(90), endAngle: .degrees(270),
                        clockwise: false
                    )
                }
                .stroke(endArcGradient, lineWidth: 0.8)
                Path { path in
                    path.addArc(
                        center: CGPoint(x: geo.size.width - r, y: r),
                        radius: r - 0.5,
                        startAngle: .degrees(-90), endAngle: .degrees(90),
                        clockwise: false
                    )
                }
                .stroke(endArcGradient, lineWidth: 0.8)
            }
        }
    }

    // MARK: Selected Pill

    @ViewBuilder
    private func pillView(
        geometry: PillGeometry,
        contentWidth: CGFloat
    ) -> some View {
        if #available(iOS 26.0, *) {
            Color.clear
                .frame(width: contentWidth, height: containerHeight + 12)
                .glassEffect(
                    .regular.interactive()
                        .tint(
                            AccentColor.color(accent).opacity(0.30)
                        ),
                    in: LiquidPill(geometry: geometry)
                )
                .overlay {
                    LiquidPill(geometry: geometry)
                        .stroke(
                            AccentColor.color(accent).opacity(0.45),
                            lineWidth: 1
                        )
                }
                .shadow(color: .black.opacity(0.14), radius: 7, y: 3)
        } else {
            LiquidPill(geometry: geometry)
                .fill(.ultraThinMaterial)
                .overlay {
                    LiquidPill(geometry: geometry)
                        .stroke(
                            Color.white.opacity(0.55),
                            lineWidth: 0.8
                        )
                }
                .shadow(
                    color: .black.opacity(0.10),
                    radius: 6,
                    y: 2
                )
                .frame(
                    width: contentWidth,
                    height: containerHeight + 12
                )
        }
    }

    // MARK: Animation

    /// 两阶段动画：
    /// 1. 胶囊向目标位置移动，同时产生方向性拉伸。
    /// 2. 第一阶段完成后，形变自然收回正常胶囊。
    ///
    /// 左右两侧的形变始终是独立几何参数。
    /// 方向改变时不会通过切换 Shape 的左右控制点来瞬间翻转轮廓。
    private func animatePill(to index: Int) {
        guard let frame = frames[index],
              let currentPill = pill
        else {
            return
        }

        let delta = frame.midX - currentPill.centerX

        guard abs(delta) > 0.5 else {
            let normal = PillGeometry(
                centerX: frame.midX,
                width: frame.width,
                height: segmentHeight
            )

            animFrom = currentPill
            animPeak = normal
            pill = normal
            animTrigger.toggle()
            return
        }


        let movingRight = delta > 0
        let distance = abs(delta)

        let travel = min(distance * 0.10, 15)
        let bulge = min(distance * 0.055, 8)

        let normal = PillGeometry(
            centerX: frame.midX,
            width: frame.width,
            height: segmentHeight
        )

        // 形变直接写入左右独立参数。
        // 向右：右端牵引更明显，左端形成拖尾。
        // 向左：左端牵引更明显，右端形成拖尾。
        let stretched = PillGeometry(
            centerX: currentPill.centerX + delta / 2,
            width: (currentPill.width + frame.width) / 2 + 18,
            height: segmentHeight + 18,
            leftExtension: movingRight ? travel * 0.35 : travel,
            rightExtension: movingRight ? travel : travel * 0.35,
            leftBulge: movingRight ? bulge * 0.35 : bulge,
            rightBulge: movingRight ? bulge : bulge * 0.35,
            topCurve: 2,
            bottomCurve: 2
        )

        // 系统 KeyframeAnimator 一条时间轴驱动：中心弹簧移动，
        // 宽高/形变在路程中段到峰值再收回，无分段停顿。
        animFrom = currentPill
        animPeak = stretched
        pill = normal
        animTrigger.toggle()
    }
}


// MARK: - Frame Preference

private struct SegmentScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct TabFrameKey: PreferenceKey {
    static var defaultValue: [Int: CGRect] = [:]

    static func reduce(
        value: inout [Int: CGRect],
        nextValue: () -> [Int: CGRect]
    ) {
        value.merge(nextValue()) { _, new in new }
    }
}


// MARK: - Pill Geometry

private struct PillGeometry: Equatable {
    var centerX: CGFloat
    var width: CGFloat
    var height: CGFloat

    var leftExtension: CGFloat
    var rightExtension: CGFloat

    var leftBulge: CGFloat
    var rightBulge: CGFloat

    var topCurve: CGFloat
    var bottomCurve: CGFloat

    init(
        centerX: CGFloat,
        width: CGFloat,
        height: CGFloat,
        leftExtension: CGFloat = 0,
        rightExtension: CGFloat = 0,
        leftBulge: CGFloat = 0,
        rightBulge: CGFloat = 0,
        topCurve: CGFloat = 0,
        bottomCurve: CGFloat = 0
    ) {
        self.centerX = centerX
        self.width = width
        self.height = height
        self.leftExtension = leftExtension
        self.rightExtension = rightExtension
        self.leftBulge = leftBulge
        self.rightBulge = rightBulge
        self.topCurve = topCurve
        self.bottomCurve = bottomCurve
    }
}


// MARK: - Liquid Pill Shape

private struct LiquidPill: Shape, Animatable {
    var geometry: PillGeometry

    var animatableData: AnimatablePair<
        CGFloat,
        AnimatablePair<
            CGFloat,
            AnimatablePair<
                CGFloat,
                AnimatablePair<
                    CGFloat,
                    AnimatablePair<
                        CGFloat,
                        AnimatablePair<
                            CGFloat,
                            AnimatablePair<
                                CGFloat,
                                AnimatablePair<
                                    CGFloat,
                                    CGFloat
                                >
                            >
                        >
                    >
                >
            >
        >
    > {
        get {
            AnimatablePair(
                geometry.centerX,
                AnimatablePair(
                    geometry.width,
                    AnimatablePair(
                        geometry.height,
                        AnimatablePair(
                            geometry.leftExtension,
                            AnimatablePair(
                                geometry.rightExtension,
                                AnimatablePair(
                                    geometry.leftBulge,
                                    AnimatablePair(
                                        geometry.rightBulge,
                                        AnimatablePair(
                                            geometry.topCurve,
                                            geometry.bottomCurve
                                        )
                                    )
                                )
                            )
                        )
                    )
                )
            )
        }

        set {
            geometry.centerX = newValue.first
            geometry.width = newValue.second.first
            geometry.height = newValue.second.second.first

            geometry.leftExtension =
                newValue.second.second.second.first

            geometry.rightExtension =
                newValue.second.second.second.second.first

            geometry.leftBulge =
                newValue.second.second.second.second.second.first

            geometry.rightBulge =
                newValue.second.second.second.second.second.second.first

            geometry.topCurve =
                newValue.second.second.second.second.second.second.second.first

            geometry.bottomCurve =
                newValue.second.second.second.second.second.second.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let baseCenterY = rect.midY
        let halfHeight = min(
            max(geometry.height / 2, 7),
            rect.height / 2
        )
        let halfWidth = max(geometry.width / 2, 10)
        // 限制横向牵引，避免左右轮廓互相穿越。
        let maxExtension = min(halfWidth * 0.28, 18)
        let leftExtension = min(
            max(geometry.leftExtension, 0),
            maxExtension
        )
        let rightExtension = min(
            max(geometry.rightExtension, 0),
            maxExtension
        )
        let left = geometry.centerX - halfWidth - leftExtension
        let right = geometry.centerX + halfWidth + rightExtension
        let actualWidth = max(right - left, 20)
        // 上下边缘形变。
        let topCurve = min(max(geometry.topCurve, -3), 3)
        let bottomCurve = min(max(geometry.bottomCurve, -3), 3)
        let top = baseCenterY - halfHeight - topCurve
        let bottom = baseCenterY + halfHeight + bottomCurve
        // 以实际上下边缘计算圆角半径。
        // 静止状态 height = 34，半径 = 17。
        let actualHalfHeight = max((bottom - top) / 2, 1)
        let centerY = (top + bottom) / 2
        let radius = min(
            actualHalfHeight,
            actualWidth / 2
        )
        let leftBulge = min(
            max(geometry.leftBulge, 0),
            actualHalfHeight * 0.75
        )
        let rightBulge = min(
            max(geometry.rightBulge, 0),
            actualHalfHeight * 0.75
        )
        // 静止状态（无拉伸/鼓包/上下曲线）直接用与外轨道 Capsule()
        // 完全相同的圆弧轮廓：半径=半高、同心、四周内距一致。
        // 动画中任一形变参数非零时走下面的液态贝塞尔路径，
        // 形变收回为零后自动恢复静止圆弧。
        if leftExtension < 0.01, rightExtension < 0.01,
           leftBulge < 0.01, rightBulge < 0.01,
           abs(topCurve) < 0.01, abs(bottomCurve) < 0.01 {
            return Path(
                roundedRect: CGRect(
                    x: left, y: top,
                    width: actualWidth, height: bottom - top
                ),
                cornerRadius: radius
            )
        }
        // 四分之一圆的三次贝塞尔控制点系数。
        let k: CGFloat = 0.5522847498
        let topLeft = CGPoint(x: left + radius, y: top)
        let topRight = CGPoint(x: right - radius, y: top)
        let bottomRight = CGPoint(x: right - radius, y: bottom)
        let bottomLeft = CGPoint(x: left + radius, y: bottom)
        var path = Path()
        path.move(to: topLeft)
        // 上边缘：保持水平、平滑。
        path.addLine(to: topRight)
        // 右上圆弧。
        path.addCurve(
            to: CGPoint(x: right, y: centerY),
            control1: CGPoint(
                x: right - radius + radius * k,
                y: top
            ),
            control2: CGPoint(
                x: right + rightBulge,
                y: centerY - radius + radius * k
            )
        )
        // 右下圆弧。
        path.addCurve(
            to: bottomRight,
            control1: CGPoint(
                x: right + rightBulge,
                y: centerY + radius - radius * k
            ),
            control2: CGPoint(
                x: right - radius + radius * k,
                y: bottom
            )
        )
        // 下边缘。
        path.addLine(to: bottomLeft)
        // 左下圆弧。
        path.addCurve(
            to: CGPoint(x: left, y: centerY),
            control1: CGPoint(
                x: left + radius - radius * k,
                y: bottom
            ),
            control2: CGPoint(
                x: left - leftBulge,
                y: centerY + radius - radius * k
            )
        )
        // 左上圆弧。
        path.addCurve(
            to: topLeft,
            control1: CGPoint(
                x: left - leftBulge,
                y: centerY - radius + radius * k
            ),
            control2: CGPoint(
                x: left + radius - radius * k,
                y: top
            )
        )
        path.closeSubpath()
        return path
    }
}


// MARK: - Floating Header

struct FloatingSegmentHeader: View {
    @Binding var selection: Int
    let titles: [String]

    var topPadding: CGFloat = 0
    var bottomPadding: CGFloat = 0

    var body: some View {
        GlassSegmentPicker(
            selection: $selection,
            titles: titles
        )
        .padding(.horizontal, 16)
        .padding(.top, topPadding)
        .padding(.bottom, bottomPadding)
        .frame(maxWidth: .infinity)
        .listRowInsets(EdgeInsets())
    }
}


/// 消失边缘裁切形：在滚动区（高 52）中间裁一条高 34 的
/// 胶囊形，左右两端完整半圆弧。
private struct EndArcClip: Shape {
    /// 中间弧段高度 = 胶囊高，半径与胶囊一致。
    let height: CGFloat
    let inset: CGFloat
    var xOffset: CGFloat = 0
    var viewportWidth: CGFloat = 0
    func path(in fullRect: CGRect) -> Path {
        let r = height / 2
        let cy = fullRect.midY
        // 上下各放开 11：胶囊涨大冲出轨道的部分不切。
        let open: CGFloat = 11
        let top = cy - r - open
        let bottom = cy + r + open
        // 左边界 x：中间段是半径 r 的半圆弧；
        // 超出弧段后平滑外扩到 inset，上下开口。
        func leftX(_ y: CGFloat) -> CGFloat {
            let dy = abs(y - cy)
            if dy <= r {
                return inset + r - sqrt(max(r * r - dy * dy, 0))
            }
            let t = min((dy - r) / open, 1)
            return inset + r * (1 - t * t)
        }
        var path = Path()
        let steps = 56
        for i in 0...steps {
            let y = top + (bottom - top) * CGFloat(i) / CGFloat(steps)
            let pt = CGPoint(x: xOffset + leftX(y), y: y)
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        for i in 0...steps {
            let y = bottom - (bottom - top) * CGFloat(i) / CGFloat(steps)
            path.addLine(to: CGPoint(x: xOffset + (viewportWidth > 0 ? viewportWidth : fullRect.width) - leftX(y), y: y))
        }
        path.closeSubpath()
        return path
    }
}


extension View {
    /// iOS 18+ 用系统滚动几何回调拿真实偏移（preference 方式
    /// 在程序滚动时不更新，已实机证实会让裁切/胶囊错位）。
    @ViewBuilder
    func scrollOffsetTracking(_ action: @escaping (CGFloat) -> Void) -> some View {
        if #available(iOS 18.0, *) {
            self.onScrollGeometryChange(for: CGFloat.self) { geometry in
                -(geometry.contentOffset.x + geometry.contentInsets.leading)
            } action: { _, newValue in
                action(newValue)
            }
        } else {
            self
        }
    }
}


/// 加高版轨道胶囊裁切：宽=可视区、高含涨大空间，
/// 两端半圆弧，位置对齐可视区。
struct ViewportCapsuleClip: Shape {
    let xOffset: CGFloat
    let viewportWidth: CGFloat
    let height: CGFloat

    func path(in rect: CGRect) -> Path {
        Path(
            roundedRect: CGRect(
                x: xOffset,
                y: rect.midY - height / 2,
                width: viewportWidth,
                height: height
            ),
            cornerRadius: height / 2,
            style: .continuous
        )
    }
}
