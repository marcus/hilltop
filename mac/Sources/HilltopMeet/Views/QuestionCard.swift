import SwiftUI

/// A question in place of a message's words: what is asked, the choices, what others said, and room for your own words.
struct QuestionCard: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Environment(\.inThread) private var thread
    let store: ChatStore, chat: Chat, message: Message, question: Question
    /// The field to answer in. An iPhone has its own.
    let field: (AnswerWriting) -> AnyView
    /// Goes up when you ask for a field, which then takes the keyboard. Nil is the card's own, and a number that of one of several questions.
    @State private var asks: [Int?: Int] = [:]
    /// Goes up when a field comes with a mark. It is brought into view then, without the keyboard.
    @State private var comes: [Int?: Int] = [:]
    /// What the foot said when the card came.
    @State private var firstFoot: String?

    #if os(macOS)
    static let inset: CGFloat = 14, gap: CGFloat = 10, target: CGFloat = 28, field: CGFloat = 36
    #else
    static let inset: CGFloat = 14, gap: CGFloat = 12, target: CGFloat = 44, field: CGFloat = 44
    #endif

    private var draft: Answering? { store.keep.answering[message.id] }
    private var closes: Bool { draft?.closes == true }
    private var can: Bool { message.canAnswer(in: chat) }
    private var names: [String] { message.names(in: chat) }
    private var isSet: Bool { question.parts != nil }
    /// It was closed while you were writing.
    private var left: Bool { !question.isOpen && draft?.isWritten == true && chat.isActive }

    var body: some View {
        VStack(alignment: .leading, spacing: Self.gap) {
            Group {
                Words(text: question.title, names: names).font(isSet ? theme.type.cardTitle : theme.type.heading)
                about(question)
            }.accessibilityHidden(true)
            if isSet {
                ForEach(question.places, id: \.self) { part in
                    line
                    one(question.part(part), part)
                }
                if writes(nil) || left && draft?.text != nil || !question.spoken.isEmpty { line; answer(question, nil) }
                line
                if left { FootWords(text: question.foot) }
            } else { answer(question, nil) }
            if left { ended } else { foot(can: can, writes: ([nil] + question.places).contains(where: writes), closes: closes, drafted: draft != nil) }
        }
        // The foot has room of its own around its words.
        .padding(EdgeInsets(top: Self.inset, leading: Self.inset, bottom: Self.inset - 4, trailing: Self.inset)).frame(maxWidth: Metrics.measure, alignment: .leading)
        .background(Color(theme.code), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .environment(\.landing, nil)
        .animation(motion.quick, value: question.places.map { store.marks(on: message, $0) }).animation(motion.quick, value: question)
        .padding(.top, 2)
        .onAppear { if firstFoot == nil { firstFoot = question.foot } }
    }

    private var line: some View { Rectangle().fill(Color(theme.divider)).frame(height: 1).accessibilityHidden(true) }
    @ViewBuilder private func about(_ q: Question) -> some View {
        if let body = q.body, !body.isEmpty { QuestionBody(store: store, message: message, parts: QuestionPart.parts(of: body), names: names).environment(\.theme, theme.onCard) }
    }

    /// One of several questions.
    @ViewBuilder private func one(_ q: Question, _ part: Int?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Words(text: q.title, names: names).font(theme.type.heading)
            if q.takesSeveral, question.isOpen { FootWords(text: "Choose as many as you like") }
        }.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
        about(q)
        answer(q, part)
        if let closed = q.closed, !closed.words.isEmpty {
            // In words alone there is no choice with a check on it.
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if closed.choices == nil { Image(systemName: "checkmark").font(theme.type.name).foregroundStyle(Color(theme.ink)).accessibilityLabel("Decided") }
                FootWords(text: closed.words)
            }.accessibilityElement(children: .combine)
        }
    }

    /// The field is there: for a question without choices from the start, and else with a mark or when you ask for it.
    private func writes(_ part: Int?) -> Bool {
        guard can else { return false }
        guard isSet else { return draft != nil || question.options.isEmpty && question.mine == nil }
        guard let part else { return closes || draft?.text != nil }
        let q = question.part(part)
        return !closes && (draft.map { $0[part] != .init() } == true || invites && q.options.isEmpty && q.mine == nil)
    }
    /// What is still open can be answered, unless you have said something about all of it.
    private var invites: Bool { question.mine == nil || question.waiting == true || draft != nil }

    /// The choices, what was said in words, and the field.
    @ViewBuilder private func answer(_ q: Question, _ part: Int?) -> some View {
        let marks = store.marks(on: message, part), writes = writes(part), left = left && draft?[part].text != nil
        if !q.options.isEmpty {
            Choices(store: store, chat: chat, message: message, question: q, part: part, marks: marks, can: can, names: names) { if !writes, !closes || !isSet { comes[part, default: 0] += 1 }; store.choose($0, on: message, part) }
        }
        // While you change what you wrote, it is in the field.
        let spoken = q.spoken.filter { !(writes && !closes && $0.from.isMe) }
        if !spoken.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(spoken) { AnswerWords(store: store, chat: chat, message: message, part: part, answer: $0, names: names) }
            }.environment(\.theme, theme.onCard)
        }
        if left, !isSet { FootWords(text: question.foot) }
        // The same field when it is closed meanwhile, so you can go on writing.
        if writes || left {
            field(AnswerWriting(text: Binding { store.words(on: message, part) } set: { store.write($0, on: message, part) },
                                label: closes ? "How it ended" : isSet && part == nil ? "About all of it" : left || marks.isEmpty ? "Your answer" : "Add a note", question: part == nil ? nil : MessageBlock.plainText(q.title),
                                asks: asks[part, default: 0] + (closes ? 1 : 0), comes: comes[part, default: 0], send: left ? sendInThread : { send(from: part) }, cancel: { cancel(part) }))
        } else if part != nil, can, !closes, invites, q.mine == nil {
            // As tall as the field that comes in its place, so nothing moves.
            link("Answer in Words", height: Self.field) { store.write(on: message, part); asks[part, default: 0] += 1 }.accessibilityLabel("Answer “\(q.title)” in words")
        }
    }

    private func send() { store.sendAnswer(to: message, in: thread) }
    /// Return sends a card with several once there is something for each. Before that it goes on to the next field that is empty.
    private func send(from part: Int?) {
        guard isSet, !closes else { return send() }
        let open = question.places.compactMap { $0 }.filter { store.marks(on: message, $0).isEmpty && store.words(on: message, $0).allSatisfy(\.isWhitespace) }
        if open.isEmpty { return send() }
        let fields = open.filter { question.part($0).options.isEmpty }
        if let next = fields.first(where: { $0 > part ?? 0 }) ?? fields.first { asks[next, default: 0] += 1 }
    }
    private func cancel() { store.stopWriting(on: message) }
    private func cancel(_ part: Int?) { if let part { store.stopWriting(on: message, part) } else { cancel() } }
    private func sendInThread() { store.sendInThread(message, in: thread) }
    /// The field brings itself into view. On an iPhone the keyboard would cover the choices, which you may want to change.
    private func write() {
        if isSet { return store.changeAnswers(on: message) }
        store.write(on: message)
        #if os(macOS)
        asks[nil, default: 0] += 1
        #else
        if question.mine?.choices == nil { asks[nil, default: 0] += 1 } else { comes[nil, default: 0] += 1 }
        #endif
    }

    // MARK: The foot

    private func foot(can: Bool, writes: Bool, closes: Bool, drafted: Bool) -> some View {
        let words = ZStack(alignment: .topLeading) {
            // While it waits for you, its room stays. An answer that comes in then moves nothing you are about to press.
            if question.waiting == true, let firstFoot { FootWords(text: firstFoot).hidden().accessibilityHidden(true) }
            FootWords(text: question.foot).modifier(Whose(text: question.whoAnswered))
        }
        return FootRow {
            VStack(alignment: .leading, spacing: 2) {
                #if os(macOS)
                words
                #else
                // The button is right under the field, where it can be seen above the keyboard.
                if !drafted || !isSet && question.options.isEmpty { words }
                #endif
                if question.pending == true, chat.isActive, !message.isOnItsWay { StillWaits() }
            }
            if can { controls(writes: writes, closes: closes, drafted: drafted) }
        }
    }
    private var ended: some View {
        FootRow {
            FootWords(text: "Closed while you were writing")
            row { link("Discard") { store.discardWords(on: message) }; button("Send in Thread", sendInThread).disabled(draft?.words.isEmpty != false) }.modifier(AtTheEnd())
        }
    }

    private func controls(writes: Bool, closes: Bool, drafted: Bool) -> some View {
        let answered = question.mine != nil && question.mine?.pass != true
        return row {
            if isSet {
                let now = store.response(to: message)
                if question.mine != nil, !drafted { link("Change Answers", write) }
                if drafted, closes || question.mine != nil { link("Cancel", cancel) }
                if writes {
                    if !closes, drafted, !now.each.isEmpty, question.mine == nil || question.waiting == true || now.each.count < question.places.count { Text("\(now.each.count) of \(question.places.count)").font(theme.type.secondaryText).monospacedDigit().foregroundStyle(Color(theme.secondary)) }
                    button(closes ? "Close Questions" : question.mine != nil && now.isNothing ? "Take Back" : !answered || question.waiting == true ? "Answer" : "Save", send).disabled(!store.hasAnswer(to: message))
                }
            } else if !writes { link(answered ? "Change Answer" : "Answer in Words", write) } else {
                // Pressing a choice again takes its mark away, so a first answer needs no other way back.
                if drafted, closes || question.mine != nil || !question.options.isEmpty && store.marks(on: message).isEmpty { link("Cancel", cancel) }
                button(closes ? "Close Question" : !answered ? "Answer" : store.response(to: message).isNothing ? "Take Back" : "Save", send).disabled(!store.hasAnswer(to: message))
            }
        }.modifier(AtTheEnd(on: writes))
    }
    private func row(@ViewBuilder _ all: () -> some View) -> some View {
        let all = all()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { all }.lineLimit(1).fixedSize().frame(minHeight: Self.target)
            VStack(alignment: .leading, spacing: 4) { all }
        }
    }
    private func button(_ title: String, _ act: @escaping () -> Void) -> some View { Button(title, action: act).buttonStyle(ActionButton(height: Self.target == 44 ? 36 : 28)) }
    private func link(_ title: String, height: CGFloat = target, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Text(title).font(theme.type.button).multilineTextAlignment(.leading).foregroundStyle(Color(theme.accent)).frame(minHeight: height).contentShape(Rectangle()) }.buttonStyle(.plain)
    }
}

