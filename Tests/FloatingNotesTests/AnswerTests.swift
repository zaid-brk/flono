import AppKit
import XCTest
@testable import FloatingNotes

final class AnswerTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var store: Store!
    private let reader = Reader()

    override func setUpWithError() throws { store = try Store(url: folder.appending(path: "notes.sqlite")) }

    override func tearDown() {
        store = nil
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    @discardableResult
    private func add(_ title: String, _ text: String, image: String? = nil) throws -> Note {
        var note = Note(text: text, saved: true, title: title)
        if let image {
            let id = UUID()
            try store.saveImage(Data("picture".utf8), as: id)
            try store.keep(image, readIn: id)
            note.images = [Placed(id: id, frame: CGRect(x: 10, y: 900, width: 100, height: 50))]
        }
        try store.flush(note)
        return note
    }

    private func ask(_ query: String) throws -> [Row] { rows(query, in: try store.load(), store, reader).rows }

    func testAnswersComeBeforeNotesThatOnlyHoldTheWords() throws {
        try add("Cabin trip", "Bring firewood\nWifi is PineLodge, password maple-tractor-19")
        try add("Ideas", "a cabin with good wifi")
        let rows = try ask("cabin wifi")
        XCTAssertEqual(rows.map(\.note.title), ["Cabin trip", "Ideas"])
        XCTAssertEqual(rows.map(\.answer), ["maple-tractor-19", nil])
    }

    func testTitlesStayFirst() throws {
        try add("Home", "garage code 7730")
        try add("Garage", "sweep it")
        XCTAssertEqual(try ask("garage").map(\.note.title), ["Garage", "Home"])
    }

    func testClosestLinesSaySoAndGiveNoAnswer() throws {
        try add("Car", "plate KLM 4821")
        let row = try XCTUnwrap(ask("boat plate").first)
        XCTAssertNil(row.answer)
        let shown = excerpt(of: try XCTUnwrap(row.fact), isClosest: row.isClosest)
        XCTAssertEqual(shown.line, "Closest: plate KLM 4821")
        XCTAssertNil(shown.answer)
    }

    func testAChangedNoteGivesTheNewAnswer() throws {
        var note = try add("Home", "garage code 7730")
        XCTAssertEqual(try ask("garage code").first?.answer, "7730")
        note.text = "garage code 9914"
        try store.flush(note)
        XCTAssertEqual(try ask("garage code").map(\.answer), ["9914"])
    }

    func testWordsRememberedFromTheLastSearchFollowTheNotes() throws {
        try add("Car", "sunroof leaks")
        XCTAssertEqual(try store.terms(containing: "roof"), ["sunroof"])
        var house = try add("House", "waterproof paint")
        XCTAssertEqual(Set(try store.terms(containing: "roof")), ["sunroof", "waterproof"])
        house.text = "nothing here"
        try store.flush(house)
        XCTAssertEqual(try store.terms(containing: "roof"), ["sunroof"])
    }

    func testAChangedFactGoesBeforeTheOldOne() throws {
        try add("Gym", "locker combo 14-32-6\nclass is tues 6:15am")
        XCTAssertEqual(try ask("gym locker combo").first?.answer, "14-32-6")
        // It does not say locker, so neither is certain.
        try add("gym update", "combo is now 28-5-19")
        XCTAssertEqual(try ask("gym locker combo").map(\.note.title), ["gym update", "Gym"])
        XCTAssertEqual(try ask("gym locker combo").compactMap(\.answer), [])
        try add("standup", "we push launch to Nov 18")
        try add("launch", "launch moved again, now Dec 2")
        XCTAssertEqual(try ask("launch date").first?.answer, "Dec 2")
    }

    func testNewInATitleIsNotAChange() throws {
        try add("New York trip", "hotel confirmation 4471902")
        try add("Boston", "hotel confirmation 8820417")
        XCTAssertEqual(try ask("boston hotel confirmation").first?.answer, "8820417")
    }

    func testDatesAndSpacesStayWhole() throws {
        try add("Flat", "lease ends 30 September\ngate code 7744  9912")
        XCTAssertEqual(try ask("lease end").first?.answer, "30 September")
        XCTAssertEqual(try ask("gate code").first?.answer, "7744  9912")
    }

    func testShowsTheBestLineOfANoteThatHasTheWords() throws {
        try add("Dinner", "", image: "THE COPPER LADLE\nTable 14\nTOTAL $40.59")
        let fact = try XCTUnwrap(ask("copper ladle total").first?.fact)
        XCTAssertEqual(excerpt(of: fact).line, "Image: TOTAL $40.59")
    }

    func testMarksTheRightOneOfTwoEqualValues() throws {
        let text = "seat 42A, gate 4\ncall mom\ncall"
        try add("Flight", text)
        let fact = try XCTUnwrap(ask("gate").first?.fact), place = try XCTUnwrap(FloatingNotes.place(of: fact, ["gate"], in: text))
        XCTAssertEqual(place, NSRange(location: 15, length: 1))
        XCTAssertEqual(excerpt(of: fact).answer, place)
    }

    private func facts(_ query: String, _ text: String) -> [Fact] {
        Reader().pull(query, from: [(UUID(), Page(title: "", text: text, images: []))])
    }

    func testChecklistLinesShowWithoutTheirBox() throws {
        try add("Groceries", "\u{2610} milk\n\u{2610} eggs\n\u{2022} garage code 5580\n\u{2610}lamp: Hollow Street")
        for query in ["milk", "eggs", "garage code", "lamp"] {
            let found = try ask(query)
            XCTAssertEqual(found.count, 1, query)
            let fact = try XCTUnwrap(found.first?.fact), shown = excerpt(of: fact)
            if let range = shown.answer { XCTAssertEqual((shown.line as NSString).substring(with: range), fact.value, query) }
            XCTAssertFalse(fact.value.contains("\u{2610}"), query)
        }
        XCTAssertNil(try ask("milk").first?.answer)
        XCTAssertEqual(try ask("garage code").first?.answer, "5580")
    }

    func testValuesAreNotCut() throws {
        for (text, query, value) in [
            ("budget is $3.5k for the trip", "trip budget", "$3.5k"), ("house price $1.2M asking", "house price", "$1.2M"),
            ("trip budget \u{20AC}2.5k", "trip budget", "\u{20AC}2.5k"), ("sofa total \u{20AC}1.234,56", "sofa total", "\u{20AC}1.234,56"),
            ("rent is 1 200 \u{20AC} a month", "rent", "1 200 \u{20AC}"), ("seat price $14.5 each", "seat price", "$14.5"),
            ("plumber Bo 07700 900 123", "plumber phone", "07700 900 123"), ("yoga class 6.30pm thurs", "yoga time", "6.30pm"),
            ("lease ends September 30, 2026", "lease end", "September 30, 2026"), ("bank password Tr0ub4dor(3)", "bank password", "Tr0ub4dor(3)"),
            ("plumber phone (555) 555-0199", "plumber phone", "(555) 555-0199"), ("plumber +1 (555) 555-0199 (cell)", "plumber phone", "+1 (555) 555-0199"),
            ("gate code (4411)", "gate code", "4411"), ("party Sat, Oct 4, 2026", "party date", "Sat, Oct 4, 2026"), ("sofa total $1 234,50", "sofa total", "$1 234,50"),
            ("wiki link https://en.example.org/wiki/Foo_(bar)", "wiki link", "https://en.example.org/wiki/Foo_(bar)"),
        ] { XCTAssertEqual(facts(query, text).first.map { $0.isAnswer ? $0.value : "unsure" }, value, text) }
    }

    func testTwoValuesInOneSentence() throws {
        for (text, pairs) in [
            ("front door code is 4411 and back door is 7782", [("front door code", "4411"), ("back door code", "7782")]),
            ("home wifi pw maple-22 and guest wifi pw birch-99", [("home wifi password", "maple-22"), ("guest wifi", "birch-99")]),
            ("home wifi pw maple-22 and guest pw birch-99", [("home wifi password", "maple-22")]),
            ("gate code 4411 but garage code 9914", [("gate code", "4411"), ("garage code", "9914")]),
            ("checking account 10293 and savings account 55821", [("checking account", "10293"), ("savings account", "55821")]),
            ("Alice ext 4411 and Bob ext 4422", [("alice extension", "4411"), ("bob ext", "4422")]),
            ("Mom's birthday is June 4, dad's is May 9", [("mom birthday", "June 4"), ("dad birthday", "May 9")]),
            ("outbound flight June 4, return June 12", [("return flight date", "June 12")]),
            ("garage code 7730 shed code 8841", [("garage code", "7730"), ("shed code", "8841")]),
        ] {
            for (query, value) in pairs { XCTAssertEqual(facts(query, text).first.map { $0.isAnswer ? $0.value : "unsure" }, value, query) }
        }
        for (text, query, wrong) in [
            ("home wifi pw maple-22, guest birch-99", "guest wifi", "maple-22"), ("front door code 4411, back 7782", "back door code", "4411"),
            ("Alice's extension is 4411, Bob's is 4422", "bob extension", "4411"), ("electric bill due Jan 5, water Jan 12", "water bill due", "Jan 5"),
            ("Mia dentist appt Jan 5, Leo Jan 12", "leo dentist appointment", "Jan 5"), ("kitchen budget is $4k, bath is $2k", "bath budget", "$4k"),
        ] { XCTAssertFalse(facts(query, text).contains { $0.isAnswer && $0.value == wrong }, query) }
        XCTAssertFalse(facts("door code", "front door code 4411 and back door code 7782").contains(where: \.isAnswer))
    }

    func testTheFirstLineOfAShortNoteSaysWhatTheNextIsAbout() throws {
        let trip = "Flight AA 1932\nConfirmation: KX72QP\nDeparts Jan 4, 7:15am"
        try add("", trip)
        XCTAssertEqual(try ask("flight confirmation").map(\.answer), ["KX72QP"])
        XCTAssertEqual(facts("flight confirmation", trip + "\nCall mom").filter(\.isAnswer), [])
        XCTAssertEqual(facts("flight confirmation", trip + "\nSeat 12A\nGate 4\nBag 2\nRow 9").filter(\.isAnswer), [])
        for (query, text) in [("dentist balance", "Dentist 555-018-2207\nBalance: $412.00"), ("garage code", "Garage 7730\nCode: 1958"),
                              ("flight confirmation", "Flight AA 1932\nConfirmation: KX72QP or ZZ9PQR"),
                              // A label with its value is not a heading, and a total may belong to anything.
                              ("passport phone", "Passport NO 4471\nPhone: 555-018-2207"), ("passport policy", "Passport NO 4471\nPolicy: HL-5529"),
                              ("gym policy", "Gym ID 5520\nPolicy: HL-5529"), ("flight total", "Flight AA 1932\nTotal: $40.59\nOat milk 2 cartons"),
                              ("car total", "Car TX 5512\nCouch arrives Friday\nTotal: $642.18"),
                              ("flight confirmation", "Flight AA 1932\nCouch arrives Friday\nConfirmation: KX72QP")] {
            XCTAssertEqual(facts(query, text).filter(\.isAnswer), [], text)
        }
        // One or two words already spoke for the next line, and still do.
        for (query, text, value) in [
            ("garage code", "Garage code\n7730", "7730"), ("home wifi password", "Home wifi\nPassword: tidal-Fox-402", "tidal-Fox-402"),
            ("home wifi password", "Home wifi\nNetwork: Nimbus / password tidal-Fox-402", "tidal-Fox-402"), ("when dentist", "Dentist\nDate: Feb 9", "Feb 9"),
            ("dentist phone", "Monday\nDentist phone: 555-018-2207 after 9", "555-018-2207"), ("car insurance policy", "Car insurance\nPolicy number: HL-5529", "HL-5529"),
            ("garage code", "Garage\nDoor code: 7730", "7730"), ("dentist phone", "Dentist\nPhone: 555-018-2207, ask for Bo", "555-018-2207"),
            ("dentist phone", "Dentist\nPhone: 555-018-2207\nCall Friday", "555-018-2207"), ("apartment rent", "Apartment\nRent: $1,850 a month", "$1,850"),
            ("dentst phone", "Dentist\nPhone: 555-018-2207", "555-018-2207"),
        ] { XCTAssertEqual(facts(query, text).first.map { $0.isAnswer ? $0.value : "unsure" }, value, text) }
    }

    func testTheFirstLineIsSilentWhenTheCodeMayBeWrong() {
        let flight = "Flight AA 1932\nConfirmation: KX72QP"
        for (query, text) in [("flight confirmation", flight), ("flight booking", flight), ("flights confirmation", flight),
                              ("flight confirmation", flight + "\nDeparts 7:15am-9:40am"), ("flight confirmation", "Flight: AA 1932\nConfirmation: KX72QP")] {
            XCTAssertEqual(facts(query, text).filter(\.isAnswer).map(\.value), ["KX72QP"], "\(query): \(text)")
        }
        // A later line may replace the code, or say that it belongs to something else.
        for later in ["New one: QQ81PL", "Rebooked, now QQ81PL", "Changed to QQ81PL", "now QQ81PL", "wrong, it is QQ81PL", "Rebooked as QQ81PL on Jan 6",
                      "Rebooked as QQHWPL on Jan 6", "wrong, it is 8821307", "Updated by phone on Jan 6", "Not the right confirmation 4 us", "that one is for the hotel", "Gate 4, code is for Bo"] {
            XCTAssertEqual(facts("flight confirmation", flight + "\n" + later).filter(\.isAnswer), [], later)
        }
        // Another form of the word or a synonym may be another thing.
        for (query, first) in [("training confirmation", "Train NJ 3821"), ("rent confirmation", "Rental CA 12"), ("care confirmation", "Car CA 12"),
                               ("plan confirmation", "Plane BA 12"), ("boarding confirmation", "Flight AA 1932"),
                               // Every word of the first line was asked for.
                               ("flight confirmation", "Hotel near flight 88 gate"), ("mom confirmation", "Call mom 5pm"), ("flight confirmation", "Hotel after flight AA 1932")] {
            XCTAssertEqual(facts(query, first + "\nConfirmation: KX72QP").filter(\.isAnswer), [], "\(query): \(first)")
        }
        for value in ["14Jan", "14JAN", "24JAN2026", "4-JAN-2026", "JAN14", "24hrs", "24HRS", "10-DAYS", "1030AM", "2nd-floor", "GATE-4"] {
            XCTAssertEqual(facts("flight confirmation", "Flight AA 1932\nConfirmation: \(value)").filter(\.isAnswer), [], value)
        }
        for (query, text) in [("flight confirmation", "Flight AA 1932\n\nConfirmation: KX72QP"), ("flight confirmation", "- Flight AA 1932\n- Confirmation: KX72QP"),
                              // Whose flight it is stands nowhere near the code.
                              ("return flight confirmation", flight + "\nReturn 2 library books"),
                              // A pass is no passport.
                              ("gym pass", "Gym pass CA 12\nPassport: KX72QP"),
                              // This is only the one for the hotel.
                              ("flight and hotel confirmation", "Flight AA 1932\nHotel confirmation: HX2210")] {
            XCTAssertEqual(facts(query, text).filter(\.isAnswer), [], "\(query): \(text)")
        }
        // The answer that was there before stays the only one.
        XCTAssertEqual(facts("flight booking", "Flight booking BA 12\nConfirmation: KX72QP").filter(\.isAnswer).map(\.value), ["BA 12"])
        // Another note may have the code that is meant, whatever it calls it.
        for (query, other, value) in [("flight confirmation", "Flight BA 12\nPNR: ZZ9PQR", nil), ("flight confirmation", "Flight BA 12\nSeat 12A", "KX72QP"),
                                      ("flight confirmation", "Confirmation changed to ZZ9PQR", nil), ("flight confirmation", "New confirmation: 4471", nil),
                                      ("flight confirmation", "Dentist\nMoved to Friday", "KX72QP"),
                                      ("return flight confirmation", "Return flight confirmation is with Bo", nil)] {
            let notes = [flight, other].map { (id: UUID(), page: Page(title: "", text: $0, images: [])) }
            for notes in [notes, notes.reversed()] {
                XCTAssertEqual(Reader().pull(query, from: notes).first { $0.isAnswer && $0.value == "KX72QP" }?.value, value, "\(query): \(other)")
            }
        }
    }

    func testALineWithoutAValueIsNoAnswer() throws {
        try add("", "toner is TN-760")
        try add("", "replaced the toner")
        XCTAssertEqual(try ask("toner").compactMap(\.answer), ["TN-760"])
    }

    func testTheNewValueOfALineWithBoth() throws {
        for (text, query, value) in [
            ("meeting moved from 3pm to 4pm", "meeting time", "4pm"), ("standup moved from 9:30 to 10:15", "standup", "10:15"),
            ("dentist appt moved from Jan 5 to Jan 12", "dentist appt", "Jan 12"), ("launch date Nov 18, pushed to Dec 2", "launch date", "Dec 2"),
            ("rent went up from $1,900 to $2,050", "rent", "$2,050"), ("rent used to be $1,900, now its $2,050", "rent", "$2,050"),
            ("gate code was 3302, now 4411", "gate code", "4411"), ("gate code changed from 3302 to 4411", "gate code", "4411"),
            ("gate code 3302 -> 4411", "gate code", "4411"), ("gate code isn't 3302 anymore, it's 4411", "gate code", "4411"),
            ("old gate code 3302, new gate code 4411", "gate code", "4411"), ("wifi password was maple-22, now birch-99", "wifi password", "birch-99"),
            ("mum's phone changed from 555-0102 to 555-0127", "mum phone", "555-0127"), ("mum's old phone 555-0102, new one 555-0127", "mum phone", "555-0127"),
            // These have the new one first, or another thing after it.
            ("rent is $2,050 (was $1,900)", "rent", "$2,050"), ("launch moved to Dec 2 from Nov 18", "launch date", "Dec 2"),
            ("gate code is now 4411, not 3302", "gate code", "4411"), ("garage code 7730, new shed code 8841", "garage code", "7730"),
            ("passport expires 04/2031", "passport expires", "04/2031"),
            // The new one is a range, unless the line says that it moved again.
            ("meeting moved to 3pm to 4pm", "meeting time", "3pm"), ("Conference rescheduled to Oct 4 to Oct 6", "conference date", "Oct 4"),
            ("meeting moved to 3pm, pushed to 4pm", "meeting time", "4pm"), ("meeting moved to 3pm, now 4pm", "meeting time", "4pm"),
            ("meeting moved to 3pm, then to 4pm", "meeting time", "4pm"), ("launch slipped to Nov 18, then to Dec 2", "launch date", "Dec 2"),
            ("rent raised to $1,900, then to $2,050", "rent", "$2,050"), ("gate code changed to 3302 to 4411", "gate code", "4411"),
        ] { XCTAssertEqual(facts(query, text).first.map { $0.isAnswer ? (text as NSString).substring(with: $0.range) : "unsure" }, value, text) }
        XCTAssertFalse(facts("meeting time", "meeting 3pm, moved to Friday").contains(where: \.isAnswer))
    }

    func testADateDoesNotReplaceAModel() throws {
        try add("", "toner is TN-760\nwifi password maple-22")
        try add("", "replaced the toner June 4")
        try add("", "wifi password changed 12/04")
        XCTAssertEqual(try ask("toner").compactMap(\.answer), ["TN-760"])
        XCTAssertFalse(try ask("wifi password").contains { $0.answer == "12/04" })
    }

    func testARowWithAPileOfAccents() throws {
        try add("", "\u{2610} " + String(repeating: "\u{301}", count: 400) + " milk code 4")
        for row in try ask("milk") { _ = excerpt(of: try XCTUnwrap(row.fact)) }
    }

    func testAnOlderChangeDoesNotBeatALaterNote() throws {
        try add("", "garage code is now 5512")
        try add("", "garage code 8890")
        XCTAssertEqual(Set(try ask("garage code").map(\.answer)), [nil])
    }

    func testEndlessTextDoesNotHoldUpTheList() throws {
        let hex = String((0..<40_000).map { "0123456789abcdef".randomElement(using: &random) ?? Character(String($0)) })
        try add("Log", "key, 5 " + hex + "\nwork email a-" + String(repeating: "a-", count: 10_000) + "\n" + String(repeating: "1,", count: 10_000))
        for query in ["gate", "work email", "work link", "work price", "work address", "when work", "work phone", "work code", "key"] {
            let start = Date()
            _ = try ask(query)
            XCTAssertLessThan(Date().timeIntervalSince(start), 1, query)
        }
    }
    private var random = SystemRandomNumberGenerator()

    func testManyNewNotesAreReadInTheBackground() throws {
        let notes = (0..<300).map { (id: UUID(), page: Page(title: "Note \($0)", text: "garage code \(7000 + $0)", images: [])) }
        let ready = expectation(description: "ready")
        reader.prepare(notes) { ready.fulfill() }
        XCTAssertEqual(reader.pull("garage code", from: notes), [])
        wait(for: [ready], timeout: 5)
        XCTAssertEqual(reader.pull("note 41 garage code", from: notes).first?.value, "7041")
        // Few changes are read at once.
        reader.prepare(notes + [(UUID(), Page(title: "", text: "shed code 12", images: []))]) { XCTFail() }
    }

    func testTagsNarrowTheNotes() throws {
        var home = try add("Home", "alarm code 7730")
        home.tags = ["home"]
        try store.flush(home)
        try add("Work", "alarm code 1122")
        XCTAssertEqual(try ask("#home alarm code").compactMap(\.answer), ["7730"])
    }

    func testLongLinesAreCutNearTheAnswer() throws {
        try add("Plumber", "\u{2610} " + String(repeating: "he talked for a while about pipes ", count: 4) + "and the shutoff code is 5580 by the way")
        let fact = try XCTUnwrap(ask("shutoff code").first?.fact), shown = excerpt(of: fact)
        XCTAssertTrue(shown.line.hasPrefix("\u{2026}"), shown.line)
        XCTAssertEqual((shown.line as NSString).substring(with: try XCTUnwrap(shown.answer)), "5580")
        let short = excerpt(of: Fact(value: "5580", line: "\u{2610} code 5580", range: NSRange(location: 7, length: 4), start: 0, note: 0, image: nil, isAnswer: true))
        XCTAssertEqual(short.line, "code 5580")
        XCTAssertEqual(short.answer, NSRange(location: 5, length: 4))
    }

    @MainActor func testCommandCCopiesOnlyAnswersAndReturnOpensThere() throws {
        _ = NSApplication.shared
        let app = App(), suite = UUID().uuidString, board = NSPasteboard(name: .init(UUID().uuidString))
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let text = "Bring firewood\nWifi is PineLodge, password maple-tractor-19"
        let cabin = try add("Cabin trip", text), pass = try add("Iceland", "pack warm", image: "Boarding pass\nGate 47 Seat 12A")
        app.store = store
        app.list.clipboard = board
        defer {
            board.releaseGlobally()
            app.list.orderOut(nil)
            app.panels.forEach { $0.orderOut(nil) }
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        func type(_ words: String) {
            app.showList()
            app.list.filter.stringValue = words
            // As after typing, with nothing selected.
            app.list.filter.currentEditor()?.selectedRange = NSRange(location: words.utf16.count, length: 0)
            app.list.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        }
        func copy() throws {
            _ = app.list.performKeyEquivalent(with: try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: app.list.windowNumber, context: nil,
                characters: "c", charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8)))
        }
        type("cabin wifi")
        try copy()
        XCTAssertEqual(board.string(forType: .string), "maple-tractor-19")
        XCTAssertFalse(app.list.isVisible)

        board.clearContents()
        type("boat seat")
        XCTAssertNil(app.list.rows.first?.answer)
        try copy()
        XCTAssertNil(board.string(forType: .string))

        type("cabin wifi")
        app.list.choose?(app.list.rows[0])
        var panel = try XCTUnwrap(app.panels.first { $0.note.id == cabin.id })
        XCTAssertEqual(panel.editor.selectedRange().location, (text as NSString).range(of: "maple-tractor-19").upperBound)
        type("gate")
        XCTAssertEqual(app.list.rows.first?.answer, "47")
        app.list.choose?(app.list.rows[0])
        panel = try XCTUnwrap(app.panels.first { $0.note.id == pass.id })
        XCTAssertTrue(panel.editor.visibleRect.contains(try XCTUnwrap(panel.editor.pictures.first).frame))
    }

    @MainActor func testPullCopiesWithReturnAndOpensWithCommandReturn() throws {
        _ = NSApplication.shared
        let app = App(), suite = UUID().uuidString, board = NSPasteboard(name: .init(UUID().uuidString))
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let iceland = try add("Iceland trip", "", image: "BOARDING PASS\nFlight QR704, confirmation QX7RTL, seat 12A")
        var gone = Note(text: "Flight BA12, confirmation ZZ9PQR", saved: true, title: "Rome trip")
        gone.deleted = .now
        try store.flush(gone)
        app.store = store
        app.list.clipboard = board
        defer {
            board.releaseGlobally()
            app.list.orderOut(nil)
            app.panels.forEach { $0.orderOut(nil) }
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        func type(_ words: String) {
            if !app.list.isVisible { app.togglePull() }
            app.list.filter.stringValue = words
            app.list.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        }
        func press(_ command: Selector) { _ = app.list.control(app.list.filter, textView: NSTextView(), doCommandBy: command) }

        app.togglePull()
        XCTAssertFalse(app.list.folderButton.isHidden)
        app.list.skipButton.performClick(nil)
        XCTAssertEqual(app.list.frame.height, 46)
        XCTAssertTrue(app.list.rows.isEmpty)
        app.togglePull()
        XCTAssertFalse(app.list.isVisible)

        board.setString("mine", forType: .string)
        type("flight confirmation")
        XCTAssertEqual(app.list.rows.map(\.answer), ["QX7RTL"])
        press(#selector(NSResponder.cancelOperation))
        XCTAssertFalse(app.list.isVisible)
        XCTAssertEqual(board.string(forType: .string), "mine")
        // A line that is only close is not an answer, so Return leaves it.
        type("hotel confirmation")
        XCTAssertEqual(app.list.rows.compactMap(\.answer), [])
        press(#selector(NSResponder.insertNewline))
        XCTAssertEqual(board.string(forType: .string), "mine")
        XCTAssertTrue(app.list.isVisible)

        type("flight confirmation")
        press(#selector(NSResponder.insertNewline))
        XCTAssertEqual(board.string(forType: .string), "QX7RTL")
        XCTAssertFalse(app.list.isVisible)
        XCTAssertTrue(app.panels.isEmpty)

        type("flight confirmation")
        XCTAssertTrue(app.list.performKeyEquivalent(with: try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: app.list.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))))
        let panel = try XCTUnwrap(app.panels.first { $0.note.id == iceland.id })
        XCTAssertTrue(panel.editor.visibleRect.contains(try XCTUnwrap(panel.editor.pictures.first).frame))
    }

    @MainActor func testPullGivesTheKeyboardBackToTheNoteItCameFrom() throws {
        _ = NSApplication.shared
        let app = App(), suite = UUID().uuidString
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        app.store = store
        let note = try add("Home", "garage code 7730")
        app.open(note)
        let panel = try XCTUnwrap(app.panels.first)
        defer {
            app.list.orderOut(nil)
            app.picker.orderOut(nil)
            panel.orderOut(nil)
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        for (name, before) in [("note", {}), ("list", { app.showList() }), ("archived", { app.showList(); app.showArchived() }),
                               ("picker", { panel.askForReminder?(nil) })] as [(String, () -> Void)] {
            panel.makeKeyAndOrderFront(nil)
            before()
            app.togglePull()
            XCTAssertTrue(app.list.isKeyWindow, name)
            app.togglePull()
            XCTAssertTrue(panel.isKeyWindow, name)
        }
    }

    func testPullShowsEveryAnswerBeforeTitles() throws {
        try add("Flight confirmation", "Flight QR704, confirmation QX7RTL, seat 12A\nFlight BA12, confirmation ZZ9PQR, seat 3C")
        try add("Oslo trip", "Flight SK45, confirmation MM4WXY")
        try add("Flight confirmation tips", "print it")
        let shown = rows("flight confirmation", in: try store.load(), store, reader, answersFirst: true).rows
        XCTAssertEqual(Set(shown.prefix(3).map(\.answer)), ["QX7RTL", "ZZ9PQR", "MM4WXY"])
        XCTAssertEqual(shown.last?.note.title, "Flight confirmation tips")
    }
}

extension AnswerTests {
    func testLabelRepeatedInProfileURL() throws {
        try add("Resume info", "portfolio: https://example.com\ngithub: github.com/sample-dev\nLinkedIn: https://linkedin.com/in/sample-dev  ")
        for (query, expected) in [("github", "github.com/sample-dev"), ("linkedin", "https://linkedin.com/in/sample-dev"),
                                  ("portfolio", "https://example.com"), ("github link", "github.com/sample-dev")] {
            XCTAssertEqual(try ask(query).first?.answer, expected, query)
        }
    }
}
