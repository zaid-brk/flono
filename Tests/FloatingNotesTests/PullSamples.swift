// Made-up notes and questions for judging Pull. Written before the code that answers them.
// An answer of "" means the notes do not say. "|" separates answers that are equally right.

struct Sample { let title: String; let text: String; var image = "" }

let sampleNotes = [
    Sample(title: "Cabin trip", text: "Bring firewood, Sam has the keys.\nWifi is PineLodge, password maple-tractor-19\nCheckout 11am\nAddress: 88 Quarry Road, Millbrook"),
    Sample(title: "Home", text: "wifi: Nimbus5G / pw tidal-Fox-402\nGarage code 7730\nAlarm code: 1958\nWater shutoff is behind the dryer"),
    Sample(title: "Iceland", text: "Flights booked, pack warm\nHotel Arnarhvoll, check in March 4, booking 771-204-A", image: "Boarding pass\nKeflavik to Boston\nGate 47 Seat 12A\nConfirmation QX7RTL\nBoarding 16:35"),
    Sample(title: "Apartment", text: "Landlord Dana Whitfield, dana@whitfieldhomes.example, 555-014-2290\nRent $1,850 due on the 3rd\nLease ends August 31\nBuilding door code 4402#\nUnit 6C"),
    Sample(title: "Car", text: "2019 Mazda 3\nplate KLM 4821\nVIN JM1BPADL5K1300042\nInsurance Harborline, policy HL-5529-018\nOil 0W-20\nTire pressure 36 psi"),
    Sample(title: "", text: "dentist dr okafor tuesday 9:40, 212 Harbor Street\nbring the insurance card"),
    Sample(title: "Work", text: "Company: Larkspur Tools LLC\nEIN 00-1234567\nPrinter IP 10.0.4.17\nStandup 9:15\nGuest wifi larkspur-guest / hello-visitor-22\nOmar's extension 318"),
    Sample(title: "Desk setup", text: "Monitor Dell U2723QE, serial 7HX2K93\nChair warranty until 2031\nStanding height 112 cm", image: "Tallow Desk\nOrder 88-20417\nTotal $642.18\nArrives Friday December 4"),
    Sample(title: "Gym", text: "Member number 5520193\nLocker 88, combo 12-34-6\nSpin class Thursday 18:30"),
    Sample(title: "Passport renewal", text: "Sent the form on May 12\nUSPS tracking 9405 5118 9956 0031\nTakes 6 to 8 weeks"),
    Sample(title: "Bike", text: "Lock code 4471\nFrame number WTU208K1173\nTires 700x32"),
    Sample(title: "Mum's birthday", text: "June 19. She likes peonies\nRestaurant Osteria Lume, table at 7:30pm, 555-017-8841\nGift budget $120"),
    Sample(title: "Cat", text: "Vet: Pine Street Animal Clinic, 555-012-6604\nMicrochip 985112004471236\nFood 60 g twice a day\nNext vaccine October 2"),
    Sample(title: "Doctor", text: "Dr. Lindqvist, 40 Elm Avenue\nBlood type O negative\nPrescription refill number RX 6618204\nAllergic to penicillin"),
    Sample(title: "School", text: "Calc exam December 11, room HALB 204\nStudent ID 731004582\nProf Reyes office hours Monday 2pm, reyes@northfield.example\nLibrary card 2200 4417 903"),
    Sample(title: "Side project", text: "Staging https://staging.larkspur.example\nPort 8123\nRepo is larkspur/mosaic\nDomain renews February 20\nUse the green button, not the blue one"),
    Sample(title: "Pancakes", text: "2 cups flour\n1.5 cups milk\n2 eggs\nCook at 190 C"),
    Sample(title: "Paint", text: "Kitchen: Soft Linen 2041\nBedroom: Harbor Mist 1177\nBought at Brandt Hardware"),
    Sample(title: "Ideas", text: "An app that reads the room\nAsk Omar about the lease\nCall grandma on Sunday"),
    Sample(title: "Concert", text: "With Priya and Sam", image: "Admit one\nThe Paper Lanterns\nSaturday April 18 8:00 PM\nSection 114 Row F Seat 9\nTicket TL-99310-X"),
    Sample(title: "Shoes", text: "Nordlys trail size 43, the 42 was too small\nJacket size M"),
    Sample(title: "Taxes", text: "Accountant Ingrid Vale, ingrid@valebooks.example\nDue April 15\nLast year refund $913"),
    Sample(title: "Books", text: "Finish The Salt Path\nBorrowed Dune from Theo\nISBN 978-0-00-000000-2"),
    Sample(title: "Parking", text: "", image: "Level P3 Space 218\nEntered 14:02\nRate $4 per hour"),
]

