// What a mutant's status means for the score: detected (a test noticed it),
// undetected (a gap), or neither (accepted, not type-checking, not run), which
// the score leaves out.

import '../core/types.dart';

/// Returns true when [status] means tests observed the mutant.
bool isDetected(MutantStatus status) =>
    status == MutantStatus.killed ||
    status == MutantStatus.timeout ||
    status == MutantStatus.runtimeError;

/// Returns true when [status] represents an undetected mutant gap.
bool isUndetected(MutantStatus status) =>
    status == MutantStatus.survived || status == MutantStatus.noCoverage;

/// Returns true when at least one entry in [statuses] counts towards the score.
bool hasScore(Iterable<MutantStatus> statuses) {
  for (final status in statuses) {
    if (isDetected(status) || isUndetected(status)) {
      return true;
    }
  }
  return false;
}

/// Computes `detected / (detected + undetected)`; returns `1.0` when neither exists.
double score(Iterable<MutantStatus> statuses) {
  var detected = 0;
  var undetected = 0;
  for (final status in statuses) {
    if (isDetected(status)) {
      detected++;
    } else if (isUndetected(status)) {
      undetected++;
    }
  }
  final total = detected + undetected;
  return total == 0 ? 1.0 : detected / total;
}
