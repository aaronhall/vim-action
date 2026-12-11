# `t{문자}` 어휘 추가와 출력 계약

- **결정일**: 2026-12-07

## 결정

`t{문자}`를 Normal 이동과 `d`/`c`/`y` 범위로 지원한다. 출력은 `Motion`이 아닌 별도 케이스 `moveTill(Character, count:)`·`TextRange.till(Character, count:)`다. `f`/`F`/`T`/`;`/`,`와 Visual의 `t`는 넣지 않았다.

## 배경·근거 (왜)

`dt.`(다음 마침표 직전까지 삭제) 요청. `docs/KEYBINDINGS.md`가 `f F t T`를 범위 밖으로 두었던 것 중 `t`만 뒤집는다.

카운트가 값인 것은 대상이 count개 못 미치면 `3t.` 전체가 무효여야 하기 때문이다 — `.move`식 반복 출력은 중간까지 움직인다.

## 검토한 대안

- **`Motion.till(Character)`**: 연관값이 생기면 `CaseIterable`을 손으로 써야 하고, 프로파일 `motions:` 어휘(키 시퀀스 재정의)에 대응할 것이 없다.

## 영향 범위

- 갱신한 architecture reference: [mode-engine.md](../../architecture/references/mode-engine.md)
- 문서: `docs/KEYBINDINGS.md`, `README.md`
