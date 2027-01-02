import Foundation

/// Which language a voice message is in, told by how sure each recognizer was.
///
/// The recordings are made-up sentences read by macOS voices, and the numbers
/// are what SpeechTranscriber answered for each on macOS 27: how sure it was,
/// and the beginning of what it wrote.
@main
enum SpokenLanguageTests {
    nonisolated(unsafe) static var failures = 0

    static func check(_ ok: Bool, _ label: String) {
        print("  \(ok ? "✓" : "✗") \(label)")
        if !ok { failures += 1 }
    }

    typealias Heard = (Double, String)
    static let measured: [(name: String, en: Heard, pt: Heard, es: Heard)] = [
        ("en-01", (0.74, "Hi."), (0.33, "Pai"), (0.86, "Hi")),
        ("en-02", (0.90, "Yes, sure."), (0.69, "Yes, show"), (0.50, "Yes, su")),
        ("en-03", (0.82, "Good morning."), (0.92, "Good morning"), (0.92, "Good morning")),
        ("en-04", (0.89, "Okay, thanks."), (0.73, "Okay, thanks."), (0.85, "Ok, thanks")),
        ("en-05", (0.96, "I want to cancel my order."), (0.75, "I want to cant cancelar my order."), (0.85, "I want to cancle my order")),
        ("en-06", (0.97, "Good afternoon. I would like to kn"), (0.70, "Good afternoe. I would like to kno"), (0.83, "Good afternoon. I would like to kn")),
        ("en-06-noisy", (0.95, "Good afternoon. I would like to kn"), (0.77, "Good after, I would lke to know wh"), (0.80, "Goodterno. I would like to know wh")),
        ("es-01", (0.39, "Hola."), (0.55, "Olá"), (0.79, "Hola")),
        ("es-02", (0.56, "See Claro."), (0.90, "Sim, claro"), (0.98, "Sí, claro")),
        ("es-03", (0.57, "Buenos Villas."), (0.69, "Buenos días"), (0.98, "Buenos días")),
        ("es-04", (0.93, "Muchas gracias."), (0.94, "Muchas gracias"), (1.00, "Muchas gracias")),
        ("es-05", (0.27, "Hiro cancela el pedido."), (0.87, "Quiero cancelar el pedido."), (1.00, "Quiero cancelar el pedido")),
        ("es-06", (0.58, "Buenas tardes, qui sierra saber si"), (0.76, "Buenas tardes, quisera saber se mi"), (1.00, "Buenas tardes, quisiera saber si m")),
        ("es-06-noisy", (0.36, "Buenas tardes, y sierra saber si m"), (0.80, "Buenas tardes, quisera saber si mi"), (1.00, "Buenas tardes, quisiera saber si m")),
        ("pt-01", (0.00, ""), (0.77, "Oi"), (0.00, "")),
        ("pt-02", (0.31, "Sink pogiser."), (0.85, "Sim, pode ser."), (0.72, "Sim pode ser")),
        ("pt-02-noisy", (0.32, "Think for Gisir."), (0.91, "Sim, pode ser."), (0.67, "Sim que pode ser")),
        ("pt-03", (0.50, "Bungia."), (0.96, "Bom dia"), (0.33, "Bomjia")),
        ("pt-04", (0.34, "Okay, obrigado."), (0.91, "Toque obrigado."), (0.47, "Obligado")),
        ("pt-05", (0.29, "Oi, bungia, tudubini."), (0.90, "Oi, bom dia, tudo bem?"), (0.39, "Hoy buen día tudo")),
        ("pt-05-noisy", (0.00, ""), (0.88, "Oi, bom dia, tudo bem?"), (0.64, "Oi, bon dia, tudo bem?")),
        ("pt-06", (0.35, "Oh, Jim."), (0.62, "Pode imaginar"), (0.00, "")),
        ("pt-07", (0.21, "No, she goa inda."), (1.00, "Não chegou ainda"), (0.59, "Não chego a Inda")),
        ("pt-08", (0.04, ", , , , ,"), (0.99, "Quero cancelar o pedido."), (0.59, "Quiero cancelar o pedido")),
        ("pt-09", (0.47, "."), (0.96, "Boa tarde, eu gostaria de saber se"), (0.77, "tarde me gustaría saber si o mi ap")),
        ("pt-09-noisy", (0.00, ""), (0.97, "Boa tarde eu gostaria de saber se "), (0.71, "gustaría que saber si o me la salu")),
        ("pt-10", (0.04, ", , , , , ,"), (0.87, "Manda o Pix aí que eu já pago. Val"), (0.65, "manda o petezaí que eu já pagogo, ")),
        ("pt-11", (0.00, ""), (0.91, "O link do check-out deu erro no me"), (0.67, "o link do che cau, deuve o meu iPh")),
        ("zz-noise", (0.00, ""), (0.00, ""), (0.00, "")),
        ("zz-silence", (0.00, ""), (0.00, ""), (0.00, "")),
        ("zz-tone", (0.00, ""), (0.00, ""), (0.31, "you")),
    ]

