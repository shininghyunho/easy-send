import 'package:easy_send_app/src/device_name.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('형용사와 명사는 각각 100개이고 중복이 없다', () {
    expect(deviceNameAdjectives, hasLength(100));
    expect(deviceNameAdjectives.toSet(), hasLength(100));
    expect(deviceNameNouns, hasLength(100));
    expect(deviceNameNouns.toSet(), hasLength(100));
  });

  test('이름은 목록에 있는 형용사와 명사를 공백으로 이은 값이다', () {
    final words = randomDeviceName().split(' ');

    expect(words, hasLength(2));
    expect(deviceNameAdjectives, contains(words[0]));
    expect(deviceNameNouns, contains(words[1]));
  });
}
