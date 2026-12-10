/-!
Workbench hosting and IT operations contract — finite algebraic slice
(Lean 4.19, no imports, no external dependencies).

Models the two hosting modes of a domain workbench and its IT operations
ledger:

1. `zero_rogue_process` — `embeddedRoute` hosting opens zero new processes
   and ports and is always admissible, even against an empty IT ledger;
   `standaloneService` hosting is admissible only with an IT ledger
   approval entry and a port disjoint from the protected `CorePorts` set
   and all already-occupied service ports.
2. `route_and_subdir_injective` — with globally unique business keys in the
   domain registry, the derived `projects/{businessKey}` directory and the
   `/w/{businessKey}` route are injective: two registry rows with the same
   derived directory have the same business key and the same domain. The
   single-domain-owner binding stays intact under registration; a second
   owner on an existing domain is a genuine counterexample.
3. `it_registry_complete` — under the registration discipline (every ledger
   entry points at a real running workbench with matching spec digest and a
   main-merged commit; every running workbench has exactly one entry; and
   running identities are unique), any running workbench has exactly one
   ledger record bound to the main-merged truth.
4. `hosting_promotion_preserves_kernel` — promoting an
   `embeddedRoute + baseSubdir` workbench to `standaloneService +
   externalRepo` carries `workbenchId`, `domainId`, `domainOwnerAgentId`
   and the safety kernel (reference-only exchange, control-plane byte
   bound, fail-closed) over verbatim, and is refused on protected or
   occupied ports and without ledger approval.

Honest boundary: ports, digests and commits are Nat placeholders; the
ledger discipline is modeled as predicates on finite lists. No claim about
any concrete deployment, scheduler or reverse-proxy implementation.
-/

namespace WorkbenchArtifact.HostingAndOps

abbrev DomainId := Nat
abbrev AgentId := Nat
abbrev WorkbenchId := Nat
abbrev Digest := Nat
abbrev CommitId := Nat
abbrev Port := Nat
abbrev BusinessKey := Nat

/-! ## 1. Hosting modes, safety kernel and protected core ports -/

inductive HostingMode where
  | embeddedRoute
  | standaloneService
deriving DecidableEq, Repr

inductive RepoPlacement where
  | baseSubdir
  | externalRepo
deriving DecidableEq, Repr

/-- The immutable safety kernel carried by every hosted workbench. -/
structure SafetyKernel where
  referenceOnlyExchange : Bool
  controlPlaneMaxBytes : Nat
  failClosed : Bool
deriving DecidableEq, Repr

/-- Deployment-wide control-plane byte bound (matches the v9 policy). -/
def ControlPlaneBytesHardCap : Nat := 4096

def SoundKernel (k : SafetyKernel) : Prop :=
  k.referenceOnlyExchange = true
    ∧ k.controlPlaneMaxBytes ≤ ControlPlaneBytesHardCap
    ∧ k.failClosed = true

/-- A workbench in running hosting position. -/
structure HostedWorkbench where
  workbenchId : WorkbenchId
  domainId : DomainId
  domainOwnerAgentId : AgentId
  businessKey : BusinessKey
  specDigest : Digest
  gitCommit : CommitId
  gitOnMain : Bool
  mode : HostingMode
  placement : RepoPlacement
  allocatedPort : Option Port
  kernel : SafetyKernel
deriving DecidableEq, Repr

/-- Ports protected for the four core services; user workbenches may never
    bind them. -/
def CorePorts : List Port := [8788, 8795, 8989, 4001]

/-- Construct an embedded-route workbench: no port is allocated, the
    placement is the base repository subdirectory. -/
def mkEmbedded (id : WorkbenchId) (d : DomainId) (owner : AgentId)
    (bk : BusinessKey) (digest : Digest) (commit : CommitId)
    (k : SafetyKernel) : HostedWorkbench :=
  { workbenchId := id, domainId := d, domainOwnerAgentId := owner,
    businessKey := bk, specDigest := digest, gitCommit := commit,
    gitOnMain := true, mode := .embeddedRoute, placement := .baseSubdir,
    allocatedPort := none, kernel := k }

