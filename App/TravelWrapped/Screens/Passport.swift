import SwiftUI
import TripCore

// MARK: - Data

/// One stamp per country you were in this year (home country included).
struct CountryStamp: Identifiable, Hashable {
    let code: String
    let name: String
    let flag: String
    let firstVisit: Date
    let placeIDs: [Int]
    let days: Int
    let isHome: Bool
    var id: String { code }
}

enum PassportData {
    static func stamps(_ tl: TravelTimeline) -> [CountryStamp] {
        let home = tl.homeCountryCode
        var byCode: [String: (name: String, flag: String, first: Date, places: [Int], days: Set<Date>)] = [:]
        let cal = Calendar.current
        for v in tl.visits {
            guard tl.places.indices.contains(v.placeID), let n = tl.places[v.placeID].name, let cc = n.countryCode else { continue }
            var e = byCode[cc] ?? (n.country ?? cc, n.flag ?? "🏳️", v.start, [], [])
            e.first = min(e.first, v.start)
            if !e.places.contains(v.placeID) { e.places.append(v.placeID) }
            var d = cal.startOfDay(for: v.start)
            while d <= v.end { e.days.insert(d); d = cal.date(byAdding: .day, value: 1, to: d)! }
            byCode[cc] = e
        }
        return byCode.map { cc, e in
            CountryStamp(code: cc, name: e.name, flag: e.flag, firstVisit: e.first, placeIDs: e.places, days: e.days.count, isHome: cc == home)
        }
        .sorted { $0.isHome != $1.isHome ? $0.isHome : $0.firstVisit < $1.firstVisit }
    }

    static let continentCodes: [String: String] = {
        let table: [String: String] = [
            "Europe": "AD AL AT BA BE BG BY CH CY CZ DE DK EE ES FI FO FR GB GG GI GR HR HU IE IM IS IT JE LI LT LU LV MC MD ME MK MT NL NO PL PT RO RS RU SE SI SK SM UA VA XK",
            "Africa": "DZ AO BJ BW BF BI CM CV CF TD KM CD CG CI DJ EG GQ ER ET GA GM GH GN GW KE LS LR LY MG MW ML MR MU MA MZ NA NE NG RW ST SN SC SL SO ZA SS SD SZ TZ TG TN UG ZM ZW EH RE YT",
            "Asia": "AF AM AZ BH BD BT BN KH CN GE HK IN ID IR IQ IL JP JO KZ KW KG LA LB MO MY MV MN MM NP KP OM PK PS PH QA SA SG KR LK SY TW TJ TH TL TR TM AE UZ VN YE",
            "North America": "AG BS BB BZ CA CR CU DM DO SV GD GT HT HN JM MX NI PA KN LC VC TT US PR AW CW KY BM TC VG VI GL BQ SX MF BL GP MQ",
            "South America": "AR BO BR CL CO EC GY PY PE SR UY VE GF FK",
            "Oceania": "AU FJ KI MH FM NR NZ PW PG WS SB TO TV VU NC PF GU AS CK",
            "Antarctica": "AQ",
        ]
        var out: [String: String] = [:]
        for (continent, codes) in table { for c in codes.split(separator: " ") { out[String(c)] = continent } }
        return out
    }()

    static let continents = ["North America", "South America", "Europe", "Africa", "Asia", "Oceania", "Antarctica"]

    /// Rough per-passenger CO₂ in kg (UK DEFRA-style factors).
    static func carbonKg(_ tl: TravelTimeline) -> (flight: Double, drive: Double, train: Double, boat: Double) {
        var f = 0.0, d = 0.0, t = 0.0, b = 0.0
        for leg in tl.legs where tl.trips.contains(where: { $0.legIDs.contains(leg.id) }) {
            switch leg.transport {
            case .flight: f += leg.distanceKm * (leg.distanceKm < 3700 ? 0.15 : 0.11)
            case .drive: d += leg.distanceKm * 0.17
            case .train: t += leg.distanceKm * 0.035
            case .boat: b += leg.distanceKm * 0.11
            }
        }
        return (f, d, t, b)
    }

    enum DayKind { case home, away, travel }

