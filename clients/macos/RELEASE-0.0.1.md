# Inkblot 0.0.1

macOS 14 이상 · Apple Silicon · 빌드 1 · local.inkblot.native

**게시**를 누르면 확인 창 없이 현재 메모를 이 Mac에서 읽기 전용으로 엽니다. 마지막 입력과 게시 상태를 함께 저장합니다. 외부로 전송하지 않습니다. **편집으로 전환…** 은 기존 확인 창에서 승인하거나 취소할 수 있습니다.

로컬 실행용 임시 서명 빌드입니다. Developer ID 서명과 공증은 포함하지 않습니다. [Known Issues](../../KNOWN_ISSUES.md)를 참고하세요.

## 로컬 재현

저장소의 `clients/macos` 디렉터리에서 다음 명령을 실행합니다. 실행 중인 기본 앱과 별도 경로를 사용합니다.

```sh
swift test --filter PublicationTests
./regression.sh --publication-only
OUTPUT_DIR=dist/0.0.1 ./build.sh
codesign --verify --strict dist/0.0.1/Inkblot.app
```

게시 관련 단위 테스트 4개와 격리 창의 즉시 게시, 편집 복귀 확인·취소, 읽기 전용 제한, 상태 재로딩을 검사했습니다. 이번 변경에 대해 전체 회귀를 반복하지 않았습니다.