theorem mkEmbedded_allocates_no_port (id : WorkbenchId) (d : DomainId)
    (owner : AgentId) (bk : BusinessKey) (digest : Digest) (commit : CommitId)
    (k : SafetyKernel) :
    (mkEmbedded id d owner bk digest commit k).allocatedPort = none := rfl

theorem mkEmbedded_is_embedded (id : WorkbenchId) (d : DomainId)
    (owner : AgentId) (bk : BusinessKey) (digest : Digest) (commit : CommitId)
    (k : SafetyKernel) :
    (mkEmbedded id d owner bk digest commit k).mode = .embeddedRoute := rfl

/-- Ports newly opened by a workbench: embedded route hosting opens none. -/
def NewPortsOf (w : HostedWorkbench) : List Port :=
  match w.mode, w.allocatedPort with
  | .embeddedRoute, _ => []
  | .standaloneService, some p => [p]
  | .standaloneService, none => []

/-- IT operations ledger entry for one running workbench. -/
structure ItOpsEntry where
  entryId : Nat
  workbenchId : WorkbenchId
  domainId : DomainId
  specDigest : Digest
  gitCommit : CommitId
  gitOnMain : Bool
  itApproved : Bool
  allocatedPort : Option Port
deriving DecidableEq, Repr

structure ItOpsLedger where
  entries : List ItOpsEntry
deriving DecidableEq, Repr

/-- Admission gate for a hosted workbench. Embedded route hosting is always
    admitted; standalone hosting requires an IT ledger approval entry and a
    port disjoint from `CorePorts` and all occupied service ports. -/
def admitHosting (w : HostedWorkbench) (l : ItOpsLedger) (others : List Port) : Bool :=
  match w.mode, w.allocatedPort with
  | .embeddedRoute, _ => true
  | .standaloneService, some p =>
    l.entries.any (fun e => (e.workbenchId == w.workbenchId) && e.itApproved)
      && !(decide (p ∈ CorePorts)) && !(decide (p ∈ others))
  | .standaloneService, none => false

/-- Core theorem 1: embedded route hosting opens zero new processes/ports
    and needs no ledger entry to be admitted — no rogue process can hide
    behind the embedded mode. -/
theorem zero_rogue_process (w : HostedWorkbench) (hw : w.mode = .embeddedRoute) :
    NewPortsOf w = [] ∧ admitHosting w { entries := [] } [] = true := by
  refine ⟨?_, ?_⟩
  · simp [NewPortsOf, hw]
  · simp [admitHosting, hw]

/-- Standalone hosting, when admitted, carries an approving ledger entry
    bound to this workbench and a port disjoint from `CorePorts` and the
    occupied set. -/
theorem standalone_requires_ledger_and_disjoint_port (w : HostedWorkbench)
    (l : ItOpsLedger) (others : List Port) (p : Port)
    (hmode : w.mode = .standaloneService) (hport : w.allocatedPort = some p)
    (hadmit : admitHosting w l others = true) :
    ∃ x, x ∈ l.entries ∧ x.workbenchId = w.workbenchId ∧ x.itApproved = true
      ∧ ¬(p ∈ CorePorts) ∧ ¬(p ∈ others) := by
  unfold admitHosting at hadmit
  rw [hmode, hport] at hadmit
  simp at hadmit
  obtain ⟨⟨x, hx, hxid, hxapp⟩, hncore⟩ := hadmit.1
  exact ⟨x, hx, hxid, hxapp, hncore, hadmit.2⟩

/-- Negative control: a standalone service on a protected core port is
    refused regardless of ledger approval. -/
theorem ce_core_port_standalone_rejected (w : HostedWorkbench) (l : ItOpsLedger)
    (p : Port) (hmode : w.mode = .standaloneService)
    (hport : w.allocatedPort = some p) (hp : p ∈ CorePorts) :
    admitHosting w l [] = false := by
  unfold admitHosting
  rw [hmode, hport]
  simp [hp]

/-- Negative control: without an approving ledger entry, standalone hosting
    is refused even on a free port. -/
theorem ce_unapproved_standalone_rejected (w : HostedWorkbench) (p : Port)
    (hmode : w.mode = .standaloneService) (hport : w.allocatedPort = some p)
    (hfree : ¬(p ∈ CorePorts)) :
    admitHosting w { entries := [] } [] = false := by
  unfold admitHosting
  rw [hmode, hport]
  simp [hfree]

