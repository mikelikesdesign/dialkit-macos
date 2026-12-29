import AppKit
import SwiftUI
import DialkitmacOSProtocol
import DialkitmacOSSourceSave

/// The panel's Save changes and Copy parameters buttons, matching dialkit-ios and DialKit web:
/// - With an authorized Debug session and a source location: a wide, filled **Save changes** and a
///   square, icon-only, quiet **Copy parameters**.
/// - Otherwise (an older agent, or a release build): **Copy parameters** fills the row on its own.
///
/// Save changes writes the values that differ from your code straight into the Swift file
/// that declares the panel. The inspector runs on the Mac that holds that file, so it writes
/// it itself, only inside that file's project folder.
struct SaveChangesButtons: View {
    @EnvironmentObject private var service: DialKitInspectorService
    let panel: DialKitPanelSnapshot
    var disabled = false
    var inTimeline = false

    @State private var save: SaveFace = .idle
    @State private var copy: CopyFace = .idle
    @State private var copying = false
    @State private var copyError: String?
    @State private var resetTask: Task<Void, Never>?
    @State private var copyResetTask: Task<Void, Never>?

    // Web's timings (source-apply.ts), as in dialkit-ios.
    static let saveMinimum: Duration = .milliseconds(1650)
    static let feedbackShort: Duration = .milliseconds(1500)
    static let feedbackLong: Duration = .milliseconds(2500)
    static let copyOffer: Duration = .milliseconds(10000)

    enum SaveFace: Equatable {
        case idle
        case saving
        case saved(detail: String)
        case partial(written: Int, attempted: Int, detail: String)
        case failed(detail: String)
    }

    enum CopyFace: Equatable {
        case idle
        case copied(label: String)
        /// After a save that couldn't write everything: Copy takes the filled style and its
        /// next press copies only these keys (nil: everything).
        case offer(keys: Set<String>?, count: Int)
    }

    private var showsSave: Bool { panel.sourceSite != nil && service.saveSession != nil }

    var body: some View {
        HStack(spacing: inTimeline ? 4 : DialMetrics.rowGap) {
            if showsSave {
                saveButton
                copyButton(wide: false)
            } else {
                copyButton(wide: !inTimeline)
            }
        }
        .animation(nil, value: showsSave)
        .onDisappear {
            resetTask?.cancel()
            copyResetTask?.cancel()
        }
        .alert("Could not copy parameters", isPresented: Binding(get: { copyError != nil }, set: { if !$0 { copyError = nil } })) {
            Button("OK", role: .cancel) { copyError = nil }
        } message: { Text(copyError ?? "") }
    }

    // MARK: - Save changes

    private var hasChanges: Bool { panel.hasSourceChanges == true }
    private var saveDisabled: Bool { save == .idle && !hasChanges }

    private var saveButton: some View {
        Button {
            performSave()
        } label: {
            if inTimeline {
                Group {
                    if saveFailed {
                        Image(systemName: "xmark")
                    } else {
                        DialAnimatedSaveIcon(state: saveIconState)
                    }
                }.frame(width: 16, height: 16).frame(width: 30)
            } else {
                saveFace
            }
        }
        .buttonStyle(VersionActionStyle(inverted: true, height: inTimeline ? 30 : DialMetrics.rowHeight))
        .disabled(disabled || saveDisabled)
        .accessibilityLabel("Save changes")
        .accessibilityValue(saveLabel == "Save changes" ? "" : saveLabel)
        .help(saveHint)
        .onChange(of: hasChanges) { _, changed in
            // A new edit clears feedback from the previous save.
            guard changed, save != .saving, save != .idle else { return }
            resetTask?.cancel()
            save = .idle
        }
    }