    static func take(_ language: String, _ heard: Heard) -> SpokenLanguage.Take {
        // The recognizer gives no number when it wrote nothing.
        .init(language: language, words: heard.1, confidence: heard.1.isEmpty ? nil : heard.0)
    }

    /// The same rounds the transcriber goes through: the languages this Mac
    /// has, then the others, stopping as soon as one is sure enough.
    static func run(_ row: (name: String, en: Heard, pt: Heard, es: Heard), app: String, here: Set<String>,
                    fetches: Bool = true) -> (best: SpokenLanguage.Take?, fetched: Int, missed: Bool,
                                              takes: [SpokenLanguage.Take]) {
        let all = ["en-US": row.en, "pt-BR": row.pt, "es-ES": row.es]
        let order = SpokenLanguage.order(app: app)
        var takes: [SpokenLanguage.Take] = [], fetched = 0, missed = false
        for language in order.filter(here.contains) + order.filter({ !here.contains($0) }) {
            let isHere = here.contains(language)
            if SpokenLanguage.isSettled(takes, nextIsHere: isHere) { break }
            if !isHere {
                guard fetches else { missed = true; continue }
                fetched += 1
            }
            takes.append(take(language, all[language]!))
        }
        return (SpokenLanguage.best(of: takes), fetched, missed, takes)
    }

    static func plain(_ words: String) -> String { words.lowercased().filter { $0.isLetter || $0 == " " } }

    static func main() {
        print("The order")
        check(SpokenLanguage.order(app: "en-US") == ["en-US", "pt-BR", "es-ES"], "English app: English, Portuguese, Spanish")
        check(SpokenLanguage.order(app: "pt-BR") == ["pt-BR", "es-ES", "en-US"], "Portuguese app: Portuguese first, each once")

        let all: Set = ["en-US", "pt-BR", "es-ES"]
        for app in ["en-US", "pt-BR", "es-ES"] {
            print("Every recording, with the app in \(app)")
            for row in measured {
                let got = run(row, app: app, here: all).best
                if row.name.hasPrefix("zz") {
                    check(got == nil, "\(row.name): nobody speaks")
                } else {
                    let right = row.name.hasPrefix("pt") ? row.pt : row.name.hasPrefix("es") ? row.es : row.en
                    // "Good morning" is the same words whoever wrote them.
                    check(got.map { plain($0.words) == plain(right.1) } ?? false, "\(row.name): \(got?.words ?? "nothing")")
                }
            }
        }

        print("A Mac that only has English")
        for row in measured where row.name.hasPrefix("pt") {
            let got = run(row, app: "en-US", here: ["en-US"])
            check(got.best?.language == "pt-BR", "\(row.name): Portuguese is fetched, and wins")
            let offline = run(row, app: "en-US", here: ["en-US"], fetches: false)
            check(offline.missed && !SpokenLanguage.holdsAlone(offline.takes),
                  "\(row.name): with no network it says so, and shows no nonsense")
        }
        for row in measured where ["en-02", "en-05", "en-06", "en-06-noisy"].contains(row.name) {
            check(run(row, app: "en-US", here: ["en-US"]).fetched == 0, "\(row.name): nothing to fetch")
        }
        let hi = measured.first { $0.name == "en-01" }!
        check(SpokenLanguage.holdsAlone(run(hi, app: "en-US", here: ["en-US"], fetches: false).takes),
              "\"Hi\" is shown even when the others could not come")

        print("When the recognizer does not say how sure it is")
        let silent = [SpokenLanguage.Take(language: "pt-BR", words: "Oi", confidence: nil),
                      SpokenLanguage.Take(language: "en-US", words: "Boy", confidence: nil)]
        check(SpokenLanguage.best(of: silent)?.words == "Oi", "the app's own language is believed")
        check(SpokenLanguage.holdsAlone(silent), "and shown")
        check(SpokenLanguage.best(of: []) == nil, "nothing tried, nothing said")
        check(!SpokenLanguage.holdsAlone([]), "and nothing to show")
        check(SpokenLanguage.best(of: [.init(language: "pt-BR", words: " . ", confidence: 0.9)]) == nil,
              "a lone full stop is not a word")

        print(failures == 0 ? "All passed" : "\(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
