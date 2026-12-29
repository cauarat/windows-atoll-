import Foundation

/// The sounds the timer can ring with.
///
/// Each is a WAV in `Resources/sounds` named `alarm-<id>.wav`, longer than its
/// `loop`: what is past it is the tail, which rings on under the next turn, so
/// a repeat has no seam. `windows/src/core/alarmSound.ts` is the same table.
///
/// The names are catalogue keys and stay in English here: they are translated
/// where they are drawn.
struct AlarmSound: Equatable, Identifiable, Sendable {
    /// Stored in the preferences, so never renamed.
    let id: String
    let name: String
    let christmas: Bool
    /// How long one turn lasts, in seconds.
    let loop: Double
    /// How many turns are played when somebody is only listening to it.
    let turns: Int

    var file: String { "alarm-\(id)" }

    static let all: [AlarmSound] = [
        AlarmSound(id: "aurora", name: "Aurora", christmas: false, loop: 5.76, turns: 1),
        AlarmSound(id: "crystal", name: "Crystal", christmas: false, loop: 3, turns: 2),
        AlarmSound(id: "marimba", name: "Marimba", christmas: false, loop: 4.8, turns: 2),
        AlarmSound(id: "digital", name: "Digital", christmas: false, loop: 1, turns: 2),
        AlarmSound(id: "clock", name: "Alarm Clock", christmas: false, loop: 2.1, turns: 2),
        AlarmSound(id: "arcade", name: "Arcade", christmas: false, loop: 3.84, turns: 2),
        AlarmSound(id: "samba", name: "Samba", christmas: false, loop: 4.8, turns: 2),
        AlarmSound(id: "rooster", name: "Rooster", christmas: false, loop: 7.2, turns: 1),
        AlarmSound(id: "duck", name: "Duck", christmas: false, loop: 2.5, turns: 2),
        AlarmSound(id: "microwave", name: "Microwave", christmas: false, loop: 3.5, turns: 2),
        AlarmSound(id: "mochi", name: "Mochi", christmas: false, loop: 2.6, turns: 2),
        AlarmSound(id: "jingle", name: "Jingle Bells", christmas: true, loop: 9.6, turns: 1),
        AlarmSound(id: "silent", name: "Silent Night", christmas: true, loop: 10.2, turns: 1),
        AlarmSound(id: "wish", name: "Merry Christmas", christmas: true, loop: 7.8, turns: 1),
        AlarmSound(id: "falala", name: "Fa-la-la", christmas: true, loop: 7.68, turns: 1),
        AlarmSound(id: "carol", name: "Church Bells", christmas: true, loop: 7.68, turns: 1),
        AlarmSound(id: "sleigh", name: "Sleigh", christmas: true, loop: 3.84, turns: 1),
    ]

    static let standard = "arcade"

    /// The sound with this id, or the standard one: a preference written by a
    /// newer version must still ring.
    static func find(_ id: String) -> AlarmSound {
        all.first { $0.id == id } ?? all.first { $0.id == standard }!
    }

    static func group(christmas: Bool) -> [AlarmSound] { all.filter { $0.christmas == christmas } }
}
