import SwiftUI

// MARK: - Backgrounds

/// App background: near-black plum with a soft glow from the top.
struct PCBackground: View {
    var glow: Color = .pcGlow
    var body: some View {
        ZStack {
            Color.pcInk
            RadialGradient(colors: [glow.opacity(0.55), .clear], center: .init(x: 0.5, y: -0.05),
                           startRadius: 10, endRadius: 520)
        }
        .ignoresSafeArea()
    }
}

// MARK: - Cards

struct PCCard<Content: View>: View {
    var padding: CGFloat = 16
    var radius: CGFloat = 26
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.pcPlum))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Color.pcStroke, lineWidth: 1))
    }
}

extension View {
    func pcCard(radius: CGFloat = 26, fill: Color = .pcPlum) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Color.pcStroke, lineWidth: 1))
    }

    /// Frosted plum glass for things floating over the globe or photos.
    func pcGlass(radius: CGFloat = 22) -> some View {
        background(.ultraThinMaterial.opacity(0.9), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.pcInk.opacity(0.35)))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
    }
}

// MARK: - Text

struct SectionHeader: View {
    let title: String
    var action: String? = nil
    var onAction: (() -> Void)? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(.title3, design: .rounded, weight: .bold))
            Spacer()
            if let action, let onAction {
                Button(action, action: onAction).font(.subheadline.weight(.semibold)).foregroundStyle(Color.pcLilac)
            }
        }
    }
}

extension Font {
    static func pcDisplay(_ size: CGFloat) -> Font { .system(size: size, weight: .heavy, design: .rounded) }
}

// MARK: - Buttons

/// White capsule, dark label (primary action).
struct PCPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.headline, design: .rounded, weight: .bold))
            .foregroundStyle(Color.pcInk)
            .padding(.horizontal, 22).padding(.vertical, 15)
            .frame(maxWidth: .infinity)
            .background(Capsule().fill(Color.white))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Lilac→pink capsule (the "make it" moments).
struct PCAccentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.headline, design: .rounded, weight: .bold))
            .foregroundStyle(Color.pcInk)
            .padding(.horizontal, 22).padding(.vertical, 15)
            .frame(maxWidth: .infinity)
            .background(Capsule().fill(.pcAccent))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Raised plum capsule (secondary).
struct PCSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.subheadline, design: .rounded, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(Capsule().fill(Color.pcRaised))
            .overlay(Capsule().stroke(Color.pcStroke, lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Round icon button (close, back, share...).
struct CircleIconButton: View {
    let systemName: String
    var size: CGFloat = 40
    var filled = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundStyle(filled ? Color.pcInk : .white)
                .frame(width: size, height: size)
                .background(Circle().fill(filled ? Color.white : Color.pcInk.opacity(0.55)))
                .overlay(Circle().stroke(Color.white.opacity(filled ? 0 : 0.14), lineWidth: 1))
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
    }
}

// MARK: - Chips

struct Chip: View {
    let title: String
    var systemImage: String? = nil
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage { Image(systemName: systemImage) }
                Text(title)
            }
            .font(.system(.subheadline, design: .rounded, weight: .semibold))
            .foregroundStyle(selected ? Color.pcInk : .white)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Capsule().fill(selected ? Color.white : Color.pcRaised))
            .overlay(Capsule().stroke(Color.pcStroke, lineWidth: selected ? 0 : 1))
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.15), value: selected)
    }
}

// MARK: - Stat tile

struct StatTile: View {
    let value: String
    let label: String
    var systemImage: String? = nil
    var tint: Color = .pcLilac
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let systemImage {
                Image(systemName: systemImage).font(.system(size: 14, weight: .bold)).foregroundStyle(tint)
                    .frame(width: 30, height: 30).background(Circle().fill(tint.opacity(0.15)))
            }
            Text(value).font(.pcDisplay(24)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                .contentTransition(.numericText())
                .animation(Motion.select, value: value)
            Text(label).font(.system(.caption, design: .rounded, weight: .semibold)).foregroundStyle(Color.pcSecondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pcCard(radius: 22)
    }
}

// MARK: - Tab bar

struct PCTabBar: View {
    @Binding var tab: AppModel.Tab
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let items: [(AppModel.Tab, String, String)] = [
        (.home, "house.fill", "Home"), (.explore, "globe.americas.fill", "Globe"),
        (.trips, "suitcase.fill", "Trips"), (.passport, "book.closed.fill", "Passport"),
        (.settings, "slider.horizontal.3", "Settings"),
    ]
    var body: some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.0) { item in
                let selected = tab == item.0
                Button {
                    withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.78)) { tab = item.0 }
                } label: {
                    Image(systemName: item.1)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(selected ? Color.pcInk : Color.white.opacity(0.75))
                        .symbolEffect(.bounce.down, value: selected && !reduceMotion)
                        .frame(width: 50, height: 50)
                        .background {
                            if selected {
                                Circle().fill(Color.white).matchedGeometryEffect(id: "tab", in: selection)
                            }
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.2)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .frame(maxWidth: .infinity)
            }
        }
        .padding(6)
        .background(Capsule().fill(Color.pcPlum.opacity(0.92)))
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.1), lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: 20, y: 8)
        .padding(.horizontal, 22)
        .sensoryFeedback(.selection, trigger: tab)
    }
}

