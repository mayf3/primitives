import WorkbenchArtifact.Provisioning
import WorkbenchArtifact.HostingAndOps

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

end WorkbenchArtifact