    /// Every day of the year: home, away on a trip, or a travel day (a leg left that day).
    static func days(_ tl: TravelTimeline, year: Int) -> [DayKind] {
        let cal = Calendar.current
        guard let start = cal.date(from: DateComponents(year: year, month: 1, day: 1)),
              let n = cal.range(of: .day, in: .year, for: start)?.count else { return [] }
        var out = [DayKind](repeating: .home, count: n)
        func index(_ d: Date) -> Int? {
            let i = cal.dateComponents([.day], from: start, to: cal.startOfDay(for: d)).day ?? -1
            return out.indices.contains(i) ? i : nil
        }
        for trip in tl.trips {
            // Same definition as the engine's days away: first to last day with photos away.
            let away = tl.visits(in: trip).filter { $0.placeID != tl.homePlaceID }
            guard let first = away.first?.start, let last = away.last?.end else { continue }
            let a = index(first) ?? 0, b = index(last) ?? n - 1
            if a <= b { for i in a...b { out[i] = .away } }
            for id in trip.legIDs { if let leg = tl.legs.first(where: { $0.id == id }), let i = index(leg.arrival) { out[i] = .travel } }
        }
        return out
    }
}

// MARK: - Passport tab

struct PassportView: View {
    @Environment(AppModel.self) private var model
    @State private var openStamp: CountryStamp?
    @State private var sharing = false

    var body: some View {
        NavigationStack {
            ZStack {
                PCBackground()
                if let tl = model.timeline {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 22) {
                            Text("Passport").font(.pcDisplay(34)).padding(.top, 8)
                            PassportCover(tl: tl, year: model.isAllYears ? "ALL" : String(model.year))
                            stampsSection(tl)
                            CoverageCard(stamps: PassportData.stamps(tl))
                            WrappedSection()
                            if !model.isAllYears {
                                SectionHeader(title: "Your year, day by day")
                                AwayCalendar(days: PassportData.days(tl, year: model.year), year: model.year, daysAway: tl.stats.daysAway)
                            }
                            SectionHeader(title: "Footprint")
                            CarbonCard(kg: PassportData.carbonKg(tl))
                            GuessCard(actualKm: tl.stats.kmFlown + tl.stats.kmDriven + tl.stats.kmByTrain)
                            Button { sharing = true } label: { Label("Share your year card", systemImage: "square.and.arrow.up") }
                                .buttonStyle(PCAccentButtonStyle())
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 120)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $openStamp) { stamp in CountrySheet(stamp: stamp) }
            .sheet(isPresented: $sharing) { YearCardShareView() }
        }
    }

    private func stampsSection(_ tl: TravelTimeline) -> some View {
        let stamps = PassportData.stamps(tl)
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Stamps · \(stamps.count)")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 14) {
                ForEach(Array(stamps.enumerated()), id: \.element.id) { i, s in
                    Button { openStamp = s } label: { StampView(stamp: s, index: i, withYear: model.isAllYears).stampIn(i) }
                        .buttonStyle(PressScaleStyle(scale: 0.94))
                }
            }
            .padding(14)
            .pcCard()
        }
    }
}

