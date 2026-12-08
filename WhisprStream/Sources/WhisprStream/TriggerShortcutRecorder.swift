import AppKit
import SwiftUI

/// A first-responder AppKit surface is more reliable than SwiftUI keyboard
/// shortcuts for recording punctuation, function keys, and modifier-only keys.
private final class TriggerShortcutCaptureNSView: NSView {
    var onCandidate: ((Result<TriggerShortcut, TriggerShortcutValidationError>) -> Void)?
    var onCancel: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(self)
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 || event.charactersIgnoringModifiers == "\u{1b}" {
            onCancel?()
            return
        }
        guard !event.isARepeat else { return }
        do {
            onCandidate?(.success(try TriggerShortcut.candidate(from: event)))
        } catch let error as TriggerShortcutValidationError {
            onCandidate?(.failure(error))
        } catch {
            onCandidate?(.failure(.unsupportedKey))
        }
    }

    override func flagsChanged(with event: NSEvent) {
        guard TriggerKey.allCases.contains(where: { $0.keyCode == event.keyCode }) else {
            return
        }
        guard let key = TriggerKey.allCases.first(where: { $0.keyCode == event.keyCode }),
              event.modifierFlags.contains(key.flag) else {
            return
        }
        do {
            onCandidate?(.success(try TriggerShortcut.candidate(from: event)))
        } catch let error as TriggerShortcutValidationError {
            onCandidate?(.failure(error))
        } catch {
            onCandidate?(.failure(.unsupportedKey))
        }
    }
}

private struct TriggerShortcutCaptureView: NSViewRepresentable {
    let onCandidate: (Result<TriggerShortcut, TriggerShortcutValidationError>) -> Void
    let onCancel: () -> Void

    func makeNSView(context: Context) -> TriggerShortcutCaptureNSView {
        let view = TriggerShortcutCaptureNSView(frame: .zero)
        view.onCandidate = onCandidate
        view.onCancel = onCancel
        return view
    }

    func updateNSView(_ nsView: TriggerShortcutCaptureNSView, context: Context) {
        nsView.onCandidate = onCandidate
        nsView.onCancel = onCancel
    }
}

/// The modal editor shared by Settings and onboarding.
struct TriggerShortcutRecorderSheet: View {
    @ObservedObject var settings: Settings
    var isCancellation = false
    var recordingIndex: Int? = 0
    @Environment(\.dismiss) private var dismiss
    @State private var candidate: TriggerShortcut?
    @State private var validationError: TriggerShortcutValidationError?

    private var current: TriggerShortcut? {
        if isCancellation { return settings.cancelShortcut }
        guard let recordingIndex, settings.triggerShortcuts.indices.contains(recordingIndex) else { return nil }
        return settings.triggerShortcuts[recordingIndex]
    }

    private func conflict(for shortcut: TriggerShortcut) -> TriggerShortcutValidationError? {
        if isCancellation {
            return settings.recordingShortcutConflicts(with: shortcut) ? .conflictsWithOtherShortcut : nil
        }
        if shortcut.conflicts(with: settings.cancelShortcut) { return .conflictsWithOtherShortcut }
        if settings.recordingShortcutConflicts(with: shortcut, excluding: recordingIndex) {
            return .duplicateRecordingShortcut
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Text(isCancellation ? "Record a cancel shortcut" : "Record a shortcut")
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                Text(isCancellation
                     ? "Press the shortcut you want to use to cancel dictation."
                     : "Press the key combination you want to use for dictation.")
                    .foregroundStyle(.secondary)
            }

            if isCancellation || current != nil {
                VStack(alignment: .leading, spacing: 8) {
                    Text("CURRENT")
                        .font(.system(size: 10.5, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(.secondary)
                    shortcutCard(current)
                }
            }

            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.accentColor.opacity(0.08))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.26), lineWidth: 1)
                    }

                VStack(spacing: 8) {
                    Image(systemName: "keyboard")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                    Text(candidate.map(\.compactDisplay) ?? "Press your desired shortcut")
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .foregroundStyle(candidate == nil ? .secondary : Color.primary)
                    Text(candidate?.spokenDisplay ?? "Use a modifier with a key, or an F1–F24 key by itself.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity)
            }
            .frame(height: 112)

            if let validationError {
                Label(validationError.localizedDescription, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.red)
            } else {
                Text("Press Escape to close without saving.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            TriggerShortcutCaptureView(
                onCandidate: { result in
                    switch result {
                    case let .success(shortcut):
                        let error = conflict(for: shortcut)
                        candidate = error == nil ? shortcut : nil
                        validationError = error
                    case let .failure(error):
                        candidate = nil
                        validationError = error
                    }
                },
                onCancel: { dismiss() }
            )
            .frame(width: 1, height: 1)
            .opacity(0.01)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(candidate == nil)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 470)
        .onAppear { settings.beginTriggerShortcutCapture() }
        .onDisappear { settings.endTriggerShortcutCapture() }
    }

    private func shortcutCard(_ shortcut: TriggerShortcut?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "record.circle")
                .foregroundStyle(Color.accentColor)
            Text(shortcut?.compactDisplay ?? "Escape")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
            Spacer()
            Text(shortcut?.spokenDisplay ?? "Escape")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(isCancellation ? "Cancel shortcut" : "Recording shortcut"): \(shortcut?.spokenDisplay ?? "Escape")")
    }

    private func save() {
        guard let candidate else { return }
        if let error = conflict(for: candidate) {
            validationError = error
            return
        }
        if isCancellation {
            settings.setCancelShortcut(candidate)
        } else {
            guard settings.saveTriggerShortcut(candidate, at: recordingIndex) else { return }
        }
        dismiss()
    }
}