/-- Negative control: standalone hosting without an allocated port is
    refused (it would silently become a rogue process). -/
theorem ce_standalone_without_port_rejected (w : HostedWorkbench)
    (hmode : w.mode = .standaloneService) (hnoport : w.allocatedPort = none) :
    admitHosting w { entries := [] } [] = false := by
  unfold admitHosting
  rw [hmode, hnoport]

/-! ## 2. Directory and route injectivity under unique business keys -/

/-- One registry row: a business domain claims a business key. -/
structure DomainBusinessKey where
  domainId : DomainId
  businessKey : BusinessKey
deriving DecidableEq, Repr

/-- Derived `projects/{businessKey}` directory identity. -/
def DirectoryOf (bk : BusinessKey) : Nat := bk

/-- Derived `/w/{businessKey}` route identity. -/
def RouteOf (bk : BusinessKey) : Nat := bk

/-- A business key belongs to at most one domain. -/
def UniqueBusinessKeys (reg : List DomainBusinessKey) : Prop :=
  ∀ a b, a ∈ reg → b ∈ reg →
    a.businessKey = b.businessKey → a.domainId = b.domainId

/-- Single-domain-owner binding over the domain registry. -/
structure OwnerBinding where
  domainId : DomainId
  ownerAgentId : AgentId
deriving DecidableEq, Repr

def SingleDomainOwner (bs : List OwnerBinding) : Prop :=
  ∀ a b, a ∈ bs → b ∈ bs →
    a.domainId = b.domainId → a.ownerAgentId = b.ownerAgentId

/-- Core theorem 2: with globally unique business keys, two registry rows
    with the same derived directory (and route) are the same row — the
    `projects/{businessKey}` directory and the `/w/{businessKey}` route are
    injective on the registry. -/
theorem route_and_subdir_injective (reg : List DomainBusinessKey)
    (hu : UniqueBusinessKeys reg) (a b : DomainBusinessKey)
    (ha : a ∈ reg) (hb : b ∈ reg)
    (hdir : DirectoryOf a.businessKey = DirectoryOf b.businessKey) :
    a.domainId = b.domainId ∧ a.businessKey = b.businessKey :=
  ⟨hu a b ha hb hdir, hdir⟩

/-- Negative control: two domains sharing one business key violate the
    uniqueness discipline — their directories and routes would collide. -/
theorem ce_shared_business_key_collision (d1 d2 : DomainId) (bk : BusinessKey)
    (hne : d1 ≠ d2) :
    ¬ UniqueBusinessKeys
      [{ domainId := d1, businessKey := bk },
       { domainId := d2, businessKey := bk }] := by
  intro hu
  exact hne (hu
    { domainId := d1, businessKey := bk }
    { domainId := d2, businessKey := bk }
    (List.Mem.head _)
    (List.Mem.tail _ (List.Mem.head _))
    rfl)

/-- Registering a new (domain, owner) pair on an unbound domain keeps the
    single-domain-owner binding intact. -/
theorem registration_preserves_single_owner (bs : List OwnerBinding)
    (hs : SingleDomainOwner bs) (d : DomainId) (o : AgentId)
    (hfree : ∀ b, b ∈ bs → b.domainId ≠ d) :
    SingleDomainOwner (bs ++ [{ domainId := d, ownerAgentId := o }]) := by
  intro a b ha hb heq
  rcases List.mem_append.mp ha with ha1 | ha2
  · rcases List.mem_append.mp hb with hb1 | hb1
    · exact hs a b ha1 hb1 heq
    · have hbD : b.domainId = d :=
        congrArg OwnerBinding.domainId (List.mem_singleton.mp hb1)
      exact absurd (heq.trans hbD) (hfree a ha1)
  · rcases List.mem_append.mp hb with hb1 | hb1
    · have haD : a.domainId = d :=
        congrArg OwnerBinding.domainId (List.mem_singleton.mp ha2)
      exact absurd (heq.symm.trans haD) (hfree b hb1)
    · have has := List.mem_singleton.mp ha2
      have hbs := List.mem_singleton.mp hb1
      rw [has, hbs]

