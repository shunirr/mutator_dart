------------------------------- MODULE RunClock -------------------------------
EXTENDS Naturals, FiniteSets, TLC

CONSTANTS Budget, StallBudget, LoadLimit, FileCount, CountLoading
ASSUME Budget \in Nat
ASSUME StallBudget \in Nat
ASSUME LoadLimit \in Nat
ASSUME FileCount \in Nat
ASSUME CountLoading \in BOOLEAN

VARIABLES loading, activeFiles, endedFiles, remaining, stallRemaining,
          loadTicks, budgetAtLoad, expired, expiryCount
vars == <<loading, activeFiles, endedFiles, remaining, stallRemaining,
          loadTicks, budgetAtLoad, expired, expiryCount>>

Init ==
  /\ loading = TRUE
  /\ activeFiles = 0
  /\ endedFiles = 0
  /\ remaining = Budget
  /\ stallRemaining = StallBudget
  /\ loadTicks = 0
  /\ budgetAtLoad = Budget
  /\ expired = FALSE
  /\ expiryCount = 0

LoadFile ==
  /\ loading
  /\ activeFiles' = activeFiles + 1
  /\ loading' = FALSE
  /\ loadTicks' = 0
  /\ UNCHANGED <<endedFiles, remaining, stallRemaining, budgetAtLoad,
                  expired, expiryCount>>

FinishFile ==
  /\ ~loading
  /\ activeFiles > 0
  /\ activeFiles' = activeFiles - 1
  /\ endedFiles' = endedFiles + 1
  /\ IF activeFiles = 1 /\ endedFiles + 1 < FileCount
        THEN /\ loading' = TRUE
             /\ budgetAtLoad' = remaining
             /\ loadTicks' = 0
        ELSE UNCHANGED <<loading, budgetAtLoad, loadTicks>>
  /\ UNCHANGED <<remaining, stallRemaining, expired, expiryCount>>

Progress ==
  /\ ~loading
  /\ ~expired
  /\ stallRemaining' = StallBudget
  /\ UNCHANGED <<loading, activeFiles, endedFiles, remaining, loadTicks,
                  budgetAtLoad, expired, expiryCount>>

TickLoading ==
  /\ ~expired
  /\ loading
  /\ loadTicks' = loadTicks + 1
  /\ IF CountLoading
        THEN /\ remaining' = IF remaining = 0 THEN 0 ELSE remaining - 1
             /\ stallRemaining' = IF stallRemaining = 0 THEN 0 ELSE stallRemaining - 1
             /\ UNCHANGED <<loading, activeFiles, endedFiles, budgetAtLoad>>
             /\ IF remaining <= 1 \/ stallRemaining <= 1
                   THEN /\ expired' = TRUE
                        /\ expiryCount' = expiryCount + 1
                   ELSE UNCHANGED <<expired, expiryCount>>
        ELSE /\ UNCHANGED <<loading, activeFiles, endedFiles, remaining,
                             stallRemaining, budgetAtLoad>>
             /\ IF loadTicks + 1 >= LoadLimit
                   THEN /\ expired' = TRUE
                        /\ expiryCount' = expiryCount + 1
                   ELSE UNCHANGED <<expired, expiryCount>>

TickExecuting ==
  /\ ~expired
  /\ ~loading
  /\ remaining' = IF remaining = 0 THEN 0 ELSE remaining - 1
  /\ stallRemaining' = IF stallRemaining = 0 THEN 0 ELSE stallRemaining - 1
  /\ UNCHANGED <<loading, activeFiles, endedFiles, loadTicks, budgetAtLoad>>
  /\ IF remaining <= 1 \/ stallRemaining <= 1
        THEN /\ expired' = TRUE
             /\ expiryCount' = expiryCount + 1
        ELSE UNCHANGED <<expired, expiryCount>>

Next == LoadFile \/ FinishFile \/ Progress \/ TickLoading \/ TickExecuting
  \/ (expired /\ UNCHANGED vars)

PausedWhileLoading == ~CountLoading => (loading => remaining = budgetAtLoad)
NoNegativeBudget == remaining \in 0..Budget /\ stallRemaining \in 0..StallBudget
AtMostOneExpiry == expiryCount \in 0..1

Spec == Init /\ [][Next]_vars /\ WF_vars(Next)

=============================================================================