// MARK: - Misc

extension Date {
    func pcRange(to end: Date) -> String {
        let cal = Calendar.current
        let fmt = Date.FormatStyle().month(.abbreviated).day()
        if cal.isDate(self, inSameDayAs: end) { return formatted(fmt) }
        if cal.isDate(self, equalTo: end, toGranularity: .month) {
            return "\(formatted(fmt))–\(end.formatted(.dateTime.day()))"
        }
        return "\(formatted(fmt)) – \(end.formatted(fmt))"
    }
}

/// Simple flow of country flags etc.
struct FlagRow: View {
    let flags: [String]
    var body: some View {
        HStack(spacing: -6) {
            ForEach(Array(flags.prefix(6).enumerated()), id: \.offset) { _, f in
                Text(f).font(.system(size: 18))
                    .frame(width: 30, height: 30).background(Circle().fill(Color.pcRaised))
                    .overlay(Circle().stroke(Color.pcPlum, lineWidth: 2))
            }
            if flags.count > 6 {
                Text("+\(flags.count - 6)").font(.caption.bold())
                    .frame(width: 30, height: 30).background(Circle().fill(Color.pcRaised))
            }
        }
    }
}

// MARK: - Motion

/// Shared motion tokens, so every screen moves the same way.
enum Motion {
    static let press = Animation.snappy(duration: 0.2)
    static let select = Animation.snappy(duration: 0.28)
    static let appear = Animation.smooth(duration: 0.45)
    static let pop = Animation.spring(response: 0.35, dampingFraction: 0.72)
}

/// Gentle press-down for tappable cards and chips.
struct PressScaleStyle: ButtonStyle {
    var scale: CGFloat = 0.97
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.92 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

extension View {
    /// Fades and lifts content in, staggered by `index`. Skipped with Reduce Motion.
    func staggeredAppear(_ index: Int, shown: Bool) -> some View {
        modifier(StaggeredAppear(index: index, shown: shown))
    }
}

private struct StaggeredAppear: ViewModifier {
    let index: Int
    let shown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 14)
            .animation(reduceMotion ? .easeOut(duration: 0.2) : Motion.appear.delay(min(Double(index), 8) * 0.045), value: shown)
    }
}

// MARK: - Undo toast

/// "Trip removed · Undo" pill at the bottom of the screen after something goes to the bin.
struct UndoToast: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        // Only right after a removal: never a stale one when you open a screen later.
        if let item = model.lastRemoved, Date().timeIntervalSince(item.removedAt) < 5 {
            HStack(spacing: 12) {
                Image(systemName: "trash.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(Color.pcPink)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.kind == .trip ? "Trip removed" : "Stop removed").font(.system(.subheadline, design: .rounded, weight: .bold))
                    Text("\(item.flag ?? "") \(item.title)").font(.caption).foregroundStyle(Color.pcSecondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Button("Undo") { withAnimation(Motion.pop) { model.restore(item) } }
                    .font(.system(.subheadline, design: .rounded, weight: .heavy))
                    .foregroundStyle(Color.pcLime)
                    .accessibilityHint("Brings the \(item.kind == .trip ? "trip" : "stop") back")
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.pcPlum.opacity(0.92)))
            .pcGlass(radius: 22)
            .shadow(color: .black.opacity(0.4), radius: 16, y: 6)
            .padding(.horizontal, 20)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(item.id)
            .task(id: item.id) {
                try? await Task.sleep(for: .seconds(5))
                if model.lastRemoved?.id == item.id { withAnimation(Motion.appear) { model.lastRemoved = nil } }
            }
        }
    }
}

// MARK: - Small motion pieces

extension View {
    /// Cards in a horizontal carousel ease down a touch as they slide off the edges.
    func carouselTransition() -> some View {
        scrollTransition(.interactive, axis: .horizontal) { content, phase in
            content
                .scaleEffect(phase.isIdentity ? 1 : 0.94)
                .opacity(phase.isIdentity ? 1 : 0.75)
        }
    }
}

/// The Home reel's Play pill, gently breathing so it reads as "press me" without shouting.
struct BreathingPlayPill: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let pill = Label("Play", systemImage: "play.fill")
            .font(.system(.headline, design: .rounded, weight: .bold)).foregroundStyle(Color.pcInk)
            .padding(.horizontal, 22).padding(.vertical, 12).background(Capsule().fill(Color.white))
        if reduceMotion {
            pill
        } else {
            pill.phaseAnimator([false, true]) { view, up in
                view
                    .scaleEffect(up ? 1.04 : 1)
                    .shadow(color: Color.white.opacity(up ? 0.35 : 0), radius: up ? 14 : 4)
            } animation: { _ in .easeInOut(duration: 1.6) }
        }
    }
}
