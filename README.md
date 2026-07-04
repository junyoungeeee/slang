# 푸딩슬랑이 🍮

푸딩 슬라임(푸딩슬랑이)을 잡고 늘리는 iOS 장난감 앱.

## 폰에서 실행하기

1. `CheeseSlang.xcodeproj`를 Xcode로 연다
2. 아이폰을 케이블로 연결하고 상단 기기 선택에서 내 아이폰 선택
3. ⌘R — 서명은 자동(팀 ID 설정돼 있음)이라 그냥 빌드됨

## 노는 법

- **잡고 늘리기**: 푸딩 아무 데나 잡고 드래그. 이미 늘어난 부분을 다시 잡고 더 늘릴 수도 있음
- **두 손가락**: 양쪽을 잡고 찢듯이 벌리기 (멀티터치)
- 놓으면 **아주 살짝만 되튀고**, 늘어난 모양이 유지되다가 천천히 원래대로 돌아감 (진짜 푸딩슬랑이 물성)
- **원래대로** 버튼: 흔들리면서 즉시 복원

## 구조

| 파일 | 역할 |
|---|---|
| `CheeseSimulation.swift` | 물리 (스프링 메시 + 소성 변형 + 크리프 복원). 손맛 튜닝 상수 전부 여기 상단에 있음 |
| `CheeseMetalView.swift` | Metal 렌더러 + 터치 처리. 셰이더는 런타임 컴파일 (Xcode 26 Metal 툴체인 불필요) |
| `SoundManager.swift` | 늘릴 때 `squish1.mp3` / `squish2.mp3` 번갈아 재생 |
| `Haptics.swift` | 잡기/늘리기/놓기 햅틱 |

## 사운드 바꾸기

`CheeseSlang/Resources/`의 `squish1.mp3`, `squish2.mp3`를 교체하면 끝.
파일을 더 추가하려면 `SoundManager.swift`의 `soundNames` 배열에 이름만 추가 — 로테이션에 자동 포함됨.

## 참고

- SpriteKit `SKWarpGeometryGrid`는 iOS 26에서 렌더링이 동작하지 않아 Metal 직접 렌더링으로 구현함
- 시뮬레이터 검증용: `-autoStretch` 런치 인자를 주면 자동으로 잡고 늘렸다 놓는 데모가 실행됨 (DEBUG 빌드 전용)
