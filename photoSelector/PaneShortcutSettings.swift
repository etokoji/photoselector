//
//  PaneShortcutSettings.swift
//  photoSelector
//
//  ペイン（サムネール一覧／採用／没）を選択するキーボードショートカットの
//  定義・保存・設定画面。
//

import SwiftUI
import AppKit

/// 保存可能なキーボードショートカット（1文字のキー＋修飾キー）。
/// UserDefaults には "key|modifiersRawValue" 形式の文字列で保存する。
struct StoredShortcut: Equatable {
    var key: String
    var modifiers: NSEvent.ModifierFlags

    static let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    init(key: String, modifiers: NSEvent.ModifierFlags) {
        self.key = key
        self.modifiers = modifiers.intersection(Self.relevantModifiers)
    }

    init?(storageString: String) {
        guard !storageString.isEmpty else { return nil }
        let parts = storageString.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2,
              let raw = UInt(parts[1]),
              let char = parts[0].first,
              parts[0].count == 1 else { return nil }
        self.init(key: String(char), modifiers: NSEvent.ModifierFlags(rawValue: raw))
    }

    var storageString: String {
        "\(key)|\(modifiers.rawValue)"
    }

    var keyboardShortcut: KeyboardShortcut? {
        guard let char = key.first else { return nil }
        var mods: EventModifiers = []
        if modifiers.contains(.command) { mods.insert(.command) }
        if modifiers.contains(.option) { mods.insert(.option) }
        if modifiers.contains(.control) { mods.insert(.control) }
        if modifiers.contains(.shift) { mods.insert(.shift) }
        return KeyboardShortcut(KeyEquivalent(char), modifiers: mods)
    }

    var displayString: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        return s + key.uppercased()
    }

    /// テキスト入力を妨げないよう、⌘・⌥・⌃のいずれかを必須とする。
    var hasRequiredModifier: Bool {
        !modifiers.intersection([.command, .option, .control]).isEmpty
    }

    /// keyDown イベントからショートカットを作る。対応しないキーなら nil。
    init?(event: NSEvent) {
        guard let chars = event.charactersIgnoringModifiers, chars.count == 1,
              let char = chars.first else { return nil }
        // 矢印・ファンクションキーなどの特殊キー（Private Use Area）や制御文字は対象外
        guard let scalar = char.unicodeScalars.first,
              !(0xF700...0xF8FF).contains(scalar.value),
              !CharacterSet.controlCharacters.contains(scalar),
              !CharacterSet.whitespaces.contains(scalar) else { return nil }
        self.init(key: String(char).lowercased(), modifiers: event.modifierFlags)
    }
}

/// ショートカットで選択できるペイン。
enum PaneShortcutAction: String, CaseIterable, Identifiable {
    case grid
    case keep
    case discard

    var id: String { rawValue }

    var title: String {
        switch self {
        case .grid: return "サムネール一覧ペインを選択"
        case .keep: return "採用ペインを選択"
        case .discard: return "没ペインを選択"
        }
    }

    var context: SelectionContext {
        switch self {
        case .grid: return .grid
        case .keep: return .keep
        case .discard: return .discard
        }
    }

    var storageKey: String { "paneShortcut.\(rawValue)" }

    var defaultShortcut: StoredShortcut {
        switch self {
        case .grid: return StoredShortcut(key: "0", modifiers: [.command, .option])
        case .keep: return StoredShortcut(key: "1", modifiers: [.command, .option])
        case .discard: return StoredShortcut(key: "2", modifiers: [.command, .option])
        }
    }

    var defaultStorageString: String { defaultShortcut.storageString }

    /// 保存値から現在のショートカットを得る。空文字は「割り当てなし」。
    static func shortcut(from storageString: String) -> StoredShortcut? {
        StoredShortcut(storageString: storageString)
    }
}

/// アプリの他のメニュー項目で使われているショートカット（重複を防ぐため）。
private let reservedShortcuts: [(StoredShortcut, String)] = [
    (StoredShortcut(key: "1", modifiers: .command), "採用にする"),
    (StoredShortcut(key: "2", modifiers: .command), "没にする"),
    (StoredShortcut(key: "0", modifiers: .command), "未分類に戻す"),
    (StoredShortcut(key: "a", modifiers: .command), "全選択"),
    (StoredShortcut(key: "d", modifiers: .command), "選択解除"),
    (StoredShortcut(key: "q", modifiers: .command), "終了"),
    (StoredShortcut(key: "w", modifiers: .command), "閉じる"),
    (StoredShortcut(key: "n", modifiers: .command), "新規ウインドウ"),
    (StoredShortcut(key: "h", modifiers: .command), "隠す"),
    (StoredShortcut(key: "h", modifiers: [.command, .option]), "ほかを隠す"),
    (StoredShortcut(key: "m", modifiers: .command), "しまう"),
    (StoredShortcut(key: ",", modifiers: .command), "設定"),
    (StoredShortcut(key: "z", modifiers: .command), "取り消す"),
    (StoredShortcut(key: "z", modifiers: [.command, .shift]), "やり直す"),
    (StoredShortcut(key: "x", modifiers: .command), "カット"),
    (StoredShortcut(key: "c", modifiers: .command), "コピー"),
    (StoredShortcut(key: "v", modifiers: .command), "ペースト"),
    (StoredShortcut(key: "f", modifiers: [.command, .control]), "フルスクリーン"),
]

