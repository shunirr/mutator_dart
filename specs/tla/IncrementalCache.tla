---------------------------- MODULE IncrementalCache ----------------------------
EXTENDS Naturals, FiniteSets, TLC

CONSTANTS Keys, InputVersions

ExpectedFor(version) ==
  [k \in Keys |->
    IF version = "v1"
      THEN IF k = "k1" THEN "Survived" ELSE "Killed"
      ELSE IF k = "k1" THEN "Killed" ELSE "Survived"]

VARIABLES inputVersion, checkpoint, checkpointed, savedInput, result,
          reused, temporary, snapshot, snapshotInput, crashed, resumed
vars == <<inputVersion, checkpoint, checkpointed, savedInput, result,
          reused, temporary, snapshot, snapshotInput, crashed, resumed>>

Init ==
  /\ inputVersion \in InputVersions
  /\ checkpoint = [k \in Keys |-> "Survived"]
  /\ checkpointed = {}
  /\ savedInput = [k \in Keys |-> "None"]
  /\ result = [k \in {} |-> "Survived"]
  /\ reused = {}
  /\ temporary = [k \in {} |-> "Survived"]
  /\ snapshot = [k \in {} |-> "Survived"]
  /\ snapshotInput = "None"
  /\ crashed = FALSE
  /\ resumed = FALSE

Run(k) ==
  /\ k \in Keys
  /\ k \notin DOMAIN result
  /\ result' = result @@ [x \in {k} |-> ExpectedFor(inputVersion)[x]]
  /\ UNCHANGED <<inputVersion, checkpoint, checkpointed, savedInput, reused,
                  temporary, snapshot, snapshotInput, crashed, resumed>>

Save(k) ==
  /\ k \in DOMAIN result
  /\ checkpoint' = [checkpoint EXCEPT ![k] = result[k]]
  /\ checkpointed' = checkpointed \cup {k}
  /\ savedInput' = [savedInput EXCEPT ![k] = inputVersion]
  /\ UNCHANGED <<inputVersion, result, reused, temporary, snapshot,
                  snapshotInput, crashed, resumed>>

ChangeInput(version) ==
  /\ version \in InputVersions
  /\ version # inputVersion
  /\ inputVersion' = version
  /\ result' = [k \in {} |-> "Survived"]
  /\ reused' = {}
  /\ temporary' = [k \in {} |-> "Survived"]
  /\ crashed' = FALSE
  /\ resumed' = FALSE
  /\ UNCHANGED <<checkpoint, checkpointed, savedInput, snapshot, snapshotInput>>

Crash ==
  /\ ~crashed
  /\ result' = [k \in {} |-> "Survived"]
  /\ reused' = {}
  /\ temporary' = [k \in {} |-> "Survived"]
  /\ crashed' = TRUE
  /\ resumed' = FALSE
  /\ UNCHANGED <<inputVersion, checkpoint, checkpointed, savedInput,
                  snapshot, snapshotInput>>

Resume ==
  /\ crashed
  /\ result' = [k \in {x \in checkpointed : savedInput[x] = inputVersion}
                  |-> checkpoint[k]]
  /\ reused' = {x \in checkpointed : savedInput[x] = inputVersion}
  /\ resumed' = TRUE
  /\ crashed' = FALSE
  /\ UNCHANGED <<inputVersion, checkpoint, checkpointed, savedInput,
                  temporary, snapshot, snapshotInput>>

BuildTemporary ==
  /\ DOMAIN result = Keys
  /\ temporary' = result
  /\ UNCHANGED <<inputVersion, checkpoint, checkpointed, savedInput, result,
                  reused, snapshot, snapshotInput, crashed, resumed>>

Publish ==
  /\ DOMAIN temporary = Keys
  /\ temporary = ExpectedFor(inputVersion)
  /\ snapshot' = temporary
  /\ snapshotInput' = inputVersion
  /\ temporary' = [k \in {} |-> "Survived"]
  /\ UNCHANGED <<inputVersion, checkpoint, checkpointed, savedInput, result,
                  reused, crashed, resumed>>

Next ==
  \/ \E k \in Keys : Run(k)
  \/ \E k \in Keys : Save(k)
  \/ \E version \in InputVersions : ChangeInput(version)
  \/ Crash
  \/ Resume
  \/ BuildTemporary
  \/ Publish

NoStaleVerdictReuse ==
  \A k \in reused : savedInput[k] = inputVersion
CrashResumeEquivalence ==
  \A k \in DOMAIN result : result[k] = ExpectedFor(inputVersion)[k]
AtomicPublishConsistency ==
  snapshotInput = "None" \/ snapshot = ExpectedFor(snapshotInput)

Spec == Init /\ [][Next]_vars /\ WF_vars(Next)

=============================================================================
