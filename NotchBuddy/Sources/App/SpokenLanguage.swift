//
//  SpokenLanguage.swift
//  Notchy
//
//  Which language a voice message is in.
//
//  Apple's recognizer writes in the one language it is given, and says nothing
//  when the audio is in another: Portuguese heard by the English one comes out
//  as "Think for Gisir". Asking for the app's own language did exactly that to
//  everybody whose Mac is in English and whose customers are not.
//
//  So each language Notchy speaks has a go, and the one that is surest of what
//  it wrote is right. Measured on 28 recordings, from "Oi" to a noisy
//  sentence, that never picked wrong words (tests/SpokenLanguageTests.swift
//  has the numbers), and a go takes a fraction of a second.
//
//  The Windows and Linux engine tells the language by itself: windows/voice.
//

import Foundation

enum SpokenLanguage {
    /// What one language made of the audio.
    struct Take: Equatable, Sendable {
        let language: String
        let words: String
        /// 0 to 1, or nil when the recognizer does not say.
        let confidence: Double?

        /// An audio with only background noise in it comes back as ".".
        var saysSomething: Bool { words.contains { $0.isLetter || $0.isNumber } }
    }

    /// Nobody else needs a go: no wrong language ever got this sure.
    static let certain = 0.97
    /// Under this, it is worth fetching a language this Mac does not have yet.
    static let enough = 0.85
    /// Under this, words are only believed once every language had its go.
    static let settles = 0.6
    /// Under this, words nobody else heard are a noise and not a word.
    static let doubtful = 0.4

    /// The languages to try: the app's first, then the others it speaks.
    static func order(app: String) -> [String] {
        [app] + ["pt-BR", "es-ES", "en-US"].filter { $0 != app }
    }

    /// The take that is right, or nil when nobody speaks in the audio. Between
    /// two that are equally sure, the earlier one.
    static func best(of takes: [Take]) -> Take? {
        var best: Take?
        for take in takes where take.saysSomething {
            if best.map({ (take.confidence ?? 0) > ($0.confidence ?? 0) }) ?? true { best = take }
        }
        if let sure = best?.confidence, sure < doubtful, takes.contains(where: { !$0.saysSomething }) { return nil }
        return best
    }

    /// Whether what was heard so far makes trying another language pointless.
    /// `here` is a language this Mac already has; one to be fetched has to be
    /// worth the wait.
    static func isSettled(_ takes: [Take], nextIsHere here: Bool) -> Bool {
        (best(of: takes)?.confidence ?? 0) >= (here ? certain : enough)
    }

    /// Whether words can be shown although a language could not be tried. If
    /// not, it is better to say it did not work than to show nonsense, or to
    /// say that nobody speaks.
    static func holdsAlone(_ takes: [Take]) -> Bool {
        guard let best = best(of: takes) else { return false }
        return (best.confidence ?? 1) >= settles
    }
}