/// The passport's "photo page": travel type, year and a machine-readable-zone joke.
struct PassportCover: View {
    let tl: TravelTimeline
    let year: String
    var body: some View {
        let p = Insights.personality(tl)
        let s = tl.stats
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image("postcard-mark").resizable().renderingMode(.template).scaledToFit().frame(height: 22)
                Text("POSTCARD PASSPORT").font(.system(.caption, design: .rounded, weight: .heavy)).tracking(2)
                Spacer()
                Text(year).font(.system(.caption, design: .monospaced, weight: .bold))
            }
            .foregroundStyle(Color.pcInk.opacity(0.8))
            HStack(spacing: 14) {
                Text(p.emoji).font(.system(size: 44))
                    .frame(width: 78, height: 92)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.45)))
                VStack(alignment: .leading, spacing: 4) {
                    Text("TRAVEL TYPE").font(.system(size: 10, weight: .heavy, design: .rounded)).tracking(1.5).opacity(0.6)
                    Text(p.name).font(.pcDisplay(22)).lineLimit(1).minimumScaleFactor(0.7)
                    Text(p.blurb).font(.system(.footnote, design: .rounded)).opacity(0.75).lineLimit(2)
                }
                .foregroundStyle(Color.pcInk)
            }
            Text(mrz(s)).font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.pcInk.opacity(0.55)).lineLimit(1).minimumScaleFactor(0.5)
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(LinearGradient(colors: [Color.pcLilac, Color.pcPink.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(alignment: .topTrailing) {
            Image(systemName: "globe.americas.fill").font(.system(size: 120)).foregroundStyle(.white.opacity(0.12)).offset(x: 20, y: -10)
                .clipped()
        }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func mrz(_ s: YearStats) -> String {
        let km = Int(s.kmFlown + s.kmDriven + s.kmByTrain)
        return "P<PSTCRD<<\(year)<<\(s.trips)TRIPS<<\(s.countries.count)CTRY<<\(km)KM<<<<<<<<<<<<"
    }
}

/// A rubber-stamp look: dashed double border, slight rotation, ink colour from the theme.
struct StampView: View {
    let stamp: CountryStamp
    let index: Int
    /// Show the year too (the all-years passport spans many).
    var withYear = false
    private var tint: Color { [Color.pcLilac, .pcPink, .pcLime, .pcSky][(stamp.code.unicodeScalars.reduce(0) { $0 + Int($1.value) } + index) % 4] }
    private var angle: Double { Double((stamp.code.unicodeScalars.map { Int($0.value) }.reduce(0, +) * 7) % 17) - 8 }
    private var round: Bool { index % 3 != 1 }

    var body: some View {
        VStack(spacing: 3) {
            Text(stamp.isHome ? "HOME" : "ENTRY").font(.system(size: 8, weight: .heavy, design: .rounded)).tracking(1.5)
            Text(stamp.flag).font(.system(size: 30))
            Text(stamp.name.uppercased()).font(.system(size: 10, weight: .heavy, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: round ? 62 : 70)
            Text((withYear ? stamp.firstVisit.formatted(.dateTime.day().month(.abbreviated).year(.twoDigits))
                           : stamp.firstVisit.formatted(.dateTime.day().month(.abbreviated))).uppercased())
                .font(.system(size: 8, weight: .bold, design: .monospaced))
        }
        .foregroundStyle(tint)
        .padding(10)
        .frame(width: 96, height: 96)
        .overlay { border }
        .rotationEffect(.degrees(angle))
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(stamp.name), first visited \(stamp.firstVisit.formatted(date: .abbreviated, time: .omitted))")
    }

    @ViewBuilder private var border: some View {
        if round {
            ZStack {
                Circle().stroke(tint, lineWidth: 2.5)
                Circle().inset(by: 5).stroke(tint.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(tint, lineWidth: 2.5)
                RoundedRectangle(cornerRadius: 14, style: .continuous).inset(by: 5)
                    .stroke(tint.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
        }
    }
}

struct CountrySheet: View {
    @Environment(AppModel.self) private var model
    let stamp: CountryStamp
    var body: some View {
        NavigationStack {
            ZStack {
                PCBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 14) {
                            Text(stamp.flag).font(.system(size: 54))
                            VStack(alignment: .leading) {
                                Text(stamp.name).font(.pcDisplay(28))
                                Text("\(stamp.days) day\(stamp.days == 1 ? "" : "s") · first \(stamp.firstVisit.formatted(date: .abbreviated, time: .omitted))")
                                    .foregroundStyle(Color.pcSecondary)
                            }
                        }
                        SectionHeader(title: "Places")
                        ForEach(stamp.placeIDs, id: \.self) { id in
                            NavigationLink { PlaceDetailView(placeID: id).background(PCBackground()) } label: {
                                HStack {
                                    Image(systemName: "mappin.circle.fill").foregroundStyle(Color.pcPink)
                                    Text(model.label(id)).font(.system(.body, design: .rounded, weight: .semibold))
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(Color.pcSecondary)
                                }
                                .padding(16).pcCard(radius: 18)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(18)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// How much of the world you covered: countries out of 195, and continents.
struct CoverageCard: View {
    let stamps: [CountryStamp]
    var body: some View {
        let visited = Set(stamps.compactMap { PassportData.continentCodes[$0.code] })
        let share = Double(stamps.count) / 195
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 16) {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.08), lineWidth: 10)
                    Circle().trim(from: 0, to: max(share, 0.02))
                        .stroke(LinearGradient.pcAccent, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(Int((share * 100).rounded()))%").font(.pcDisplay(20))
                }
                .frame(width: 84, height: 84)
                VStack(alignment: .leading, spacing: 4) {
                    Text("WORLD COVERAGE").font(.system(size: 11, weight: .heavy, design: .rounded)).tracking(1.5).foregroundStyle(Color.pcLilac)
                    Text("\(stamps.count) of 195 countries").font(.system(.title3, design: .rounded, weight: .bold))
                    Text("\(visited.count) of 7 continents").foregroundStyle(Color.pcSecondary)
                }
            }
            FlowChips(items: PassportData.continents.map { ($0, visited.contains($0)) })
        }
        .padding(16)
        .pcCard()
    }
}

struct FlowChips: View {
    let items: [(String, Bool)]
    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(items, id: \.0) { name, on in
                Text(name).font(.system(size: 12, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .foregroundStyle(on ? Color.pcInk : Color.pcSecondary)
                    .background(Capsule().fill(on ? Color.pcLime : Color.white.opacity(0.06)))
            }
        }
    }
}

/// Lays children left to right, wrapping to a new line when the row is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let w = rows.map { $0.width }.max() ?? 0
        let h = rows.map { $0.height }.reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? w, height: h)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }
    private func arrange(width: CGFloat, subviews: Subviews) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        var cur: [Int] = [], x: CGFloat = 0, h: CGFloat = 0
        for (i, sv) in subviews.enumerated() {
            let size = sv.sizeThatFits(.unspecified)
            if !cur.isEmpty && x + spacing + size.width > width {
                rows.append((cur, x, h)); cur = []; x = 0; h = 0
            }
            x += (cur.isEmpty ? 0 : spacing) + size.width
            h = max(h, size.height)
            cur.append(i)
        }
        if !cur.isEmpty { rows.append((cur, x, h)) }
        return rows
    }
}

/// 12 rows of dots, one per day: home, away, or travel day.
struct AwayCalendar: View {
    let days: [PassportData.DayKind]
    let year: Int
    let daysAway: Int
    var body: some View {
        let cal = Calendar.current
        VStack(alignment: .leading, spacing: 5) {
            ForEach(1...12, id: \.self) { m in
                let start = cal.date(from: DateComponents(year: year, month: m, day: 1))!
                let first = cal.ordinality(of: .day, in: .year, for: start)! - 1
                let count = cal.range(of: .day, in: .month, for: start)!.count
                HStack(spacing: 0) {
                    Text(start.formatted(.dateTime.month(.narrow))).font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.pcSecondary).frame(width: 14, alignment: .leading)
                    HStack(spacing: 2) {
                        ForEach(0..<31, id: \.self) { d in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(d < count ? color(first + d) : .clear)
                                .aspectRatio(1, contentMode: .fit)
                        }
                    }
                }
            }
            HStack(spacing: 14) {
                legend(.pcLilac, "away"); legend(.pcPink, "travel day"); legend(Color.white.opacity(0.1), "home")
                Spacer()
                Text("\(daysAway) days away").font(.system(.caption, design: .rounded, weight: .bold))
            }
            .padding(.top, 8)
        }
        .padding(16)
        .pcCard()
    }
    private func color(_ i: Int) -> Color {
        guard days.indices.contains(i) else { return Color.white.opacity(0.06) }
        switch days[i] {
        case .home: return Color.white.opacity(0.1)
        case .away: return .pcLilac
        case .travel: return .pcPink
        }
    }
    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 5) { RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 9, height: 9); Text(t) }
            .font(.system(.caption2, design: .rounded, weight: .semibold)).foregroundStyle(Color.pcSecondary)
    }
}

