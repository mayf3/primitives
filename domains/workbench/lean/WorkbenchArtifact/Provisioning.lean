/-!
Workbench provisioning contract — finite algebraic slice (Lean 4.19, no
imports, no external dependencies).

Five properties of the domain-workbench provisioning pipeline, at the
model level only (no code refinement, no runtime verification claim):

1. `thin_control_plane` — a Workflow migration payload carries references,
   digests and bounded metadata only, and its encoded size stays under the
   bound Lmax. The payload type has no body field by construction, so a
   large document or Base64 blob cannot enter the control plane at all.
2. `provision_idempotent_unique` — per-domain derivation from a fixed base
   generation is idempotent, converges to the single canonical workbench
   for the domain, binds the workbench to the spec's domain, and repeated
   triggers change the budget by zero.
3. `kernel_invariant_preservation` — deriving from a base that satisfies
   the kernel invariant (intra-zone-only access, fail-closed default,
   capability confinement), given a well-typed domain spec, yields a
   policy that still satisfies the kernel invariant; an ill-typed spec is
   a genuine counterexample.
4. `artifact_exchange_soundness` — a by-reference cross-workspace read
   returns Ok only when the body is non-empty, originates from the
   declared source root, is unexpired, and its recomputed digest equals
   the declared digest; each of the four failure classes is rejected with
   its own verdict, and a fully valid exchange is accepted.
5. `git_backed_deployment` — allowing a unit into running state (a
   workbench, a Workflow definition, a governance rule) requires its
   digest to resolve to a commit that is merged into main and build
   verified; orphan, unmerged and unverified digests are refused.

Honest boundary: SHA-256, canonical serialization, real git history and
live budgets are modeled by abstract Nat/List placeholders. This module
proves properties of the abstract model, not of any concrete
implementation.
-/

namespace WorkbenchArtifact.Provisioning

abbrev DomainId := Nat
abbrev Digest := Nat
abbrev RootId := Nat
abbrev CommitId := Nat

/-! ## 1. Thin control plane -/

/-- Workflow migration payload: artifact references, content digests and a
    bounded metadata block. There is no body field by construction, so a
    payload cannot carry a large document or Base64 blob. -/
structure MigrationPayload where
  artifactRefs : List RootId
  digests : List Digest
  metadataBytes : Nat
deriving DecidableEq, Repr

/-- Encoded control-plane size: one word per reference, one per digest,
    plus the metadata block. -/
def payloadBytes (p : MigrationPayload) : Nat :=
  p.artifactRefs.length + p.digests.length + p.metadataBytes

/-- The control plane is thin: a payload whose metadata block plus index
    words fit under Lmax encodes under Lmax. -/
theorem thin_control_plane (Lmax : Nat) (p : MigrationPayload)
    (h : p.metadataBytes + p.artifactRefs.length + p.digests.length ≤ Lmax) :
    payloadBytes p ≤ Lmax := by
  simp only [payloadBytes]
  omega

/-- Negative control: inlining a body larger than the bound into the
    metadata slot breaks thinness — large bodies must travel by reference,
    never inside the payload. -/
theorem ce_body_inline_breaks_thinness (Lmax : Nat) (refs : List RootId)
    (ds : List Digest) (body : Nat) (hbig : Lmax < body) :
    Lmax < payloadBytes ⟨refs, ds, body⟩ := by
  simp only [payloadBytes]
  omega

/-! ## 2. Idempotent, unique, domain-bound provisioning -/

/-- Normalized domain specification: one owning domain plus the capability
    list it requests. -/
structure DomainSpec where
  domain : DomainId
  requestedCaps : List Nat
deriving DecidableEq, Repr

/-- A derived workbench instance: owning domain, base generation it was
    derived from, and its capability set. -/
structure Workbench where
  domain : DomainId
  baseGen : Nat
  caps : List Nat
deriving DecidableEq, Repr

