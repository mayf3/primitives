import Writing.Revision
import PrimitiveCore.Contracts

/-!
A claim may reuse certified facts and cite material absent from the old draft.
Keep the packet fixed throughout a trace. Interpretations remain attributed
hypotheses and cannot discharge a factual obligation.
-/

namespace Writing.SourcedRevision

open Writing.Revision PrimitiveCore.Contracts

structure SourceRef where
  source : Nat
  version : Nat
  location : Nat
  deriving DecidableEq

abbrev Packet (World : Type) := SourceRef → Option (Meaning World)

variable {World : Type}

def Evidence (packet : Packet World) : Meaning World :=
  fun w => ∀ ref p, packet ref = some p → p w

def Resolved (packet : Packet World) (refs : List SourceRef) : Prop :=
  ∀ ref ∈ refs, ∃ p, packet ref = some p

def Cited (packet : Packet World) (refs : List SourceRef) : Meaning World :=
  fun w => ∀ ref ∈ refs, ∀ p, packet ref = some p → p w

structure Claim (World : Type) where
  refs : List SourceRef
  body : Meaning World

structure Reading (World : Type) where
  author : Nat
  version : Nat
  basis : List SourceRef
  conjecture : Meaning World

structure Draft (World : Type) where
  claims : List (Claim World)
  readings : List (Reading World)

def Facts (claims : List (Claim World)) : Meaning World :=
  fun w => ∀ c ∈ claims, c.body w

def Grounded (packet : Packet World) (claims : List (Claim World)) : Prop :=
  ∀ c ∈ claims, Resolved packet c.refs ∧ Entails (Cited packet c.refs) c.body

def ReadingsLinked (packet : Packet World) (draft : Draft World) : Prop :=
  ∀ r ∈ draft.readings, r.basis ≠ [] ∧ Resolved packet r.basis

def Certified (packet : Packet World) (required : Meaning World) (draft : Draft World) : Prop :=
  (∃ w, Evidence packet w) ∧ Grounded packet draft.claims ∧ ReadingsLinked packet draft ∧
    Entails (Facts draft.claims) required

/-- Recombine any selected factual claims with newly cited material.
Carry every inherited reference. Repeated references are harmless.
An empty selection rechecks a claim directly, without trusting old prose. -/
def Derivable (packet : Packet World) (old : List (Claim World)) (c : Claim World) : Prop :=
  ∃ used fresh, used ⊆ old ∧ Resolved packet fresh ∧
    c.refs = used.flatMap Claim.refs ++ fresh ∧
    Entails (fun w => Facts used w ∧ Cited packet fresh w) c.body

/-- A local edit certificate. Trust in reused facts comes from the input invariant. -/
def Edit (packet : Packet World) (required : Meaning World) (before after : Draft World) : Prop :=
  (∀ c ∈ after.claims, Derivable packet before.claims c) ∧ ReadingsLinked packet after ∧
    Entails (Facts after.claims) required

/-- Every conservative revision of the factual projection is representable
as one claim citing the union of its inputs. No citation minimization. -/
theorem lift_conservative_revision {packet : Packet World} {required next : Meaning World}
    {before : Draft World} (linked : ReadingsLinked packet before)
    (revision : Revision required (Facts before.claims) next) :
    Edit packet required before
      ⟨[⟨before.claims.flatMap Claim.refs, next⟩], before.readings⟩ := by
  refine ⟨?_, linked, ?_⟩
  · intro c hc
    obtain rfl := List.mem_singleton.mp hc
    exact ⟨before.claims, [], List.Subset.refl _, by simp [Resolved], by simp,
      fun w h => revision.1 w h.1⟩
  · exact fun w h => revision.2 w (h _ (List.mem_singleton_self _))

theorem derived_claim_is_grounded {packet : Packet World} {old : List (Claim World)}
    {c : Claim World} (grounded : Grounded packet old) (step : Derivable packet old c) :
    Resolved packet c.refs ∧ Entails (Cited packet c.refs) c.body := by
  obtain ⟨used, fresh, subset, known, refs, inferClaim⟩ := step
  rw [refs]
  constructor
  · intro ref mem
    rcases List.mem_append.mp mem with inherited | added
    · obtain ⟨prev, hp, href⟩ := List.mem_flatMap.mp inherited
      exact (grounded prev (subset hp)).1 ref href
    · exact known ref added
  · intro w cited
    apply inferClaim w
    constructor
    · intro prev hp
      apply (grounded prev (subset hp)).2 w
      intro ref href
      exact cited ref (List.mem_append_left _ (List.mem_flatMap.mpr ⟨prev, hp, href⟩))
    · intro ref href
      exact cited ref (List.mem_append_right _ href)