    private var saveFace: some View {
        Group {
            if case .failed = save {
                // Like web, a failure swaps the whole face instead of morphing.
                HStack(spacing: DialMetrics.rowGap) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                        .frame(width: 16, height: 16)
                    Text(saveLabel)
                        .font(.system(size: 13, weight: .medium))
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .transition(.opacity)
            } else {
                // The icon moves idle → saving → saved and the label morphs.
                HStack(spacing: DialMetrics.rowGap) {
                    DialAnimatedSaveIcon(state: saveIconState)
                        .frame(width: 16, height: 16)
                    DialMorphLabel(text: saveLabel, size: 13)
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.18), value: saveFailed)
    }

    private var saveIconState: DialSaveIconState {
        switch save {
        case .saving: return .saving
        case .saved, .partial: return .saved
        case .idle, .failed: return .idle
        }
    }

    private var saveFailed: Bool {
        if case .failed = save { return true }
        return false
    }

    private var saveLabel: String {
        switch save {
        case .idle: return "Save changes"
        case .saving: return "Saving…"
        case .saved: return "Saved"
        case let .partial(written, attempted, _): return "Saved \(written) of \(attempted)"
        case .failed: return "Couldn't save"
        }
    }

    private var saveHint: String {
        switch save {
        case .idle:
            guard hasChanges else { return "Every value matches your code" }
            // Say which file will change, so a save never touches code you didn't expect.
            let file = panel.sourceSite.map { URL(fileURLWithPath: $0.file).lastPathComponent } ?? "your code"
            return "Write the changed values into \(file) and its model"
        case .saving: return "Saving…"
        case let .saved(detail), let .partial(_, _, detail), let .failed(detail): return detail
        }
    }

    private func performSave() {
        guard save != .saving, hasChanges, let site = panel.sourceSite else { return }
        guard let session = service.saveSession, session.isCurrent else {
            service.note("Save access expired. You can still copy parameters.")
            return
        }

        resetTask?.cancel()
        save = .saving
        let panelID = panel.id
        let started = ContinuousClock.now
        Task { @MainActor in
            let outcome: Result<(edits: [DialKitSourceEdit], result: SourceSaver.Outcome), Error>
            do {
                let edits = try await service.requestSourceEdits(panelID: panelID, site: site, session: session)
                let request = SourceSaveRequest(file: site.file, line: site.line, type: site.modelType, edits: edits)
                // Parsing can take a moment in a large project; keep the UI responsive.
                let result = await Task.detached(priority: .userInitiated) {
                    session.apply(request)
                }.value
                outcome = .success((edits, result))
            } catch {
                outcome = .failure(error)
            }
            // "Saving…" shows for at least as long as on web, however quick the write was.
            let elapsed = ContinuousClock.now - started
            if elapsed < Self.saveMinimum { try? await Task.sleep(for: Self.saveMinimum - elapsed) }
            guard service.saveSession === session else { save = .idle; return }
            finishSave(outcome, panelID: panelID, session: session)
        }
    }

    private func finishSave(_ outcome: Result<(edits: [DialKitSourceEdit], result: SourceSaver.Outcome), Error>,
                            panelID: UUID, session: SourceSaveSession) {
        let edits: [DialKitSourceEdit]
        let result: SourceSaver.Outcome
        switch outcome {
        case .failure(is CancellationError):
            save = .idle
            return
        case let .failure(error):
            showSave(.failed(detail: "Nothing could be saved: \(error.localizedDescription)"), for: Self.feedbackLong)
            service.note("Save changes: \(error.localizedDescription)")
            offerCopy(keys: nil, count: 0)
            return
        case let .success(value):
            edits = value.edits
            result = value.result
        }
        if edits.isEmpty {
            save = .idle
            return
        }
        if result.outsideProject {
            let detail = "The panel is outside the authorized Swift source folders or access has expired."
            showSave(.failed(detail: "Nothing could be saved: \(detail)"), for: Self.feedbackLong)
            service.note("Save changes: \(detail)")
            offerCopy(keys: nil, count: edits.count)
            return
        }

        let results = result.results
        service.markSourceSaved(panelID: panelID, edits: result.savedEdits(from: edits), session: session)

        let written = results.filter(\.saved).count
        let skipped = results.filter { !$0.saved }
        let into = result.files.isEmpty ? "" : " to \(result.files.joined(separator: ", "))"
        let reasons = skipped.map { "\($0.path): \($0.reason ?? "not written")" }.joined(separator: "\n")

        if skipped.isEmpty {
            let detail = "Saved \(Self.countValues(written))\(into)"
            showSave(.saved(detail: detail), for: Self.feedbackShort)
            service.note(detail)
        } else if written == 0 {
            showSave(.failed(detail: "Nothing could be saved:\n\(reasons)"), for: Self.feedbackLong)
            service.note("Couldn't save: \(reasons.replacingOccurrences(of: "\n", with: "; "))")
            offerCopy(keys: nil, count: skipped.count)
        } else {
            let attempted = written + skipped.count
            showSave(.partial(written: written, attempted: attempted,
                              detail: "Saved \(written) of \(Self.countValues(attempted))\(into). Not saved:\n\(reasons)"),
                     for: Self.feedbackLong)
            service.note("Saved \(written) of \(Self.countValues(attempted))\(into). Not saved: \(reasons.replacingOccurrences(of: "\n", with: "; "))")
            offerCopy(keys: Set(skipped.map(\.key)), count: Set(skipped.map(\.key)).count)
        }
    }

    private func showSave(_ face: SaveFace, for duration: Duration) {
        save = face
        resetTask?.cancel()
        resetTask = Task { @MainActor in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            save = .idle
        }
    }

    // MARK: - Copy parameters

    private func copyButton(wide: Bool) -> some View {
        let offering: Bool
        if case .offer = copy { offering = true } else { offering = false }
        let copied: Bool
        if case .copied = copy { copied = true } else { copied = false }
        return Button {
            copying = true
        } label: {
            Label {
                if wide { Text(copyLabel) }
            } icon: {
                CopyParametersIcon(copied: copied)
            }
            .labelStyle(.titleAndIcon)
            .font(.system(size: 13, weight: .medium))
            .frame(maxWidth: wide ? .infinity : nil)
            .frame(width: wide ? nil : (inTimeline ? 30 : DialMetrics.rowHeight))
            .animation(.easeOut(duration: 0.18), value: copy)
        }
        .buttonStyle(VersionActionStyle(inverted: wide || offering || (inTimeline && !showsSave),
                                        height: inTimeline ? 30 : DialMetrics.rowHeight))
        .disabled(disabled || copying)
        .accessibilityLabel(copyAccessibilityLabel)
        .help(copyAccessibilityLabel)
        .task(id: copying) {
            guard copying else { return }
            defer { copying = false }
            await performCopy()
        }
    }

    private var copyLabel: String {
        switch copy {
        case .idle: return copying ? "Copying…" : "Copy parameters"
        case let .copied(label): return label
        case let .offer(keys, count): return keys == nil ? "Copy parameters" : "Copy \(count)"
        }
    }

    private var copyAccessibilityLabel: String {
        switch copy {
        case .idle: return "Copy current values and instructions for applying them as Swift defaults"
        case let .copied(label): return label
        case let .offer(keys, count):
            return keys == nil ? "Nothing could be saved. Copy the parameters instead"
                : "Copy the \(Self.countValues(count)) that couldn't be saved"
        }
    }

    private func performCopy() async {
        var keys: Set<String>?
        var label = "Copied"
        if case let .offer(offered?, count) = copy {
            keys = offered
            label = "Copied \(count)"
        }
        do {
            let text = try await service.requestCopyInstruction(for: panel, keys: keys)
            try Task.checkCancellation()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            showCopy(.copied(label: label), for: Self.feedbackShort)
        } catch is CancellationError {
        } catch {
            copyError = error.localizedDescription
        }
    }

    private func offerCopy(keys: Set<String>?, count: Int) {
        showCopy(.offer(keys: keys, count: count), for: Self.copyOffer)
    }

    private func showCopy(_ face: CopyFace, for duration: Duration) {
        copy = face
        copyResetTask?.cancel()
        copyResetTask = Task { @MainActor in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            copy = .idle
        }
    }

    private static func countValues(_ count: Int) -> String {
        "\(count) value\(count == 1 ? "" : "s")"
    }
}
