module after_finish {
  import incremental_cache.* from "../incremental_cache"

  action scenario = any {
    { nondet key = oneOf(Set("k1", "k2"))
      all { not(crashed), not(resumed), runKey(key) } },
    { nondet key = oneOf(Set("k1", "k2"))
      all { key == "k1", not(promoted1), not(resumed), temporary1 == "None", save(key) } },
    all { promoted1, temporary1 == "None", buildTemporary },
    all { promoted1, snapshotInput == "None", publish },
    all { awaitingFinish, finish },
    all { snapshotInput != "None", not(awaitingFinish), not(resumed), crash },
    resume,
  }
}
