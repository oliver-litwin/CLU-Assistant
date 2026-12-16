import SwiftUI

// =============================================================================
//  RunningIndicator.swift
//  ---------------------------------------------------------------------------
//  A quiet line above the input bar while a command runs, so pressing ▶ Run
//  never looks like nothing happened. After a few seconds it explains the
//  usual reason for a wait: macOS asking for access to a folder.
// =============================================================================

struct RunningIndicator: View {
    @ObservedObject var dispatch: DispatchManager

    var body: some View {
        VStack(spacing: 0) {
            if let running = dispatch.running {
                line(running)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: dispatch.running)
    }

    private func line(_ running: RunningAction) -> some View {
        TimelineView(.periodic(from: running.started, by: 1)) { context in
            let elapsed = max(0, context.date.timeIntervalSince(running.started))
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Running \(running.phrase)" + (running.sandboxed ? " in the sandbox" : ""))
                    .font(.callout.weight(.medium))
                    .foregroundColor(.cluInk)
                Text(elapsed < 1 ? "" : "\(Int(elapsed)) s")
                    .font(.callout.monospacedDigit())
                    .foregroundColor(.cluMuted)
                if elapsed >= 6 {
                    Text("· If macOS asks for access to a folder, answer that prompt.")
                        .font(.callout)
                        .foregroundColor(.cluMuted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .transition(.opacity)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Capsule().fill(Color.cluInk.opacity(0.05))
                .overlay(Capsule().strokeBorder(Color.cluInk.opacity(0.10))))
            .animation(.easeInOut(duration: 0.2), value: elapsed >= 6)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
        }
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }
}