theorem trace_preserves_certification {packet : Packet World} {required : Meaning World}
    {before after : Draft World} (initial : Certified packet required before)
    (trace : Trace (Edit packet required) before after) :
    Certified packet required after := by
  apply trace_preserves_invariant _ (Certified packet required) _ trace initial
  intro old next valid edit
  exact ⟨valid.1, fun c hc => derived_claim_is_grounded valid.2.1 (edit.1 c hc),
    edit.2.1, edit.2.2⟩

theorem certification_implies_faithfulness {packet : Packet World} {required : Meaning World}
    {draft : Draft World} (valid : Certified packet required draft) :
    Faithful (Evidence packet) required (Facts draft.claims) := by
  refine ⟨?_, valid.2.2.2⟩
  intro w evidence c hc
  exact (valid.2.1 c hc).2 w (fun ref _ => evidence ref)

theorem trace_preserves_nonvacuous_faithfulness {packet : Packet World} {required : Meaning World}
    {before after : Draft World} (initial : Certified packet required before)
    (trace : Trace (Edit packet required) before after) :
    Faithful (Evidence packet) required (Facts after.claims) ∧ ∃ w, Facts after.claims w := by
  have final := trace_preserves_certification initial trace
  have faithful := certification_implies_faithfulness final
  exact ⟨faithful, supported_draft_has_a_world faithful final.1⟩

/-- A full recheck may discard an arbitrary prior draft. It need not
pretend that any old claim, or a previous attribution, was used. -/
theorem edit_by_rechecking {packet : Packet World} {required : Meaning World}
    (before : Draft World) {after : Draft World} (valid : Certified packet required after) :
    Edit packet required before after := by
  obtain ⟨_, grounded, notes, keeps⟩ := valid
  refine ⟨?_, notes, keeps⟩
  intro c hc
  exact ⟨[], c.refs, List.nil_subset _, (grounded c hc).1, rfl,
    fun w h => (grounded c hc).2 w h.2⟩

/-- Edit certifies that a justification exists. It cannot identify the
historical edits that led to the result. -/
theorem edit_iff_certified {packet : Packet World} {required : Meaning World}
    {before after : Draft World} (initial : Certified packet required before) :
    Edit packet required before after ↔ Certified packet required after :=
  ⟨fun edit => trace_preserves_certification initial (.cons edit (.nil after)),
    edit_by_rechecking before⟩

theorem recheck_iff_certified (packet : Packet World) (required : Meaning World)
    (draft : Draft World) :
    ((∃ w, Evidence packet w) ∧ Edit packet required ⟨[], []⟩ draft) ↔
      Certified packet required draft := by
  constructor
  · rintro ⟨consistent, derived, notes, keeps⟩
    exact ⟨consistent, fun c hc =>
      derived_claim_is_grounded (by simp [Grounded]) (derived c hc), notes, keeps⟩
  · exact fun valid => ⟨valid.1, edit_by_rechecking _ valid⟩

/-- Exact feasibility for arbitrary packets and finite drafts. The constructed
draft says only the required meaning. This is not a search procedure. -/
theorem certified_draft_exists_iff (packet : Packet World) (required : Meaning World) :
    (∃ draft, Certified packet required draft) ↔
      (∃ w, Evidence packet w) ∧
        ∃ refs, Resolved packet refs ∧ Entails (Cited packet refs) required := by
  constructor
  · rintro ⟨draft, consistent, grounded, _, keeps⟩
    refine ⟨consistent, draft.claims.flatMap Claim.refs, ?_, ?_⟩
    · intro ref href
      obtain ⟨c, hc, member⟩ := List.mem_flatMap.mp href
      exact (grounded c hc).1 ref member
    · intro w cited
      apply keeps w
      intro c hc
      apply (grounded c hc).2 w
      intro ref href
      exact cited ref (List.mem_flatMap.mpr ⟨c, hc, href⟩)
  · rintro ⟨consistent, refs, known, supports⟩
    refine ⟨⟨[⟨refs, required⟩], []⟩, consistent, ?_, by simp [ReadingsLinked], ?_⟩
    · intro c hc
      obtain rfl := List.mem_singleton.mp hc
      exact ⟨known, supports⟩
    · exact fun w h => h ⟨refs, required⟩ (List.mem_singleton_self _)

