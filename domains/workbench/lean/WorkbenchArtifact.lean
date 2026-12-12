import PrimitiveCore.EvidenceJoin
import WorkbenchArtifact.Provisioning
import WorkbenchArtifact.HostingAndOps
import WorkbenchArtifact.Production

namespace WorkbenchArtifact

/- Workbench Artifact Contract V0.1 — finite model.
   Model-level only. No claim of code refinement or runtime verification. -/

structure Digest where
  value : Nat
deriving DecidableEq, Repr

structure ArtifactId where
  value : Nat
deriving DecidableEq, Repr

structure Locator where
  path : String
deriving DecidableEq, Repr

structure ArtifactVersion where
  artifact : ArtifactId
  version : Nat
  digest : Digest
  locator : Locator
deriving DecidableEq, Repr

structure Evidence where
  subject : ArtifactVersion
  result : Bool
deriving DecidableEq, Repr

structure Decision where
  subject : ArtifactVersion
  human : Bool
  approve : Bool
  actionDigest : Nat
deriving DecidableEq, Repr

def versionRef (v : ArtifactVersion) : ArtifactId × Nat := (v.artifact, v.version)

def evidenceApplies (e : Evidence) (v : ArtifactVersion) : Prop :=
  e.subject.artifact = v.artifact ∧
  e.subject.version = v.version ∧
  e.subject.digest = v.digest ∧
  e.result = true

def decisionApplies (d : Decision) (v : ArtifactVersion) : Prop :=
  d.subject.artifact = v.artifact ∧
  d.subject.version = v.version ∧
  d.subject.digest = v.digest ∧
  d.human = true ∧
  d.approve = true

def decisionAppliesFor (d : Decision) (v : ArtifactVersion) (action : Nat) : Prop :=
  decisionApplies d v ∧ d.actionDigest = action

theorem rename_preserves_artifact_id (v : ArtifactVersion) (l : Locator) :
    ({ v with locator := l } : ArtifactVersion).artifact = v.artifact := rfl

theorem rename_preserves_digest (v : ArtifactVersion) (l : Locator) :
    ({ v with locator := l } : ArtifactVersion).digest = v.digest := rfl

theorem same_digest_two_artifacts (d : Digest) (a b : ArtifactId) :
    ∃ v1 v2 : ArtifactVersion,
      v1.artifact = a ∧ v2.artifact = b ∧ v1.digest = d ∧ v2.digest = d := by
  refine ⟨⟨a, 1, d, ⟨"a"⟩⟩, ⟨b, 1, d, ⟨"b"⟩⟩, rfl, rfl, rfl, rfl⟩

theorem version_ref_exact (v : ArtifactVersion) :
    versionRef v = (v.artifact, v.version) := rfl

theorem stale_evidence_not_applicable (e : Evidence) (v : ArtifactVersion)
    (h : e.subject.version ≠ v.version) : ¬ evidenceApplies e v := by
  intro hx
  exact h hx.2.1

theorem digest_mismatch_blocks_acceptance (e : Evidence) (v : ArtifactVersion)
    (h : e.subject.digest ≠ v.digest) : ¬ evidenceApplies e v := by
  intro hx
  exact h hx.2.2.1

theorem nonhuman_decision_not_applicable (d : Decision) (v : ArtifactVersion)
    (h : d.human = false) : ¬ decisionApplies d v := by
  intro hx
  simp [decisionApplies, h] at hx

theorem decision_version_bound (d : Decision) (v : ArtifactVersion)
    (h : d.subject.version ≠ v.version) : ¬ decisionApplies d v := by
  intro hx
  exact h hx.2.1

theorem applied_evidence_matches_subject (e : Evidence) (v : ArtifactVersion)
    (h : evidenceApplies e v) : e.subject.digest = v.digest := h.2.2.1

theorem applied_decision_matches_subject (d : Decision) (v : ArtifactVersion)
    (h : decisionApplies d v) : d.subject.digest = v.digest := h.2.2.1

theorem action_digest_mismatch_not_applicable (d : Decision) (v : ArtifactVersion) (action : Nat)
    (h : d.actionDigest ≠ action) : ¬ decisionAppliesFor d v action := by
  intro hx
  exact h hx.2

/- Technical gate profile for supplied technical evidence. Missing IDs remain none.
   The empty-list policy is kept explicit. Content verification, canonicalization,
   full digest equality, ID resolution and dependency freshness remain caller duties.
   Other gates are out of scope. -/
structure TechSample where
  ev : Evidence
  digestOK : Bool
  levelOK : Bool
  dependenciesOK : Bool

def techCheckOne (v : ArtifactVersion) : Option TechSample → Bool
  | none => false
  | some s =>
    decide (s.ev.subject.artifact = v.artifact) &&
    decide (s.ev.subject.version = v.version) &&
    decide (s.ev.subject.digest = v.digest) && s.ev.result &&
    s.digestOK && s.levelOK && s.dependenciesOK

