import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

void main() {
  // 크기가 하나뿐이면 Windows가 그 이미지를 줄여 그려서 아이콘이 깨져 보인다.
  test('Windows 아이콘에 화면에서 쓰는 크기가 모두 들어 있다', () {
    final ico = ByteData.sublistView(
      File('windows/runner/resources/app_icon.ico').readAsBytesSync(),
    );
    // ICO 구조: 헤더 6바이트(4번째부터 이미지 개수) 뒤에 이미지마다 16바이트 정보.
    // 정보의 첫 바이트가 너비이고, 256은 0으로 적는다.
    final count = ico.getUint16(4, Endian.little);
    final widths = [
      for (var i = 0; i < count; i++) ico.getUint8(6 + 16 * i),
    ].map((width) => width == 0 ? 256 : width);

    expect(widths, [16, 20, 24, 32, 40, 48, 64, 96, 128, 256]);
  });
}
