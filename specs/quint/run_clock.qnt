module run_clock {
  // A mutant's execution budget pauses while test files are still loading.
  // This mirrors RunClock in lib/src/exec/run_clock.dart with the TLC
  // constants Budget=3, StallBudget=2, LoadLimit=2, FileCount=2.
  pure val budget = 3
  pure val stallBudget = 2
  // RunClock clamps the load timeout to at least the total timeout.
  pure val loadLimit = 3
  pure val fileCount = 2

  var countLoading: bool
  var loading: bool
  var activeFiles: int
  var endedFiles: int
  var remaining: int
  var stallRemaining: int
  var loadTicks: int
  var budgetAtLoad: int
  var expired: bool
  var expiryCount: int

  action init = all {
    countLoading' = false,
    loading' = true,
    activeFiles' = 0,
    endedFiles' = 0,
    remaining' = budget,
    stallRemaining' = stallBudget,
    loadTicks' = 0,
    budgetAtLoad' = budget,
    expired' = false,
    expiryCount' = 0,
  }

  // The TLC model treats CountLoading as a constant. To cover both settings in
  // one deterministic qntgen machine, configure it once before loading starts.
  action configure(flag: bool): bool = all {
    not(expired),
    loading,
    activeFiles == 0,
    endedFiles == 0,
    loadTicks == 0,
    countLoading' = flag,
    loading' = loading,
    activeFiles' = activeFiles,
    endedFiles' = endedFiles,
    remaining' = remaining,
    stallRemaining' = stallRemaining,
    loadTicks' = loadTicks,
    budgetAtLoad' = budgetAtLoad,
    expired' = expired,
    expiryCount' = expiryCount,
  }

  action loadFile = all {
    not(expired),
    activeFiles + endedFiles < fileCount,
    countLoading' = countLoading,
    loading' = false,
    activeFiles' = activeFiles + 1,
    endedFiles' = endedFiles,
    remaining' = remaining,
    stallRemaining' = if (countLoading or not(loading)) stallRemaining else stallBudget,
    loadTicks' = 0,
    budgetAtLoad' = budgetAtLoad,
    expired' = expired,
    expiryCount' = expiryCount,
  }

  action finishFile = all {
    not(expired),
    not(loading),
    activeFiles > 0,
    countLoading' = countLoading,
    activeFiles' = activeFiles - 1,
    endedFiles' = endedFiles + 1,
    loading' = (activeFiles == 1 and endedFiles + 1 < fileCount),
    budgetAtLoad' = if (activeFiles == 1 and endedFiles + 1 < fileCount)
      remaining
      else budgetAtLoad,
    loadTicks' = if (activeFiles == 1 and endedFiles + 1 < fileCount)
      0
      else loadTicks,
    remaining' = remaining,
    stallRemaining' = stallRemaining,
    expired' = expired,
    expiryCount' = expiryCount,
  }

  action progress = all {
    not(expired),
    not(loading),
    countLoading' = countLoading,
    loading' = loading,
    activeFiles' = activeFiles,
    endedFiles' = endedFiles,
    remaining' = remaining,
    stallRemaining' = stallBudget,
    loadTicks' = loadTicks,
    budgetAtLoad' = budgetAtLoad,
    expired' = expired,
    expiryCount' = expiryCount,
  }

  action tickLoading = {
    val willExpire = if (countLoading)
      (remaining <= 1 or stallRemaining <= 1)
      else (loadTicks + 1 >= loadLimit)
    all {
      not(expired),
      loading,
      countLoading' = countLoading,
      loading' = loading,
      activeFiles' = activeFiles,
      endedFiles' = endedFiles,
      loadTicks' = loadTicks + 1,
      remaining' = if (countLoading)
        (if (remaining == 0) 0 else remaining - 1)
        else remaining,
      stallRemaining' = if (countLoading)
        (if (stallRemaining == 0) 0 else stallRemaining - 1)
        else stallRemaining,
      budgetAtLoad' = budgetAtLoad,
      expired' = willExpire,
      expiryCount' = if (willExpire) expiryCount + 1 else expiryCount,
    }
  }

  action tickExecuting = all {
    not(expired),
    not(loading),
    countLoading' = countLoading,
    loading' = loading,
    activeFiles' = activeFiles,
    endedFiles' = endedFiles,
    remaining' = if (remaining == 0) 0 else remaining - 1,
    stallRemaining' = if (stallRemaining == 0) 0 else stallRemaining - 1,
    loadTicks' = loadTicks,
    budgetAtLoad' = budgetAtLoad,
    expired' = (remaining <= 1 or stallRemaining <= 1),
    expiryCount' = if (remaining <= 1 or stallRemaining <= 1)
      expiryCount + 1
      else expiryCount,
  }

  action step = any {
    {
      nondet flag = oneOf(Set(true, false))
      configure(flag)
    },
    loadFile,
    finishFile,
    progress,
    tickLoading,
    tickExecuting,
  }

  val pausedWhileLoading = (not(countLoading) and loading) implies
    remaining == budgetAtLoad
  val noNegativeBudget =
    remaining >= 0 and remaining <= budget and
      stallRemaining >= 0 and stallRemaining <= stallBudget
  val atMostOneExpiry = expiryCount >= 0 and expiryCount <= 1
}
