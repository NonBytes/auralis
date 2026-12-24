import SwiftUI
import AppKit
import Carbon.HIToolbox

struct PaletteCommand: Identifiable {
    let id: String
    let icon: String
    let title: String
    let subtitle: String
    let category: String
    let shortcutHint: String?
    let keywords: String
    let searchIndex: String
    let run: () -> Void

    init(
        id: String,
        icon: String,
        title: String,
        subtitle: String,
        category: String,
        shortcutHint: String?,
        keywords: String,
        run: @escaping () -> Void
    ) {
        self.id = id
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.category = category
        self.shortcutHint = shortcutHint
        self.keywords = keywords
        self.searchIndex = "\(title) \(subtitle) \(category) \(keywords)".lowercased()
        self.run = run
    }
}

struct CommandPaletteView: View {
    @Environment(\.colorScheme) private var colorScheme
    let commandsProvider: (_ query: String) -> [PaletteCommand]
    let onDismiss: () -> Void

    @State private var query: String = ""
    @State private var cachedItems: [PaletteCommand] = []
    @State private var selectedIndex: Int = 0
    @State private var keyMonitor: Any? = nil
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        let items = cachedItems
        VStack(spacing: 0) {
            // Search input header
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(YTMTheme.red)
                        .frame(width: 24, height: 24)
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                }

                TextField("Type a command, PEQ profile, or song to search…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .medium))
                    .focused($isSearchFocused)
                    .onSubmit {
                        executeSelected(in: items)
                    }

                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }

                Text("ESC")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 5))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            Divider().opacity(0.45)

            // Results list
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 3) {
                        if items.isEmpty {
                            Text("No matching commands")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 28)
                        } else {
                            ForEach(Array(items.enumerated()), id: \.element.id) { idx, cmd in
                                let isSel = (idx == min(selectedIndex, max(0, items.count - 1)))
                                Button {
                                    onDismiss()
                                    cmd.run()
                                } label: {
                                    HStack(spacing: 10) {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .fill(isSel ? YTMTheme.red : Color.primary.opacity(0.07))
                                                .frame(width: 28, height: 28)
                                            Image(systemName: cmd.icon)
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(isSel ? .white : .primary.opacity(0.8))
                                        }

                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(cmd.title)
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            if !cmd.subtitle.isEmpty {
                                                Text(cmd.subtitle)
                                                    .font(.system(size: 10.5))
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                        }

                                        Spacer(minLength: 6)

                                        Text(cmd.category)
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(Color.primary.opacity(0.06))
                                            .clipShape(Capsule())

                                        if let hint = cmd.shortcutHint {
                                            Text(hint)
                                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.primary.opacity(0.08))
                                                .clipShape(RoundedRectangle(cornerRadius: 5))
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(isSel ? YTMTheme.red.opacity(0.12) : Color.clear)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .id(cmd.id)
                                .onHover { hovering in
                                    if hovering { selectedIndex = idx }
                                }
                            }
                        }
                    }
                    .padding(10)
                }
                .frame(maxHeight: 340)
                .onChange(of: selectedIndex) { _, newIdx in
                    if items.indices.contains(newIdx) {
                        proxy.scrollTo(items[newIdx].id, anchor: .center)
                    }
                }
            }
        }
        .frame(width: 560)
        .background(
            ZStack {
                VisualEffectBackground(material: colorScheme == .dark ? .hudWindow : .popover, blendingMode: .behindWindow)
                YTMTheme.canvas(colorScheme).opacity(colorScheme == .dark ? 0.72 : 0.85)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(YTMTheme.cardBorder(colorScheme), lineWidth: 1)
        )
        .tint(YTMTheme.red)
        .onChange(of: query) { _, newQuery in
            cachedItems = commandsProvider(newQuery)
            selectedIndex = 0
        }
        .onAppear {
            cachedItems = commandsProvider(query)
            selectedIndex = 0
            isSearchFocused = true
            installKeyMonitor()
        }
        .onDisappear {
            removeKeyMonitor()
        }
    }

    private func executeSelected(in items: [PaletteCommand]) {
        guard !items.isEmpty else { return }
        let idx = min(max(selectedIndex, 0), items.count - 1)
        let cmd = items[idx]
        onDismiss()
        cmd.run()
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let code = Int(event.keyCode)
            if code == kVK_Escape {
                onDismiss()
                return nil
            }
            if code == kVK_DownArrow {
                let count = cachedItems.count
                if count > 0 { selectedIndex = (selectedIndex + 1) % count }
                return nil
            }
            if code == kVK_UpArrow {
                let count = cachedItems.count
                if count > 0 { selectedIndex = (selectedIndex - 1 + count) % count }
                return nil
            }
            if code == kVK_Return {
                executeSelected(in: cachedItems)
                return nil
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
    }
}