/-- Deterministic per-domain derivation from a fixed base generation. -/
def derive (baseGen : Nat) (s : DomainSpec) : Workbench :=
  { domain := s.domain, baseGen := baseGen, caps := s.requestedCaps }

theorem derive_binds_domain (baseGen : Nat) (s : DomainSpec) :
    (derive baseGen s).domain = s.domain := rfl

/-- Provisioning state: the current workbench (if any) plus the spent
    budget. -/
structure ProvisionState where
  current : Option Workbench
  budget : Nat
deriving DecidableEq, Repr

/-- Provision the domain workbench for `s` from base generation `baseGen`.
    The first trigger creates the workbench at unit cost; a trigger on the
    already-derived workbench is a no-op. -/
def provision (baseGen : Nat) (s : DomainSpec) (st : ProvisionState) : ProvisionState :=
  if st.current = some (derive baseGen s) then st
  else ⟨some (derive baseGen s), st.budget + 1⟩

theorem provision_eq (baseGen : Nat) (s : DomainSpec) (st : ProvisionState) :
    provision baseGen s st =
      if st.current = some (derive baseGen s) then st
      else ⟨some (derive baseGen s), st.budget + 1⟩ := rfl

/-- Provisioning converges: after any trigger the current workbench is
    exactly the canonical derived workbench. -/
theorem provision_current (baseGen : Nat) (s : DomainSpec) (st : ProvisionState) :
    (provision baseGen s st).current = some (derive baseGen s) := by
  rw [provision_eq]
  split
  · assumption
  · rfl

/-- Provisioning is idempotent. -/
theorem provision_idempotent (baseGen : Nat) (s : DomainSpec) (st : ProvisionState) :
    provision baseGen s (provision baseGen s st) = provision baseGen s st := by
  rw [provision_eq, provision_current]
  simp

/-- Repeated triggers are budget-neutral. -/
theorem provision_repeat_budget_neutral (baseGen : Nat) (s : DomainSpec)
    (st : ProvisionState) :
    (provision baseGen s (provision baseGen s st)).budget
      = (provision baseGen s st).budget :=
  congrArg ProvisionState.budget (provision_idempotent baseGen s st)

/-- Combined provisioning contract: idempotent, converging to the single
    canonical domain workbench, and budget-neutral on repeats. -/
theorem provision_idempotent_unique (baseGen : Nat) (s : DomainSpec)
    (st : ProvisionState) :
    provision baseGen s (provision baseGen s st) = provision baseGen s st ∧
    (provision baseGen s st).current = some (derive baseGen s) ∧
    (provision baseGen s (provision baseGen s st)).budget
      = (provision baseGen s st).budget :=
  ⟨provision_idempotent baseGen s st, provision_current baseGen s st,
    provision_repeat_budget_neutral baseGen s st⟩

/-- Negative control: a provisioning that re-creates the workbench on every
    trigger keeps charging the budget and is not idempotent. -/
def provisionRecurring (baseGen : Nat) (s : DomainSpec) (st : ProvisionState) :
    ProvisionState :=
  ⟨some (derive baseGen s), st.budget + 1⟩

theorem ce_recurring_provision_not_idempotent (baseGen : Nat) (s : DomainSpec)
    (st : ProvisionState) :
    provisionRecurring baseGen s (provisionRecurring baseGen s st)
      ≠ provisionRecurring baseGen s st := by
  intro h
  have hb := congrArg ProvisionState.budget h
  simp only [provisionRecurring] at hb
  omega

/-! ## 3. Kernel invariant preservation -/

/-- A workbench policy: the owning domain, the zone access matrix, the
    default authorization and the granted capability set. -/
structure WorkbenchPolicy where
  owner : Option DomainId
  access : DomainId → DomainId → Bool
  defaultAllow : Bool
  grantedCaps : List Nat

/-- The universal base image: capability inventory plus its policy. -/
structure BaseImage where
  caps : List Nat
  policy : WorkbenchPolicy

