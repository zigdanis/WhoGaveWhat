import SwiftUI

/// Chooses all time or one of the years that have gifts. Hidden when there is nothing to choose between.
struct YearMenu: View {
    let years: [Int]
    @Binding var selection: Int?

    var body: some View {
        if years.count > 1 {
            Menu {
                Picker("Year", selection: $selection) {
                    Text("All time").tag(Int?.none)
                    ForEach(years, id: \.self) { year in
                        Text(verbatim: String(year)).tag(Int?.some(year))
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(verbatim: title)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                }
                .font(Font.app(15, .semibold))
            }
            .accessibilityLabel("Year")
            .accessibilityValue(title)
            .tint(Color.textPrimary)
            .accessibilityIdentifier("year-menu")
        }
    }

    private var title: String { selection.map(String.init) ?? String(localized: "All time") }
}
