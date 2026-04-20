import SwiftUI

struct DeskModeView: View {
    @ObservedObject var viewModel: DeskAssistantViewModel
    private let holdToTalkAction: (() -> Void)?

    init(viewModel: DeskAssistantViewModel, holdToTalkAction: (() -> Void)? = nil) {
        self.viewModel = viewModel
        self.holdToTalkAction = holdToTalkAction
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Hermes")
                .font(.largeTitle)
                .fontWeight(.bold)

            Text(viewModel.statusLabel)
                .font(.headline)

            if let completionCardText = viewModel.completionCardText {
                Text(completionCardText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }

            Button("Hold to Talk") {
                holdToTalkAction?()
            }
                .buttonStyle(.borderedProminent)
                .disabled(holdToTalkAction == nil)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding()
    }
}
