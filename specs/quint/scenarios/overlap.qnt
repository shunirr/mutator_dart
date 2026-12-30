module overlap {
  import run_clock.* from "../run_clock"

  action scenario = any {
    all { activeFiles == 0, endedFiles == 0, loadFile },
    all { activeFiles == 1, remaining == budget, tickExecuting },
    all { activeFiles == 1, remaining != budget, endedFiles == 0, loadFile },
    all { activeFiles == 2, finishFile },
    all { endedFiles == 1, tickExecuting },
  }
}