/// Looked at while writing the code.
let tuning: [(String, String)] = [
    ("cabin wifi", "maple-tractor-19|PineLodge"), ("home wifi password", "tidal-Fox-402"), ("garage code", "7730"), ("alarm", "1958"),
    ("gate", "47"), ("flight confirmation", "QX7RTL"), ("hotel booking", "771-204-A"), ("landlord email", "dana@whitfieldhomes.example"),
    ("landlord phone", "555-014-2290"), ("rent", "$1,850"), ("license plate", "KLM 4821"), ("vin", "JM1BPADL5K1300042"),
    ("car insurance policy", "HL-5529-018"), ("when dentist", "tuesday 9:40"), ("dentist address", "212 Harbor Street"), ("ein", "00-1234567"),
    ("printer ip", "10.0.4.17"), ("monitor serial", "7HX2K93"), ("desk order number", "88-20417"), ("gym member number", "5520193"),
    ("locker combo", "12-34-6"), ("passport tracking", "9405 5118 9956 0031"), ("bike lock", "4471"), ("mums birthday", "June 19"),
    ("vet phone", "555-012-6604"), ("cat microchip", "985112004471236"), ("calc exam", "December 11"), ("student id", "731004582"),
    ("staging url", "https://staging.larkspur.example"), ("port", "8123"), ("kitchen paint", "Soft Linen 2041"), ("concert seat", "9|Section 114 Row F Seat 9"),
    ("ticket number", "TL-99310-X"), ("shoe size", "43"), ("accountant email", "ingrid@valebooks.example"), ("parking space", "218|Level P3 Space 218"),
    ("blood type", "O negative"), ("tire pressure", "36 psi"), ("lease end", "August 31"), ("garag code", "7730"),
    ("passport number", ""), ("bank password", ""), ("phone number of the plumber", ""), ("nordlys order number", ""), ("credit card", ""),
    ("home insurance policy", ""), ("grandma address", ""), ("sam's email", ""), ("hotel phone", ""), ("boat plate", ""),
]

/// Only run for the score. Never change the code because of one of these.
let heldOut: [(String, String)] = [
    ("guest wifi password", "hello-visitor-22"), ("wifi password cabin", "maple-tractor-19"), ("building code", "4402#"), ("seat on the flight", "12A"),
    ("boarding time", "16:35"), ("when is hotel check in", "March 4"), ("email dana", "dana@whitfieldhomes.example"), ("apartment unit", "6C"),
    ("cabin address", "88 Quarry Road, Millbrook|88 Quarry Road"), ("checkout", "11am"), ("mazda plate", "KLM 4821"), ("what oil", "0W-20"), ("insurance policy number", "HL-5529-018"),
    ("okafor", "tuesday 9:40|212 Harbor Street"), ("company tax id", "00-1234567"), ("omar extension", "318"), ("standup time", "9:15"),
    ("dell serial number", "7HX2K93"), ("when does the desk arrive", "Friday December 4|December 4"), ("desk total", "$642.18"), ("gym id", "5520193"), ("locker", "88"),
    ("spin class", "Thursday 18:30"), ("usps", "9405 5118 9956 0031"), ("frame number", "WTU208K1173"), ("restaurant phone", "555-017-8841"),
    ("gift budget", "$120"), ("next vaccine", "October 2"), ("vet", "555-012-6604|Pine Street Animal Clinic"), ("refill number", "RX 6618204"),
    ("exam room", "HALB 204"), ("prof reyes email", "reyes@northfield.example"), ("library card", "2200 4417 903"), ("domain renewal", "February 20"),
    ("bedroom color", "Harbor Mist 1177"), ("jacket size", "M"), ("tax deadline", "April 15"), ("parking level", "P3|Level P3 Space 218"),
    ("doctor address", "40 Elm Avenue"), ("pancake temperature", "190 C"),
    ("social security number", ""), ("netflix password", ""), ("dentist phone", ""), ("omar email", ""), ("train ticket number", ""),
    ("bike serial lock key", ""), ("cabin door code", ""), ("priya birthday", ""), ("laptop serial", ""), ("gym wifi", ""),
]