/-- Negative control: registering a second owner on an existing domain
    breaks the single-domain-owner binding. -/
theorem ce_second_owner_breaks_binding (d : DomainId) (o1 o2 : AgentId)
    (hne : o1 ≠ o2) :
    ¬ SingleDomainOwner
      [{ domainId := d, ownerAgentId := o1 },
       { domainId := d, ownerAgentId := o2 }] := by
  intro hs
  exact hne (hs
    { domainId := d, ownerAgentId := o1 }
    { domainId := d, ownerAgentId := o2 }
    (List.Mem.head _)
    (List.Mem.tail _ (List.Mem.head _))
    rfl)

/-! ## 3. IT operations ledger completeness -/

/-- Registration discipline:
    1. soundness — every ledger entry points at a real running workbench
       with matching spec digest, matching commit and a main-merged flag;
    2. completeness — every running workbench has exactly one ledger entry. -/
def LedgerComplete (l : ItOpsLedger) (running : List HostedWorkbench) : Prop :=
  (∀ e, e ∈ l.entries → ∃ w, w ∈ running ∧
      e.workbenchId = w.workbenchId ∧ e.specDigest = w.specDigest
      ∧ e.gitCommit = w.gitCommit ∧ e.gitOnMain = true)
    ∧ (∀ w, w ∈ running →
      (l.entries.filter (fun e => e.workbenchId = w.workbenchId)).length = 1)

/-- Running identities are unique: same workbenchId means same record (the
    idempotent provisioner guarantees this upstream). -/
def RunningIdsUnique (running : List HostedWorkbench) : Prop :=
  ∀ a b, a ∈ running → b ∈ running →
    a.workbenchId = b.workbenchId → a = b

/-- Core theorem 3: under the registration discipline with unique running
    identities, any running workbench has exactly one IT ledger record, and
    that record binds the workbench's spec digest and main-merged commit. -/
theorem it_registry_complete (l : ItOpsLedger) (running : List HostedWorkbench)
    (w : HostedWorkbench) (hc : LedgerComplete l running)
    (hu : RunningIdsUnique running) (hw : w ∈ running) :
    (l.entries.filter (fun e => e.workbenchId = w.workbenchId)).length = 1
      ∧ ∃ e, e ∈ l.entries ∧ e.workbenchId = w.workbenchId
        ∧ e.specDigest = w.specDigest ∧ e.gitCommit = w.gitCommit
        ∧ e.gitOnMain = true := by
  refine ⟨hc.2 w hw, ?_⟩
  have h1 := hc.2 w hw
  have hne : (l.entries.filter (fun e => e.workbenchId = w.workbenchId)) ≠ [] := by
    intro hnil
    have h0 : (l.entries.filter (fun e => e.workbenchId = w.workbenchId)).length = 0 := by
      rw [hnil]
      rfl
    omega
  obtain ⟨e, he⟩ := List.exists_mem_of_ne_nil _ hne
  have hef := List.mem_filter.mp he
  obtain ⟨w2, hw2in, hw2e⟩ := hc.1 e hef.1
  have hwid : w.workbenchId = w2.workbenchId :=
    (decide_eq_true_iff.mp hef.2).symm.trans hw2e.1
  have hww : w = w2 := hu w w2 hw hw2in hwid
  subst hww
  exact ⟨e, hef.1, decide_eq_true_iff.mp hef.2, hw2e.2.1, hw2e.2.2.1, hw2e.2.2.2⟩

/-- Negative control: two ledger entries for one workbench break the
    uniqueness discipline. -/
theorem ce_duplicate_ledger_entries_violate_uniqueness (w : HostedWorkbench)
    (l : ItOpsLedger) (e1 e2 : ItOpsEntry)
    (hl : l.entries = [e1, e2])
    (h1 : e1.workbenchId = w.workbenchId) (h2 : e2.workbenchId = w.workbenchId) :
    ¬ LedgerComplete l [w] := by
  intro hc
  have hu := hc.2 w (List.Mem.head _)
  rw [hl] at hu
  simp [h1, h2] at hu

/-- Negative control: a ledger entry whose commit is not merged to main
    breaks the soundness clause — the truth binding fails. -/
