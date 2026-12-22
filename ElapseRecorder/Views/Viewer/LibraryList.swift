import Luminare
import SwiftUI

/// Luminare applies selection to the outer row, not the label we supply.
enum LibraryRow<Group: Hashable, Item: Identifiable>: Hashable, LuminareSelectionData {
    case heading(Group)
    case item(Item, selectable: Bool = true)

    var value: Item? {
        guard case let .item(item, true) = self else { return nil }
        return item
    }

    var isSelectable: Bool { value != nil }

    static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case let (.heading(left), .heading(right)): left == right
        case let (.item(left, _), .item(right, _)): left.id == right.id
        default: false
        }
    }

    func hash(into hasher: inout Hasher) {
        switch self {
        case let .heading(group): hasher.combine(group)
        case let .item(item, _): hasher.combine(item.id)
        }
    }
}

/// LuminareList selects a set of editable values. Library rows are read-only and have
/// one cursor, identified independently of live changes to counts, titles and dates.
struct LibraryList<Group: Hashable, Item: Identifiable, Header: View, Row: View>: View {
    let rows: [LibraryRow<Group, Item>]
    let selection: Item.ID?
    let onSelect: (Item?) -> Void
    @ViewBuilder let row: (Item) -> Row
    @ViewBuilder let header: (Group) -> Header
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        LuminareList(items: .constant(rows), selection: cursor, id: \.self) { entry in
            switch entry.wrappedValue {
            case let .heading(group):
                header(group)
                    .fontWeight(.medium)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    // A day can be disclosed even though it cannot be selected.
                    .environment(\.isEnabled, isEnabled)
            case let .item(item, _):
                row(item)
            }
        }
        .moveDisabled(true)
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            let forward = press.key == .downArrow
            let current = selection.flatMap { id in rows.firstIndex { $0.value?.id == id } }
            var index = current ?? (forward ? -1 : rows.endIndex)
            repeat {
                index += forward ? 1 : -1
                guard rows.indices.contains(index) else { return .handled }
            } while !rows[index].isSelectable
            onSelect(rows[index].value)
            return .handled
        }
        .luminareListItemCornerRadius(8)
        .luminareListItemHighlightOnHover(true)
        .luminareRoundingBehavior(top: true, bottom: true)
        .luminareSectionDisableInnerPadding(true)
    }

    private var cursor: Binding<Set<LibraryRow<Group, Item>>> {
        Binding {
            guard let selection, let row = rows.first(where: { $0.value?.id == selection }) else { return [] }
            return [row]
        } set: { updated in
            // A modified click may extend the native selection. Follow the new row only.
            if updated.isEmpty {
                onSelect(nil)
            } else if let next = updated.first(where: { $0.isSelectable && $0.value?.id != selection })?.value {
                onSelect(next)
            }
        }
    }
}

extension LibraryList where Group == Item.ID, Header == EmptyView {
    init(
        items: [Item], selection: Item.ID?, onSelect: @escaping (Item?) -> Void,
        isSelectable: (Item) -> Bool = { _ in true }, @ViewBuilder row: @escaping (Item) -> Row
    ) {
        let rows = items.map { LibraryRow<Group, Item>.item($0, selectable: isSelectable($0)) }
        self.init(rows: rows, selection: selection, onSelect: onSelect, row: row, header: { _ in EmptyView() })
    }
}
