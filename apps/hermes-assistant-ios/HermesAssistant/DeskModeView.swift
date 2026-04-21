import SwiftUI

struct DeskModeView: View {
    @ObservedObject var viewModel: DeskAssistantViewModel
    let pinnedSessionID: String?
    private let holdToTalkAction: (() -> Void)?

    init(
        viewModel: DeskAssistantViewModel,
        pinnedSessionID: String? = nil,
        holdToTalkAction: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.pinnedSessionID = pinnedSessionID
        self.holdToTalkAction = holdToTalkAction
    }

    var body: some View {
        VStack(spacing: 24) {
            if let pinnedSessionID {
                Text("Pinned Session: \(pinnedSessionID)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Circle()
                .fill(.blue.gradient)
                .frame(width: 132, height: 132)
                .overlay(
                    Text("H")
                        .font(.largeTitle.bold())
                        .foregroundStyle(.white)
                )

            VStack(spacing: 8) {
                Text("Hermes")
                    .font(.largeTitle.bold())
                Text(viewModel.statusLabel)
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }

            if let liveSummaryText = viewModel.liveSummaryText {
                Text(liveSummaryText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }

            if let completionCardText = viewModel.completionCardText {
                Text(completionCardText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }

            Button("Hold to Talk") {
                holdToTalkAction?()
            }
            .buttonStyle(.borderedProminent)
            .disabled(holdToTalkAction == nil)

            Text("Swipe for Chat or Hub")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
