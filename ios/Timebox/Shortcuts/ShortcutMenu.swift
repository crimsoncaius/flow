import SwiftUI

struct ShortcutMenu: View {
    @Binding var selection: Destination
    @Binding var layout: ShortcutLayout
    @Binding var presented: Bool
    var accountLabel: String?
    var assistant: AssistantDockButton?
    var shortcutChanges: ShortcutChanges? = nil
    var persistShortcuts: ((Data) throws -> Void)? = nil
    @Environment(AssistantSession.self) private var session: AssistantSession?
    @Environment(VoiceCapture.self) private var voice: VoiceCapture?
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var customizing = false
    @State private var directoryHeight: CGFloat?

    private var name: String { accountLabel ?? "Flowbox" }
    private var rows: [Destination] { layout.pinned + layout.more + [.settings] }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottom) {
                Color.clear.ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { presented = false }
                    .accessibilityHidden(true)
                VStack(spacing: 10) {
                    if let shortcutChanges, let persistShortcuts {
                        ShortcutFailureFeedback(changes: shortcutChanges, persist: persistShortcuts)
                    }
                    HStack(alignment: .bottom, spacing: 12) {
                    VStack(spacing: 0) {
                        HStack(spacing: 10) {
                            Text(String(name.prefix(1)).uppercased())
                                .font(.timeboxBody(13.5, weight: .medium)).foregroundStyle(Color.onAccent)
                                .dynamicTypeSize(...DynamicTypeSize.large)
                                .frame(width: 26, height: 26).background(Color.planned, in: Circle())
                                .accessibilityHidden(true)
                            Text(name)
                                .font(.timeboxBody(13.5)).lineLimit(1).truncationMode(.middle)
                                .privacySensitive().accessibilityIdentifier("more.account")
                            Spacer(minLength: 0)
                            Button { customizing = true } label: {
                                Image(systemName: "arrow.up.arrow.down")
                                    .font(.system(size: 18, weight: .semibold))
                                    .frame(width: 48, height: 48).background(Color.highSurface, in: Circle())
                            }
                            .accessibilityLabel("Customize")
                        }
                        .padding(.leading, 12).padding(.bottom, 8)
                        Color.hairline.frame(height: 1).padding(.bottom, 6)
                        ScrollView {
                            directory.onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                                directoryHeight = $0
                            }
                        }
                        .frame(maxHeight: directoryHeight)
                        .scrollBounceBehavior(.basedOnSize)
                        .accessibilityIdentifier("more.destinations")
                    }
                    .padding(10)
                    .frame(maxWidth: textSize.isAccessibilitySize ? .infinity : 280)
                    .dockMaterial(in: RoundedRectangle(cornerRadius: 30, style: .continuous))
                    .transition(.scale(scale: 0.45, anchor: .bottom).combined(with: .opacity))
                    if let assistant, !textSize.isAccessibilitySize {
                        assistant
                    } else if selection == .conversation, !textSize.isAccessibilitySize, let session, let voice {
                        ConversationMic(session: session, voice: voice) { presented = false }
                    }
                }
                .buttonStyle(.plain).foregroundStyle(Color.ink)
                .padding(.horizontal, 12).padding(.bottom, 8)
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottom)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(named: "Close") { presented = false }
        .accessibilityAction(.escape) { presented = false }
        .sheet(isPresented: $customizing) { ShortcutEditor(layout: $layout) }
    }

    @Environment(\.notificationInbox) private var inbox

    private var directory: some View {
        VStack(spacing: 0) {
            if let inbox, inbox.enabled {
                Button {
                    presented = false
                    inbox.presented = true
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "bell").font(.system(size: 19)).frame(width: 22)
                        Text("Notifications").font(.timeboxBody(13.5))
                        Spacer(minLength: 0)
                        if !inbox.unread.isEmpty {
                            Text("\(inbox.unread.count)").font(.caption2.bold()).foregroundStyle(Color.onAccent)
                                .padding(.horizontal, 5).frame(minHeight: 17).background(Color.planned, in: Capsule())
                        } else if inbox.attention {
                            Circle().fill(Color.planned).frame(width: 8, height: 8)
                        }
                    }
                    .padding(.horizontal, 13).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Notifications")
                .accessibilityValue(inbox.badgeDescription ?? "")
                .accessibilityIdentifier("more.notifications")
            }
            ForEach(rows) { destination in
                let current = selection == destination
                Button {
                    presented = false
                    selection = destination
                } label: {
                    HStack(spacing: 14) {
                        TimeboxIcon(destination, size: 22)
                        Text(destination.title).font(.timeboxBody(13.5))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 13).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .background(current ? Color.ink.opacity(0.1) : Color.clear, in: Capsule())
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(current ? .isSelected : [])
                .accessibilityIdentifier("more.\(destination.rawValue)")
            }
        }
    }
}