/-- Kernel invariant on a policy, relative to the base capability
    inventory: every access edge is intra-zone (cross-zone isolation), the
    default authorization is deny (fail-closed), and granted capabilities
    stay inside the base inventory. -/
def KernelInvariant (caps : List Nat) (w : WorkbenchPolicy) : Prop :=
  (∀ a b, w.access a b = true → a = b) ∧
    w.defaultAllow = false ∧ ∀ c, c ∈ w.grantedCaps → c ∈ caps

/-- A domain spec is well-typed for a base when every requested capability
    exists in the base inventory. -/
def WellTyped (w0 : BaseImage) (s : DomainSpec) : Prop :=
  ∀ c, c ∈ s.requestedCaps → c ∈ w0.caps

/-- Derive the domain workbench policy: the spec's domain becomes the
    single owner, base access is preserved only inside that domain, the
    default stays deny, and granted capabilities are exactly the requested
    set. -/
def derivePolicy (w0 : BaseImage) (s : DomainSpec) : WorkbenchPolicy :=
  { owner := some s.domain
    access := fun a b => (a == s.domain) && w0.policy.access a b
    defaultAllow := false
    grantedCaps := s.requestedCaps }

theorem derive_binds_owner (w0 : BaseImage) (s : DomainSpec) :
    (derivePolicy w0 s).owner = some s.domain := rfl

/-- Kernel invariance is preserved by derivation: from a base satisfying
    the kernel invariant and a well-typed spec, the derived policy still
    satisfies the kernel invariant. -/
theorem kernel_invariant_preservation (w0 : BaseImage) (s : DomainSpec)
    (hk : KernelInvariant w0.caps w0.policy) (ht : WellTyped w0 s) :
    KernelInvariant w0.caps (derivePolicy w0 s) := by
  refine ⟨?_, rfl, ?_⟩
  · intro a b hab
    simp [derivePolicy] at hab
    exact hk.1 a b hab.2
  · exact ht

/-- Negative control: an ill-typed spec requesting a capability outside the
    base inventory derives a policy violating the kernel invariant, so the
    well-typedness precondition is load-bearing. -/
theorem ce_illtyped_derive_violates_kernel (w0 : BaseImage) (s : DomainSpec)
    (hc : ∃ c, c ∈ s.requestedCaps ∧ c ∉ w0.caps) :
    ¬ KernelInvariant w0.caps (derivePolicy w0 s) := by
  intro h
  obtain ⟨c, hcIn, hcOut⟩ := hc
  exact hcOut (h.2.2 c hcIn)

/-! ## 4. By-reference artifact exchange -/

/-- Cross-workspace by-reference exchange request: the declared source root
    instance, the requested version and the expected content digest. -/
structure ExchangeRequest where
  declaredRoot : RootId
  version : Nat
  expectedDigest : Digest
deriving DecidableEq, Repr

/-- The body fetched through the reference: its source root instance, byte
    size and the digest recomputed from the received bytes. -/
structure ExchangeBody where
  sourceRoot : RootId
  bytes : Nat
  recomputedDigest : Digest
deriving DecidableEq, Repr

/-- Exchange verdict: Ok, or one verdict per failure class. -/
inductive ExchangeVerdict where
  | ok (body : ExchangeBody)
  | rejectEmpty
  | rejectRootMismatch
  | rejectExpired
  | rejectDigestMismatch
deriving DecidableEq, Repr

/-- The by-reference read gate. Ok is returned only when all four
    preconditions hold: non-empty body, source root matching the declared
    root, unexpired version window, and recomputed digest equal to the
    declared digest. Each failure class has its own rejection verdict. -/
def exchangeGate (req : ExchangeRequest) (body : ExchangeBody) (now expiry : Nat) :
    ExchangeVerdict :=
  if body.bytes = 0 then .rejectEmpty
  else if body.sourceRoot ≠ req.declaredRoot then .rejectRootMismatch
  else if expiry ≤ now then .rejectExpired
  else if body.recomputedDigest ≠ req.expectedDigest then .rejectDigestMismatch
  else .ok body

