# Inkblot 0.0.2 for macOS

macOS 14 이상 · Apple Silicon · 빌드 2

- 폴더별 개수와 스마트 폴더 조건을 재사용하고 긴 메모 목록을 단계적으로 표시합니다.
- 긴 문서의 일반 입력에서 변경된 줄 위주로 서식을 갱신합니다.
- 보관함 읽기와 자동 저장을 백그라운드에서 처리하고, 종료와 게시 시 최신 저장 순서를 보장하도록 개선했습니다.
- 기존 보관함 형식과 앱 식별자는 그대로 유지합니다.

합성 메모 440개를 사용한 격리 창에서 폴더 전환 중앙값이 914ms에서 62ms로 줄었습니다. 실제 속도는 문서와 기기에 따라 달라집니다. [측정 조건과 결과](https://github.com/whitenight209/Inkblot/blob/v0.0.2/clients/macos/PERFORMANCE.md)

## 설치 전 확인

기존 앱의 편집 시트를 닫고 정상 종료한 뒤 ZIP을 풀어 Inkblot.app을 교체하세요. SHA256SUMS와 ZIP을 같은 폴더에 두고 터미널에서 `shasum -a 256 -c SHA256SUMS`로 확인할 수 있습니다.

임시 서명 빌드로 Developer ID 서명과 Apple 공증이 없어 macOS가 실행을 차단할 수 있습니다. [알려진 문제와 제한](https://github.com/whitenight209/Inkblot/blob/v0.0.2/KNOWN_ISSUES.md)
