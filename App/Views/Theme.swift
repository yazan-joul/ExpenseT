import SwiftUI
import Charts
import ExpenseCore

// MARK: - Background & cards

/// Soft, airy gradient with two colored glows. Light: lavender → peach. Dark: deep indigo → plum.
struct AppBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            LinearGradient(colors: dark
                           ? [Color(hex: "#17112E"), Color(hex: "#1E1430"), Color(hex: "#0C0B12")]
                           : [Color(hex: "#EEE8FF"), Color(hex: "#FFF2EA"), Color(hex: "#F7F6FB")],
                           startPoint: .top, endPoint: .bottom)
            Circle()
                .fill(Color(hex: "#8B5CF6").opacity(dark ? 0.35 : 0.22))
                .frame(width: 420, height: 420)
                .blur(radius: 90)
                .offset(x: -150, y: -330)
            Circle()
                .fill(Color(hex: "#FB923C").opacity(dark ? 0.22 : 0.20))
                .frame(width: 360, height: 360)
                .blur(radius: 90)
                .offset(x: 170, y: -260)
            Circle()
                .fill(Color(hex: "#14B8A6").opacity(dark ? 0.12 : 0.10))
                .frame(width: 380, height: 380)
                .blur(radius: 110)
                .offset(x: 120, y: 420)
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// Gradient screen background; also clears List/Form backgrounds.
    func screenBackground() -> some View {
        self.scrollContentBackground(.hidden)
            .background(AppBackground())
    }
}

struct Card<Content: View>: View {
    var padding: CGFloat = 18
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(Color.white.opacity(scheme == .dark ? 0.10 : 0.55), lineWidth: 1)
            )
            .shadow(color: .black.opacity(scheme == .dark ? 0.25 : 0.06), radius: 18, y: 8)
    }
}

struct SectionLabel: View {
    let title: String
    var trailing: String?
    var body: some View {
        HStack {
            Text(title.uppercased()).font(.caption.weight(.semibold)).tracking(0.8).foregroundStyle(.secondary)
            Spacer()
            if let trailing { Text(trailing).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

/// Small rounded stat used in hero cards.
struct StatPill: View {
    let label: String
    let value: String
    var color: Color = .primary
    var symbol: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).font(.caption2.weight(.bold)) }
                Text(label).font(.caption)
            }
            .foregroundStyle(.secondary)
            Text(value).font(.headline.monospacedDigit()).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Month switcher used on Overview and Budgets.
struct MonthSwitcher: View {
    let month: MonthKey
    var note: String?
    var noteColor: Color = .secondary
    var canGoForward: Bool
    var onChange: (Int) -> Void

    var body: some View {
        HStack(spacing: 14) {
            Button { onChange(-1) } label: { Image(systemName: "chevron.left").font(.subheadline.weight(.semibold)) }
            VStack(spacing: 1) {
                Text(month.longName).font(.headline)
                if let note { Text(note).font(.caption2).foregroundStyle(noteColor) }
            }
            .frame(minWidth: 150)
            Button { onChange(1) } label: { Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)) }
                .disabled(!canGoForward)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
    }
}

// MARK: - Donut with legend

struct DonutSlice: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let value: Double
    let color: Color
}

@MainActor
enum DonutData {
    /// Top `limit` categories plus an "Other" slice.
    static func slices(_ byCategory: [String: Double], styles: [String: CategoryStyle], limit: Int = 5) -> [DonutSlice] {
        let sorted = byCategory.filter { $0.value > 0 }.sorted { $0.value > $1.value }
        var out = sorted.prefix(limit).map {
            DonutSlice(name: $0.key, value: $0.value, color: (styles[$0.key] ?? CategoryStyle.lookup($0.key, in: [])).color)
        }
        let rest = sorted.dropFirst(limit).map(\.value).reduce(0, +)
        if rest > 0 { out.append(DonutSlice(name: "Other", value: rest, color: .gray.opacity(0.45))) }
        return out
    }
}

struct CategoryDonut: View {
    let slices: [DonutSlice]
    var centerTitle: String = "Spent"
    var size: CGFloat = 150
    var showLegend = true

    private var total: Double { slices.map(\.value).reduce(0, +) }

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            Chart(slices) { s in
                SectorMark(angle: .value("₪", s.value), innerRadius: .ratio(0.64), angularInset: 1.8)
                    .cornerRadius(5)
                    .foregroundStyle(s.color)
            }
            .chartLegend(.hidden)
            .frame(width: size, height: size)
            .overlay {
                VStack(spacing: 0) {
                    Text(centerTitle).font(.caption2).foregroundStyle(.secondary)
                    Text(Money.format(total)).font(.subheadline.weight(.bold).monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
                .frame(width: size * 0.56)
            }
            if showLegend {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(slices) { s in
                        HStack(spacing: 8) {
                            Circle().fill(s.color).frame(width: 9, height: 9)
                            Text(s.name).font(.caption).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(total > 0 ? "\(Int((s.value / total * 100).rounded()))%" : "–")
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Budget gauge (half circle, colored by category)

struct GaugeSegment: Identifiable {
    var id: String { name }
    let name: String
    let value: Double
    let color: Color
}

struct BudgetGauge: View {
    let segments: [GaugeSegment]
    let budget: Double
    var lineWidth: CGFloat = 26

    private var spent: Double { segments.map(\.value).reduce(0, +) }
    private var scale: Double { max(budget, spent, 1) }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack {
                HalfArc(from: 0, to: 1)
                    .stroke(Color.primary.opacity(0.10), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                ForEach(Array(arcs.enumerated()), id: \.offset) { _, arc in
                    HalfArc(from: arc.start, to: arc.end)
                        .stroke(arc.color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .shadow(color: arc.color.opacity(0.45), radius: 6)
                }
            }
            .frame(width: w, height: w / 2 + lineWidth / 2)
        }
        .aspectRatio(2, contentMode: .fit)
    }

    /// Segments drawn back-to-front so round caps overlap nicely.
    private var arcs: [(start: Double, end: Double, color: Color)] {
        var start = 0.0
        var out: [(Double, Double, Color)] = []
        for s in segments where s.value > 0 {
            let end = min(1, start + s.value / scale)
            out.append((start, end, s.color))
            start = end
        }
        return out.reversed()
    }
}

/// Upper half-circle from the left (0) to the right (1).
struct HalfArc: Shape {
    var from: Double
    var to: Double

    func path(in rect: CGRect) -> Path {
        let inset: CGFloat = 14
        let radius = min(rect.width / 2, rect.height) - inset
        let center = CGPoint(x: rect.midX, y: rect.maxY - inset)
        var p = Path()
        p.addArc(center: center, radius: radius,
                 startAngle: .degrees(180 + 180 * from), endAngle: .degrees(180 + 180 * max(from, to)), clockwise: false)
        return p
    }
}

// MARK: - Merchant names

enum MerchantText {
    /// Keeps long descriptors readable: at most ~22 characters, cut on a word boundary.
    static func short(_ name: String, max: Int = 22) -> String {
        guard name.count > max else { return name }
        var out = ""
        for word in name.split(separator: " ") {
            if out.count + word.count + 1 > max { break }
            out += (out.isEmpty ? "" : " ") + word
        }
        return out.isEmpty ? String(name.prefix(max)) + "…" : out + "…"
    }
}