/// What the field on a card goes by.
struct AnswerWriting {
    /// Its buttons, which come into view with the field.
    static let foot: CGFloat = 56

    let text: Binding<String>, label: String
    /// Which of several questions it is for, in VoiceOver’s words for the field.
    var question: String?
    var spoken: String { question.map { "\(label), \($0)" } ?? label }
    /// Another number takes the keyboard. Zero leaves it where it is.
    let asks: Int
    /// Another number brings it into view, and leaves the keyboard where it is.
    let comes: Int
    let send: () -> Void, cancel: () -> Void
}
/// On an iPhone the buttons are where a thumb is, under the end of the field. On the Mac they are beside the words anyway.
private struct AtTheEnd: ViewModifier {
    var on = true
    func body(content: Content) -> some View {
        #if os(macOS)
        content
        #else
        content.frame(maxWidth: .infinity, alignment: on ? .trailing : .leading)
        #endif
    }
}

/// Words, with the names in them in full ink.
private struct FootWords: View {
    @Environment(\.theme) private var theme
    let text: String
    var body: some View { Words(text: text, names: [], strong: Color(theme.ink)).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)) }
}
private struct Whose: ViewModifier {
    let text: String?
    @ViewBuilder func body(content: Content) -> some View { if let text { content.help(text).accessibilityHint(text) } else { content } }
}