enum AssistantInputMode: String {
    case voice = "Voice", text = "Text"

    var other: Self { self == .voice ? .text : .voice }
    var symbol: String { self == .voice ? "mic.fill" : "keyboard" }
}

struct AssistantDockButton: View {
    let mode: AssistantInputMode
    let sending: Bool
    let open: () -> Void
    let switchMode: () -> Void
    let quickTracking: () -> Void
    @GestureState private var overTarget: Bool?
    @State private var showingMenu = false

    private func insideTarget(_ point: CGPoint) -> Bool {
        abs(point.x - 30) <= 48 && abs(point.y - (30 - 88)) <= 26
    }

    // Only a release inside the floating target switches modes. A cancelled
    // hold must never fall through to the tap that starts the microphone.
    private var inputGesture: some Gesture {
        LongPressGesture(minimumDuration: 0.5, maximumDistance: 12)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .updating($overTarget) { value, target, _ in
                if case .second(true, let drag) = value {
                    target = drag.map { insideTarget($0.location) } ?? false
                }
            }
            .onEnded { value in
                guard case .second(true, let drag) = value else { return }
                if let drag, insideTarget(drag.location) { switchMode() }
                else if drag.map({ abs($0.translation.width) < 12 && abs($0.translation.height) < 12 }) ?? true {
                    showingMenu = true
                }
            }
    }

    var body: some View {
        ZStack {
            Image(systemName: "sparkles")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(Color.ink)
                .accessibilityHidden(true)
        }
        .frame(width: 60, height: 60)
        .dockMaterial(in: Circle())
        .overlay { if sending { Circle().trim(from: 0.08, to: 0.92).stroke(Color.planned, lineWidth: 2) } }
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: mode.symbol).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.onAccent).frame(width: 21, height: 21)
                .background(Color.planned, in: Circle()).padding(2)
                .background(Color.paper, in: Circle()).allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .simultaneousGesture(inputGesture)
        .overlay {
            if let overTarget {
                Label(mode.other.rawValue, systemImage: mode.other.symbol)
                    .font(.timeboxBody(14, weight: .semibold))
                    .foregroundStyle(overTarget ? Color.onAccent : Color.planned)
                    .frame(width: 96, height: 52)
                    .background(overTarget ? Color.planned : Color.raised, in: Capsule())
                    .shadow(color: .black.opacity(0.15), radius: 6)
                    .offset(y: -88).allowsHitTesting(false)
            }
        }
        .sensoryFeedback(.impact, trigger: overTarget) { _, next in next != nil }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(mode == .voice ? "Start voice assistant" : "Open Ambient Assistant")
        .accessibilityValue(mode.rawValue)
        .accessibilityIdentifier("assistant.open")
        .accessibilityHint("Hold and slide up to switch to \(mode.other.rawValue). Hold and release for Quick Tracking.")
        .accessibilityAction { open() }
        .accessibilityAction(named: "Switch to \(mode.other.rawValue)", switchMode)
        .accessibilityAction(named: "Quick Tracking", quickTracking)
        .confirmationDialog("Assistant", isPresented: $showingMenu) {
            Button("Switch to \(mode.other.rawValue)", action: switchMode)
            Button("Quick Tracking", action: quickTracking)
            Button("Cancel", role: .cancel) {}
        }
    }
}

