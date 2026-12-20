import SwiftUI
import SceneKit
import PhotosUI
import TripCore

/// Everything about the video's look, in one sheet over the live preview. Every choice is
/// curated (pastel trails on dark, matching vehicle sets), so no combination looks off.
struct ReelCustomizeView: View {
    @Binding var options: ReelOptions
    @Binding var styleRaw: String
    let source: ReelSource
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var coverItem: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    do {
                        section("Speed") {
                            Picker("Speed", selection: $options.pace) {
                                ForEach(ReelOptions.Pace.allCases) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            Text(paceNote).font(.caption).foregroundStyle(Color.pcSecondary)
                                .contentTransition(.opacity)
                        }
                    }

                    if source == .year {
                        section("Cover") {
                            HStack(spacing: 14) {
                                LibraryPhoto(id: model.coverPhoto, size: CGSize(width: 120, height: 140))
                                    .frame(width: 58, height: 68)
                                    .padding(4).padding(.bottom, 6).background(Color(white: 0.98))
                                    .rotationEffect(.degrees(-3))
                                    .id(model.coverPhoto)
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Opens the video and shows on Home").font(.caption).foregroundStyle(Color.pcSecondary)
                                    HStack(spacing: 8) {
                                        PhotosPicker(selection: $coverItem, matching: .images, photoLibrary: .shared()) {
                                            Label("Choose photo", systemImage: "photo.on.rectangle")
                                                .font(.system(.subheadline, design: .rounded, weight: .bold))
                                                .padding(.horizontal, 12).padding(.vertical, 8)
                                                .background(Capsule().fill(Color.pcLilac)).foregroundStyle(Color.pcInk)
                                        }
                                        if model.hasCustomCover {
                                            Button("Automatic") { model.setCover(nil) }
                                                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                        }
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(14).pcCard(radius: 22)
                        }
                        .onChange(of: coverItem) { _, new in
                            guard let id = new?.itemIdentifier else { return }
                            model.setCover(id)
                            coverItem = nil
                        }
                    }

                    section("Map") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(GlobeStyle.allCases) { s in
                                    StyleThumb(style: s, selected: s.rawValue == styleRaw) {
                                        withAnimation(Motion.select) { styleRaw = s.rawValue }
                                    }
                                }
                            }
                            .padding(.horizontal, 20)
                        }
                        .padding(.horizontal, -20)
                    }

                    section("Colours") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(RoutePalette.allCases) { p in
                                    PaletteChip(palette: p, selected: p == options.palette) {
                                        withAnimation(Motion.select) { options.palette = p }
                                    }
                                }
                            }
                            .padding(.horizontal, 20)
                        }
                        .padding(.horizontal, -20)
                    }

                    do {
                        section("Vehicles") {
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                                ForEach(VehicleSet.allCases) { v in
                                    VehicleCard(set: v, palette: options.palette, selected: v == options.vehicles) {
                                        withAnimation(Motion.select) { options.vehicles = v }
                                    }
                                }
                            }
                        }
    
                        section("Extras") {
                            VStack(spacing: 0) {
                                toggle("Photo at each stop", "A polaroid pops up when you arrive", "photo.fill", $options.showPhotos)
                                divider
                                toggle("Date ticker", "A little flip calendar that runs with the trip", "calendar", $options.showDate)
                                divider
                                toggle("Separate flight arcs", "Each repeat flight gets its own arc. Repeat drives brighten the same road.", "point.topleft.down.to.point.bottomright.curvepath.fill", $options.separateTrails)
                                divider
                                toggle("New country glow", "Borders light up the first time you enter a country", "sparkles", $options.countryGlow)
                            }
                            .pcCard(radius: 22)
                            if options.showPhotos {
                                Text("To choose which photo shows at a stop, open the trip in Edit trips and tap Video photo.")
                                    .font(.caption).foregroundStyle(Color.pcSecondary)
                                    .transition(.opacity)
                            }
                        }
                    }

                    Button {
                        withAnimation(Motion.select) {
                            options = ReelOptions()
                            styleRaw = GlobeStyle.satellite.rawValue
                        }
                    } label: { Label("Reset to default", systemImage: "arrow.counterclockwise") }
                        .buttonStyle(PCSecondaryButtonStyle())
                        .frame(maxWidth: .infinity)
                        .disabled(isDefault)
                }
                .padding(20)
            }
            .scrollIndicators(.hidden)
            .navigationTitle("Customise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.bold() } }
            .sensoryFeedback(.selection, trigger: options)
            .sensoryFeedback(.selection, trigger: styleRaw)
        }
        .tint(.pcLilac)
        .preferredColorScheme(.dark)
    }

    private var isDefault: Bool {
        let d = ReelOptions()
        let same = options == d
        return same && styleRaw == GlobeStyle.satellite.rawValue
    }

    private var paceNote: String {
        let len = model.story(for: source, options: options)?.duration ?? 0
        return "Video length " + ReelPlayerView.time(len)
    }

    private var divider: some View { Rectangle().fill(Color.pcStroke).frame(height: 1).padding(.leading, 56) }

    private func toggle(_ title: String, _ subtitle: String, _ icon: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value.animation(Motion.select)) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 14, weight: .bold))
                    .foregroundStyle(value.wrappedValue ? Color.pcInk : Color.pcSecondary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(value.wrappedValue ? Color.pcLilac : Color.pcRaised))
                    .symbolEffect(.bounce, value: value.wrappedValue)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(.subheadline, design: .rounded, weight: .semibold))
                    Text(subtitle).font(.caption).foregroundStyle(Color.pcSecondary)
                }
            }
        }
        .tint(.pcLilac)
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private func section<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased()).font(.caption2.weight(.heavy)).tracking(1.2).foregroundStyle(Color.pcSecondary)
            content()
        }
    }
}