// MARK: - Settings UI

struct PaneShortcutSettingsView: View {
    @AppStorage(PaneShortcutAction.grid.storageKey) private var gridShortcut = PaneShortcutAction.grid.defaultStorageString
    @AppStorage(PaneShortcutAction.keep.storageKey) private var keepShortcut = PaneShortcutAction.keep.defaultStorageString
    @AppStorage(PaneShortcutAction.discard.storageKey) private var discardShortcut = PaneShortcutAction.discard.defaultStorageString

    /// 編集中の値。「設定」を押すまで保存しない。
    @State private var draft: [PaneShortcutAction: String] = [:]
    @State private var message: String?
    @State private var settingsWindow: NSWindow?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    row(.keep)
                    row(.discard)
                    row(.grid)
                } header: {
                    Text("ペイン選択ショートカット")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("ボタンをクリックしてから、割り当てたいキーの組み合わせを押してください（⌘・⌥・⌃のいずれかが必要です）。Escでキャンセルします。")
                        if let message {
                            Text(message)
                                .foregroundStyle(.red)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)

            HStack {
                Button("すべてデフォルトに戻す") {
                    for action in PaneShortcutAction.allCases {
                        draft[action] = action.defaultStorageString
                    }
                    message = nil
                }
                Spacer()
                Button("キャンセル") {
                    closeWindow()
                }
                .keyboardShortcut(.cancelAction)
                Button("設定") {
                    saveDraft()
                    closeWindow()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!hasChanges)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { loadDraft() }
        .background(SettingsWindowAccessor { window in
            if settingsWindow !== window { settingsWindow = window }
        })
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            // 設定ウインドウは閉じても再利用されるため、未保存の変更は閉じた時点で破棄する
            guard let settingsWindow, (note.object as? NSWindow) === settingsWindow else { return }
            loadDraft()
        }
    }

    private func stored(_ action: PaneShortcutAction) -> String {
        switch action {
        case .grid: return gridShortcut
        case .keep: return keepShortcut
        case .discard: return discardShortcut
        }
    }

    private func draftValue(_ action: PaneShortcutAction) -> String {
        draft[action] ?? stored(action)
    }

    private var hasChanges: Bool {
        PaneShortcutAction.allCases.contains { draftValue($0) != stored($0) }
    }

    private func loadDraft() {
        var d: [PaneShortcutAction: String] = [:]
        for action in PaneShortcutAction.allCases {
            d[action] = stored(action)
        }
        draft = d
        message = nil
    }

    private func saveDraft() {
        gridShortcut = draftValue(.grid)
        keepShortcut = draftValue(.keep)
        discardShortcut = draftValue(.discard)
        message = nil
    }

    private func closeWindow() {
        (settingsWindow ?? NSApp.keyWindow)?.close()
    }

    private func row(_ action: PaneShortcutAction) -> some View {
        LabeledContent(action.title) {
            HStack(spacing: 6) {
                ShortcutRecorderButton(
                    shortcut: PaneShortcutAction.shortcut(from: draftValue(action)),
                    onRecord: { recorded in
                        if let error = validate(recorded, for: action) {
                            message = error
                            NSSound.beep()
                        } else {
                            message = nil
                            draft[action] = recorded.storageString
                        }
                    }
                )
                Button {
                    draft[action] = ""
                    message = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("割り当てを解除")
                .disabled(draftValue(action).isEmpty)
            }
        }
    }

    private func validate(_ shortcut: StoredShortcut, for action: PaneShortcutAction) -> String? {
        if !shortcut.hasRequiredModifier {
            return "\(shortcut.displayString) は使用できません。⌘・⌥・⌃のいずれかを組み合わせてください。"
        }
        if let reserved = reservedShortcuts.first(where: { $0.0 == shortcut }) {
            return "\(shortcut.displayString) は「\(reserved.1)」で使用されています。"
        }
        for other in PaneShortcutAction.allCases where other != action {
            if PaneShortcutAction.shortcut(from: draftValue(other)) == shortcut {
                return "\(shortcut.displayString) は「\(other.title)」で使用されています。"
            }
        }
        return nil
    }
}

/// ビューが載っている NSWindow を取得する。
private struct SettingsWindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { onWindow(view.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { onWindow(nsView.window) }
    }
}

/// クリックするとキー入力待ちになり、押されたキーの組み合わせを記録するボタン。
private struct ShortcutRecorderButton: View {
    let shortcut: StoredShortcut?
    let onRecord: (StoredShortcut) -> Void
    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        Button {
            isRecording ? stopRecording() : startRecording()
        } label: {
            Text(label)
                .monospaced()
                .frame(minWidth: 110)
        }
        .onDisappear { stopRecording() }
    }

    private var label: String {
        if isRecording { return "キーを入力…" }
        return shortcut?.displayString ?? "なし"
    }

    private func startRecording() {
        stopRecording()
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { // Esc
                stopRecording()
                return nil
            }
            if let recorded = StoredShortcut(event: event) {
                onRecord(recorded)
                stopRecording()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        isRecording = false
    }
}
