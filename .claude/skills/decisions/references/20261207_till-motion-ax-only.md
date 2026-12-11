# `t{문자}`는 AX 경로 전용

- **결정일**: 2026-12-07

## 결정

`t`는 Accessibility 전략에서만 실행한다. keyboard 전략과 창이 답하지 못하는 경우(`unproven`)는 미지원 스킵이다.

## 배경·근거 (왜)

대상 문자까지의 거리는 읽어야 알 수 있고, keyboard 경로로 실행하려면 그 거리만큼 `Shift-→`를 내야 한다. 이는 [20260803_refinement-branches-not-stroke-counts.md](20260803_refinement-branches-not-stroke-counts.md)의 "읽기는 스트로크 수의 근거가 아니다"에 어긋난다. 기존 결정을 유지했다.

비용: 브라우저·Notion 등 keyboard 전략 앱에서 `dt.`는 무동작이고, `ct.`는 지우지 않은 채 Insert로 전이한다(엔진은 실행 결과를 모른다).

## 검토한 대안

- **읽기가 되는 keyboard 앱에서 `Shift-→`×N**: 지원 앱이 늘지만 낡은 읽기가 엉뚱한 범위를 지울 수 있다. 채택하려면 위 결정을 뒤집어야 한다 — 열린 선택지로 남긴다.

## 영향 범위

- 갱신한 architecture reference: [ax-adapter.md](../../architecture/references/ax-adapter.md)
- `KeyboardAdapter`, `FocusedTextOffsets`