/// Compact reusable control for a saved recording shortcut.
struct TriggerShortcutEditor: View {
    @ObservedObject var settings: Settings
    var compact: Bool = false
    var isCancellation = false
    var recordingIndex = 0

    private var shortcut: TriggerShortcut? {
        if isCancellation { return settings.cancelShortcut }
        guard settings.triggerShortcuts.indices.contains(recordingIndex) else { return nil }
        return settings.triggerShortcuts[recordingIndex]
    }

    private var label: String { isCancellation ? "Cancel dictation shortcut" : "Recording shortcut" }

    private var canReset: Bool {
        if isCancellation { return shortcut != nil }
        return settings.triggerShortcut != .defaultValue
            && !TriggerShortcut.defaultValue.conflicts(with: settings.cancelShortcut)
            && !settings.recordingShortcutConflicts(with: .defaultValue, excluding: 0)
    }
    @State private var isShowingRecorder = false

    var body: some View {
        HStack(spacing: 10) {
            if !compact {
                Text(label)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            Text(shortcut?.compactDisplay ?? "Escape")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                // Only the compact layout needs a floor to keep its button
                // from shifting; the full one pins its buttons trailing with
                // a spacer, and in the Settings detail column 132 pt pushed
                // "Reset to Default" into truncation.
                .frame(minWidth: compact ? 110 : nil, alignment: .leading)
                .accessibilityLabel("\(label): \(shortcut?.spokenDisplay ?? "Escape")")

            if !compact {
                Spacer(minLength: 12)
            }

            Button("Change…") {
                isShowingRecorder = true
            }

            if !compact && (isCancellation || recordingIndex == 0) {
                Button(isCancellation ? "Reset to Escape" : "Reset to Default") {
                    if isCancellation {
                        settings.setCancelShortcut(nil)
                    } else {
                        settings.resetTriggerShortcut()
                    }
                }
                .disabled(!canReset)
            }

            if !compact && !isCancellation && settings.triggerShortcuts.count > 1 {
                Button {
                    settings.removeTriggerShortcut(at: recordingIndex)
                } label: {
                    Image(systemName: "minus.circle")
                }
                .accessibilityLabel("Remove \(shortcut?.spokenDisplay ?? label)")
                .help("Remove recording shortcut")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $isShowingRecorder) {
            TriggerShortcutRecorderSheet(
                settings: settings, isCancellation: isCancellation, recordingIndex: recordingIndex
            )
        }
    }
}

/// Recording bindings in General settings, with the first also used in onboarding.
struct RecordingShortcutsEditor: View {
    @ObservedObject var settings: Settings
    @State private var isAddingShortcut = false

    var body: some View {
        ForEach(settings.triggerShortcuts.indices, id: \.self) { index in
            TriggerShortcutEditor(settings: settings, recordingIndex: index)
        }
        Button("Add Recording Shortcut…") {
            isAddingShortcut = true
        }
        .sheet(isPresented: $isAddingShortcut) {
            TriggerShortcutRecorderSheet(settings: settings, recordingIndex: nil)
        }
    }
}