/-- Exchange soundness: whenever the gate returns Ok, the body is
    non-empty, originates from the declared source root, is unexpired, and
    its recomputed digest equals the declared digest. -/
theorem artifact_exchange_soundness (req : ExchangeRequest) (body : ExchangeBody)
    (now expiry : Nat)
    (h : exchangeGate req body now expiry = ExchangeVerdict.ok body) :
    body.bytes > 0 ∧ body.sourceRoot = req.declaredRoot ∧
      now < expiry ∧ body.recomputedDigest = req.expectedDigest := by
  simp only [exchangeGate] at h
  split at h
  · simp at h
  · split at h
    · simp at h
    · split at h
      · simp at h
      · split at h
        · simp at h
        · rename_i h1 h2 h3 h4
          exact ⟨Nat.pos_of_ne_zero h1, Classical.byContradiction h2,
            Nat.not_le.mp h3, Classical.byContradiction h4⟩

/-- Exchange completeness: a body satisfying all four preconditions passes
    the gate. -/
theorem artifact_exchange_completeness (req : ExchangeRequest) (body : ExchangeBody)
    (now expiry : Nat)
    (h1 : ¬(body.bytes = 0))
    (h2 : ¬(body.sourceRoot ≠ req.declaredRoot))
    (h3 : ¬(expiry ≤ now))
    (h4 : ¬(body.recomputedDigest ≠ req.expectedDigest)) :
    exchangeGate req body now expiry = ExchangeVerdict.ok body := by
  simp only [exchangeGate, if_neg h1, if_neg h2, if_neg h3, if_neg h4]

theorem ce_empty_body_rejected (req : ExchangeRequest) (body : ExchangeBody)
    (now expiry : Nat) (h : body.bytes = 0) :
    exchangeGate req body now expiry = ExchangeVerdict.rejectEmpty := by
  simp only [exchangeGate, if_pos h]

theorem ce_root_mismatch_rejected (req : ExchangeRequest) (body : ExchangeBody)
    (now expiry : Nat) (h1 : body.bytes > 0)
    (h2 : body.sourceRoot ≠ req.declaredRoot) :
    exchangeGate req body now expiry = ExchangeVerdict.rejectRootMismatch := by
  simp only [exchangeGate, if_neg (show ¬(body.bytes = 0) by omega), if_pos h2]

theorem ce_version_expired_rejected (req : ExchangeRequest) (body : ExchangeBody)
    (now expiry : Nat) (h1 : body.bytes > 0)
    (h2 : body.sourceRoot = req.declaredRoot) (h3 : expiry ≤ now) :
    exchangeGate req body now expiry = ExchangeVerdict.rejectExpired := by
  simp only [exchangeGate,
    if_neg (show ¬(body.bytes = 0) by omega),
    if_neg (show ¬(body.sourceRoot ≠ req.declaredRoot) by rw [h2]; exact fun x => x rfl),
    if_pos h3]

theorem ce_digest_mismatch_rejected (req : ExchangeRequest) (body : ExchangeBody)
    (now expiry : Nat) (h1 : body.bytes > 0)
    (h2 : body.sourceRoot = req.declaredRoot) (h3 : now < expiry)
    (h4 : body.recomputedDigest ≠ req.expectedDigest) :
    exchangeGate req body now expiry = ExchangeVerdict.rejectDigestMismatch := by
  simp only [exchangeGate,
    if_neg (show ¬(body.bytes = 0) by omega),
    if_neg (show ¬(body.sourceRoot ≠ req.declaredRoot) by rw [h2]; exact fun x => x rfl),
    if_neg (show ¬(expiry ≤ now) by omega),
    if_pos h4]

/-! ## 5. Git-backed deployment -/

