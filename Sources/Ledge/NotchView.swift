import SwiftUI
import UniformTypeIdentifiers

/// A black slab hanging from the screen edge: flared top corners, rounded bottom ones.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat
    /// Floating: every corner is rounded by the bottom radius and there is no flare.
    var detached = false
    /// Leave the top edge undrawn, for a line that follows only the visible outline.
    var openTop = false

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        if detached {
            // Circular, not continuous: continuous corners break up once the radius nears half the height.
            return RoundedRectangle(cornerRadius: min(bottomRadius, r.height / 2, r.width / 2), style: .circular).path(in: r)
        }
        // A large bottom radius takes room from the top flare rather than folding the outline over itself.
        let b = min(bottomRadius, r.height), t = min(topRadius, r.height - b)
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + t, y: r.minY + t), control: CGPoint(x: r.minX + t, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + t, y: r.maxY - b))
        p.addQuadCurve(to: CGPoint(x: r.minX + t + b, y: r.maxY), control: CGPoint(x: r.minX + t, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - t - b, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - t, y: r.maxY - b), control: CGPoint(x: r.maxX - t, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - t, y: r.minY + t))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - t, y: r.minY))
        if !openTop { p.closeSubpath() }
        return p
    }
}

struct NotchRootView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var media: MediaController
    @ObservedObject var power: PowerMonitor
    @ObservedObject var assistant: OpenVAClient
    @ObservedObject var system: SystemMonitor
    @ObservedObject var focus: FocusService
    @ObservedObject var privacy: PrivacyMonitor
    @ObservedObject var transfers: TransferMonitor
    @ObservedObject var cloud: CloudStore
    @ObservedObject var store: SectionStore
    // Read through the model; declared here so that changing them redraws the view.
    @AppStorage(SettingsKey.liveActivity) private var liveActivity = true
    @AppStorage(SettingsKey.detached) private var detached = false
    @AppStorage(SettingsKey.split) private var split = true
    @AppStorage(SettingsKey.shape) private var shapeName = ShapeKind.notch.rawValue
    @AppStorage(SettingsKey.crops) private var cropJSON = ""
    @Namespace private var tabs
    @AppStorage(SettingsKey.cornerRadius) private var cornerRadius = Corner.standard
    @AppStorage(SettingsKey.closedCornerRadius) private var closedCornerRadius = Corner.closedStandard

    private var activity: LiveActivity? { model.activities.first }

    /// Extra room so very round corners don't cut into the content.
    private var kind: ShapeKind { ShapeKind(rawValue: shapeName) ?? .notch }
    private var sidePadding: CGFloat {
        guard kind == .notch else { return 32 }
        return detached ? max(28, cornerRadius * 0.55) : 32 + max(0, cornerRadius / 4 - 14)
    }
    private var bottomPadding: CGFloat {
        guard kind == .notch else { return 16 }
        return detached ? max(16, cornerRadius * 0.24) : 16 + max(0, cornerRadius / 4 - 14)
    }

    private var crop: Crop { CropStore.crop(kind, content: model.openSize, json: cropJSON) }

    private var size: CGSize { model.isOpen ? model.panelSize : model.closedSize }

    /// The open outline: the cropped frame for the pill, triangle and square tools.
    private var openShape: AnyShape {
        kind == .notch ? AnyShape(shape) : AnyShape(CropShape(kind: kind, crop: crop))
    }

    /// The closed notch: the pill and square tools carry over; the triangle keeps the usual pill, which has to hold content.
    private var shape: NotchShape {
        if detached || (kind == .square || kind == .pill) && !model.isOpen {
            let height = model.closedSize.height
            let closed = kind == .square ? 0 : kind == .pill ? height / 2
                : height / 2 * min(closedCornerRadius / Corner.closedStandard, 1)
            if detached { return NotchShape(topRadius: 0, bottomRadius: model.isOpen ? cornerRadius : closed, detached: true) }
            return NotchShape(topRadius: kind == .square ? 0 : 6, bottomRadius: closed)
        }
        return NotchShape(topRadius: model.isOpen ? min(16, cornerRadius / 2 + 2) : 6,
                          bottomRadius: model.isOpen ? cornerRadius : closedCornerRadius)
    }

    private var ambient: (Color, Color) {
        if model.showsBrief { return (Color.orange, Theme.pink) }
        switch model.section.widgets.first?.kind {
        case .nowPlaying where media.track != nil: return (media.accent, media.accent)
        case .assistant: return (Theme.pink, Theme.cyan)
        case .watch: return (Theme.pink, Theme.violet)
        case .focus: return focus.phase == .rest ? (Theme.cyan, Theme.cyan) : (Theme.pink, Theme.violet)
        case .shelf, .nextcloud: return (Theme.cyan, Theme.violet)
        case .mirror: return (Theme.violet, Theme.pink)
        default: return (Theme.violet, Theme.cyan)
        }
    }

    var body: some View {
        let shape: AnyShape = model.isOpen ? openShape : AnyShape(shape)
        ZStack(alignment: .top) {
            shape.fill(.black)
            if model.isOpen {
                Ambient(primary: ambient.0, secondary: ambient.1)
                    .animation(.easeInOut(duration: 0.5), value: model.sectionID)
                    .transition(.opacity)
                panelContent
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .top)))
            } else if let activity {
                closedActivity(activity).transition(.opacity)
            } else if detached {
                idle.transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay {
            if model.isOpen {       // a hairline along the lower edge separates the panel from dark wallpapers
                shape.stroke(LinearGradient(colors: [.white.opacity(detached ? 0.14 : 0), .white.opacity(0.14)],
                                            startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
        }
        .overlay { focusRing }
        .overlay(alignment: .bottom) { sensorDots }
        .contentShape(shape)
        .shadow(color: .black.opacity(model.isOpen ? 0.55 : 0), radius: 14, y: 6)
        .onTapGesture {
            guard !model.isOpen else { return }
            withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) { model.isOpen = true }
            model.calendar.refresh()
        }
        .onDrop(of: [.fileURL], isTargeted: $model.isDropTargeted) { model.drop($0) }
        .overlay(alignment: .topTrailing) { bubble }
        .animation(.spring(response: 0.4, dampingFraction: 0.75), value: activity)
        .animation(.spring(response: 0.45, dampingFraction: 0.68), value: model.bubble)
        .padding(.top, model.topOffset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
        .environment(\.cornerScale, min(cornerRadius / Corner.standard, Corner.largestInnerScale))
    }

    private var parts: ActivityParts {
        ActivityParts(model: model, media: media, artworkSide: model.closedSize.height - 10)
    }

    private var openOutline: NotchShape {
        var outline = shape
        outline.openTop = true
        return outline
    }

    /// What is left of the focus session, drawn around the closed extension.
    @ViewBuilder
    private var focusRing: some View {
        if !model.isOpen && focus.phase != .off {
            openOutline.trim(from: 0, to: focus.fractionLeft)
                .stroke(focus.phase == .rest ? Theme.cyan : Theme.pink, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .animation(.linear(duration: 1), value: focus.fractionLeft)
        }
    }

    @ViewBuilder
    private var sensorDots: some View {
        if !model.isOpen && privacy.use.active {
            HStack(spacing: 3) {
                if privacy.use.camera { Circle().fill(.green).frame(width: 5, height: 5) }
                if privacy.use.microphone { Circle().fill(.orange).frame(width: 5, height: 5) }
            }
            .padding(.bottom, 2)
        }
    }

    private func closedActivity(_ activity: LiveActivity) -> some View {
        let wing = detached ? nil : model.wingWidth(activity)
        return HStack(spacing: 0) {
            parts.leading(activity)
                .frame(width: wing)
            Spacer(minLength: detached ? 12 : model.notchSize.width)
            parts.trailing(activity)
                .frame(width: wing)
        }
        .padding(.horizontal, detached ? 10 : 0)
        .foregroundStyle(.white)
        .frame(height: model.closedSize.height)
        .background {
            if case .notice(.charging(let level)) = activity { Liquid(level: Double(level) / 100) }
        }
    }

    /// The floating pill is always visible, so with nothing going on it shows the time and battery.
    private var idle: some View {
        HStack {
            TimelineView(.everyMinute) { context in
                Text(context.date.formatted(date: .omitted, time: .shortened))
            }
            Spacer()
            if let level = power.level { Text("\(level)%").foregroundStyle(Theme.secondary) }
        }
        .font(Theme.font(12, .semibold).monospacedDigit())
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .frame(height: model.closedSize.height)
    }

    /// A second activity splits off into its own circle to the right.
    @ViewBuilder
    private var bubble: some View {
        if !model.isOpen, let second = model.bubble {
            let side = model.closedSize.height
            parts.bubble(second)
                .foregroundStyle(.white)
                .frame(width: side, height: side)
                .background(Circle().fill(.black))
                .contentShape(Circle())
                .offset(x: side + model.bubbleOffset.x, y: model.bubbleOffset.y)
                .transition(.scale(scale: 0.3, anchor: detached ? .leading : .top).combined(with: .opacity)
                    .combined(with: .offset(x: detached ? -side : 0, y: detached ? 0 : -side)))
        }
    }

    /// The content, laid out and scaled to fill the largest area the shape allows.
    @ViewBuilder
    private var panelContent: some View {
        if kind == .notch {
            openContent(layout: nil, cameraGap: detached || !model.hasNotch ? 0 : model.notchSize.width + 12)
        } else {
            let (p, gap) = placementClearOfCamera()
            // What the header needs: the tabs, the gap for the camera, and the battery and settings buttons.
            let compact = p.layout.width - 24 < tabsWidth + gap + 137
            openContent(layout: p.layout, cameraGap: gap, compactHeader: compact)
                .scaleEffect(p.scale)
                .position(x: p.rect.midX, y: p.rect.midY)
        }
    }

    /// The camera only matters when the content reaches the very top of the screen. If the header can't share that
    /// row with it, the content moves down below the camera instead.
    private func placementClearOfCamera() -> (Placement, CGFloat) {
        let p = crop.place(kind)
        guard !detached, model.hasNotch, p.rect.minY < model.notchSize.height else { return (p, 0) }
        let gap = model.notchSize.width / p.scale + 12
        if tabsWidth + gap + 42 + 24 <= p.layout.width { return (p, gap) }
        return (crop.place(kind, minTop: model.notchSize.height + 4), 0)
    }

    private func openContent(layout: CGSize?, cameraGap: CGFloat, compactHeader: Bool = false) -> some View {
        VStack(spacing: 10) {
            header(gap: cameraGap, compact: compactHeader)
            Group {
                if model.showsBrief {
                    BriefView(watch: model.watch, calendar: model.calendar)
                } else {
                    SectionView(section: model.section, model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .id(model.showsBrief ? "brief" : model.section.id.uuidString)
            .transition(.opacity.combined(with: .offset(y: 8)))
        }
        .padding(.horizontal, layout == nil ? sidePadding : 12)
        .padding(.top, layout == nil && detached ? 10 : 0)
        .padding(.bottom, layout == nil ? bottomPadding : 8)
        .frame(width: layout?.width ?? model.openSize.width, height: layout?.height ?? model.openSize.height)
        .foregroundStyle(.white)
    }

    /// Narrower tabs once there are many, and scrolling beyond what fits left of the camera.
    private var tabWidth: CGFloat { store.sections.count > 6 ? 24 : 27 }
    private var naturalTabsWidth: CGFloat { CGFloat(store.sections.count) * (tabWidth + 2) + 2 }
    private var tabsWidth: CGFloat {
        let limit: CGFloat = detached || !model.hasNotch ? 340 : (model.openSize.width - model.notchSize.width) / 2 - 36
        return min(naturalTabsWidth, limit)
    }

    private func tabBar(gap: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(store.sections) { section in
                        TabButton(section: section, selected: !model.showsBrief && model.section.id == section.id,
                                  width: tabWidth, namespace: tabs, drop: model.drop) {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { model.select(section) }
                        }
                        .id(section.id)
                    }
                }
                .padding(2)
            }
            .frame(width: tabsWidth + 2)
            .background(Capsule().fill(Theme.card))
            .clipShape(Capsule())
            .onChange(of: model.sectionID) { _, id in if let id { withAnimation { proxy.scrollTo(id) } } }
            .onAppear { proxy.scrollTo(model.section.id) }
        }
    }
    /// Tabs sit left of the camera housing, status items right of it.
    private func header(gap: CGFloat, compact: Bool) -> some View {
        HStack(spacing: 8) {
            tabBar(gap: gap)
            Spacer(minLength: gap)
            if let level = power.level, !compact {
                HStack(spacing: 4) {
                    Text("\(level)%").font(Theme.font(11, .semibold).monospacedDigit())
                    Image(systemName: power.symbol).font(.system(size: 12))
                        .foregroundStyle(power.isPluggedIn ? .green : level <= 20 ? .red : .white)
                }
                .padding(.horizontal, 10).frame(height: 24)
                .background(Capsule().fill(Theme.card))
            }
            Button(action: model.openSettings) {
                Image(systemName: "gearshape.fill").font(.system(size: 11))
            }
            .buttonStyle(GlowButtonStyle(size: 24))
            .background(Circle().fill(Theme.card))
            .help("Settings")
        }
        .frame(height: detached ? 30 : model.notchSize.height)
    }
}

/// A section's button. Holding dragged files over it switches to that section, so they can be dropped there.
private struct TabButton: View {
    let section: PanelSection
    let selected: Bool
    let width: CGFloat
    let namespace: Namespace.ID
    let drop: ([NSItemProvider]) -> Bool
    let action: () -> Void
    @State private var dragOver = false

    var body: some View {
        Button(action: action) {
            Image(systemName: section.icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(selected ? Color.black : Theme.secondary)
                .frame(width: width, height: 22)
                .background {
                    if selected { Capsule().fill(.white).matchedGeometryEffect(id: "selection", in: namespace) }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(section.name)
        .onDrop(of: [.fileURL], isTargeted: $dragOver) { providers in
            action()
            return drop(providers)
        }
        .onChange(of: dragOver) { _, over in
            guard over else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { if dragOver { action() } }
        }
    }
}
