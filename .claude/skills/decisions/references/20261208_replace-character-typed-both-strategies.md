# `r`은 문자를 타이핑하고 두 전략 모두 지원

- **결정일**: 2026-12-08

## 결정

`r`은 유니코드 문자열을 실은 합성 키(`KeyStroke(typing:)`)로 실행한다. keyboard 경로는 `[⌦, 문자]`×count + `←`, AX 경로는 대상 범위 선택(되읽어 검증) + `문자`×count + `←`다. 읽기가 "줄에 count글자가 없다"를 증명하면 두 경로 모두 스킵한다.

## 배경·근거 (왜)

Vim의 `r`은 레지스터를 바꾸지 않는데, 여기서는 시스템 클립보드가 레지스터라 붙여넣기로 구현할 수 없다.

`t`([20261207_till-motion-ax-only.md](20261207_till-motion-ax-only.md))와 달리 스트로크 수가 읽기가 아니라 count에서 나와, [20260803_refinement-branches-not-stroke-counts.md](20260803_refinement-branches-not-stroke-counts.md)를 지키면서 keyboard 전략에서도 된다.

수용 엣지(keyboard 경로, 읽기 실패 시): 줄 끝의 `r`은 개행을 지워 다음 줄과 붙인다. 입력이 타이핑이라 앱의 자동 괄호 닫기·자동 교정이 개입할 수 있다.

## 검토한 대안

- **클립보드에 넣고 `Cmd-V` 후 복원**: 자동 괄호는 피하지만 클립보드를 건드리고 복원 시점이 비동기 붙여넣기와 경합한다.
- **AX 전용**: 브라우저·Notion에서 무동작이 된다.

## 영향 범위

- 갱신한 architecture reference: [keyboard-adapter.md](../../architecture/references/keyboard-adapter.md), [ax-adapter.md](../../architecture/references/ax-adapter.md)