struct CarbonCard: View {
    let kg: (flight: Double, drive: Double, train: Double, boat: Double)
    var body: some View {
        let total = kg.flight + kg.drive + kg.train + kg.boat
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(total >= 1000 ? String(format: "%.1f t", total / 1000) : "\(Int(total)) kg").font(.pcDisplay(30))
                Text("CO₂, roughly").foregroundStyle(Color.pcSecondary)
                Spacer()
                Image(systemName: "leaf.fill").foregroundStyle(Color.pcLime).font(.title3)
            }
            GeometryReader { geo in
                HStack(spacing: 3) {
                    bar(kg.flight, total, .pcLilac, geo.size.width)
                    bar(kg.drive, total, .pcLime, geo.size.width)
                    bar(kg.train, total, .pcSky, geo.size.width)
                    bar(kg.boat, total, .pcAqua, geo.size.width)
                }
            }
            .frame(height: 12)
            HStack(spacing: 14) {
                row("airplane", .pcLilac, kg.flight); row("car.fill", .pcLime, kg.drive); row("tram.fill", .pcSky, kg.train)
                if kg.boat > 0 { row("ferry.fill", .pcAqua, kg.boat) }
            }
            Text("About what \(max(Int((total / 21).rounded()), 0).formatted()) trees soak up in a year. Per-passenger estimate from distance only.")
                .font(.system(.caption, design: .rounded)).foregroundStyle(Color.pcSecondary)
        }
        .padding(16)
        .pcCard()
    }
    private func bar(_ v: Double, _ total: Double, _ c: Color, _ w: CGFloat) -> some View {
        Capsule().fill(c).frame(width: total > 0 ? max(w * v / total - 3, v > 0 ? 6 : 0) : 0)
    }
    private func row(_ icon: String, _ c: Color, _ v: Double) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).foregroundStyle(c)
            Text(v >= 1000 ? String(format: "%.1f t", v / 1000) : "\(Int(v)) kg")
        }
        .font(.system(.caption, design: .rounded, weight: .bold))
    }
}

