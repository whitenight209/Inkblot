# Inkblot Core

두 앱은 UniFFI가 생성한 Swift와 Kotlin 함수를 통해 같은 Rust 라이브러리를 호출합니다. macOS는 정적 링크하고 Android는 APK에 4개 ABI의 공유 라이브러리를 넣습니다. 앱 실행 중 별도 서비스나 CLI가 필요하지 않습니다.

## 책임 범위

- model은 메모와 폴더 생성, 고정, 이동, 휴지통, 복원, 게시 상태 변경을 처리합니다.
- document는 문단, 제목, 목록, 체크리스트, 인용, 코드, 기본 표와 인라인 서식을 ProseMirror 호환 JSON으로 변환합니다. 지원하지 않는 Markdown 구문과 앱 전용 카드의 원문은 텍스트로 보존합니다. 임의의 Tiptap 확장 스키마를 모두 지원하지 않습니다.
- store는 기기별 SQLite, 변경 기록, 태그, FTS5 검색 인덱스 및 큰 첨부파일을 관리합니다. 첫 저장은 전체 문서를 다시 읽어 원본과 비교하고 검증 실패 시 롤백합니다. 연속 저장은 메모별 해시로 변경을 확인합니다.
- sync는 공통 기준과 각 기기의 사본을 비교해 병합하고 변경된 메모와 정렬된 ID 목록을 만듭니다. 충돌하면 편집본을 따로 보관합니다. 구버전 기기가 변경한 본문을 살리기 위해 전송 형식에서는 body를 우선합니다.
- transport는 동기화용 HTTPS, 인증, ETag 조건부 요청, 증분 전송, 미디어 스트리밍 및 구버전 서버 호환 처리를 담당합니다. 로컬 테스트는 루프백 HTTP를 허용합니다. 리다이렉트는 따르지 않습니다.
- 네이티브 앱은 UI, 입력 중의 편집 상태, OS 파일 선택기, 스마트 폴더 표시와 검색 보완, 저장 및 동기화 실행 시점, 자동 업데이트를 담당합니다. 편집기에서는 기존 Markdown 원문과 서식 보기를 유지합니다.

## 빌드

Apple Silicon Mac에서 Xcode와 Rust stable을 준비합니다. Android에는 JDK 21, Android SDK 36, NDK r28c가 필요합니다. 기본 NDK 경로는 ~/Library/Android/sdk/ndk/28.2.13676358 입니다. 다른 경로는 ANDROID_NDK_HOME에 지정합니다.

```sh
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android i686-linux-android
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
./core/build.sh
./core/build.sh android
cargo test --manifest-path core/Cargo.toml --lib
./server/integration.sh
```

각 앱의 빌드 스크립트에서도 위 라이브러리를 자동 생성합니다. SwiftPM 테스트를 직접 실행하기 전에는 저장소 루트에서 ./core/build.sh를 실행합니다.

## 이전과 백업

앱을 종료하고 데이터 디렉터리 전체를 보관합니다. 원본 Library.json 또는 notebook.json은 첫 이전 후에도 남으며 자동으로 갱신되지 않습니다. 현재 데이터는 inkblot.db, InkblotBlobs, Assets, Videos에 있습니다. DB와 첨부파일은 암호화되지 않습니다. 동기화는 앱 실행 중 동작하며 Android는 편집을 마치고 목록으로 돌아오면 변경을 전송합니다.
