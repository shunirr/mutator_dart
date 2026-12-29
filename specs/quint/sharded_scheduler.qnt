module sharded_scheduler {
  // Work-stealing scheduler safety model. Mirrors ShardedScheduler.tla for
  // Jobs={j1,j2}, Shards={s1,s2}, Workers=2, PrecheckJobs={j1}.
  // Job/shard sets are represented by two-bit integer masks (bit 0 = s1,
  // bit 1 = s2) to fit qntgen's executable subset.
  pure def bitAt(mask: int, index: int): int =
    if (index == 0) mask % 2 else (mask / 2) % 2

  pure def shardMaskBit(index: int): int =
    if (index == 0) 1 else 2

  pure def countBits(mask: int): int =
    bitAt(mask, 0) + bitAt(mask, 1)

  pure def maskSubset(a: int, b: int): bool =
    bitAt(a, 0) <= bitAt(b, 0) and bitAt(a, 1) <= bitAt(b, 1)

  var allShards: bool
  var phase1: str
  var phase2: str
  var nextShard1: int
  var nextShard2: int
  var started1: int
  var started2: int
  var inFlight1: int
  var inFlight2: int
  var seen1: int
  var seen2: int
  var verdict1: str
  var verdict2: str
  var settled1: bool
  var settled2: bool
  var settleCount1: int
  var settleCount2: int
  var deadline: bool
  var flightAtDeadline1: int
  var flightAtDeadline2: int

  action init = all {
    allShards' = true,
    phase1' = "pending",
    phase2' = "pending",
    nextShard1' = 0,
    nextShard2' = 0,
    started1' = 0,
    started2' = 0,
    inFlight1' = 0,
    inFlight2' = 0,
    seen1' = 0,
    seen2' = 0,
    verdict1' = "None",
    verdict2' = "None",
    settled1' = false,
    settled2' = false,
    settleCount1' = 0,
    settleCount2' = 0,
    deadline' = false,
    flightAtDeadline1' = 0,
    flightAtDeadline2' = 0,
  }

  // AllShards was a TLC constant (true in the config; false exercised by the
  // Dart model). Configure it once before any work begins.
  action configure(flag: bool): bool = all {
    phase1 == "pending" and phase2 == "pending" and
      nextShard1 == 0 and nextShard2 == 0 and
      started1 == 0 and started2 == 0 and
      inFlight1 == 0 and inFlight2 == 0 and
      seen1 == 0 and seen2 == 0 and
      verdict1 == "None" and verdict2 == "None" and
      not(settled1) and not(settled2) and
      settleCount1 == 0 and settleCount2 == 0 and
      not(deadline),
    allShards' = flag,
    phase1' = phase1,
    phase2' = phase2,
    nextShard1' = nextShard1,
    nextShard2' = nextShard2,
    started1' = started1,
    started2' = started2,
    inFlight1' = inFlight1,
    inFlight2' = inFlight2,
    seen1' = seen1,
    seen2' = seen2,
    verdict1' = verdict1,
    verdict2' = verdict2,
    settled1' = settled1,
    settled2' = settled2,
    settleCount1' = settleCount1,
    settleCount2' = settleCount2,
    deadline' = deadline,
    flightAtDeadline1' = flightAtDeadline1,
    flightAtDeadline2' = flightAtDeadline2,
  }

  action beginPrecheck = all {
    phase1 == "pending",
    allShards' = allShards,
    phase1' = "checking",
    phase2' = phase2,
    nextShard1' = nextShard1,
    nextShard2' = nextShard2,
    started1' = started1,
    started2' = started2,
    inFlight1' = inFlight1,
    inFlight2' = inFlight2,
    seen1' = seen1,
    seen2' = seen2,
    verdict1' = verdict1,
    verdict2' = verdict2,
    settled1' = settled1,
    settled2' = settled2,
    settleCount1' = settleCount1,
    settleCount2' = settleCount2,
    deadline' = deadline,
    flightAtDeadline1' = flightAtDeadline1,
    flightAtDeadline2' = flightAtDeadline2,
  }

  action finishPrecheck(skip: bool): bool = all {
    phase1 == "checking",
    allShards' = allShards,
    phase1' = if (skip) "settled" else "ready",
    phase2' = phase2,
    nextShard1' = nextShard1,
    nextShard2' = nextShard2,
    started1' = started1,
    started2' = started2,
    inFlight1' = inFlight1,
    inFlight2' = inFlight2,
    seen1' = seen1,
    seen2' = seen2,
    verdict1' = if (skip) "Precheck" else verdict1,
    verdict2' = verdict2,
    settled1' = if (skip) true else settled1,
    settled2' = settled2,
    settleCount1' = if (skip) settleCount1 + 1 else settleCount1,
    settleCount2' = settleCount2,
    deadline' = deadline,
    flightAtDeadline1' = flightAtDeadline1,
    flightAtDeadline2' = flightAtDeadline2,
  }

  action readyWithoutPrecheck = all {
    phase2 == "pending",
    allShards' = allShards,
    phase1' = phase1,
    phase2' = "ready",
    nextShard1' = nextShard1,
    nextShard2' = nextShard2,
    started1' = started1,
    started2' = started2,
    inFlight1' = inFlight1,
    inFlight2' = inFlight2,
    seen1' = seen1,
    seen2' = seen2,
    verdict1' = verdict1,
    verdict2' = verdict2,
    settled1' = settled1,
    settled2' = settled2,
    settleCount1' = settleCount1,
    settleCount2' = settleCount2,
    deadline' = deadline,
    flightAtDeadline1' = flightAtDeadline1,
    flightAtDeadline2' = flightAtDeadline2,
  }

  action startShard(job: str, shardIndex: int): bool = {
    val allowed = if (job == "j1")
      (phase1 == "ready" or phase1 == "running") and
        nextShard1 < 2 and countBits(started1) == nextShard1 and
        shardIndex == nextShard1 and
        countBits(inFlight1) == 0 and
        (phase1 != "checking" or
          countBits(inFlight1) + countBits(inFlight2) < 1) and
        bitAt(started1, shardIndex) == 0 and
        countBits(inFlight1) + countBits(inFlight2) < 2 and
        not(deadline)
      else
      (phase2 == "ready" or phase2 == "running") and
        nextShard2 < 2 and countBits(started2) == nextShard2 and
        shardIndex == nextShard2 and
        countBits(inFlight2) == 0 and
        not((phase1 == "ready" or phase1 == "running") and
          nextShard1 < 2 and not(settled1)) and
        (phase1 != "checking" or
          countBits(inFlight1) + countBits(inFlight2) < 1) and
        bitAt(started2, shardIndex) == 0 and
        countBits(inFlight1) + countBits(inFlight2) < 2 and
        not(deadline)
    all {
      allowed,
      allShards' = allShards,
      phase1' = if (job == "j1") "running" else phase1,
      phase2' = if (job == "j2") "running" else phase2,
      nextShard1' = if (job == "j1") nextShard1 + 1 else nextShard1,
      nextShard2' = if (job == "j2") nextShard2 + 1 else nextShard2,
      started1' = if (job == "j1")
        started1 + shardMaskBit(shardIndex)
        else started1,
      started2' = if (job == "j2")
        started2 + shardMaskBit(shardIndex)
        else started2,
      inFlight1' = if (job == "j1")
        inFlight1 + shardMaskBit(shardIndex)
        else inFlight1,
      inFlight2' = if (job == "j2")
        inFlight2 + shardMaskBit(shardIndex)
        else inFlight2,
      seen1' = seen1,
      seen2' = seen2,
      verdict1' = verdict1,
      verdict2' = verdict2,
      settled1' = settled1,
      settled2' = settled2,
      settleCount1' = settleCount1,
      settleCount2' = settleCount2,
      deadline' = deadline,
      flightAtDeadline1' = flightAtDeadline1,
      flightAtDeadline2' = flightAtDeadline2,
    }
  }

  action completeShard(
    job: str,
    shardIndex: int,
    outcome: str,
  ): bool = {
    val inFlightForJob = if (job == "j1") inFlight1 else inFlight2
    val allowed = bitAt(inFlightForJob, shardIndex) == 1
    val newSeen1 = if (job == "j1")
      (if (phase1 == "settled")
        seen1
        else (if (bitAt(seen1, shardIndex) == 1)
          seen1
          else seen1 + shardMaskBit(shardIndex)))
      else seen1
    val newSeen2 = if (job == "j2")
      (if (phase2 == "settled")
        seen2
        else (if (bitAt(seen2, shardIndex) == 1)
          seen2
          else seen2 + shardMaskBit(shardIndex)))
      else seen2
    val remaining1 = if (job == "j1")
      inFlight1 - shardMaskBit(shardIndex)
      else inFlight1
    val remaining2 = if (job == "j2")
      inFlight2 - shardMaskBit(shardIndex)
      else inFlight2
    val allObserved1 = countBits(newSeen1) == 2
    val allObserved2 = countBits(newSeen2) == 2
    val decisive = if (allShards)
      outcome == "Timeout"
      else outcome != "Survived"
    val settlesNow1 = if (phase1 == "settled")
      false
      else (decisive or (allObserved1 and remaining1 == 0))
    val settlesNow2 = if (phase2 == "settled")
      false
      else (decisive or (allObserved2 and remaining2 == 0))
    val matrixVerdict1 =
      if (verdict1 == "Killed" or outcome == "Killed") "Killed"
      else if (verdict1 == "RuntimeError" or outcome == "RuntimeError")
        "RuntimeError"
      else "Survived"
    val matrixVerdict2 =
      if (verdict2 == "Killed" or outcome == "Killed") "Killed"
      else if (verdict2 == "RuntimeError" or outcome == "RuntimeError")
        "RuntimeError"
      else "Survived"
    val finalVerdict1 = if (decisive)
      outcome
      else if (allShards)
        matrixVerdict1
        else "Survived"
    val finalVerdict2 = if (decisive)
      outcome
      else if (allShards)
        matrixVerdict2
        else "Survived"
    val nextVerdict1 = if (job != "j1")
      verdict1
      else if (phase1 == "settled")
        verdict1
        else if (settlesNow1)
          finalVerdict1
          else matrixVerdict1
    val nextVerdict2 = if (job != "j2")
      verdict2
      else if (phase2 == "settled")
        verdict2
        else if (settlesNow2)
          finalVerdict2
          else matrixVerdict2
    val doesSettle1 = job == "j1" and settlesNow1
    val doesSettle2 = job == "j2" and settlesNow2
    all {
      allowed,
      allShards' = allShards,
      phase1' = if (doesSettle1) "settled" else phase1,
      phase2' = if (doesSettle2) "settled" else phase2,
      nextShard1' = nextShard1,
      nextShard2' = nextShard2,
      started1' = started1,
      started2' = started2,
      inFlight1' = if (job == "j1")
        inFlight1 - shardMaskBit(shardIndex)
        else inFlight1,
      inFlight2' = if (job == "j2")
        inFlight2 - shardMaskBit(shardIndex)
        else inFlight2,
      seen1' = newSeen1,
      seen2' = newSeen2,
      verdict1' = nextVerdict1,
      verdict2' = nextVerdict2,
      settled1' = if (doesSettle1) true else settled1,
      settled2' = if (doesSettle2) true else settled2,
      settleCount1' = if (doesSettle1) settleCount1 + 1 else settleCount1,
      settleCount2' = if (doesSettle2) settleCount2 + 1 else settleCount2,
      deadline' = deadline,
      flightAtDeadline1' = flightAtDeadline1,
      flightAtDeadline2' = flightAtDeadline2,
    }
  }

  action stopAtDeadline = all {
    not(deadline),
    allShards' = allShards,
    phase1' = phase1,
    phase2' = phase2,
    nextShard1' = nextShard1,
    nextShard2' = nextShard2,
    started1' = started1,
    started2' = started2,
    inFlight1' = inFlight1,
    inFlight2' = inFlight2,
    seen1' = seen1,
    seen2' = seen2,
    verdict1' = verdict1,
    verdict2' = verdict2,
    settled1' = settled1,
    settled2' = settled2,
    settleCount1' = settleCount1,
    settleCount2' = settleCount2,
    deadline' = true,
    flightAtDeadline1' = inFlight1,
    flightAtDeadline2' = inFlight2,
  }

  action step = any {
    {
      nondet flag = oneOf(Set(true, false))
      configure(flag)
    },
    beginPrecheck,
    {
      nondet skip = oneOf(Set(true, false))
      finishPrecheck(skip)
    },
    readyWithoutPrecheck,
    {
      nondet job = oneOf(Set("j1", "j2"))
      nondet shardIndex = oneOf(Set(0, 1))
      startShard(job, shardIndex)
    },
    {
      nondet job = oneOf(Set("j1", "j2"))
      nondet shardIndex = oneOf(Set(0, 1))
      nondet outcome = oneOf(Set("Survived", "Killed", "Timeout", "RuntimeError"))
      completeShard(job, shardIndex, outcome)
    },
    stopAtDeadline,
  }

  val noDoubleSettle =
    settleCount1 >= 0 and settleCount1 <= 1 and
      settleCount2 >= 0 and settleCount2 <= 1
  val noShardDuringPrecheck =
    (phase1 == "checking" implies inFlight1 == 0) and
      (phase2 == "checking" implies inFlight2 == 0)
  val killMatrixCombinesAllNonTimeoutShards =
    ((allShards and settled1 and verdict1 != "Timeout" and
          verdict1 != "Precheck") implies countBits(seen1) == 2) and
      ((allShards and settled2 and verdict2 != "Timeout" and
          verdict2 != "Precheck") implies countBits(seen2) == 2)
  val deadlineOverrunAtMostInFlight =
    deadline implies
      (maskSubset(inFlight1, flightAtDeadline1) and
        maskSubset(inFlight2, flightAtDeadline2) and
        countBits(inFlight1) + countBits(inFlight2) <= 2)
  val allJobsSettledOrUnsettled =
    (phase1 == "settled" and phase2 == "settled") or
      (deadline and countBits(inFlight1) + countBits(inFlight2) == 0)
}
