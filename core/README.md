# Inkblot Core

두 앱은 UniFFI가 생성한 Swift와 Kotlin 함수를 통해 같은 Rust 라이브러리를 호출합니다. macOS는 정적 링크하고 Android는 APK에 4개 ABI의 공유 라이브러리를 넣습니다. 앱 실행 중 별도 서비스나 CLI가 필요하지 않습니다.

## 책임 범위

- model은 메모와 폴더 생성, 고정, 이동, 휴지통, 복원, 게시 상태 변경을 처리합니다.
- tags는 새 메모를 만들 때 상위 폴더에서 현재 폴더까지의 기본 태그를 순서대로 합치고 중복을 제거합니다. 개별 메모 태그는 문서 본문과 별도로 저장합니다.
- document는 문단, 제목, 목록, 체크리스트, 인용, 코드, 기본 표와 인라인 서식을 ProseMirror 호환 JSON으로 변환합니다. 지원하지 않는 Markdown 구문과 앱 전용 카드의 원문은 텍스트로 보존합니다. 임의의 Tiptap 확장 스키마를 모두 지원하지 않습니다.
- store는 기기별 SQLite, 변경 기록, 태그, FTS5 검색 인덱스 및 큰 첨부파일을 관리합니다. 첫 저장은 전체 문서를 다시 읽어 원본과 비교하고 검증 실패 시 롤백합니다. 연속 저장은 메모별 해시로 변경을 확인합니다.
- sync는 공통 기준과 각 기기의 사본을 비교해 병합하고 변경된 메모와 정렬된 ID 목록을 만듭니다. 충돌하면 편집본을 따로 보관합니다. 동기화 v2는 document만 본문으로 허용합니다.
- transport는 동기화용 HTTPS, 인증, ETag 조건부 요청, 증분 전송, 미디어 스트리밍를 담당합니다. 로컬 테스트는 루프백 HTTP를 허용합니다. 리다이렉트는 따르지 않습니다.
- 네이티브 앱은 UI, 입력 중의 편집 상태, OS 파일 선택기, 스마트 폴더 표시와 검색 보완, 저장 및 동기화 실행 시점, 자동 업데이트를 담당합니다. 편집기는 UTF-16 위치와 문자열 변경 또는 명령을 TreeEditor에 전달합니다.
- 코드 블록은 rustaco-core로 입력과 줄바꿈을 처리합니다. syntax는 Arborium 문법 20개의 구문 강조 범위를 UTF-16으로 반환합니다. 서버는 기본 기능을 끄고 빌드해 문법을 포함하지 않습니다.
- tree는 유효성 검사, 블록과 서식 변경, 실행 취소 및 다시 실행을 담당합니다. TreeFrame은 변경 범위와 전체 문서, 표시 텍스트, 서식 범위를 함께 반환합니다.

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

## 초기화와 백업

**macOS 0.1.0과 Android 0.3.0부터 새 보관함을 사용합니다.** 이전 메모와 첨부는 이전되지 않습니다. 첫 실행에서 삭제를 확인하면 기기의 구버전 데이터가 영구 삭제됩니다. 필요한 자료는 업데이트 전에 별도로 백업하세요. 서버 주소와 인증 설정은 유지됩니다.

앱 종료 후 inkblot-v2.db 및 InkblotBlobs가 있는 데이터 디렉터리 전체를 백업하세요. DB와 첨부 파일은 암호화되지 않습니다.