/// The words, with what you can do beside them, or under them where that is too narrow.
private struct FootRow<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        #if os(macOS)
        ViewThatFits(in: .horizontal) {
            Sides(least: 170) { content }
            VStack(alignment: .leading, spacing: 4) { content }
        }
        #else
        VStack(alignment: .leading, spacing: 0) { content }
        #endif
    }
}
/// The first takes what the second leaves of the line.
private struct Sides: Layout {
    let least: CGFloat
    private static let gap: CGFloat = 16
    private func sizes(_ width: CGFloat?, _ subviews: Subviews) -> [CGSize] {
        guard let first = subviews.first else { return [] }
        let end = subviews.count > 1 ? subviews[1].sizeThatFits(.unspecified) : .zero, taken = end.width > 0 ? end.width + Self.gap : 0
        return [first.sizeThatFits(ProposedViewSize(width: max((width ?? least + taken) - taken, 0), height: nil)), end]
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let all = sizes(proposal.width, subviews), end = all.last?.width ?? 0
        return CGSize(width: proposal.width ?? least + (end > 0 ? end + Self.gap : 0), height: all.map(\.height).max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let all = sizes(bounds.width, subviews)
        for (i, view) in subviews.enumerated() where i < all.count {
            view.place(at: CGPoint(x: i == 0 ? bounds.minX : bounds.maxX - all[i].width, y: bounds.minY + (bounds.height - all[i].height) / 2), proposal: ProposedViewSize(all[i]))
        }
    }
}

/// With a connection an answer has gone in a moment.
private struct StillWaits: View {
    @Environment(\.theme) private var theme
    @Environment(\.offscreen) private var offscreen
    @State private var slow = false
    var body: some View {
        ZStack { if slow || offscreen { Text("Waiting to send").font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)).transition(.opacity) } }
            .task { try? await Task.sleep(for: .milliseconds(600)); if !Task.isCancelled { slow = true } }
    }
}