/// Guess-then-reveal: a little game before you see the number.
struct GuessCard: View {
    @Environment(AppModel.self) private var model
    let actualKm: Double
    @State private var guess: Double = 20_000
    @State private var revealed = false
    var body: some View {
        let maxKm = max(100_000, (actualKm * 2 / 10_000).rounded(.up) * 10_000)
        VStack(alignment: .leading, spacing: 12) {
            Text(model.isAllYears ? "GUESS YOUR TRAVELS" : "GUESS YOUR YEAR").font(.system(size: 11, weight: .heavy, design: .rounded)).tracking(1.5).foregroundStyle(Color.pcPink)
            Text("How far do you think you travelled?").font(.system(.title3, design: .rounded, weight: .bold))
            Text("\(Int(guess).formatted()) km").font(.pcDisplay(28)).monospacedDigit()
            Slider(value: $guess, in: 0...maxKm, step: 500).tint(Color.pcPink).disabled(revealed)
            if revealed {
                let off = abs(guess - actualKm) / max(actualKm, 1)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Actually: \(Int(actualKm).formatted()) km").font(.system(.headline, design: .rounded))
                    Text(off < 0.1 ? "Spot on! 🎯 Within \(Int(off * 100))%." :
                            guess < actualKm ? "You went \(Int((actualKm - guess)).formatted()) km further than you thought. 🚀" :
                            "A bit less than you thought: off by \(Int(off * 100))%.")
                        .foregroundStyle(Color.pcSecondary)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                Button("Guess again") { withAnimation { revealed = false } }.buttonStyle(PCSecondaryButtonStyle())
            } else {
                Button("Reveal") { withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { revealed = true } }
                    .buttonStyle(PCPrimaryButtonStyle())
            }
        }
        .padding(16)
        .pcCard()
    }
}

// MARK: - Shareable year card

