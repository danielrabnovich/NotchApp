import SwiftUI
import UniformTypeIdentifiers

/// Settings › Text › Bar over selected text: the bar itself, drawn as it appears over text, edited
/// in place (drag a button to move it, click it to take it off), with a gallery of what else it can
/// hold below: the built-in actions and every AI Command.
struct SelectionBarEditor: View {
    @EnvironmentObject private var s: AppSettings
    @ObservedObject private var store = AICommandStore.shared
    @State private var hovered: SelectionBarItem?
    @State private var dragging: SelectionBarItem?
    /// Its own on/off row; off where the page's header already has the switch (Settings › Text).
    var showsSwitch = true

    private var items: [SelectionBarItem] { SelectionBarItem.current(settings: s, commands: store.commands) }

    /// What isn't on the bar: built-ins first, then AI Commands in their own order.
    private var available: [SelectionBarItem] {
        let on = Set(items)
        return (SelectionBarItem.builtIns.filter(\.isAvailable) + store.commands.map { .command($0.id) }).filter { !on.contains($0) }
    }

    private var isFull: Bool { items.count >= SelectionBarItem.limit }

    var body: some View {
        Section {
            if showsSwitch {
                ToggleRow("Bar over selected text",
                          subtitle: "Select text in any app and a small bar appears above it, with the buttons you choose here.",
                          isOn: $s.selectionPill)
            }
            if s.selectionPill {
                VStack(spacing: 14) {
                    preview
                    caption
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                gallery
            }
        } header: {
            if !showsSwitch { Text("Bar over selected text") }
        } footer: {
            if s.selectionPill {
                HStack {
                    FooterText("Drag a button to move it, click it to take it off. Make your own buttons with AI Commands above.")
                    Spacer()
                    if s.selectionBarItems != nil {
                        Button("Reset") { withAnimation(.snappy) { s.selectionBarItems = nil } }
                            .buttonStyle(.link)
                            .font(.caption)
                    }
                }
            }
        }
    }

    // MARK: - The bar

    private var preview: some View {
        HStack(spacing: 2) {
            if items.isEmpty {
                Text("Add a button below")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(height: 24)
                    .padding(.horizontal, 12)
            }
            ForEach(Array(items.enumerated()), id: \.element) { index, item in
                if index > 0, item.isCommand, !items[index - 1].isCommand {
                    Divider().frame(height: 16).overlay(Color.white.opacity(0.2))
                }
                barIcon(item)
            }
        }
        .padding(4)
        .background(Capsule().fill(Color.black.opacity(0.88)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
        .environment(\.colorScheme, .dark)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: items)
    }

    private func barIcon(_ item: SelectionBarItem) -> some View {
        let over = hovered == item
        return Button {
            remove(item)
        } label: {
            Image(systemName: over ? "minus" : item.icon(in: store.commands))
                .font(.system(size: 12, weight: over ? .bold : .medium))
                .foregroundStyle(over ? Color.red.opacity(0.95) : .white.opacity(0.9))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 28, height: 24)
                .background(Capsule().fill(Color.white.opacity(over ? 0.13 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(dragging == item ? 0.35 : 1)
        .onHover { inside in
            // A drag let go outside the window never reports a drop: the next hover ends it.
            if inside, dragging != nil, NSEvent.pressedMouseButtons == 0 { dragging = nil }
            withAnimation(.easeOut(duration: 0.12)) { hovered = inside ? item : (hovered == item ? nil : hovered) }
        }
        .help("\(item.title(in: store.commands)): click to remove")
        .accessibilityLabel(item.title(in: store.commands))
        .accessibilityHint("Removes it from the bar")
        .onDrag {
            dragging = item
            return NSItemProvider(object: item.id as NSString)
        }
        .onDrop(of: [.text], delegate: Reorder(target: item, dragging: $dragging, move: move))
    }

    /// The name and job of the button under the pointer, under the bar (where the tooltip would be).
    private var caption: some View {
        Group {
            if let hovered {
                Text(hovered.title(in: store.commands)).fontWeight(.semibold)
                    + Text("  ·  ") + Text(hovered.detail(in: store.commands)).foregroundStyle(.secondary)
            } else {
                Text("\(items.count) of \(SelectionBarItem.limit) buttons").foregroundStyle(.tertiary)
            }
        }
        .font(.caption)
        .lineLimit(1)
        .frame(height: 14)
        .animation(.easeOut(duration: 0.12), value: hovered)
    }

    // MARK: - What can go on it

    @ViewBuilder private var gallery: some View {
        if !available.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(available) { item in
                    chip(item)
                }
            }
            .padding(.vertical, 4)
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: available)
        }
    }

    private func chip(_ item: SelectionBarItem) -> some View {
        Button {
            add(item)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: item.icon(in: store.commands))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(item.isCommand ? Color.indigo.gradient : Color.gray.gradient))
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title(in: store.commands)).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Text(item.detail(in: store.commands)).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "plus.circle.fill")
                    .foregroundStyle(isFull ? Color.secondary.opacity(0.4) : Color.accentColor)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isFull)
        .help(isFull ? "The bar holds \(SelectionBarItem.limit) buttons: take one off first" : "Add to the bar")
        .accessibilityLabel("Add \(item.title(in: store.commands))")
    }

    // MARK: - Editing

    private func save(_ list: [SelectionBarItem]) {
        s.selectionBarItems = list.map(\.id)
    }

    private func add(_ item: SelectionBarItem) {
        guard !isFull else { return }
        var list = items
        // Built-ins go before the commands, so the hairline between them stays in one place.
        if item.isCommand { list.append(item) } else { list.insert(item, at: list.firstIndex(where: \.isCommand) ?? list.count) }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { save(list) }
    }

    private func remove(_ item: SelectionBarItem) {
        hovered = nil
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { save(items.filter { $0 != item }) }
    }

    private func move(_ item: SelectionBarItem, before target: SelectionBarItem) {
        var list = items
        guard item != target, let from = list.firstIndex(of: item), let to = list.firstIndex(of: target) else { return }
        list.remove(at: from)
        list.insert(item, at: to)
        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) { save(list) }
    }

    /// Moves the dragged button into the place of the one it's over, live, as Finder's toolbar does.
    private struct Reorder: DropDelegate {
        let target: SelectionBarItem
        @Binding var dragging: SelectionBarItem?
        let move: (SelectionBarItem, SelectionBarItem) -> Void

        func dropEntered(info: DropInfo) {
            guard let dragging, dragging != target else { return }
            move(dragging, target)
        }

        func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

        func performDrop(info: DropInfo) -> Bool {
            dragging = nil
            return true
        }
    }
}
