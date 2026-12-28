// ignore_for_file: avoid_relative_lib_imports

import 'package:test/test.dart';

import '../lib/loop_pkg.dart';

void main() {
  test('countUp sums iterations', () {
    expect(countUp(3), 3);
  });

  test('slowOnZero returns positive delay immediately', () {
    expect(slowOnZero(5), 5);
  });
}
