import Testing

@testable import VimEngine

/// `r{문자}` — 접두 뒤의 키는 매핑이 아니라 바꿔 넣을 문자다. 모드는 Normal에 남는다.

private func replace(
    _ name: String, _ keys: String, _ character: Character, count: Int = 1
) -> KeySequenceFixture {
    let leading = keys.dropLast().map { step(.char($0), .swallow) }
    return KeySequenceFixture(
        name, startMode: .normal,
        steps: leading
            + [step(.char(keys.last!), .replace([.replaceCharacter(character, count: count)]))],
        finalMode: .normal)
}

/// `r` 뒤의 키가 무효면 pending을 버리고, 다음 키는 평소대로 해석된다.
private func rejected(
    _ name: String, _ key: Key, startingWith keys: String = "r"
) -> KeySequenceFixture {
    KeySequenceFixture(
        name, startMode: .normal,
        steps: keys.map { step(.char($0), .swallow) } + [
            step(key, .swallow),
            step(.char("w"), .replace([.move(.wordForward)])),
        ],
        finalMode: .normal)
}

let replaceFixtures: [KeySequenceFixture] = [
    replace("rz → 한 글자 치환", "rz", "z"),
    replace("3rz → 카운트는 값", "3rz", "z", count: 3),
    replace("rr → r 자신도 문자", "rr", "r"),
    replace("ri → Insert 진입이 아니라 문자", "ri", "i"),
    replace("r3 → digit은 카운트가 아니라 문자", "r3", "3"),
    replace("rZ → 대문자", "rZ", "Z"),
    KeySequenceFixture(
        "r Space → 공백으로 치환", startMode: .normal,
        steps: [
            step(.char("r"), .swallow),
            step(.space, .replace([.replaceCharacter(" ", count: 1)])),
        ],
        finalMode: .normal),
    rejected("r Esc → 취소", .escape),
    rejected("r Enter → invalid", .enter),
    rejected("r Tab → invalid", .tab),
    rejected("dr → 오퍼레이터 뒤 r은 invalid", .char("r"), startingWith: "d"),
    KeySequenceFixture(
        "Visual r → 미지원 swallow", startMode: .visualChar,
        steps: [step(.char("r"), .swallow), step(.char("l"), .replace([.extendSelection(.charRight)]))],
        finalMode: .visualChar),
]

@Test(arguments: replaceFixtures)
func replaceCharacter(_ fixture: KeySequenceFixture) {
    expectFixture(fixture)
}
