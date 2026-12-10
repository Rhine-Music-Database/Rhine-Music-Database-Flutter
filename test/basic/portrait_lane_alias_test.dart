/// `mobile:lane:` 与 Qt 契约的 `mobile:source:` 必须解到同一列。
///
/// Qt 真值：`Qt/src/ResponsiveHudPages.cpp:84` 发 `mobile:source:<lane>`，
/// `Qt/src/NativeHudController.cpp:1121-1127` 只在 `sourceOrder()` 含该列时才切。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/basic/basic_app.dart';

void main() {
  test('两套来源列串都解出同一列', () {
    expect(basicRequestedLane('mobile:lane:3', laneCount: 5), 3);
    expect(basicRequestedLane('mobile:source:3', laneCount: 5), 3);
    expect(basicRequestedLane('mobile:source:0', laneCount: 5), 0);
  });

  test('越界与非法载荷返回 null（Qt 同样的边界：不切列）', () {
    expect(basicRequestedLane('mobile:source:5', laneCount: 5), isNull);
    expect(basicRequestedLane('mobile:source:-1', laneCount: 5), isNull);
    expect(basicRequestedLane('mobile:source:', laneCount: 5), isNull);
    expect(basicRequestedLane('mobile:source:abc', laneCount: 5), isNull);
  });

  test('其它动作不参与通用解析', () {
    expect(basicRequestedLane('music:collection:2', laneCount: 5), isNull);
    expect(basicRequestedLane('mobile:play-archive', laneCount: 5), isNull);
    expect(basicRequestedLane('mobile:source', laneCount: 5), isNull);
  });
}
