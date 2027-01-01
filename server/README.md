# Inkblot 개인 동기화 서버

v2는 document 트리만 동기화합니다. 인증된 구버전 /v1/ 요청에는 410을 반환하며 이전 보관함을 가져오지 않습니다.

서버 프로세스 하나와 데이터 디렉터리 하나가 한 사람의 보관함입니다. 같은 토큰을 가진 모든 기기가 초안, 게시 상태, 휴지통, 첨부를 포함한 전체 보관함을 읽고 수정할 수 있습니다. 각 Mac에서 처음 연결하기 전에 앱을 종료하고 `~/Library/Application Support/InkblotNative` 전체를 별도로 백업하세요.

## 실행

Rust stable과 C 컴파일러가 있는 환경에서 저장소의 `server` 디렉터리로 이동합니다. 처음 한 번만 토큰을 생성합니다.

```sh
umask 077
mkdir -p "$HOME/.inkblot"
openssl rand -hex 32 > "$HOME/.inkblot/sync.key"
```

다음 명령으로 시작하거나 재시작합니다.

```sh
export INKBLOT_TOKEN="$(cat "$HOME/.inkblot/sync.key")"
export INKBLOT_DATA="$HOME/.inkblot/data"
cargo run --locked --release
```

기본 주소는 `127.0.0.1:8787`이며 `INKBLOT_LISTEN`으로 지정할 수 있습니다. 다른 Mac을 연결하려면 같은 서버의 HTTPS 리버스 프록시에서 이 주소로 연결하세요. 프록시에서 Authorization, ETag, If-Match, If-None-Match 헤더와 GET, HEAD, PUT을 그대로 전달하고 업로드 한도와 시간 제한을 맞추세요. 서버 자체는 HTTP로 동작하므로 인터넷에 직접 노출하지 마세요.

## Mac 연결

**Inkblot → 설정…**(⌘,)에서 HTTPS 기본 주소와 서버 토큰을 입력합니다. 주소 끝에 `/v2/library`를 붙이지 마세요. 같은 Mac에서만 테스트할 때는 `http://127.0.0.1:8787`도 허용합니다. **연결 테스트**로 인증을 확인한 뒤 **동기화**를 켜고 **저장**합니다. 기존 `~/Library/Application Support/InkblotNative/Sync.json`도 자동으로 읽습니다.

앱을 열면 바로 연결하고 이후 15초마다 확인합니다. 첫 Mac의 창에 ‘동기화됨’이 표시된 다음 다른 Mac을 연결하세요. 데모 모드에서는 동작하지 않습니다. 오프라인 변경은 로컬 저장 후 다음 연결 때 반영됩니다. 종료 시에는 로컬 저장만 보장합니다. 중단하려면 설정에서 동기화를 끄고 저장하세요. 주소, 토큰과 보관함은 기기에 남습니다.

- 최초 연결 시 기본 폴더 ID를 서버에 맞추고 나머지는 UUID로 합칩니다. 서로 다른 메모의 수정은 병합합니다. 같은 메모를 동시에 바꾸면 서버 버전을 유지하고 로컬 편집본을 새 UUID의 ‘충돌 사본’으로 추가합니다. 스마트 폴더도 사본을 만듭니다. 일반 폴더의 동시 변경은 서버가 우선합니다.
- 영구 삭제는 다른 기기에도 반영됩니다. 삭제와 수정이 겹치면 수정본을 살립니다. 사라진 폴더의 메모는 기본 폴더로 이동합니다.
- 새 앱은 변경된 메모와 전체 ID 순서를 PUT /v2/delta로 전송합니다. GET /v2/library에서 X-Inkblot-Delta 헤더를 1로 지정하면 이전 ETag의 요약이 남아 있을 때 변경된 메모만 받습니다. 최초 연결에는 전체 보관함을 사용합니다. 서버의 최종 보관함은 최대 128 MiB입니다. 연결된 Assets와 Videos는 파일당 최대 2 GiB이며 UUID별로 한 번 저장합니다. 누락된 파일이 양쪽에 모두 없으면 해당 참조를 복구하거나 제거할 때까지 동기화가 중단됩니다. 참조가 사라진 파일은 자동 삭제하지 않습니다.
- 서버와 앱은 같은 Rust Core로 문서와 폴더를 검증하고 증분 변경을 적용합니다. 서버는 Axum으로 HTTPS 프록시 뒤에서 실행합니다. 외부 경로가 /inkblot이라면 /inkblot/v2/*를 전달하고 /inkblot 접두어만 제거하세요. 토큰 없이 /v2/library가 401을 반환하는지 먼저 확인합니다.

## 스마트 폴더 정책

새 보관함에는 메모 저장에 필요한 기본 폴더 한 개만 허용합니다. 기존 보관함은 기본 폴더 ID와 저장된 폴더를 유지하며, 기존 폴더의 이름 변경·이동·삭제를 지원합니다. 새 폴더는 `smart`에 이름과 검색어 또는 지원하는 조건을 포함해 저장합니다. 전체 업로드와 증분 업로드에서 새 일반 폴더, 새 하위 폴더, 비어 있는 새 규칙을 발견하면 해당 요청 전체를 422로 거부하고 ETag를 유지합니다. 구버전 앱에 서버에 없는 일반 폴더가 있으면 해당 폴더의 메모를 기존 폴더로 옮기고 빈 폴더를 정리해야 동기화할 수 있습니다.

## 저장과 전환

서버는 한 데이터 디렉터리에 한 프로세스만 실행합니다. DB와 첨부는 평문이므로 서비스 계정만 접근하도록 설정하세요. 백업 시 서버를 중단하고 inkblot-v2.db, InkblotBlobs, Assets, Videos를 포함해 데이터 폴더 전체를 복사하세요.

처음 실행하면 기존 Go 서버의 Library-v2.json을 공통 SQLite 스키마로 가져옵니다. 원래 ETag와 보관함을 한 트랜잭션으로 저장하고 검증한 뒤 원본은 Library-v2.before-sqlite.json으로 남깁니다. 이후 변경은 SQLite에만 저장되므로 이 파일을 최신 백업으로 사용하지 마세요. 이전 v1 데이터는 가져오지 않습니다. 서버를 바꿔도 기존 앱의 주소와 토큰은 동일하게 유지할 수 있습니다.

## API와 테스트

모든 요청에 `Authorization: Bearer <token>`이 필요합니다. `GET /v2/library`는 JSON과 ETag를 반환하고 동일한 If-None-Match에는 304를 반환합니다. 최초 PUT은 `If-None-Match: *`, 갱신 PUT은 마지막 ETag를 If-Match로 전달합니다. 412이면 다시 읽고 병합하세요. `/v2/Assets/{UUID}`, `/v2/Videos/{UUID}.{mp4|mov|m4v}`는 GET, HEAD 및 최초 PUT만 허용합니다.

```sh
cargo test --locked --release
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer ./integration.sh
```

통합 검사는 macOS에서 임시 서버(127.0.0.1 포트 18787)와 임시 보관함 두 개를 사용합니다.
