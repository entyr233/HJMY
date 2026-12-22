import SwiftUI

extension BookshelfSortMode {
    /// One menu definition for Settings and the shelf quick entry.
    /// Native menu toggles own the checkmark, so labels share its leading column and only one item is checked.
    @ViewBuilder
    static func menuItems(selected: BookshelfSortMode, onSelect: @escaping (BookshelfSortMode) -> Void) -> some View {
        ForEach(allCases) { mode in
            Toggle(isOn: Binding(
                get: { mode == selected },
                set: { isOn in
                    if isOn { onSelect(mode) }
                }
            )) {
                Text(mode.title)
            }
        }
    }
}

/// A picker row in Settings backed by `BookshelfSortMode` (matches sibling Settings pickers' native tint & layout).
struct BookshelfSortModeMenuRow: View {
    @Binding var selectionRaw: String
    var title: LocalizedStringKey = "书架排序方式"

    private var selection: Binding<BookshelfSortMode> {
        Binding(
            get: { BookshelfSortMode.fromPersistedValue(selectionRaw) },
            set: { selectionRaw = $0.rawValue }
        )
    }

    var body: some View {
        Picker(title, selection: selection) {
            ForEach(BookshelfSortMode.allCases) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .accessibilityIdentifier("settings.bookshelf.sort")
    }
}
