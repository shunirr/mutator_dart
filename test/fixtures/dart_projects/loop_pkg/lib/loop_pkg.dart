import 'dart:io';

int countUp(int limit) {
  var total = 0;
  var i = 0;
  while (i < limit) {
    total += 1;
    i++;
  }
  return total;
}

int slowOnZero(int delayMs) {
  if (delayMs > 0) {
    return delayMs;
  }
  sleep(const Duration(seconds: 10));
  return 0;
}