def techAcceptable (v : ArtifactVersion) (entry : Option TechSample) : Prop :=
  ∃ s : TechSample, entry = some s ∧ evidenceApplies s.ev v ∧
    s.digestOK = true ∧ s.levelOK = true ∧ s.dependenciesOK = true

theorem tech_check_one_exact (v : ArtifactVersion) (x : Option TechSample) :
    techCheckOne v x = true ↔ techAcceptable v x := by
  cases x <;> simp [techCheckOne, techAcceptable, evidenceApplies, and_assoc]

def techCheck (v : ArtifactVersion) (contentOK requireEvidence : Bool)
    (entries : List (Option TechSample)) : Bool :=
  contentOK && (!requireEvidence || !entries.isEmpty) && entries.all (techCheckOne v)

theorem tech_check_exact (v : ArtifactVersion) (ok required : Bool)
    (xs : List (Option TechSample)) :
    techCheck v ok required xs = true ↔
    ok = true ∧ (required = true → xs ≠ []) ∧ ∀ x ∈ xs, techAcceptable v x := by
  cases required <;> cases xs <;>
    simp [techCheck, List.all_eq_true, tech_check_one_exact, and_assoc]

theorem stale_blocks_even_with_other_passes (v : ArtifactVersion) (s : TechSample)
    (ok req : Bool) (xs : List (Option TechSample)) (mem : some s ∈ xs)
    (stale : s.ev.subject.version ≠ v.version) :
    techCheck v ok req xs ≠ true := by
  intro passes
  obtain ⟨other, eq, applies, _⟩ := ((tech_check_exact v ok req xs).mp passes).2.2 _ mem
  cases eq
  exact stale_evidence_not_applicable _ _ stale applies

theorem current_evidence_positive (v : ArtifactVersion) :
    techCheck v true true [some ⟨⟨v, true⟩, true, true, true⟩] = true := by
  simp [techCheck, techCheckOne]

/-- A location-independent version key. Canonical bytes, identifier uniqueness
and immutable version storage are duties of the adopting system. -/
abbrev Pin := ArtifactId × Nat × Digest

def pin (v : ArtifactVersion) : Pin := (v.artifact, v.version, v.digest)

theorem pin_ignores_rename (v : ArtifactVersion) (loc : Locator) :
    pin { v with locator := loc } = pin v := rfl

/-- For this technical predicate it is safe to join on the version pin,
regardless of how the candidate was selected. The locator can change. -/
theorem pin_join_exact (candidate : ArtifactVersion → Prop) (e : Evidence) :
    PrimitiveCore.EvidenceJoin.ByKey pin candidate (evidenceApplies e) ↔
      PrimitiveCore.EvidenceJoin.Same candidate (evidenceApplies e) := by
  apply (PrimitiveCore.EvidenceJoin.exact_iff pin (evidenceApplies e)).mpr _ candidate
  apply (PrimitiveCore.Abstraction.fiberConstant_iff_factorsThrough ..).mp
  intro a b same
  simp only [pin, Prod.mk.injEq] at same
  simp only [evidenceApplies, same.1, same.2.1, same.2.2]

/-- A byte-identical artifact from another commission can have another ID.
Using just the digest for this technical predicate permits a false match. -/
theorem digest_join_not_exact (a b : ArtifactVersion) (same : a.digest = b.digest)
    (different : a.artifact ≠ b.artifact) :
    PrimitiveCore.EvidenceJoin.ByKey ArtifactVersion.digest (fun v => v = a)
        (evidenceApplies ⟨b, true⟩) ∧
    ¬ PrimitiveCore.EvidenceJoin.Same (fun v => v = a) (evidenceApplies ⟨b, true⟩) := by
  refine ⟨⟨a, rfl, b, same.symm, rfl, rfl, rfl, rfl⟩, ?_⟩
  rintro ⟨v, rfl, applies⟩
  exact different applies.1.symm

/-- Optional composite gate for a commissioned production. Existing technical
users still call techCheck alone. No release permission follows. -/
def commissionCheck (v : ArtifactVersion) (ok req : Bool) (xs : List (Option TechSample))
    (w : Production.Work Pin) (log : Production.Records Pin) : Bool :=
  techCheck v ok req xs && Production.check w (pin v) log

theorem commission_exact (v : ArtifactVersion) (ok req : Bool) (xs : List (Option TechSample))
    (w : Production.Work Pin) (log : Production.Records Pin) :
    commissionCheck v ok req xs w log = true ↔
      (ok = true ∧ (req = true → xs ≠ []) ∧ ∀ x ∈ xs, techAcceptable v x) ∧
      Production.Approved w (pin v) log := by
  rw [commissionCheck, Bool.and_eq_true, tech_check_exact, Production.check_iff]

theorem technical_pass_without_producer (v : ArtifactVersion) (w : Production.Work Pin) :
    let xs := [some (TechSample.mk ⟨v, true⟩ true true true)]
    techCheck v true true xs = true ∧
      commissionCheck v true true xs w ⟨[], [], []⟩ = false := by
  exact ⟨current_evidence_positive v, by simp [commissionCheck, Production.check]⟩

end WorkbenchArtifact