// MARK: The words, and the pictures among them

/// What a question says, in the order it is written: words, and the files that stand between them.
enum QuestionPart: Equatable {
    struct Placed: Equatable { let file: Attachment.ID, words: String }
    case words(String), files([Placed])

    /// Pictures on lines of their own stand together there, with their words under them. One within a sentence leaves its words in it and follows the paragraph.
    static func parts(of body: String) -> [QuestionPart] {
        var out: [QuestionPart] = [], lines: [String] = [], after: [Placed] = [], fence: String?
        func put(_ files: [Placed]) {
            guard !files.isEmpty else { return }
            if case .files(let some)? = out.last { out[out.count - 1] = .files(some + files) } else { out.append(.files(files)) }
        }
        func flush() {
            let words = lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !words.isEmpty { if case .words(let some)? = out.last { out[out.count - 1] = .words(some + "\n\n" + words) } else { out.append(.words(words)) } }
            put(after); lines = []; after = []
        }
        for line in body.components(separatedBy: "\n") {
            if let open = fence {
                lines.append(line)
                let marks = line.trimmingCharacters(in: .whitespaces)
                if marks.hasPrefix(open), marks.allSatisfy({ $0 == "`" }) { fence = nil }
            } else if let open = RichText.fence(line) { fence = open; lines.append(line)
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty { flush()
            } else {
                var files: [Placed] = [], rest = ""
                var at = line.startIndex
                for found in line.matches(of: #/!\[([^\]]*)\]\(file:([^)\s]+)\)/#) {
                    rest += line[at..<found.range.lowerBound]; at = found.range.upperBound
                    files.append(Placed(file: String(found.2), words: String(found.1)))
                }
                guard !files.isEmpty else { lines.append(line); continue }
                if (rest + line[at...]).allSatisfy(\.isWhitespace) { flush(); put(files); continue }
                lines.append(line.replacing(#/!\[([^\]]*)\]\(file:[^)\s]+\)/#) { String($0.1) })
                after += files.map { Placed(file: $0.file, words: "") }
            }
        }
        flush()
        return out
    }
}

private struct QuestionBody: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, message: Message, parts: [QuestionPart], names: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: QuestionCard.gap) {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                switch part {
                case .words(let words): MessageText(text: words, names: names)
                case .files(let placed):
                    let all = placed.compactMap { one in message.files?.first { $0.id == one.file }.map { (file: $0, words: one.words) } }
                    let pictures = all.filter { $0.file.isPicture }, rows = all.filter { !$0.file.isPicture }
                    if pictures.count == 1 { picture(pictures[0], alone: true) }
                    else if !pictures.isEmpty {
                        Columns(least: 110) { ForEach(Array(pictures.enumerated()), id: \.offset) { _, one in picture(one, alone: false, shape: pictures[0].file.shape) } }
                    }
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, one in FileRow(store: store, file: one.file, message: message) }
                }
            }
        }
    }
    private func picture(_ one: (file: Attachment, words: String), alone: Bool, shape: CGSize? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if alone { MosaicLayout(shapes: [one.file.shape]) { PictureTile(store: store, file: one.file, message: message) } }
                else { PictureTile(store: store, file: one.file, message: message).aspectRatio(PictureTile.ratio(shape ?? one.file.shape), contentMode: .fit) }
            }
            if !one.words.isEmpty { Words(text: one.words, names: names).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)) }
        }
    }
}

