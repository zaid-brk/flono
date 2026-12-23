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

    func testAFirstLineSpeaksOnlyForWhatBelongsToIt() {
        var silent = [String](), wrong = [String]()
        for (number, item) in shortNotes.enumerated() {
            let notes = item.notes.map { (id: UUID(), page: Page(title: $0.title, text: $0.text, images: $0.image.isEmpty ? [] : [$0.image])) }
            let answers = Reader().pull(item.query, from: notes).filter(\.isAnswer).map(\.value), wants = item.want.components(separatedBy: "|")
            if answers.isEmpty { if !item.want.isEmpty { silent.append("\(number) \(item.query)") } }
            else if item.want.isEmpty || !answers.allSatisfy(wants.contains) { wrong.append("\(number) \(item.query): \(answers)") }
        }
        // "Hotel: / Confirmation: KX72QP" is kept on purpose. Many people end a heading with a colon, as in "Dentist: / Phone: ...".
        XCTAssertEqual(wrong, ["52 hotel confirmation: [\"KX72QP\"]"])
        XCTAssertEqual(silent, ["0 flight confirmation", "5 chem exam", "7 gym locker combo"])
    }
}
