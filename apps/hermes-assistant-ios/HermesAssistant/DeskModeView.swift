import SwiftUI

struct DeskModeView: View {
    @ObservedObject var viewModel: DeskAssistantViewModel
    let pinnedSessionID: String?
    private let holdToTalkStarted: (() -> Void)?
    private let holdToTalkEnded: (() -> Void)?
    @State private var isHoldingToTalk = false

    init(
        viewModel: DeskAssistantViewModel,
        pinnedSessionID: String? = nil,
        holdToTalkStarted: (() -> Void)? = nil,
        holdToTalkEnded: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.pinnedSessionID = pinnedSessionID
        self.holdToTalkStarted = holdToTalkStarted
        self.holdToTalkEnded = holdToTalkEnded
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

            Text(isHoldingToTalk ? "Release to Send" : "Hold to Talk")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background((isHoldingToTalk ? Color.blue : Color.accentColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .opacity((holdToTalkStarted == nil || holdToTalkEnded == nil) ? 0.6 : 1)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            guard !isHoldingToTalk,
                                  holdToTalkStarted != nil,
                                  holdToTalkEnded != nil else { return }
                            isHoldingToTalk = true
                            holdToTalkStarted?()
                        }
                        .onEnded { _ in
                            guard isHoldingToTalk else { return }
                            isHoldingToTalk = false
                            holdToTalkEnded?()
                        }
                )

            Text("Swipe for Chat or Hub")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