theorem ce_unmerged_commit_breaks_registry (w : HostedWorkbench)
    (l : ItOpsLedger) (e : ItOpsEntry) (hl : l.entries = [e])
    (_hid : e.workbenchId = w.workbenchId) (_hdig : e.specDigest = w.specDigest)
    (_hcom : e.gitCommit = w.gitCommit) (hefalse : e.gitOnMain = false) :
    ¬ LedgerComplete l [w] := by
  intro hc
  have hem : e ∈ l.entries := by rw [hl]; exact List.Mem.head _
  obtain ⟨w2, _, hw2e⟩ := hc.1 e hem
  rw [hefalse] at hw2e
  exact absurd hw2e.2.2.2 (by decide)

/-! ## 4. Hosting promotion preserves identity and kernel -/

/-- Promote an `embeddedRoute + baseSubdir` workbench to
    `standaloneService + externalRepo` on port `p`. Identity and the safety
    kernel are carried over verbatim; the promotion is refused on protected
    core ports, occupied ports, or without ledger approval. -/
def promote (w : HostedWorkbench) (l : ItOpsLedger) (others : List Port)
    (p : Port) : Option HostedWorkbench :=
  if ((decide (¬(p ∈ CorePorts))) && (decide (¬(p ∈ others)))
        && l.entries.any
          (fun e => (e.workbenchId == w.workbenchId) && e.itApproved)) then
    some { w with mode := .standaloneService, placement := .externalRepo, allocatedPort := some p }
  else none

/-- Core theorem 4: a legal promotion preserves `workbenchId`, `domainId`,
    `domainOwnerAgentId` and the safety kernel verbatim — the sound-kernel
    property survives the hosting upgrade unchanged. -/
theorem hosting_promotion_preserves_kernel (w : HostedWorkbench)
    (l : ItOpsLedger) (others : List Port) (p : Port)
    (hfree : ¬(p ∈ CorePorts)) (hocc : ¬(p ∈ others))
    (happ : (l.entries.any
      (fun e => (e.workbenchId == w.workbenchId) && e.itApproved)) = true) :
    ∃ w', promote w l others p = some w'
      ∧ w'.workbenchId = w.workbenchId
      ∧ w'.domainId = w.domainId
      ∧ w'.domainOwnerAgentId = w.domainOwnerAgentId
      ∧ w'.kernel = w.kernel
      ∧ (SoundKernel w.kernel → SoundKernel w'.kernel) := by
  exists { w with mode := .standaloneService, placement := .externalRepo, allocatedPort := some p }
  refine ⟨?_, rfl, rfl, rfl, rfl, fun hk => hk⟩
  simp [promote, hfree, hocc, happ]

/-- Negative control: promotion onto a protected core port is refused. -/
theorem ce_promotion_on_core_port_refused (w : HostedWorkbench) (l : ItOpsLedger)
    (others : List Port) (p : Port) (hp : p ∈ CorePorts) :
    promote w l others p = none := by
  unfold promote
  simp [hp]

/-- Negative control: promotion onto an already-occupied service port is
    refused. -/
theorem ce_promotion_on_occupied_port_refused (w : HostedWorkbench)
    (l : ItOpsLedger) (others : List Port) (p : Port) (ho : p ∈ others) :
    promote w l others p = none := by
  unfold promote
  simp [ho]

/-- Negative control: promotion without an approving ledger entry is
    refused even onto a free port. -/
theorem ce_promotion_unapproved_refused (w : HostedWorkbench)
    (others : List Port) (p : Port) (hfree : ¬(p ∈ CorePorts))
    (hocc : ¬(p ∈ others)) :
    promote w { entries := [] } others p = none := by
  unfold promote
  simp [hfree, hocc]

/-- Positive control: the default kernel of a provisioned workbench is
    sound — reference-only exchange, the 4096-byte control-plane bound and
    fail-closed interception. -/
def defaultKernel : SafetyKernel :=
  { referenceOnlyExchange := true, controlPlaneMaxBytes := 4096,
    failClosed := true }

theorem default_kernel_is_sound : SoundKernel defaultKernel :=
  ⟨rfl, Nat.le_refl ControlPlaneBytesHardCap, rfl⟩

end WorkbenchArtifact.HostingAndOps
