// Windows 아이콘을 만든다. app 폴더에서 실행: dart run tool/windows_icon.dart
// flutter_launcher_icons는 ICO에 크기를 하나만 넣을 수 있어서 따로 만든다.
import 'dart:io';

import 'package:image/image.dart';

void main() {
  final source = decodePng(
    File('assets/icon/icon_full.png').readAsBytesSync(),
  )!;
  final icons = [
    for (final size in [16, 20, 24, 32, 40, 48, 64, 96, 128, 256])
      copyResize(source, width: size, interpolation: Interpolation.average),
  ];
  File(
    'windows/runner/resources/app_icon.ico',
  ).writeAsBytesSync(IcoEncoder().encodeImages(icons));
}