/// Columns of one width, at most three. Without a width to go by it says how wide it has to be.
struct Columns: Layout {
    let least: CGFloat
    var gap: CGFloat = 10

    private func count(_ n: Int) -> Int { n == 4 ? 2 : min(max(n, 1), 3) }
    private func frames(_ width: CGFloat, _ subviews: Subviews) -> [CGRect] {
        let n = count(subviews.count), each = max((width - gap * CGFloat(n - 1)) / CGFloat(n), 1)
        var out: [CGRect] = [], y: CGFloat = 0
        for start in stride(from: 0, to: subviews.count, by: n) {
            let row = subviews[start..<min(start + n, subviews.count)], height = row.map { $0.sizeThatFits(ProposedViewSize(width: each, height: nil)).height }.max() ?? 0
            for i in row.indices { out.append(CGRect(x: CGFloat(i - start) * (each + gap), y: y, width: each, height: height)) }
            y += height + gap
        }
        return out
    }
    private func width(_ proposal: ProposedViewSize, _ n: Int) -> CGFloat {
        let needs = CGFloat(count(n)) * (least + gap) - gap
        return proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? needs
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = width(proposal, subviews.count)
        return CGSize(width: width, height: frames(width, subviews).last?.maxY ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(bounds.width, subviews)) { view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size)) }
    }
}

// MARK: The choices

private struct Choices: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, chat: Chat, message: Message, question: Question, part: Int?, marks: [Int], can: Bool, names: [String]
    let choose: (Int) -> Void

    #if os(macOS)
    private var scale: CGFloat { theme.type.scale }
    private static let between: CGFloat = 6, tile: CGFloat = 140
    #else
    @ScaledMetric private var scale: CGFloat = 1
    private static let between: CGFloat = 8, tile: CGFloat = 180
    #endif

    var body: some View {
        let files = question.options.map { one in one.file.flatMap { id in message.files?.first { $0.id == id } } }
        if let shape = files.lazy.compactMap({ $0?.isPicture == true ? $0?.shape : nil }).first {
            // Side by side, or else under each other with a small picture. In very large text that leaves no room for the words, so they go under it.
            ViewThatFits(in: .horizontal) {
                // A file that isn't a picture needs a line for its name.
                if question.options.count > 1, files.allSatisfy({ $0?.isPicture != false }) { Columns(least: Self.tile * scale) { all(files, .tile, shape) } }
                rows(files, .row, shape).frame(idealWidth: 170 + 90 * scale, maxWidth: .infinity)
                rows(files, .large, shape)
            }
        } else {
            ViewThatFits(in: .horizontal) {
                rows(files, .plain, nil).frame(idealWidth: 110 + 90 * scale, maxWidth: .infinity)
                rows(files, .large, nil)
            }
        }
    }
    private func rows(_ files: [Attachment?], _ form: ChoiceView.Form, _ shape: CGSize?) -> some View { VStack(spacing: Self.between) { all(files, form, shape) } }
    private func all(_ files: [Attachment?], _ form: ChoiceView.Form, _ shape: CGSize?) -> some View {
        ForEach(question.options.indices, id: \.self) { i in
            ChoiceView(store: store, chat: chat, message: message, question: question, part: part, at: i, file: files[i], form: form, shape: shape, isOn: marks.contains(i), can: can, names: names) { choose(i) }
        }
    }
}

/// One choice. Pressing its picture looks closer, and pressing anywhere else on it marks it.
private struct ChoiceView: View {
    enum Form { case plain, tile, row, large }
    @Environment(\.theme) private var theme
    @Environment(\.inThread) private var thread
    @State private var hovering = false
    let store: ChatStore, chat: Chat, message: Message, question: Question, part: Int?, at: Int, file: Attachment?, form: Form, shape: CGSize?, isOn: Bool, can: Bool, names: [String]
    let choose: () -> Void

