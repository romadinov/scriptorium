import ReaderCore
import SwiftUI

/// Books read on any of the reader's devices (positions shared through iCloud), most recent first, grouped by day.
/// Only books still in this library are listed; choosing one opens it (where it was last read, on any device).
struct ReadingHistoryView: View {
    @Environment(LibraryStore.self) private var library
    let onOpen: (Book) -> Void
    @State private var items: [LibraryStore.HistoryItem]?
    @State private var fetching = true

    var body: some View {
        Group {
            if let items, items.isEmpty, !fetching {
                ContentUnavailableView("No Reading History", systemImage: "clock.arrow.circlepath",
                                       description: Text("Books you read on any of your devices appear here."))
            } else if let items, !items.isEmpty {
                List {
                    ForEach(sections(items), id: \.title) { section in
                        Section(section.title) {
                            ForEach(section.items) { item in
                                Button { onOpen(item.book) } label: { row(item) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Reading History")
        .task {
            // Positions not yet downloaded from iCloud are skipped (and requested): look again as they arrive.
            for pass in 0..<6 {
                if pass > 0 { try? await Task.sleep(for: .seconds(3)) }
                await load()
            }
            fetching = false
        }
    }

    private func load() async {
        items = await library.readingHistory()
    }

    private func row(_ item: LibraryStore.HistoryItem) -> some View {
        let position = item.position
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.book.title).font(.headline).lineLimit(2)
                Text("\(position.label) · \(position.device) · \(position.lastRead.formatted(.relative(presentation: .named)))")
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let fraction = position.fraction {
                VStack(alignment: .trailing, spacing: 3) {
                    Text(fraction.formatted(.percent.precision(.fractionLength(0)))).font(.caption).monospacedDigit()
                        .foregroundStyle(.secondary)
                    ProgressView(value: fraction).frame(width: 56)
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private struct DaySection { let title: String; let items: [LibraryStore.HistoryItem] }

    private func sections(_ items: [LibraryStore.HistoryItem]) -> [DaySection] {
        let calendar = Calendar.current
        let now = Date()
        func title(_ date: Date) -> String {
            if calendar.isDateInToday(date) { return "Today" }
            if calendar.isDateInYesterday(date) { return "Yesterday" }
            if let week = calendar.date(byAdding: .day, value: -7, to: now), date > week { return "This Week" }
            return "Earlier"
        }
        var result: [DaySection] = []
        for item in items {
            let name = title(item.position.lastRead)
            if let last = result.last, last.title == name {
                result[result.count - 1] = DaySection(title: name, items: last.items + [item])
            } else {
                result.append(DaySection(title: name, items: [item]))
            }
        }
        return result
    }
}