/-- A finite inventory suffices to replace the finite support obligation
by entailment from the whole packet. Missing entries are excluded explicitly. -/
theorem finite_packet_iff {packet : Packet World} (required : Meaning World)
    (refs : List SourceRef) (known : Resolved packet refs)
    (covers : ∀ r p, packet r = some p → r ∈ refs) :
    (∃ draft, Certified packet required draft) ↔
      (∃ w, Evidence packet w) ∧ Entails (Evidence packet) required := by
  constructor
  · rintro ⟨draft, valid⟩
    have h := certification_implies_faithfulness valid
    exact ⟨valid.1, entails_transitive _ _ _ h.1 h.2⟩
  · rintro ⟨consistent, supported⟩
    apply (certified_draft_exists_iff ..).mpr
    refine ⟨consistent, refs, known, ?_⟩
    exact fun w hw => supported w (fun r p hr => hw r (covers r p hr) p hr)

/-- At location k the packet records just the k-th fact. The whole packet
entails their universal conjunction, while any finite citation list misses
some location. The allowed meanings are arbitrary predicates on worlds. -/
def indexedFacts : Packet (Nat → Prop) :=
  fun r => some (fun w => w r.location)

theorem whole_packet_need_not_have_finite_support :
    let allFacts : Meaning (Nat → Prop) := fun w => ∀ k, w k
    (∃ w, Evidence indexedFacts w) ∧ Entails (Evidence indexedFacts) allFacts ∧
      ¬ ∃ draft, Certified indexedFacts allFacts draft := by
  intro allFacts
  refine ⟨⟨fun _ => True, ?_⟩, ?_, ?_⟩
  · intro r p hr
    unfold indexedFacts at hr
    obtain rfl := Option.some.inj hr
    trivial
  · exact fun w evidence k => evidence ⟨0, 0, k⟩ _ rfl
  · intro existsDraft
    obtain ⟨_, refs, known, supports⟩ := (certified_draft_exists_iff ..).mp existsDraft
    have bounded : ∃ k, ∀ r ∈ refs, r.location < k := by
      clear supports known
      induction refs with
      | nil => exact ⟨0, by simp⟩
      | cons r tail ih =>
          obtain ⟨k, hk⟩ := ih
          refine ⟨max (r.location + 1) k, ?_⟩
          intro a ha
          rcases List.mem_cons.mp ha with rfl | h
          · omega
          · have := hk a h
            omega
    obtain ⟨k, bound⟩ := bounded
    have h : allFacts (fun n => n < k) := by
      apply supports
      intro r hr p hp
      unfold indexedFacts at hp
      obtain rfl := Option.some.inj hp
      exact bound r hr
    exact Nat.lt_irrefl k (h k)

/-- An interpretation unsupported in even one compatible world cannot be
promoted to a factual consequence in any certified continuation. -/
theorem cannot_promote_conjecture {packet : Packet World} {required : Meaning World}
    {before after : Draft World} (initial : Certified packet required before)
    (trace : Trace (Edit packet required) before after)
    (reading : Reading World) (counter : ∃ w, Evidence packet w ∧ ¬ reading.conjecture w) :
    ¬ Entails (Facts after.claims) reading.conjecture := by
  obtain ⟨w, evidence, fails⟩ := counter
  have faithful := (trace_preserves_nonvacuous_faithfulness initial trace).1
  exact fun upgrade => fails (upgrade w (faithful.1 w evidence))

theorem inconsistency_rejected (packet : Packet World) (required : Meaning World)
    (conflict : ¬ ∃ w, Evidence packet w) :
    Faithful (Evidence packet) required (fun _ => False) ∧
      ¬ ∃ draft, Certified packet required draft := by
  exact ⟨⟨fun w hw => conflict ⟨w, hw⟩, fun _ h => h.elim⟩, fun ⟨_, h⟩ => conflict h.1⟩

