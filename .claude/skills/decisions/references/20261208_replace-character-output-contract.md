# `r{문자}` 어휘 추가와 출력 계약

- **결정일**: 2026-12-08

## 결정

Normal의 `r{문자}`를 `replaceCharacter(Character, count:)`로 낸다. 카운트는 값이고 모드는 Normal에 남는다. 문자는 일반 문자와 Space만 받는다. Visual `r`과 `R`(Replace 모드)은 넣지 않았다.

## 배경·근거 (왜)

한 글자 치환 요청. `.edit`(change + 삽입)로 표현하지 않는 것은 모드 전이가 없고 클립보드(레지스터)를 건드리지 않으며, 줄에 글자가 모자라면 클램프 없이 전체가 무효이기 때문이다.

Enter·Tab 제외: 타이핑으로 실행하므로 단일행 필드에서 submit·포커스 이동이 된다. Vim의 `r<CR>`(줄 나누기)는 지원하지 않는다.

## 영향 범위

- 갱신한 architecture reference: [mode-engine.md](../../architecture/references/mode-engine.md)
- 문서: `docs/KEYBINDINGS.md`, `README.md`