private struct StyleThumb: View {
    let style: GlobeStyle
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(uiImage: style.texture()).resizable().scaledToFill()
                    .frame(width: 64, height: 64)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(selected ? Color.white : Color.white.opacity(0.1), lineWidth: selected ? 3 : 1))
                    .padding(3)
                    .scaleEffect(selected ? 1 : 0.92)
                Text(style.title).font(.system(.caption2, design: .rounded, weight: .semibold))
                    .foregroundStyle(selected ? .white : Color.pcSecondary)
                    .lineLimit(1)
            }
            .frame(width: 78)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(style.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct PaletteChip: View {
    let palette: RoutePalette
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                HStack(spacing: -6) {
                    ForEach(Array(palette.swatch.enumerated()), id: \.offset) { _, c in
                        Circle().fill(c).frame(width: 22, height: 22)
                            .overlay(Circle().stroke(Color.pcPlum, lineWidth: 2))
                    }
                }
                Text(palette.title).font(.system(.caption, design: .rounded, weight: .semibold))
                    .foregroundStyle(selected ? Color.pcInk : .white)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(selected ? Color.white : Color.pcRaised))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.pcStroke, lineWidth: selected ? 0 : 1))
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("\(palette.title) colours")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct VehicleCard: View {
    let set: VehicleSet
    let palette: RoutePalette
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(uiImage: VehicleThumbnails.image(set: set, palette: palette))
                    .resizable().scaledToFit()
                    .frame(maxWidth: .infinity)
                    .frame(height: 64)
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(set.title).font(.system(.subheadline, design: .rounded, weight: .bold))
                        Text(set.subtitle).font(.caption2).foregroundStyle(Color.pcSecondary)
                    }
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.pcLime : Color.pcSecondary)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.pcPlum))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(selected ? Color.pcLilac : Color.pcStroke, lineWidth: selected ? 2 : 1))
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("\(set.title) vehicles, \(set.subtitle)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Little renders of each vehicle set (plane, car, train, boat in a row), made once.
@MainActor
enum VehicleThumbnails {
    private static var cache: [String: UIImage] = [:]
    private static let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)

    static func image(set: VehicleSet, palette: RoutePalette) -> UIImage {
        let key = "\(set.rawValue)-\(palette.rawValue)"
        if let img = cache[key] { return img }
        let scene = SCNScene()
        scene.background.contents = UIColor.clear
        for (i, t) in [Transport.flight, .drive, .train, .boat].enumerated() {
            let v = Vehicles.make(t, set: set, accent: palette.accent(for: t))
            v.simdPosition = simd_float3(Float(i) * 1.15 - 1.72, t == .flight ? 0.25 : 0, 0)
            v.simdEulerAngles = simd_float3(0, -0.75, 0)
            scene.rootNode.addChildNode(v)
        }
        let key1 = SCNNode(); key1.light = SCNLight(); key1.light!.type = .directional; key1.light!.intensity = 900
        key1.simdEulerAngles = simd_float3(-0.9, 0.5, 0)
        scene.rootNode.addChildNode(key1)
        let amb = SCNNode(); amb.light = SCNLight(); amb.light!.type = .ambient; amb.light!.intensity = 500
        scene.rootNode.addChildNode(amb)
        let cam = SCNNode(); cam.camera = SCNCamera()
        cam.camera!.usesOrthographicProjection = true
        cam.camera!.orthographicScale = 0.75
        cam.simdPosition = simd_float3(0, 2.2, 3.2)
        cam.simdLook(at: simd_float3(0, 0.1, 0))
        scene.rootNode.addChildNode(cam)
        renderer.scene = scene
        renderer.pointOfView = cam
        let img = renderer.snapshot(atTime: 0, with: CGSize(width: 440, height: 160), antialiasingMode: .multisampling4X)
        cache[key] = img
        return img
    }
}