/-- A commit known to the deployment pipeline: whether it is merged into
    main and whether its build verification passed. -/
structure Commit where
  id : CommitId
  onMain : Bool
  buildVerified : Bool
  digest : Digest
deriving DecidableEq, Repr

/-- A unit in running position: a workbench, a Workflow definition or a
    governance rule, pinned by its content digest. -/
structure DeployedUnit where
  unitId : Nat
  digest : Digest
deriving DecidableEq, Repr

/-- A unit is git-backed when its digest resolves to a commit that is
    merged into main and build verified. -/
def GitBacked (commits : List Commit) (u : DeployedUnit) : Prop :=
  ∃ c ∈ commits, c.digest = u.digest ∧ c.onMain = true ∧ c.buildVerified = true

/-- Deploy gate: allow a unit into running position only when its digest
    resolves to a main-merged, build-verified commit. -/
def deployAllowed (commits : List Commit) (u : DeployedUnit) : Bool :=
  commits.any fun c => (c.digest == u.digest) && c.onMain && c.buildVerified

/-- No orphan state in running position: every allowed unit is git-backed. -/
theorem git_backed_deployment (commits : List Commit) (u : DeployedUnit)
    (h : deployAllowed commits u = true) :
    GitBacked commits u := by
  simp only [deployAllowed] at h
  rw [List.any_eq_true] at h
  obtain ⟨c, hc, hv⟩ := h
  simp at hv
  exact ⟨c, hc, hv.1.1, hv.1.2, hv.2⟩

/-- Witness: a unit backed by a main-merged, build-verified commit is
    allowed even when another commit shares the digest without being
    merged — resolution requires at least one good commit, not all. -/
theorem deploy_main_verified_witness :
    deployAllowed [⟨11, true, true, 700⟩, ⟨12, false, true, 700⟩] ⟨42, 700⟩ = true := by
  decide

/-- Negative control: a unit whose digest matches no commit is refused. -/
theorem ce_orphan_unit_refused (u : DeployedUnit) (commits : List Commit)
    (h : ∀ c ∈ commits, c.digest ≠ u.digest) :
    deployAllowed commits u = false := by
  cases hb : deployAllowed commits u with
  | false => rfl
  | true =>
    exfalso
    obtain ⟨c, hc, hd, _, _⟩ := git_backed_deployment commits u hb
    exact h c hc hd

/-- Negative control: a unit whose only digest match is an unmerged commit
    is refused. -/
theorem ce_unmerged_commit_refused (u : DeployedUnit) (commits : List Commit)
    (h : ∀ c ∈ commits, c.digest = u.digest → c.onMain = false) :
    deployAllowed commits u = false := by
  cases hb : deployAllowed commits u with
  | false => rfl
  | true =>
    exfalso
    obtain ⟨c, hc, hd, hm, _⟩ := git_backed_deployment commits u hb
    have hbad := h c hc hd
    rw [hm] at hbad
    simp at hbad

/-- Negative control: a unit whose only digest match is a commit that has
    not passed build verification is refused. -/
theorem ce_unverified_commit_refused (u : DeployedUnit) (commits : List Commit)
    (h : ∀ c ∈ commits, c.digest = u.digest → c.buildVerified = false) :
    deployAllowed commits u = false := by
  cases hb : deployAllowed commits u with
  | false => rfl
  | true =>
    exfalso
    obtain ⟨c, hc, hd, _, hv⟩ := git_backed_deployment commits u hb
    have hbad := h c hc hd
    rw [hv] at hbad
    simp at hbad

/-- With the same expected digest and expiry, the gate alone cannot distinguish versions. -/
theorem exchange_version_unobserved (req : ExchangeRequest)
    (body : ExchangeBody) (now expiry ver : Nat) :
    exchangeGate { req with version := ver } body now expiry =
      exchangeGate req body now expiry := rfl

end WorkbenchArtifact.Provisioning
