import SwiftUI

/// A question of the page, which the app asks. `questionOf` in `Web/bridge.js` reads it.
struct Question: Codable, Equatable {
    struct Answer: Codable, Equatable {
        var words: String
        var isDangerous: Bool
    }

    var title: String
    var text: String
    var answers: [Answer]
}

extension View {
    /// Ask it for as long as the page does. The answer is a place in the list.
    func asking(_ question: Question?, _ onAnswer: @escaping (Int) -> Void) -> some View {
        alert(question?.title ?? "", isPresented: .constant(question != nil), presenting: question) { question in
            ForEach(Array(question.answers.enumerated()), id: \.offset) { at, answer in
                // The first is the way back, on the page too.
                Button(answer.words, role: at == 0 ? .cancel : answer.isDangerous ? .destructive : nil) { onAnswer(at) }
            }
        } message: { Text($0.text) }
    }
}
