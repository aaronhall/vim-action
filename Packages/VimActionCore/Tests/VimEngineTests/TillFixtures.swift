import Testing

@testable import VimEngine

/// `t{문자}` — 이동과 오퍼레이터 범위. 접두 뒤의 키는 매핑이 아니라 대상 문자다.

private func till(
    _ name: String, _ keys: String, _ action: VimAction, finalMode: Mode = .normal
) -> KeySequenceFixture {
    let leading = keys.dropLast().map { step(.char($0), .swallow) }
    return KeySequenceFixture(
        name, startMode: .normal,
        steps: leading + [step(.char(keys.last!), .replace([action]))],
        finalMode: finalMode)
}

let tillFixtures: [KeySequenceFixture] = [
    till("t. → 이동", "t.", .moveTill(".", count: 1)),
    till("3t. → 카운트는 값", "3t.", .moveTill(".", count: 3)),
    till("dt. → delete", "dt.", .edit(.delete, .till(".", count: 1))),
    till("ct. → change, Insert 전이", "ct.", .edit(.change, .till(".", count: 1)), finalMode: .insert),
    till("yt. → yank", "yt.", .edit(.yank, .till(".", count: 1))),
    till("2d3t, → 두 카운트의 곱", "2d3t,", .edit(.delete, .till(",", count: 6))),
    till("dti → i는 스코프 접두가 아니라 대상", "dti", .edit(.delete, .till("i", count: 1))),
    till("dtg → g는 접두가 아니라 대상", "dtg", .edit(.delete, .till("g", count: 1))),
    till("dtt → t 자신도 대상", "dtt", .edit(.delete, .till("t", count: 1))),
    till("dt0 → digit은 카운트가 아니라 대상", "dt0", .edit(.delete, .till("0", count: 1))),
    KeySequenceFixture(
        "dt Space → 공백이 대상", startMode: .normal,
        steps: [
            step(.char("d"), .swallow), step(.char("t"), .swallow),
            step(.space, .replace([.edit(.delete, .till(" ", count: 1))])),
        ],
        finalMode: .normal),
    KeySequenceFixture(
        "ct Esc → 취소, Insert 전이 없음", startMode: .normal,
        steps: [
            step(.char("c"), .swallow), step(.char("t"), .swallow), step(.escape, .swallow),
            step(.char("w"), .replace([.move(.wordForward)])),
        ],
        finalMode: .normal),
    KeySequenceFixture(
        "dt Enter → invalid, pending 폐기", startMode: .normal,
        steps: [
            step(.char("d"), .swallow), step(.char("t"), .swallow), step(.enter, .swallow),
            step(.char("w"), .replace([.move(.wordForward)])),
        ],
        finalMode: .normal),
]

@Test(arguments: tillFixtures)
func tillMotion(_ fixture: KeySequenceFixture) {
    expectFixture(fixture)
}
