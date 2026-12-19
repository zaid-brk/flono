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
