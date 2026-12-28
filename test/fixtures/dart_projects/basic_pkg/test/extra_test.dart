// ignore_for_file: avoid_relative_lib_imports

import 'package:test/test.dart';

import '../lib/basic_pkg.dart';

void main() {
  test('add with negative numbers', () {
    expect(add(-2, 5), 3);
  });

  test('isGreaterThanZero handles negative', () {
    expect(isGreaterThanZero(-3), isFalse);
  });
}
