<div align="center">

# <img src="app/assets/icon/icon_macos.svg" width="56" align="center" alt=""> 
# easy-send

같은 Wi-Fi 안의 기기끼리 서버 없이 파일을 주고받습니다.<br>
**파일은 인터넷을 거치지 않습니다.**

[**Android APK 받기**](https://github.com/shininghyunho/easy-send/releases/download/v0.3.4/easy-send-v0.3.4-android.apk)

<img src="docs/resource/transfer.gif" width="700" alt="받을 기기를 고르고 승인하면 파일이 전송되는 화면">

## 같은 Wi-Fi면 알아서 찾기

<img src="docs/resource/send.png" width="300" alt="보내기 탭에 발견된 기기가 나온 화면">

## 승인해야 받습니다

<img src="docs/resource/receive.png" width="600" alt="받기 탭과 받은 파일 목록">

## 갤러리에서 바로 보내기 (Android)

<img src="docs/resource/share.gif" width="300" alt="갤러리에서 공유를 눌러 easy-send로 사진을 보내는 화면">

## 이름은 주사위로

<img src="docs/resource/name.gif" width="300" alt="설정에서 주사위를 눌러 기기 이름을 바꾸는 화면">

## 목록에 안 보이면 IP 직접 입력

<img src="docs/resource/settings.png" width="300" alt="설정 탭의 IP 직접 입력">

## 어떤 기기에서 되나요

<img src="docs/resource/devices.svg" width="600" alt="Android 7.0 이상, macOS 12 이상, Windows">

세 가지 기기끼리 어느 쪽에서든 보내고 받을 수 있습니다.<br>
iPhone·iPad·Linux는 지원하지 않습니다.

## 어떻게 전송되나요

<img src="docs/resource/flow.svg" width="600" alt="보내는 기기에서 공유기를 거쳐 받는 기기로 파일이 전송되는 그림">

[찾는 방법](docs/adr/002-%ED%83%90%EC%83%89-%EB%A9%80%ED%8B%B0%EC%BA%90%EC%8A%A4%ED%8A%B8-%EC%A7%81%EC%A0%91%EA%B5%AC%ED%98%84-%EB%B8%8C%EB%A1%9C%EB%93%9C%EC%BA%90%EC%8A%A4%ED%8A%B8-%EB%B3%91%ED%96%89.md) · [승인과 신뢰](docs/adr/004-%EC%8B%A0%EB%A2%B0%EB%AA%A8%EB%8D%B8-TOFU-%EC%A7%80%EB%AC%B8%EC%9D%B4-%EA%B8%B0%EA%B8%B0ID.md) · [HTTPS](docs/adr/003-%EC%B2%98%EC%9D%8C%EB%B6%80%ED%84%B0-%EC%9E%90%EC%B2%B4%EC%84%9C%EB%AA%85-HTTPS.md) · [공유기를 거치는 이유](docs/adr/010-Wi-Fi-Direct-%EB%8C%80%EC%8B%A0-LAN.md)

</div>

## 설치하기

파일을 주고받을 두 기기에 모두 설치한다. Flutter나 Rust는 필요 없다.

### Android

Android 7.0 이상에서 설치할 수 있다.

1. 휴대폰에서 [easy-send-v0.3.4-android.apk](https://github.com/shininghyunho/easy-send/releases/download/v0.3.4/easy-send-v0.3.4-android.apk)를 내려받는다.
2. 내려받은 파일을 연다. 출처를 알 수 없는 앱의 설치를 허용할지 물으면 허용한다.
3. **설치**를 누른다.

v0.1.1 이하가 설치돼 있으면 서명 키가 달라 덮어 설치할 수 없다. 기존 앱을 지우고 설치한다.

### Windows

[릴리스 페이지](https://github.com/shininghyunho/easy-send/releases/latest)에서 `-windows.zip`으로 끝나는 파일을 사용한다.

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
curl -fL -o /tmp/easy-send.zip https://github.com/shininghyunho/easy-send/releases/download/v0.3.4/easy-send-v0.3.4-macos.zip &&
rm -rf /Applications/easy_send_app.app &&
ditto -x -k /tmp/easy-send.zip /Applications &&
open /Applications/easy_send_app.app
```

이미 설치돼 있으면 기존 앱을 지우고 v0.3.4로 교체한다. 실행 중이라면 먼저 앱을 종료한다.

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
- [성능 측정](docs/04_성능_측정.md) — 전송 속도를 잰 방법과 결과
- [설계 기록](docs/adr/README.md)