/// A 9:16 image of your year's stats, ready for stories.
struct YearCard: View {
    let tl: TravelTimeline
    let year: Int
    private var isAll: Bool { year == AppModel.allYears }
    var body: some View {
        let s = tl.stats
        let p = Insights.personality(tl)
        let flags = PassportData.stamps(tl).map(\.flag)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image("postcard-mark").resizable().renderingMode(.template).scaledToFit().frame(height: 22)
                Text("postcard.").font(.system(size: 20, weight: .heavy, design: .rounded))
            }
            .foregroundStyle(.white)
            Spacer()
            Text(isAll ? "ALL YEARS" : String(year)).font(.system(size: 22, weight: .heavy, design: .rounded)).foregroundStyle(Color.pcLime)
            Text(isAll ? "My life\nin travel" : "My year\nin travel").font(.system(size: 52, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                .lineSpacing(-6)
            Text(flags.joined(separator: " ")).font(.system(size: 26)).padding(.top, 8).lineLimit(2)
            Spacer()
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    tile("\(Int(s.kmFlown + s.kmDriven + s.kmByTrain).formatted())", "km travelled", .pcLilac)
                    tile("\(s.countries.count)", "countries", .pcPink)
                }
                HStack(spacing: 10) {
                    tile("\(s.trips)", "trips", .pcLime)
                    tile("\(s.daysAway)", "days away", .pcSky)
                }
            }
            Spacer()
            HStack(spacing: 12) {
                Text(p.emoji).font(.system(size: 34))
                VStack(alignment: .leading, spacing: 2) {
                    Text("TRAVEL TYPE").font(.system(size: 10, weight: .heavy, design: .rounded)).tracking(1.5).foregroundStyle(Color.pcSecondary)
                    Text(p.name).font(.system(size: 22, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 20).fill(Color.white.opacity(0.08)))
        }
        .padding(28)
        .frame(width: 360, height: 640)
        .background(
            ZStack {
                Color.pcInk
                RadialGradient(colors: [Color.pcGlow, .clear], center: .topTrailing, startRadius: 10, endRadius: 420)
                RadialGradient(colors: [Color.pcPink.opacity(0.35), .clear], center: .bottomLeading, startRadius: 10, endRadius: 360)
            }
        )
    }
    private func tile(_ v: String, _ l: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(v).font(.system(size: 30, weight: .heavy, design: .rounded)).foregroundStyle(c).lineLimit(1).minimumScaleFactor(0.5)
            Text(l).font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(Color.pcSecondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color.white.opacity(0.06)))
    }
}

struct YearCardShareView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            PCBackground()
            VStack(spacing: 18) {
                HStack {
                    Text("Your year card").font(.pcDisplay(22))
                    Spacer()
                    CircleIconButton(systemName: "xmark") { dismiss() }
                }
                if let tl = model.timeline {
                    YearCard(tl: tl, year: model.year)
                        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                        .scaleEffect(0.85)
                        .frame(width: 306, height: 544)
                        .shadow(color: .black.opacity(0.5), radius: 20, y: 10)
                }
                Spacer(minLength: 0)
                if let image {
                    ShareLink(item: Image(uiImage: image), preview: SharePreview("My year in travel", image: Image(uiImage: image))) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(PCAccentButtonStyle())
                }
            }
            .padding(20)
        }
        .task {
            guard let tl = model.timeline else { return }
            let r = ImageRenderer(content: YearCard(tl: tl, year: model.year))
            r.scale = 3
            image = r.uiImage
        }
    }
}

// MARK: - Stamp-in

extension View {
    /// Stamps "thunk" onto the page the first time the passport opens: drop in big, squash, settle.
    func stampIn(_ index: Int) -> some View { modifier(StampIn(index: index)) }
}

private struct StampIn: ViewModifier {
    let index: Int
    @State private var go = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Only the first time per launch, so scrolling back doesn't replay it.
    @MainActor private static var played = false

    struct Values { var scale = 1.0; var opacity = 1.0 }

    func body(content: Content) -> some View {
        if reduceMotion || Self.played {
            content
        } else {
            content
                .keyframeAnimator(initialValue: Values(scale: 1.6, opacity: 0), trigger: go) { view, v in
                    view.scaleEffect(v.scale).opacity(v.opacity)
                } keyframes: { _ in
                    KeyframeTrack(\.scale) {
                        LinearKeyframe(1.6, duration: 0.02 + 0.05 * Double(min(index, 12)))
                        CubicKeyframe(0.9, duration: 0.16)
                        SpringKeyframe(1.0, duration: 0.3, spring: .snappy)
                    }
                    KeyframeTrack(\.opacity) {
                        LinearKeyframe(0, duration: 0.02 + 0.05 * Double(min(index, 12)))
                        LinearKeyframe(1, duration: 0.1)
                    }
                }
                .onAppear {
                    go = true
                    Task { try? await Task.sleep(for: .seconds(2)); Self.played = true }
                }
        }
    }
}
