import SwiftUI

// The shelf. Instruments grouped by medium; each row is a complete
// signal chain you pick up and shoot with.
struct GalleryView: View {
    var initialInstrumentID: String? = nil
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 28) {
                    header
                    ForEach(InstrumentFamily.allCases, id: \.rawValue) { family in
                        section(family)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 40)
            }
            .background(Theme.bg.ignoresSafeArea())
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { id in
                if let instrument = Catalog.instruments.first(where: { $0.id == id }) {
                    ShootView(instrument: instrument)
                }
            }
        }
        .preferredColorScheme(.dark)
        .tint(Theme.amber)
        .onAppear {
            if let id = initialInstrumentID, path.isEmpty,
               Catalog.instruments.contains(where: { $0.id == id }) {
                path = [id]
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("EMULSION")
                .font(.tech(12)).tracking(4)
                .foregroundStyle(Theme.amber)
            Text("Pick up an instrument.")
                .font(.instrument(30))
                .foregroundStyle(Theme.ink)
            Text("Each one is a measured signal chain — glass, medium, transport. Nothing here is a “filter.”")
                .font(.system(size: 13))
                .foregroundStyle(Theme.inkDim)
        }
        .padding(.top, 24)
    }

    private func section(_ family: InstrumentFamily) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(family.rawValue)
                .font(.tech(11)).tracking(3)
                .foregroundStyle(Theme.inkFaint)
            ForEach(Catalog.instruments.filter { $0.family == family }) { instrument in
                NavigationLink(value: instrument.id) {
                    ToolCard(instrument: instrument)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct ToolCard: View {
    let instrument: Instrument

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(instrument.body)
                    .font(.instrument(21))
                    .foregroundStyle(Theme.ink)
                Spacer()
                Text(instrument.era)
                    .font(.tech(11))
                    .foregroundStyle(Theme.inkFaint)
            }
            Text("\(instrument.lens.name)  ·  \(instrument.mediumName)")
                .font(.tech(11.5))
                .foregroundStyle(Theme.amber.opacity(0.85))
            Text(instrument.note)
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.inkDim)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                badge(instrument.formatBadge)
                badge("\(instrument.fps) fps")
                if case .film(let s) = instrument.medium {
                    badge(s.isBW ? "PAN B&W" : s.isSlide ? "REVERSAL" : "COLOR NEG")
                }
            }
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.hairline))
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.tech(9.5)).tracking(1)
            .foregroundStyle(Theme.inkDim)
            .padding(.horizontal, 7).padding(.vertical, 3.5)
            .overlay(Capsule().strokeBorder(Theme.hairline))
    }
}
