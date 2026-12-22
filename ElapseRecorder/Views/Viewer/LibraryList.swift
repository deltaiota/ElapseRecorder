import Luminare
import SwiftUI

/// List identity must survive changes to a running app's title, counts and duration.
struct LibraryRow<Item: Identifiable>: Identifiable, Hashable, LuminareSelectionData {
    let item: Item
    let isSelectable: Bool
    var id: Item.ID { item.id }

    init(_ item: Item, isSelectable: Bool) {
        self.item = item
        self.isSelectable = isSelectable
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Navigation has a single cursor even though LuminareList binds a set.
struct LibraryList<Item: Identifiable, Row: View>: View {
    let items: [Item]
    let selection: Item.ID?
    let onSelect: (Item?) -> Void
    var isSelectable: (Item) -> Bool = { _ in true }
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        let rows = items.map { LibraryRow($0, isSelectable: isSelectable($0)) }
        let cursor = Binding<Set<LibraryRow<Item>>> {
            guard let selection, let current = rows.first(where: { $0.id == selection }) else { return [] }
            return [current]
        } set: { updated in
            if updated.isEmpty {
                if let selection, rows.contains(where: { $0.id == selection }) { onSelect(nil) }
            } else if let next = updated.first(where: { $0.isSelectable && $0.id != selection }) {
                onSelect(next.item)
            }
        }
        LuminareList(items: .constant(rows), selection: cursor, id: \.id) { entry in
            row(entry.wrappedValue.item)
                .selectionDisabled(!entry.wrappedValue.isSelectable)
        }
        .moveDisabled(true)
        .luminareRoundingBehavior(top: true, bottom: true)
    }
}