    #if os(macOS)
    private static let icon: CGFloat = 20, small: CGFloat = 88, inset: CGFloat = 12
    #else
    private static let icon: CGFloat = 24, small: CGFloat = 76, inset: CGFloat = 12
    #endif
    private var choice: Question.Choice { question.options[at] }
    /// How a closed question ended here. Nil while it is open.
    private var went: Bool? { question.closed.map { $0.choices?.contains(at) == true } }
    private var steppedBack: Bool { went == false }
    private var isPicture: Bool { file?.isPicture == true }

    var body: some View {
        let outline = RoundedRectangle(cornerRadius: 10, style: .continuous)
        content.environment(\.theme, theme.onChoice)
            .frame(maxWidth: .infinity, maxHeight: form == .tile ? .infinity : nil, alignment: .topLeading)
            .background { outline.fill(Color(theme.page)).opacity(steppedBack ? 0 : 1) }
            .overlay { if hovering, can, !isOn { outline.fill(Color(theme.ink).opacity(0.03)).allowsHitTesting(false) } }
            .overlay {
                Group {
                    if went == true { outline.strokeBorder(Color(theme.ink), lineWidth: 1.5) } else if isOn, went == nil { outline.strokeBorder(Color(theme.accent), lineWidth: 2) } else if went == nil { outline.strokeBorder(Color(theme.divider)) }
                }.allowsHitTesting(false)
            }
            .contentShape(outline)
            .modifier(Pressed(can: can, act: choose))
            .onHover { hovering = $0 }
            #if os(iOS)
            .modifier(HoldsNames(chat: chat, choice: choice, isOn: isOn, can: can, choose: choose))
            #endif
            .accessibilityElement(children: .ignore).accessibilityLabel(spoken)
            .accessibilityAddTraits(can ? .isButton : .isStaticText).accessibilityAddTraits(isOn && went == nil || went == true ? .isSelected : [])
            .accessibilityAction { if can { choose() } }
            .accessibilityActions { if isPicture { Button("Show Picture", action: look) } else if let file { Button("Open \(file.name)") { Task { await store.files.open(file, of: message) } } } }
    }