struct ShortcutEditor: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding private var layout: ShortcutLayout
    @State private var draft: ShortcutLayout
    @Environment(\.dismiss) private var dismiss

    init(layout: Binding<ShortcutLayout>) {
        _layout = layout
        _draft = State(initialValue: layout.wrappedValue)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 19, weight: .medium))
                        .foregroundStyle(Color.ink).frame(width: 48, height: 48)
                        .background(Color.card, in: Circle())
                }
                .accessibilityLabel("Cancel").keyboardShortcut(.cancelAction)
                .frame(maxWidth: .infinity, alignment: .leading)
                Text("Customize").font(.heading(15)).tracking(-0.15)
                    .multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                Button {
                    layout = draft
                    dismiss()
                } label: {
                    Image(systemName: "checkmark").font(.system(size: 19, weight: .medium))
                        .foregroundStyle(Color.paper).frame(width: 48, height: 48)
                        .background(Color.ink, in: Circle())
                }
                .accessibilityLabel("Save").keyboardShortcut(.defaultAction)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(.timeboxBody(14, weight: .medium))
            .buttonStyle(.plain).padding(.vertical, 6)

            List {
                ForEach(draft.rows, id: \.self) { row in
                    switch row {
                    case .header(let group):
                        Text(group.rawValue.capitalized)
                            .font(.timeboxBody(12)).foregroundStyle(Color.muted)
                            .padding(.leading, 6).padding(.top, 16).padding(.bottom, 8)
                            .accessibilityAddTraits(.isHeader).moveDisabled(true)
                            .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
                    case .empty:
                        Text("Drop here")
                            .font(.timeboxBody(12)).foregroundStyle(Color.muted)
                            .frame(maxWidth: .infinity, minHeight: 56).moveDisabled(true)
                            .listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
                            .listRowBackground(RoundedRectangle(cornerRadius: 22).fill(Color.card))
                    case .destination(let destination):
                        let group: ShortcutLayout.Group = draft.pinned.contains(destination) ? .pinned :
                            draft.more.contains(destination) ? .more : .hidden
                        shortcut(destination, group: group)
                    }
                }
                .onMove { offsets, target in draft.drop(from: offsets, to: target) }
                Button { draft = ShortcutLayout().workoutsEnabled((draft.pinned + draft.more + draft.hidden).contains(.workouts)) } label: {
                    Text("Restore defaults").font(.timeboxBody(14, weight: .medium))
                        .padding(.horizontal, 12).frame(minHeight: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain).padding(.vertical, 4)
                .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
            }
            .listStyle(.plain).listRowSpacing(0).listSectionSpacing(0)
            .contentMargins(.vertical, 0, for: .scrollContent)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 0)
            .environment(\.editMode, .constant(.active))
        }
        .padding(.horizontal, 16).foregroundStyle(Color.ink)
        .presentationBackground(Color.paper)
        .accessibilityAction(.escape) { dismiss() }
    }

    private func shortcut(_ destination: Destination, group: ShortcutLayout.Group) -> some View {
        let items = draft.items(group)
        let top: CGFloat = destination == items.first ? 22 : 0
        let bottom: CGFloat = destination == items.last ? 22 : 0
        return Menu {
            switch group {
            case .pinned:
                action("Unpin", destination, to: .more)
            case .more:
                action("Pin", destination, to: .pinned)
                action("Hide", destination, to: .hidden)
            case .hidden:
                action("Show", destination, to: .more)
            }
        } label: {
            HStack(spacing: 12) {
                TimeboxIcon(destination, size: 21).foregroundStyle(Color.muted)
                Text(destination.title).font(.timeboxBody(13.5)).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
            }
            .padding(.leading, 16).padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(group == .pinned && draft.more.isEmpty)
        .accessibilityIdentifier("shortcut.options.\(destination.rawValue)")
        .listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
        .listRowBackground(
            UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom,
                                   bottomTrailingRadius: bottom, topTrailingRadius: top)
                .fill(Color.card)
                .padding(.bottom, destination == items.last ? 0 : 1)
        )
    }

    private func action(
        _ label: String, _ destination: Destination, to group: ShortcutLayout.Group
    ) -> some View {
        Button(label) {
            withAnimation(reduceMotion ? nil : .default) { draft.move(destination, to: group) }
        }
        .accessibilityIdentifier("shortcut.\(label.lowercased()).\(destination.rawValue)")
    }
}
