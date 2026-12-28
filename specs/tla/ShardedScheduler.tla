--------------------------- MODULE ShardedScheduler ---------------------------
EXTENDS Naturals, FiniteSets, TLC

CONSTANTS Jobs, Shards, Workers, PrecheckJobs, AllShards, Outcomes
ASSUME Workers \in Nat \ {0}
ASSUME PrecheckJobs \subseteq Jobs
ASSUME Outcomes = {"Survived", "Killed", "Timeout", "RuntimeError"}

VARIABLES phase, nextShard, started, inFlight, seen, verdict, settled,
          settleCount, deadline, flightAtDeadline
vars == <<phase, nextShard, started, inFlight, seen, verdict, settled,
          settleCount, deadline, flightAtDeadline>>

Init ==
  /\ phase = [j \in Jobs |-> "pending"]
  /\ nextShard = [j \in Jobs |-> 1]
  /\ started = {}
  /\ inFlight = {}
  /\ seen = [j \in Jobs |-> {}]
  /\ verdict = [j \in Jobs |-> "None"]
  /\ settled = {}
  /\ settleCount = [j \in Jobs |-> 0]
  /\ deadline = FALSE
  /\ flightAtDeadline = {}

BeginPrecheck(j) ==
  /\ j \in Jobs
  /\ j \in PrecheckJobs
  /\ phase[j] = "pending"
  /\ phase' = [phase EXCEPT ![j] = "checking"]
  /\ UNCHANGED <<nextShard, started, inFlight, seen, verdict, settled,
                  settleCount, deadline, flightAtDeadline>>

FinishPrecheck(j, skip) ==
  /\ j \in Jobs
  /\ phase[j] = "checking"
  /\ IF skip
        THEN /\ phase' = [phase EXCEPT ![j] = "settled"]
             /\ settled' = settled \cup {j}
             /\ settleCount' = [settleCount EXCEPT ![j] = @ + 1]
             /\ verdict' = [verdict EXCEPT ![j] = "Precheck"]
        ELSE /\ phase' = [phase EXCEPT ![j] = "ready"]
             /\ UNCHANGED <<settled, settleCount, verdict>>
  /\ UNCHANGED <<nextShard, started, inFlight, seen, deadline,
                  flightAtDeadline>>

ReadyWithoutPrecheck(j) ==
  /\ j \in Jobs \ PrecheckJobs
  /\ phase[j] = "pending"
  /\ phase' = [phase EXCEPT ![j] = "ready"]
  /\ UNCHANGED <<nextShard, started, inFlight, seen, verdict, settled,
                  settleCount, deadline, flightAtDeadline>>

StartShard(j, s) ==
  /\ j \in Jobs
  /\ s \in Shards
  /\ phase[j] \in {"ready", "running"}
  /\ nextShard[j] <= Cardinality(Shards)
  /\ Cardinality({x \in Shards : <<j, x>> \in started}) = nextShard[j] - 1
  /\ <<j, s>> \notin started
  /\ Cardinality(inFlight) < Workers
  /\ ~deadline
  /\ started' = started \cup {<<j, s>>}
  /\ inFlight' = inFlight \cup {<<j, s>>}
  /\ nextShard' = [nextShard EXCEPT ![j] = @ + 1]
  /\ phase' = [phase EXCEPT ![j] = "running"]
  /\ UNCHANGED <<seen, verdict, settled, settleCount, deadline,
                  flightAtDeadline>>

CompleteShard(j, s, outcome) ==
  /\ <<j, s>> \in inFlight
  /\ outcome \in Outcomes
  /\ LET newSeen == IF phase[j] = "settled" THEN seen[j] ELSE seen[j] \cup {s}
         remainingForJob == {x \in inFlight : x[1] = j /\ x[2] # s}
         allObserved == Cardinality(newSeen) = Cardinality(Shards)
         decisive == IF AllShards THEN outcome = "Timeout"
                     ELSE outcome # "Survived"
         settlesNow == phase[j] # "settled" /\ (decisive \/ (allObserved /\ remainingForJob = {}))
         priorVerdict == verdict[j]
         matrixVerdict == IF priorVerdict = "Killed" \/ outcome = "Killed"
                             THEN "Killed"
                           ELSE IF priorVerdict = "RuntimeError" \/ outcome = "RuntimeError"
                             THEN "RuntimeError"
                           ELSE "Survived"
         finalVerdict == IF decisive THEN outcome
                         ELSE IF AllShards THEN matrixVerdict ELSE "Survived"
     IN
       /\ inFlight' = inFlight \ {<<j, s>>}
       /\ seen' = [seen EXCEPT ![j] = newSeen]
       /\ IF phase[j] = "settled"
             THEN UNCHANGED <<phase, settled, settleCount, verdict>>
             ELSE IF settlesNow
                    THEN /\ phase' = [phase EXCEPT ![j] = "settled"]
                         /\ settled' = settled \cup {j}
                         /\ settleCount' = [settleCount EXCEPT ![j] = @ + 1]
                         /\ verdict' = [verdict EXCEPT ![j] = finalVerdict]
                    ELSE /\ verdict' = [verdict EXCEPT ![j] = matrixVerdict]
                         /\ UNCHANGED <<phase, settled, settleCount>>
       /\ UNCHANGED <<nextShard, started, deadline, flightAtDeadline>>

StopAtDeadline ==
  /\ ~deadline
  /\ deadline' = TRUE
  /\ flightAtDeadline' = inFlight
  /\ UNCHANGED <<phase, nextShard, started, inFlight, seen, verdict,
                  settled, settleCount>>

AfterDeadline == deadline /\ UNCHANGED vars
CompleteAny ==
  \E j \in Jobs, s \in Shards, outcome \in Outcomes : CompleteShard(j, s, outcome)

Next ==
  \/ \E j \in Jobs : BeginPrecheck(j)
  \/ \E j \in Jobs, skip \in BOOLEAN : FinishPrecheck(j, skip)
  \/ \E j \in Jobs : ReadyWithoutPrecheck(j)
  \/ \E j \in Jobs, s \in Shards : StartShard(j, s)
  \/ CompleteAny
  \/ StopAtDeadline
  \/ AfterDeadline

NoDoubleSettle == \A j \in Jobs : settleCount[j] <= 1
NoShardDuringPrecheck ==
  \A j \in Jobs : phase[j] = "checking" => ~\E s \in Shards : <<j, s>> \in inFlight
KillMatrixCombinesAllNonTimeoutShards ==
  \A j \in settled : AllShards /\ verdict[j] # "Timeout" /\ verdict[j] # "Precheck"
    => Cardinality(seen[j]) = Cardinality(Shards)
DeadlineOverrunAtMostInFlight ==
  deadline => inFlight \subseteq flightAtDeadline /\ Cardinality(inFlight) <= Workers
AllJobsSettledOrUnsettled == <> (settled = Jobs \/ (deadline /\ inFlight = {}))

Spec == Init /\ [][Next]_vars /\ WF_vars(StopAtDeadline) /\ WF_vars(CompleteAny)

=============================================================================
