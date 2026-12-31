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
4. 네트워크 접근을 허용할지 묻는 창이 뜨면 **허용**을 누른다. 거부하면 파일을 받을 수 없다([알아두기](docs/01_자세한_안내.md#알아두기)).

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

## 문서

- [자세한 안내](docs/01_자세한_안내.md) — 화면 설명, 문제 해결
- [개발 문서](docs/02_개발_문서.md) — 동작 방식, 구조, 빌드
- [설계 기록](docs/adr/README.md)
