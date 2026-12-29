module incremental_cache {
  // Cache crash and resume schedules must never reuse stale verdicts or
  // publish partial snapshots. This mirrors IncrementalCache.tla with the TLC
  // constants Keys={k1,k2}, InputVersions={v1,v2}; maps/sets are represented
  // by fixed per-key fields so the spec stays in qntgen's executable subset.
  pure def expectedFor(version: str, key: str): str =
    if (version == "v1")
      (if (key == "k1") "Survived" else "Killed")
      else (if (key == "k1") "Killed" else "Survived")

  var inputVersion: str
  var checkpoint1: str
  var checkpoint2: str
  var checkpointed1: bool
  var checkpointed2: bool
  var savedInput1: str
  var savedInput2: str
  var stored1v1: str
  var stored1v2: str
  var stored2v1: str
  var stored2v2: str
  var result1: str
  var result2: str
  var reused1: bool
  var reused2: bool
  var temporary1: str
  var temporary2: str
  var snapshot1: str
  var snapshot2: str
  var snapshotInput: str
  var crashed: bool
  var resumed: bool

  action init = all {
    inputVersion' = "v1",
    checkpoint1' = "Survived",
    checkpoint2' = "Survived",
    checkpointed1' = false,
    checkpointed2' = false,
    savedInput1' = "None",
    savedInput2' = "None",
    stored1v1' = "None",
    stored1v2' = "None",
    stored2v1' = "None",
    stored2v2' = "None",
    result1' = "None",
    result2' = "None",
    reused1' = false,
    reused2' = false,
    temporary1' = "None",
    temporary2' = "None",
    snapshot1' = "None",
    snapshot2' = "None",
    snapshotInput' = "None",
    crashed' = false,
    resumed' = false,
  }

  action runKey(key: str): bool = all {
    not(crashed),
    (key == "k1" and result1 == "None") or
      (key == "k2" and result2 == "None"),
    inputVersion' = inputVersion,
    checkpoint1' = checkpoint1,
    checkpoint2' = checkpoint2,
    checkpointed1' = checkpointed1,
    checkpointed2' = checkpointed2,
    savedInput1' = savedInput1,
    savedInput2' = savedInput2,
    stored1v1' = stored1v1,
    stored1v2' = stored1v2,
    stored2v1' = stored2v1,
    stored2v2' = stored2v2,
    result1' = if (key == "k1") expectedFor(inputVersion, "k1") else result1,
    result2' = if (key == "k2") expectedFor(inputVersion, "k2") else result2,
    reused1' = reused1,
    reused2' = reused2,
    temporary1' = temporary1,
    temporary2' = temporary2,
    snapshot1' = snapshot1,
    snapshot2' = snapshot2,
    snapshotInput' = snapshotInput,
    crashed' = crashed,
    resumed' = resumed,
  }

  action save(key: str): bool = all {
    not(crashed),
    (key == "k1" and result1 != "None") or
      (key == "k2" and result2 != "None"),
    inputVersion' = inputVersion,
    checkpoint1' = if (key == "k1") result1 else checkpoint1,
    checkpoint2' = if (key == "k2") result2 else checkpoint2,
    checkpointed1' = if (key == "k1") true else checkpointed1,
    checkpointed2' = if (key == "k2") true else checkpointed2,
    savedInput1' = if (key == "k1") inputVersion else savedInput1,
    savedInput2' = if (key == "k2") inputVersion else savedInput2,
    stored1v1' = if (key == "k1" and inputVersion == "v1") result1 else stored1v1,
    stored1v2' = if (key == "k1" and inputVersion == "v2") result1 else stored1v2,
    stored2v1' = if (key == "k2" and inputVersion == "v1") result2 else stored2v1,
    stored2v2' = if (key == "k2" and inputVersion == "v2") result2 else stored2v2,
    result1' = result1,
    result2' = result2,
    reused1' = reused1,
    reused2' = reused2,
    temporary1' = temporary1,
    temporary2' = temporary2,
    snapshot1' = snapshot1,
    snapshot2' = snapshot2,
    snapshotInput' = snapshotInput,
    crashed' = crashed,
    resumed' = resumed,
  }

  action changeInput(version: str): bool = all {
    version != inputVersion,
    inputVersion' = version,
    checkpoint1' = checkpoint1,
    checkpoint2' = checkpoint2,
    checkpointed1' = checkpointed1,
    checkpointed2' = checkpointed2,
    savedInput1' = savedInput1,
    savedInput2' = savedInput2,
    stored1v1' = stored1v1,
    stored1v2' = stored1v2,
    stored2v1' = stored2v1,
    stored2v2' = stored2v2,
    result1' = "None",
    result2' = "None",
    reused1' = false,
    reused2' = false,
    temporary1' = "None",
    temporary2' = "None",
    snapshot1' = snapshot1,
    snapshot2' = snapshot2,
    snapshotInput' = snapshotInput,
    crashed' = false,
    resumed' = false,
  }

  action crash = all {
    not(crashed),
    inputVersion' = inputVersion,
    checkpoint1' = checkpoint1,
    checkpoint2' = checkpoint2,
    checkpointed1' = checkpointed1,
    checkpointed2' = checkpointed2,
    savedInput1' = savedInput1,
    savedInput2' = savedInput2,
    stored1v1' = stored1v1,
    stored1v2' = stored1v2,
    stored2v1' = stored2v1,
    stored2v2' = stored2v2,
    result1' = "None",
    result2' = "None",
    reused1' = false,
    reused2' = false,
    temporary1' = "None",
    temporary2' = "None",
    snapshot1' = snapshot1,
    snapshot2' = snapshot2,
    snapshotInput' = snapshotInput,
    crashed' = true,
    resumed' = false,
  }

  action resume = all {
    crashed,
    inputVersion' = inputVersion,
    checkpoint1' = checkpoint1,
    checkpoint2' = checkpoint2,
    checkpointed1' = checkpointed1,
    checkpointed2' = checkpointed2,
    savedInput1' = savedInput1,
    savedInput2' = savedInput2,
    stored1v1' = stored1v1,
    stored1v2' = stored1v2,
    stored2v1' = stored2v1,
    stored2v2' = stored2v2,
    result1' = if (inputVersion == "v1") stored1v1 else stored1v2,
    result2' = if (inputVersion == "v1") stored2v1 else stored2v2,
    reused1' = if (inputVersion == "v1")
      stored1v1 != "None"
      else stored1v2 != "None",
    reused2' = if (inputVersion == "v1")
      stored2v1 != "None"
      else stored2v2 != "None",
    temporary1' = temporary1,
    temporary2' = temporary2,
    snapshot1' = snapshot1,
    snapshot2' = snapshot2,
    snapshotInput' = snapshotInput,
    crashed' = false,
    resumed' = true,
  }

  action buildTemporary = all {
    not(crashed),
    result1 != "None" and result2 != "None",
    inputVersion' = inputVersion,
    checkpoint1' = checkpoint1,
    checkpoint2' = checkpoint2,
    checkpointed1' = checkpointed1,
    checkpointed2' = checkpointed2,
    savedInput1' = savedInput1,
    savedInput2' = savedInput2,
    stored1v1' = stored1v1,
    stored1v2' = stored1v2,
    stored2v1' = stored2v1,
    stored2v2' = stored2v2,
    result1' = result1,
    result2' = result2,
    reused1' = reused1,
    reused2' = reused2,
    temporary1' = result1,
    temporary2' = result2,
    snapshot1' = snapshot1,
    snapshot2' = snapshot2,
    snapshotInput' = snapshotInput,
    crashed' = crashed,
    resumed' = resumed,
  }

  action publish = all {
    not(crashed),
    temporary1 != "None" and temporary2 != "None" and
      temporary1 == expectedFor(inputVersion, "k1") and
      temporary2 == expectedFor(inputVersion, "k2"),
    inputVersion' = inputVersion,
    checkpoint1' = checkpoint1,
    checkpoint2' = checkpoint2,
    checkpointed1' = checkpointed1,
    checkpointed2' = checkpointed2,
    savedInput1' = savedInput1,
    savedInput2' = savedInput2,
    stored1v1' = stored1v1,
    stored1v2' = stored1v2,
    stored2v1' = stored2v1,
    stored2v2' = stored2v2,
    result1' = result1,
    result2' = result2,
    reused1' = reused1,
    reused2' = reused2,
    temporary1' = temporary1,
    temporary2' = temporary2,
    snapshot1' = temporary1,
    snapshot2' = temporary2,
    snapshotInput' = inputVersion,
    crashed' = crashed,
    resumed' = resumed,
  }

  action step = any {
    {
      nondet key = oneOf(Set("k1", "k2"))
      runKey(key)
    },
    {
      nondet key = oneOf(Set("k1", "k2"))
      save(key)
    },
    {
      nondet version = oneOf(Set("v1", "v2"))
      changeInput(version)
    },
    crash,
    resume,
    buildTemporary,
    publish,
  }

  val noStaleVerdictReuse =
    (reused1 implies
      (if (inputVersion == "v1") stored1v1 != "None" else stored1v2 != "None")) and
      (reused2 implies
        (if (inputVersion == "v1") stored2v1 != "None" else stored2v2 != "None"))
  val crashResumeEquivalence =
    (result1 == "None" or result1 == expectedFor(inputVersion, "k1")) and
      (result2 == "None" or result2 == expectedFor(inputVersion, "k2"))
  val atomicPublishConsistency =
    snapshotInput == "None" or
      (snapshot1 == expectedFor(snapshotInput, "k1") and
        snapshot2 == expectedFor(snapshotInput, "k2"))
}