    @ViewBuilder private var content: some View {
        switch form {
        case .tile, .large:
            VStack(alignment: .leading, spacing: 0) {
                if isPicture || form == .tile { picture.aspectRatio(PictureTile.ratio(shape ?? .zero), contentMode: .fit).clipShape(UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10, style: .continuous)) }
                HStack(alignment: .top, spacing: 8) {
                    if question.takesSeveral, went == nil { mark }
                    VStack(alignment: .leading, spacing: 2) {
                        if form == .tile { HStack(alignment: .top, spacing: 8) { name; who }.frame(minHeight: Self.icon) } else { name }
                        about
                        if let file, !isPicture { FileRow(store: store, file: file, message: message).padding(.top, 4) }
                        if form == .large, !choice.who.isEmpty { who.padding(.top, 4) }
                    }
                }.padding(Self.inset)
            }
        case .row:
            withFile(HStack(spacing: 12) {
                if question.takesSeveral { mark }
                picture.frame(width: Self.small, height: (Self.small / PictureTile.ratio(shape ?? .zero)).rounded()).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 2) { name; about }; who
            }).padding(8).padding(.trailing, Self.inset - 8).frame(minHeight: QuestionCard.target)
        case .plain:
            // When it ended in words alone there is nothing to mark.
            withFile(HStack(spacing: 12) { if went == nil || question.closed?.choices?.isEmpty == false { mark }; VStack(alignment: .leading, spacing: 2) { name; about }; who }).padding(.horizontal, Self.inset).padding(.vertical, 10).frame(minHeight: QuestionCard.target)
        }
    }

    /// Its place is there for a choice without one too, so that they line up.
    @ViewBuilder private var picture: some View {
        if let file, isPicture { PictureTile(store: store, file: file, message: message, corner: 0, among: true, part: part).opacity(steppedBack ? 0.45 : 1) } else if form == .tile { Color(theme.code) } else { Color.clear }
    }
    private func look() { if let file { store.view(file, of: message, in: thread, among: true, part: part) } }

    private var mark: some View {
        let symbol: String? = went != nil ? (went == true ? "checkmark" : nil) : (question.takesSeveral ? isOn ? "checkmark.square.fill" : "square" : isOn ? "largecircle.fill.circle" : "circle")
        return Image(systemName: symbol ?? "circle").font(theme.type.toolSymbol).foregroundStyle(Color(went == true ? theme.ink : isOn ? theme.accent : theme.outline)).opacity(symbol == nil ? 0 : 1).frame(minWidth: 18)
    }

    private var name: some View {
        // Where there is no other mark, the check goes with the name.
        Words(text: choice.text, names: names, ends: went == true && form != .plain ? Text("\u{00A0}\(Image(systemName: "checkmark"))") : nil)
            .font(theme.type.name).foregroundStyle(Color(steppedBack ? theme.secondary : isOn && went == nil ? theme.accent : theme.ink))
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private var about: some View {
        Group {
            if choice.isSuggested { Text(message.suggests) }
            if let about = choice.about, !about.isEmpty { Words(text: about, names: names) }
        }.font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
    }
    /// A file that isn't a picture goes under all of it, where there is room for its name.
    private func withFile(_ row: some View) -> some View {
        VStack(alignment: .leading, spacing: 8) { row; if let file, !isPicture { FileRow(store: store, file: file, message: message) } }
    }

    /// Their icons. There is room for them from the start, so the words stay where they are when one comes.
    private var who: some View {
        let all = choice.who, shown = Array(all.prefix(all.count > 3 ? 2 : 3)), step = Self.icon * 0.72, room = went == nil && form != .large ? min(max(question.asked, all.count, 1), 3) : min(all.count, 3)
        return HStack(spacing: step - Self.icon) {
            ForEach(shown, id: \.id) { MemberIcon(author: $0, in: chat, size: Self.icon) }
            if all.count > shown.count {
                Text("+\(all.count - shown.count)").font(theme.type.detail.weight(.medium)).monospacedDigit().foregroundStyle(Color(theme.secondary)).fixedSize().padding(.leading, Self.icon - step + 3)
            }
        }
        .fixedSize().frame(width: room == 0 ? 0 : Self.icon + step * CGFloat(room - 1), height: room == 0 ? 0 : Self.icon, alignment: .trailing)
        .help(all.names)
    }

    private var spoken: String {
        let by = choice.who
        return [MessageBlock.spoken(choice.text), choice.isSuggested ? "suggested" : nil, choice.about.map(MessageBlock.spoken), isPicture ? "with a picture" : file?.name,
                by.isEmpty ? nil : "chosen by \(by.names)", went == true ? "this is what was decided" : nil].compactMap { $0 }.joined(separator: ", ")
    }
}

extension [Author] {
    /// “You, Robin and Finch (Robin’s agent)”
    var names: String { map { $0.isMe ? "You" : $0.label }.formatted(.list(type: .and)) }
}

/// A press anywhere on it that isn't on something of its own, such as a picture or a link. With the keyboard, space and Return do the same.
private struct Pressed: ViewModifier {
    @Environment(\.theme) private var theme
    let can: Bool, act: () -> Void
    @ViewBuilder func body(content: Content) -> some View {
        if can {
            #if os(macOS)
            content.onTapGesture(perform: act).focusable(interactions: .activate).onKeyPress(keys: [.space, .return]) { _ in act(); return .handled }
            #else
            content.onTapGesture(perform: act).sensoryFeedback(.selection, trigger: false)
            #endif
        } else { content }
    }
}

#if os(iOS)
/// Who chose it, while you hold it.
private struct HoldsNames: ViewModifier {
    let chat: Chat, choice: Question.Choice, isOn: Bool, can: Bool, choose: () -> Void
    @ViewBuilder func body(content: Content) -> some View {
        if choice.who.isEmpty { content } else {
            content.contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contextMenu {
                    if can { Button(isOn ? "Don’t Choose" : "Choose", systemImage: isOn ? "xmark" : "checkmark", action: choose) } else { Text(choice.who.names) }
                } preview: { WhoIsOn(chat: chat, title: choice.name, by: choice.who) }
        }
    }
}
#endif

// MARK: A picture of a choice, up close

extension Message {
    /// “2 of 3 · Wren suggests this”
    func place(of choice: Int, _ part: Int? = nil, among count: Int, at i: Int) -> String {
        ["\(i + 1) of \(count)", question?.part(part).options[choice].isSuggested == true ? suggests : nil].compactMap { $0 }.joined(separator: " · ")
    }
    fileprivate var suggests: String { "\(from?.isMe == true ? "You suggest" : "\(from?.name ?? "They") suggests") this" }
}

