// ignore_for_file: avoid_relative_lib_imports

import 'package:test/test.dart';

import '../lib/basic_pkg.dart';

void main() {
  test('add computes sum', () {
    expect(add(2, 3), 5);
  });

  test('add also checks another pair', () {
    expect(add(4, 1), 5);
  });

  test('isGreaterThanZero handles positive and zero', () {
    expect(isGreaterThanZero(1), isTrue);
    expect(isGreaterThanZero(0), isFalse);
  });

  test('survivedArithmetic returns first arg', () {
    expect(survivedArithmetic(7, 3), 7);
  });

  test('weakNotInfected returns zero', () {
    expect(weakNotInfected(5), 5);
  });
}