/- Synthetic material-demo-v1. Preserve the report at location 3, add the
adjustment at location 2. Neither states that the result generalizes. -/
structure Trial where
  reported : Bool
  shortened : Bool
  generalizes : Bool

def reportRef : SourceRef := ⟨1, 1, 3⟩
def changeRef : SourceRef := ⟨1, 1, 2⟩
def report : Meaning Trial := fun w => w.reported = true
def change : Meaning Trial := fun w => w.shortened = true

def material : Packet Trial := fun ref =>
  if ref = reportRef then some report else if ref = changeRef then some change else none

def reportOnly : Draft Trial := ⟨[⟨[reportRef], report⟩], []⟩
def expanded : Draft Trial :=
  ⟨[⟨[reportRef, changeRef], fun w => report w ∧ change w⟩],
   [⟨1, 1, [reportRef], fun w => w.generalizes = true⟩]⟩

theorem compatible_trial : Evidence material ⟨true, true, false⟩ := by
  intro ref p hp
  unfold material at hp
  split at hp
  · obtain rfl := Option.some.inj hp
    rfl
  · split at hp
    · obtain rfl := Option.some.inj hp
      rfl
    · contradiction

theorem sourced_addition_strictly_extends_revision :
    Certified material report reportOnly ∧ Edit material report reportOnly expanded ∧
      ¬ Revision report (Facts reportOnly.claims) (Facts expanded.claims) := by
  refine ⟨⟨⟨_, compatible_trial⟩, ?_, by simp [ReadingsLinked, reportOnly],
      by simp [Facts, reportOnly, Entails]⟩, ⟨?_, ?_, ?_⟩, ?_⟩
  · intro c hc
    obtain rfl := List.mem_singleton.mp hc
    exact ⟨by simp [Resolved, material], fun _ h => h reportRef (by simp) report rfl⟩
  · intro c hc
    obtain rfl := List.mem_singleton.mp hc
    refine ⟨reportOnly.claims, [changeRef], List.Subset.refl _, ?_, rfl, ?_⟩
    · intro ref h
      obtain rfl := List.mem_singleton.mp h
      exact ⟨change, rfl⟩
    · exact fun _ h => ⟨h.1 _ (List.mem_singleton_self _), h.2 changeRef (by simp) change rfl⟩
  · simp [ReadingsLinked, expanded, Resolved, material]
  · intro w h
    exact (h _ (List.mem_singleton_self _)).1
  · intro conservative
    have both := conservative.1 ⟨true, false, false⟩ (by simp [Facts, reportOnly, report])
    exact Bool.false_ne_true (both _ (List.mem_singleton_self _)).2

/-- The packet really does entail the report. The cited location alone does not. -/
theorem wrong_location_fails :
    Faithful (Evidence material) report report ∧
      ¬ Certified material report ⟨[⟨[changeRef], report⟩], []⟩ := by
  refine ⟨⟨fun _ h => h reportRef report rfl, fun _ h => h⟩, ?_⟩
  intro valid
  have entails := (valid.2.1 _ (List.mem_singleton_self _)).2
  apply Bool.false_ne_true
  apply entails ⟨false, true, false⟩
  intro ref href p hp
  obtain rfl := List.mem_singleton.mp href
  have eq : some change = some p := hp
  obtain rfl := Option.some.inj eq
  rfl

/-- Copying a misattribution unchanged can satisfy the local edit relation.
This is why traces must start from a certified draft or an independent recheck. -/
theorem self_copy_is_not_certification :
    ∃ draft, Edit material report draft draft ∧ ¬ Certified material report draft := by
  let draft : Draft Trial := ⟨[⟨[changeRef], report⟩], []⟩
  refine ⟨draft, ?_, wrong_location_fails.2⟩
  exact lift_conservative_revision (packet := material) (before := draft) (next := report)
    (by simp [ReadingsLinked, draft]) ⟨fun _ h => h _ (List.mem_singleton_self _), fun _ h => h⟩

theorem reported_adjustment_does_not_generalize :
    ¬ Entails (Facts expanded.claims) (fun w => w.generalizes = true) := by
  have h := sourced_addition_strictly_extends_revision
  exact cannot_promote_conjecture h.1 (.cons h.2.1 (.nil expanded))
    ⟨1, 1, [reportRef], fun w => w.generalizes = true⟩ ⟨_, compatible_trial, Bool.false_ne_true⟩

end Writing.SourcedRevision
