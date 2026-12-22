import XCTest
@testable import FloatingNotes

/// Scores on made-up notes. These questions were used for tuning, so they only guard against getting worse.
final class PullTests: XCTestCase {
    private let pages = sampleNotes.map { (id: UUID(), page: Page(title: $0.title, text: $0.text, images: [$0.image])) }
    private let reader = Reader()

    func testFindsFactsAndMakesNothingUp() {
        for (name, set) in [("tuning", tuning), ("held out", heldOut)] {
            var first = 0, shown = 0, madeUp = [String]()
            for (query, want) in set {
                let found = reader.pull(query, from: pages), wants = want.components(separatedBy: "|")
                if want.isEmpty {
                    if found.first?.isAnswer == true { madeUp.append(query) }
                } else {
                    if wants.contains(found.first?.value ?? "") { first += 1 }
                    if found.contains(where: { fact in wants.contains { fact.line.contains($0) } }) { shown += 1 }
                }
                // Nothing may be shown that is not in the note.
                for fact in found {
                    XCTAssertTrue(fact.line.contains(fact.value), "\(query): \(fact.value)")
                    XCTAssertTrue((sampleNotes[fact.note].text + "\n" + sampleNotes[fact.note].image).contains(fact.line))
                }
            }
            print("Pull, \(name): value first \(first) of 40, line shown \(shown) of 40, made up \(madeUp.count) of 10")
            XCTAssertGreaterThanOrEqual(first, 38)
            XCTAssertEqual(shown, 40)
            XCTAssertEqual(madeUp, [])
        }
    }

    func testAFirstLineSpeaksOnlyForAShortNote() {
        var right = [String](), silent = [String](), wrong = [String]()
        for (number, item) in shortNotes.enumerated() {
            let answers = Reader().pull(item.query, from: item.notes.map { (id: UUID(), page: Page(title: $0.title, text: $0.text, images: $0.image.isEmpty ? [] : [$0.image])) })
                .filter(\.isAnswer).map(\.value)
            let name = "\(number) \(item.query)", wants = item.want.components(separatedBy: "|")
            if answers.isEmpty { if !item.want.isEmpty { silent.append(name) } }
            else if !item.want.isEmpty, answers.allSatisfy(wants.contains) { right.append(name) }
            else { wrong.append("\(name): \(answers)") }
        }
        let asked = shortNotes.filter { !$0.want.isEmpty }.count
        print("Pull, short notes: right \(right.count) of \(asked), no answer \(silent), wrong \(wrong.count) of \(shortNotes.count) \(wrong)")
        // Known wrong, because one or two words speak for any next line: https://github.com/zaid-brk/flono/issues/88
        XCTAssertEqual(wrong, ["25 dentist total: [\"$40.59\"]", "26 dentist balance: [\"$4,210.55\"]", "29 larkspur order: [\"88-20417\"]",
                               "30 passport number: [\"4471\"]", "31 passport number: [\"555-018-2207\"]", "43 car total: [\"$212.00\"]",
                               "52 hotel confirmation: [\"KX72QP\"]"])
        // Not answered yet, which is fine: a number alone in the first line, and a first line two lines above.
        XCTAssertEqual(silent, ["5 chem exam", "7 gym locker combo"])
        XCTAssertTrue(right.contains("0 flight confirmation"), "The example in the README")
    }
}
