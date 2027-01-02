import SwiftUI

/// A question that the app asks.
struct Question: Codable, Equatable {
    struct Answer: Codable, Equatable {
        var words: String
        var isDangerous: Bool
    }

    var title: String
    var text: String
    var answers: [Answer]
}

extension Question {
    /// One way on that loses something, and the way back.
    init(title: String, text: String, no: String, yes: String) {
        self.init(title: title, text: text, answers: [.init(words: no, isDangerous: false), .init(words: yes, isDangerous: true)])
    }
}

extension View {
    /// Ask it for as long as the page does. The answer is a place in the list.
    func asking(_ question: Question?, _ onAnswer: @escaping (Int) -> Void) -> some View {
        modifier(Asking(question: question, onAnswer: onAnswer))
    }
}

/// A page of the app's own, as the words of the iPhone's alerts are too dark to read for what they warn of here.
private struct Asking: ViewModifier {
    let question: Question?
    let onAnswer: (Int) -> Void
    /// The one that was answered last, as the page may still ask it for a moment.
    @State private var answered: Question?

    func body(content: Content) -> some View {
        content
            // The same one may be asked again later.
            .onChange(of: question) { answered = nil }
            .sheet(isPresented: Binding(get: { question != nil && question != answered }, set: { if !$0 { answer(0) } })) {
                QuestionSheet(question: question, onAnswer: answer)
            }
    }

    /// Who swipes it away goes the way back.
    private func answer(_ at: Int) {
        guard let question, question != answered else { return }
        answered = question
        onAnswer(at)
    }
}

private struct QuestionSheet: View {
    let question: Question?
    let onAnswer: (Int) -> Void
    /// It still shows while the sheet slides away.
    @State private var last: Question?
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        // On an iPhone on its side, the words need the height.
        let isLow = height == .compact
        VStack(spacing: 0) {
            if let asked = question ?? last {
                ScrollView {
                    VStack(alignment: .leading, spacing: isLow ? 8 : 16) {
                        Text(Self.plain(asked.title)).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        Text(Self.plain(asked.text))
                    }
                    .foregroundStyle(Look.text).frame(maxWidth: .infinity, alignment: .leading).padding(16)
                }
                .scrollBounceBehavior(.basedOnSize)
                let layout = isLow ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
                layout {
                    if isLow { back(asked) }
                    ForEach(Array(asked.answers.enumerated().dropFirst()), id: \.offset) { at, answer in
                        Button(answer.words) { onAnswer(at) }
                            // Of two ways, neither is the better one.
                            .buttonStyle(BigButton(kind: answer.isDangerous ? .danger : asked.answers.count > 2 ? .second : .main))
                    }
                    if !isLow { back(asked) }
                }
                .padding(.horizontal, 16).padding(.vertical, isLow ? 8 : 16)
            }
        }
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .page()
        .onChange(of: question, initial: true) { if let now = $1 { last = now } }
        .presentationDetents(textSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .presentationBackground(Look.ground)
    }

    /// Names come from elsewhere. Signs that turn the direction of the words could make a question read like another one.
    private static func plain(_ words: String) -> String { String(String.UnicodeScalarView(words.unicodeScalars.filter { !$0.properties.isBidiControl })) }

    @ViewBuilder
    private func back(_ asked: Question) -> some View {
        if let first = asked.answers.first {
            Button { onAnswer(0) } label: { Text(first.words).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect) }
        }
    }
}