/// Marks what you see. Where one can be chosen it goes back to the question, where Answer is.
struct ChoosePicture: View {
    let store: ChatStore, message: Message, part: Int?, choice: Int
    let done: () -> Void
    var body: some View {
        let q = message.question?.part(part), name = q?.options[choice].name ?? "", isOn = store.marks(on: message, part).contains(choice)
        Button {
            store.choose(choice, on: message, part)
            if !isOn, q?.takesSeveral == false { done() }
        } label: { if isOn { Label("Chosen", systemImage: "checkmark") } else { Text(name.count > 32 ? "Choose This" : "Choose \(name)") } }
            .modifier(FloatingButton(primary: !isOn)).lineLimit(1).dynamicTypeSize(...DynamicTypeSize.accessibility1).accessibilityLabel(isOn ? "Chosen, \(name)" : "Choose \(name)").accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: Answers in words

/// What someone answered in words. A long one shows its beginning.
private struct AnswerWords: View {
    @Environment(\.theme) private var theme
    @Environment(\.opensDown) private var opensDown
    let store: ChatStore, chat: Chat, message: Message, part: Int?, answer: Question.Answer, names: [String]
    #if os(macOS)
    private static let icon: CGFloat = 20
    #else
    private static let icon: CGFloat = 24
    #endif
    static let long = 420, lines = 4

    /// Its first paragraphs, or nil when it isn't long. Code folds by itself.
    static func beginning(of words: String) -> String? {
        let all = words.components(separatedBy: "\n")
        guard words.count > long || all.count > lines * 2 else { return nil }
        var out: [String] = [], count = 0
        for line in all {
            if !out.isEmpty, count >= 160 || out.count >= lines || RichText.fence(line) != nil { break }
            out.append(line); count += line.count
        }
        return out.joined(separator: "\n")
    }

    var body: some View {
        let key = "answer/\(message.id)/\(part.map(String.init) ?? "")/\(answer.id)/\(answer.at)", start = store.unfolded.contains(key) ? nil : Self.beginning(of: answer.words)
        HStack(alignment: .top, spacing: 8) {
            MemberIcon(author: answer.from, in: chat, size: Self.icon).help(answer.from.isMe ? "You" : answer.from.label).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                if let start {
                    MessageText(text: start, names: names).lineLimit(Self.lines)
                    Button("Show All") { let open = { _ = store.unfolded.insert(key) }; if let opensDown { opensDown.make(open) } else { open() } }
                        .buttonStyle(.plain).font(theme.type.button).foregroundStyle(Color(theme.accent)).frame(minHeight: QuestionCard.target).contentShape(Rectangle())
                } else { MessageText(text: answer.words, names: names) }
            }
            .accessibilityElement(children: start == nil ? .ignore : .contain)
            .accessibilityLabel("\(answer.from.isMe ? "You" : answer.from.label): \(MessageBlock.spoken(start ?? answer.words))")
        }
    }
}

#if os(macOS)
/// Return sends the words, and Esc leaves them.
struct AnswerField: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, writing: AnswerWriting
    @State private var height: CGFloat = 36
    @State private var mention: String?
    @State private var completion: String?
    @State private var formats = Writing()

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        ComposerText(text: writing.text, now: { writing.text.wrappedValue }, height: $height, label: writing.spoken, theme: theme, writing: formats, mention: $mention, completion: $completion,
                     focusToken: writing.asks == 0 ? nil : AnyHashable(writing.asks), comes: writing.comes, onSend: writing.send, onMenuKey: { _ in false }, onCancel: writing.cancel,
                     onFocus: { if $0 { store.formatting = formats } else if store.formatting === formats { store.formatting = nil } }, foot: AnswerWriting.foot)
            .frame(height: height)
            .overlay(alignment: .topLeading) {
                if writing.text.wrappedValue.isEmpty { Text(writing.label).font(theme.type.message).foregroundStyle(Color(theme.secondary)).padding(.top, 11).allowsHitTesting(false).accessibilityHidden(true) }
            }
            .padding(.horizontal, 12)
            .background(Color(theme.page), in: shape).overlay { shape.strokeBorder(Color(theme.outline)).allowsHitTesting(false) }
    }
}
#endif