/// Whether the first line of a short untitled note says what the rest is about. Written before the code that decides it.
/// The first note is the last edited. Never change an expectation because of a result.
struct ShortNote { let query: String; let want: String; let notes: [Sample] }

private func untitled(_ query: String, _ want: String, _ texts: String...) -> ShortNote {
    ShortNote(query: query, want: want, notes: texts.map { Sample(title: "", text: $0) })
}

private let trip = "Flight AA 1932\nConfirmation: KX72QP\nDeparts Jan 4, 7:15am"

let shortNotes = [
    // With an answer.
    untitled("flight confirmation", "KX72QP", trip),
    untitled("dentist phone", "555-018-2207", "Dentist\nPhone: 555-018-2207\nBring insurance card"),
    untitled("hertz reservation", "H8821945", "Hertz rental\nReservation: H8821945\nPickup Friday 10am"),
    untitled("storage gate code", "4471", "Storage unit\nGate code: 4471\nUnit 212"),
    untitled("civic plate", "RTX 5512", "Honda Civic\nPlate: RTX 5512\nOil 0W-20"),
    untitled("chem exam", "March 14", "Chem 101\nExam: March 14\nRoom B12"),
    untitled("water heater serial", "88X-20417", "Water heater\nSerial: 88X-20417\nInstalled 2019"),
    untitled("gym locker combo", "12-34-6", "Gym\nLocker: 218\nCombo: 12-34-6"),
    untitled("patel appointment", "Feb 9, 2:30pm|Feb 9", "Dr. Patel\nAppointment: Feb 9, 2:30pm\nBring x-rays"),
    untitled("car insurance policy", "HL-5529", "Car insurance\nPolicy: HL-5529\nRenews June 1"),
    untitled("savings balance", "$4,210.55", "Savings account\nBalance: $4,210.55\nInterest 4.1%"),
    untitled("passport number", "551203377", "Passport\nNumber: 551203377\nExpires 04/2031"),
    untitled("printer ip", "10.0.4.17", "Office printer\nIP: 10.0.4.17\nToner TN-760"),
    untitled("cat microchip", "985112004471236", "Cat\nMicrochip: 985112004471236\nVet on Pine Street"),
    untitled("electric bill due", "Jan 5", "Electric bill\nDue: Jan 5\nAmount $88.10"),
    untitled("mom birthday", "June 4", "Mom\nBirthday: June 4"),
    untitled("rome hotel confirmation", "HX2210", "Rome trip\nHotel confirmation: HX2210\nFlight lands 9am"),
    // A title says more than a first line.
    ShortNote(query: "oslo flight confirmation", want: "MM4WXY", notes: [Sample(title: "", text: trip), Sample(title: "Oslo flight", text: "Confirmation: MM4WXY")]),
    ShortNote(query: "flight confirmation", want: "MM4WXY", notes: [Sample(title: "", text: trip), Sample(title: "Oslo flight", text: "Confirmation: MM4WXY")]),

    // Without one. Unrelated things under each other.
    untitled("flight confirmation", "", "Flight tomorrow\nCall dentist\nConfirmation: 88213 for the couch"),
    untitled("flight confirmation", "", "Flight was awful\nCouch arrives Friday\nConfirmation: 88213"),
    untitled("dentist balance", "", "Dentist was great\nMom wants soup\nBalance: $312.40"),
    untitled("car wash total", "", "Car wash Saturday\nBuy milk\nTotal: $40.59"),
    untitled("math locker", "", "Math homework\nText Priya\nLocker: 218"),
    untitled("dentist phone", "", "Dentist\nMom\nPhone: 555-018-2207"),
    untitled("dentist total", "", "Dentist\nTotal: $40.59\nMilk\nEggs"),
    untitled("dentist balance", "", "Dentist\n\nBalance: $4,210.55\nInterest 4.1%"),
    untitled("savings deposit", "", "Savings goal\nRent: $1,850\nDeposit: $500"),
    // The label or the value belongs to something else.
    untitled("flight confirmation", "", "Flight AA 1932\nHotel confirmation: HX2210"),
    untitled("larkspur order", "", "Larkspur launch\nPizza order: 88-20417"),
    untitled("passport number", "", "Passport\nPhoto shop number: 4471"),
    untitled("passport number", "", "Passport\nNumber: 555-018-2207 for the photo shop"),
    untitled("flight confirmation", "", "Flight AA 1932\nConfirmation: 88213 (couch)"),
    untitled("flight confirmation", "", "Flight AA 1932\nConfirmation: call 555-018-2207"),
    untitled("flight confirmation", "", "Flight AA 1932\nOld confirmation: KX72QP"),
    untitled("hotel confirmation", "", "Hotel\nFlight: AA 1932\nConfirmation: KX72QP"),
    ShortNote(query: "flight confirmation", want: "", notes: [Sample(title: "", text: "Flight AA 1932", image: "Sofa World\nConfirmation: 88213")]),
    // Two values under one label.
    untitled("flight confirmation", "", "Flight AA 1932\nConfirmation: KX72QP\nHotel Lume\nConfirmation: HX2210"),
    untitled("flight confirmation", "", "Flight AA 1932\nConfirmation: KX72QP\nHotel Lume 2 nights\nBooking: HX2210"),
    untitled("chem exam", "", "Chem 101\nExam: March 14\nMath 201\nExam: March 16"),
    untitled("gym combo", "", "Gym\nLocker: 218\nBike lock\nCombo: 12-34-6"),
    // The first line shares only a common word, a part of a word, or not all that was asked.
    untitled("gym member number", "", "Number 4\nMember: 5520193"),
    untitled("garage code", "", "Code review Friday\nGarage: $88.00"),
    untitled("car total", "", "Carpet\nTotal: $212.00"),
    untitled("delta flight confirmation", "", trip),
    untitled("hotel confirmation", "", trip),
    untitled("flight seat", "", trip),
    // Lists.
    untitled("flight confirmation", "", "\u{2610} Flight\n\u{2610} Confirmation: 88213\n\u{2610} Call mom"),
    untitled("dentist code", "", "- Dentist\n- Code: 4471\n- Milk"),
    untitled("dentist balance", "", "Dentist, gym, bank\nBalance: $4,210.55"),
    untitled("passport number", "", "Passport and visa\nNumber: 551203377"),
    // The first line is a value or a label itself, or about someone else.
    untitled("dentist balance", "", "Dentist: 555-018-2207\nBalance: $412.00"),
    untitled("hotel confirmation", "", "Hotel:\nConfirmation: KX72QP"),
    untitled("vet phone", "", "Call mom about the vet\nPhone: 555-018-2207"),
    // Several notes could be meant.
    untitled("flight confirmation", "", trip, "Flight BA 12\nConfirmation: ZZ9PQR"),
    untitled("flight confirmation", "", trip, "Flight BA 12 to Rome\nConfirmation: ZZ9PQR"),
    // A long note goes on about anything.
    untitled("flight confirmation", "", "Flight AA 1932\nDeparts Jan 4, 7:15am\nSeat 12A\nPack 2 coats\nRent $1,850 on the 3rd\nCouch from Tallow, $642.18\nConfirmation: 88213\nDelivery Jan 9\nOil change at 40,000"),
    untitled("flight confirmation", "", "Flight AA 1932\nConfirmation: 88213\nCouch from Tallow, $642.18\nDelivery Jan 9\nSeat 12A\nPack 2 coats\nRent $1,850 on the 3rd\nOil change at 40,000\nSpin class 18:30"),
]
