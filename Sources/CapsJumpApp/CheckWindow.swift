// Check Config's window: what `capsjump check` shows, grouped so the problem is the first
// thing seen. The headline counts the problems; problems come first, then notes, and the
// checks that passed fold away under their count. The list scrolls once it would pass the
// screen, so Done always stays on screen; it was an alert, and a config of fifty keys pushed
// that alert's buttons off the bottom with no way to close it. Done, Return and Escape close
// it; Edit Config… shows while there are problems and opens the config window at the first.
// Opening it again checks again and brings the same window forward. Text can be selected,
// to copy a problem into an issue or a chat. Nothing holds keyboard focus as it opens: with
// Full Keyboard Access on, macOS would focus the first control, the fold, and ring it; Tab
// still reaches every control. The fold is a plain button, so its ring, once tabbed to,
// fits it.

import AppKit
import CapsJumpChrome
import CapsJumpCore
import CapsJumpSystem
import SwiftUI

@MainActor
final class CheckModel: ObservableObject {
    @Published var summary = CheckSummary([])
    @Published var path = ""

    /// Runs every check `capsjump check` runs against the app as it is now.
    func check() {
        let configPath = Paths.config()
        let configText = try? String(contentsOf: configPath, encoding: .utf8)
        var findings = Checkup.run(
            configText: configText,
            configPath: configPath.path,
            lists: Inputs.lists(),
            lookup: Lookup.thisMac
        )
        if let layout = Checkup.layout(configText: configText, configPath: configPath.path) {
            findings.append(layout)
        }
        findings += KeyState.findings(config: try? Inputs.config(), running: true)
        summary = CheckSummary(findings)
        path = (configPath.path as NSString).abbreviatingWithTildeInPath
    }
}

@MainActor
final class CheckConfig: NSObject, NSWindowDelegate {
    private let editConfig: @MainActor (_ showingProblems: Bool) -> Void
    private let model = CheckModel()
    private var window: NSWindow?

    init(editConfig: @escaping @MainActor (_ showingProblems: Bool) -> Void) {
        self.editConfig = editConfig
    }

    /// Checks the config and shows the result, in the window already open if there is one.
    func open() {
        model.check()
        if let window {
            show(window)
            return
        }
        let view = CheckView(
            model: model,
            maxListHeight: Self.maxListHeight(),
            onDone: { [weak self] in self?.window?.close() },
            onEdit: { [weak self] in
                self?.window?.close()
                self?.editConfig(true)
            }
        )
        let window = CheckWindow(contentViewController: NSHostingController(rootView: view))
        window.title = "Check Config"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window
        show(window)
    }

    /// Brings `window` forward with nothing focused, once SwiftUI has picked its first control.
    private func show(_ window: NSWindow) {
        AppWindows.show(window)
        Task { @MainActor [weak window] in window?.makeFirstResponder(nil) }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window else { return }
        self.window = nil
        AppWindows.closed(window)
    }

    /// The tallest the list may be: the screen less the headline, the buttons and the title
    /// bar, and never more than a comfortable reading height.
    private static func maxListHeight() -> CGFloat {
        let screen = NSScreen.main?.visibleFrame.height ?? 800
        return max(160, min(560, screen - 260))
    }
}

/// Escape closes it, as it would an alert.
private final class CheckWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) {
        close()
    }
}

struct CheckView: View {
    @ObservedObject var model: CheckModel
    let maxListHeight: CGFloat
    let onDone: () -> Void
    let onEdit: () -> Void
    @State private var showsPassed = false
    @State private var listHeight: CGFloat = 0

    var body: some View {
        let summary = model.summary
        VStack(alignment: .leading, spacing: 0) {
            header(summary)
            Divider()
            ScrollView {
                list(summary)
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: ListHeight.self, value: proxy.size.height)
                    })
            }
            .frame(height: min(max(listHeight, 1), maxListHeight))
            .onPreferenceChange(ListHeight.self) { listHeight = $0 }
            Divider()
            HStack {
                Spacer()
                if !summary.problems.isEmpty {
                    Button("Edit Config…", action: onEdit)
                }
                Button("Done", action: onDone)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 600)
    }

    private func header(_ summary: CheckSummary) -> some View {
        let fine = summary.problems.isEmpty
        return HStack(spacing: 12) {
            Image(systemName: fine ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 30))
                .foregroundStyle(fine ? Color.green : Color.red)
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.headline)
                    .font(.title3.weight(.semibold))
                Text(model.path)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(20)
    }

    private func list(_ summary: CheckSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(summary.problems.enumerated()), id: \.offset) { _, finding in
                row(finding, symbol: "xmark.circle.fill", tint: .red)
            }
            ForEach(Array(summary.notes.enumerated()), id: \.offset) { _, finding in
                row(finding, symbol: "info.circle.fill", tint: .secondary)
            }
            if let label = summary.passedLabel {
                Button {
                    showsPassed.toggle()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .rotationEffect(.degrees(showsPassed ? 90 : 0))
                            .frame(width: 16)
                        Text(label)
                    }
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(showsPassed ? "shown" : "hidden")
                if showsPassed {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(summary.passed.enumerated()), id: \.offset) { _, finding in
                            row(finding, symbol: "checkmark", tint: .secondary)
                        }
                    }
                }
            }
        }
    }

    private func row(_ finding: Finding, symbol: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .frame(width: 16)
            Text(finding.text)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }
}

private struct ListHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
