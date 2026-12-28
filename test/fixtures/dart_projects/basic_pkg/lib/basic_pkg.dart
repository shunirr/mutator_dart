int add(int a, int b) => a + b;

bool isGreaterThanZero(int x) => x > 0;

int uncoveredHelper(int x) => x * 2;

int survivedArithmetic(int a, int b) {
  final unused = a + b;
  return unused >= 0 ? a : a;
}

int weakNotInfected(int x) => x > 0 ? x : 0;
