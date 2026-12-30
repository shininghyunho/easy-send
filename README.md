# easy-send

같은 Wi-Fi(LAN) 안의 기기끼리 **서버 없이** 파일을 직접 주고받는 앱(LocalSend 클론). 프로토콜을 직접 설계·구현하며 학습하는 것이 목적인 개인 프로젝트로, UI는 Flutter, 프로토콜 코어는 Rust로 되어 있다. macOS·Android에서 실기기 검증을 마쳤다.

"서버 없음"은 서버가 없다는 뜻이 아니라 **서버가 각 기기 안에 내장**되어 외부 인프라·인터넷 없이 LAN 직통으로 전송된다는 뜻이다. 모든 기기가 송신·수신 양쪽 다 가능한 대칭 구조다.

## 설치하기

파일을 주고받을 두 기기에 모두 설치한다. Flutter나 Rust는 필요 없다.

### Android

Android 7.0 이상에서 설치할 수 있다.

1. 휴대폰에서 [easy-send-v0.3.0-android.apk](https://github.com/shininghyunho/easy-send/releases/download/v0.3.0/easy-send-v0.3.0-android.apk)를 내려받는다.
2. 내려받은 파일을 연다. 출처를 알 수 없는 앱의 설치를 허용할지 물으면 허용한다.
3. **설치**를 누른다.

v0.1.1 이하가 설치돼 있으면 서명 키가 달라 덮어 설치할 수 없다. 기존 앱을 지우고 설치한다.

### Windows

v0.3.0에는 Windows용 파일이 없다. 다음 릴리스부터 [릴리스 페이지](https://github.com/shininghyunho/easy-send/releases/latest)에 `-windows.zip`으로 끝나는 파일이 첨부된다.

1. 위 파일을 내려받는다.
2. 파일을 마우스 오른쪽 버튼으로 눌러 **압축 풀기**를 고른다. 압축 파일 안에서 바로 실행하지 않는다.
3. 압축을 푼 폴더에서 `easy_send_app.exe`를 실행한다. **Windows의 PC 보호** 창이 뜨면 **추가 정보**를 누른 뒤 **실행**을 누른다.
4. 네트워크 접근을 허용할지 묻는 창이 뜨면 **허용**을 누른다. 거부하면 파일을 받을 수 없다([알아두기](#알아두기)).

새 버전으로 바꾸려면 앱을 종료하고 새 zip을 풀어 같은 방법으로 실행한다.

### macOS

macOS 12 이상이면 Intel Mac과 Apple Silicon Mac 모두 같은 파일로 설치한다.

1. `⌘ + Space`를 누르고 `터미널`을 입력해 터미널 앱을 연다.
2. 아래 명령을 전부 복사해 붙여넣고 Enter를 누른다. 앱을 내려받아 응용 프로그램 폴더에 설치하고 실행한다.

```bash
curl -fL -o /tmp/easy-send.zip https://github.com/shininghyunho/easy-send/releases/download/v0.3.0/easy-send-v0.3.0-macos.zip &&
rm -rf /Applications/easy_send_app.app &&
ditto -x -k /tmp/easy-send.zip /Applications &&
open /Applications/easy_send_app.app
```

이미 설치돼 있으면 기존 앱을 지우고 v0.3.0으로 교체한다. 실행 중이라면 먼저 앱을 종료한다.

### 첫 실행

- 로컬 네트워크 접근이나 들어오는 네트워크 연결을 허용할지 묻는 창이 뜨면 **허용**을 누른다. 거부하면 다른 기기를 찾거나 파일을 받을 수 없다.
- **받기** 탭에 내 기기 이름과 수신 대기 상태가 보이면 설치가 끝난 것이다. 파일을 주고받으려면 상대 기기에도 easy-send를 설치하고 같은 Wi-Fi에서 실행한다.

## 업데이트

앱을 열 때 새 버전이 있으면 창으로 알려 준다. 설정 탭의 **업데이트**를 눌러 직접 확인할 수도 있다. v0.1.1까지는 이 기능이 없어 새 버전을 직접 설치해야 한다.

- **Android** — 앱이 새 버전을 내려받아 설치 화면을 연다. 처음에는 이 앱의 설치를 허용할지 묻는다.
- **macOS** — 앱이 설치 명령을 복사한다. 터미널에 붙여넣고 Enter를 누르면 새 버전으로 바뀐다.
- **Windows** — 앱 안의 업데이트 기능이 없다. [Windows 설치 방법](#windows)대로 새 버전을 직접 내려받는다.

릴리스를 올릴 때 지켜야 할 조건은 [ADR-007](docs/adr/007-앱-내-업데이트-방식.md)에 있다.

## 화면 (3탭)

**받기 (홈)** — 내 기기 이름·지문과 수신 대기 상태를 보여준다. 다른 기기가 전송을 요청하면 승인 다이얼로그(파일 목록·크기·새 기기 뱃지)가 뜬다. 받기 시작하면 다른 탭에 있어도 받기 탭으로 이동한다. 받는 동안에는 티켓의 비행기가 진행률만큼 날아간다. 30초 동안 데이터가 오지 않으면 연결이 끊긴 것으로 보고 대기로 돌아간다.

<p>
  <img src="docs/resource/receive.png" width="420" alt="받기 탭 — 수신 대기 상태">
</p>

**보내기** — 같은 네트워크에서 발견된 기기 목록. 기기를 고르고 파일을 선택하면 받을 때와 같은 티켓에 전송 진행률이 표시된다. Android에서는 갤러리 등 다른 앱의 공유 메뉴에서 easy-send를 골라 파일을 넘길 수도 있다.

<p>
  <img src="docs/resource/send.png" width="420" alt="보내기 탭 — 발견된 기기 목록">
</p>

**설정** — 기기 이름(alias)·저장 폴더 변경, 멀티캐스트가 막힌 네트워크를 위한 IP 직접 입력, 신뢰 기기 목록 관리, 앱 버전 확인과 업데이트. 기기 이름은 처음 실행할 때 `졸린 수달`처럼 무작위로 정해지고, 주사위 버튼으로 다시 뽑을 수 있다.

<p>
  <img src="docs/resource/settings.png" width="420" alt="설정 탭 — alias·저장 폴더·IP 직접 입력·신뢰 기기">
</p>

## 동작 방식

| 단계 | 방식 |
|---|---|
| 탐색 | UDP 멀티캐스트(`224.0.0.168:53318`) + 서브넷 브로드캐스트 병행 announce, 5초 주기, 15초 TTL. 폴백 = IP 직접 입력 |
| 전송 | HTTPS(자체서명 인증서). `prepare-upload`(파일 메타) → 수신자 승인 → 파일별 raw 업로드. 동시 세션 1개 |
| 보안 | 인증서 지문(SHA-256) = 기기 ID. TOFU(최초 연결 시 사용자 확인, 이후 지문 비교), PIN 없음 |

왜 이렇게 설계했는지는 **[docs/adr/](docs/adr/)** 에 결정별로 기록되어 있다 — 검토한 대안과 기각 이유 포함.

## 구조

```
app/         Flutter 앱 (UI·Riverpod). 프로토콜은 아래 Rust 코어를 FRB로 호출
app/rust/    Rust 프로토콜 코어(탐색·전송·보안) + 검증용 CLI 바이너리 easy-send-rs
go-cli/      Go 독립 피어 (ls·send·recv) — 프로토콜 스펙만 보고 구현한 검증 하니스
docs/adr/    아키텍처 결정 기록 (ADR)
```

프로토콜 스펙 하나로 Rust·Go(그리고 초기의 Dart) 3개 구현이 상호 전송됨을 체크섬 일치로 검증했다. 초기 순수 Dart 코어는 Rust로 교체된 뒤 `archive/dart-core` 브랜치에 참조용으로 보존되어 있다.

## 빌드·실행

사전 조건: Flutter SDK, Rust 툴체인(rustup). macOS 빌드는 Xcode, Android 빌드는 NDK + `cargo-ndk`가 추가로 필요하다.

```bash
# macOS 앱
cd app
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
flutter run -d macos

# Android APK (디버그 빌드는 Rust 코드가 최적화되지 않아 전송이 느리다)
cd app
flutter build apk --release
adb install -r build/app/outputs/flutter-apk/app-release.apk

# Go CLI 피어
cd go-cli
go build -o easy-send .
./easy-send ls                      # 주변 기기 탐색
./easy-send recv --dir ~/Downloads  # 수신 대기
./easy-send send 파일 --to <alias|IP>
```

- 빌드 스크립트(Cargokit)가 `rustc`를 직접 찾으므로 Rust 툴체인이 셸 PATH에 있어야 한다. rustup을 Homebrew로 설치했다면 `~/.rustup/toolchains/<채널>/bin`이 PATH에 없을 수 있다.
- Rust 의존성의 TLS 백엔드는 ring으로 고정되어 있다 — 기본값(aws-lc-rs)은 Android 크로스컴파일이 깨진다. 의존성을 올릴 때 이 정렬을 유지해야 한다.

## 알아두기

- **기기가 목록에 안 보이면**: 소비자 공유기 상당수가 멀티캐스트를 무선 구간에서 버린다. 이 앱은 브로드캐스트를 병행해 대부분 커버하지만, 그래도 안 보이면 설정 탭에서 상대 IP를 직접 입력한다.
- **Windows에서 보내기는 되는데 받기만 안 되면**: Windows 방화벽이 easy-send를 막고 있을 수 있다. 막혀 있어도 양쪽 기기 목록에는 서로 보이고 Windows에서 보내는 것도 되지만, 상대가 Windows로 보내는 파일은 받을 수 없다.
  - 앱을 실행할 때 네트워크 접근을 허용할지 묻는 창이 뜨면 **허용**을 누른다.
  - 이미 거부했다면 Windows에서 **방화벽을 통해 앱 허용**을 검색해 열고 **설정 변경**을 누른 뒤, `easy_send_app.exe`에서 지금 쓰는 네트워크(개인 또는 공용)를 체크한다. 같은 이름이 여러 개면 항목을 고르고 **자세히**를 눌러 지금 실행하는 앱의 경로인지 확인한다.
  - 허용 여부는 앱이 있는 폴더마다 따로 저장된다. 새 버전을 다른 폴더에 풀면 다시 허용해야 한다.
- **AP isolation**(공유기가 무선 기기 간 통신을 차단하는 설정, 공용 Wi-Fi에 흔함) 환경에서는 IP 직접 입력도 통하지 않는다 — 네트워크 자체가 기기 간 패킷을 막기 때문.
- 수신은 **앱이 실행 중일 때만** 된다(백그라운드 상주 없음).
  - Android에서는 전송이 시작된 뒤라면 다른 앱을 쓰거나 화면을 꺼도 끝까지 전송된다. 최근 앱 목록에서 easy-send를 밀어 닫으면 이 보호도 꺼지므로, 전송이 끝날 때까지 닫지 않는다.
- 저장 폴더에 같은 이름의 파일이 있으면 `이름 (1).확장자` 식으로 번호를 붙인다(덮어쓰기 없음).
- 앱을 재설치하면 인증서가 재생성되어 상대 기기에서 "새 기기"로 보인다 — 기기 ID가 인증서 지문이기 때문([ADR-004](docs/adr/004-신뢰모델-TOFU-지문이-기기ID.md)).
