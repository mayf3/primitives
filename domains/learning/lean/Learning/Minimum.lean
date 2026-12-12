import Learning.Identifiability

/-!
在仓库已声明的三个确定性回应策略和自然数题域中检验最小性。
费用取列表长度，每题等价计一次。目标是区分全部三种策略。
不推断真人掌握，也不主张题型、学习原语或教学成本达到全局最优。
-/
namespace Learning.Minimum
open Learning.Identifiability

/-- 缺 3 则固定 60 与背两题无法区分。只问 2 和 3 则按比例计算与背两题无法区分。
同时包含 3 及另一道非 2、非 3 的题就能分开全部三对。 -/
theorem frame_exact (qs : List Nat) :
    Distinguishes frameResponse qs ↔
    3 ∈ qs ∧ ∃ x ∈ qs, x ≠ 2 ∧ x ≠ 3 := by
  constructor
  · intro h
    constructor
    · apply Decidable.byContradiction
      intro omitted
      refine same_answers_prevent_identification frameResponse qs
        .repeatSixty .memorizeTwoQuestions (by decide) ?_ h
      intro q mem
      have ne : q ≠ 3 := fun e => omitted (e ▸ mem)
      simp [frameResponse, ne]
    · apply Decidable.byContradiction
      intro omitted
      refine same_answers_prevent_identification frameResponse qs
        .scaleWithSeconds .memorizeTwoQuestions (by decide) ?_ h
      intro q mem
      by_cases second : q = 2
      · subst q
        rfl
      · have third : q = 3 := Decidable.byContradiction fun ne => omitted ⟨q, mem, second, ne⟩
        subst q
        rfl
  · rintro ⟨three, x, xmem, diff2, diff3⟩ first second same
    have q3 := same _ three
    have qx := same _ xmem
    clear same
    cases first <;> cases second <;> simp_all [frameResponse] <;> omega

/-- [3,4] 达到了所有充分题组的共同下界。允许重复题目。 -/
theorem min_two : Distinguishes frameResponse [3,4] ∧
    ∀ qs, Distinguishes frameResponse qs → 2 ≤ qs.length := by
  refine ⟨(frame_exact _).mpr ⟨by decide,4,by decide,by decide,by decide⟩, ?_⟩
  intro qs h
  obtain ⟨three, x, mem, _, diff⟩ := (frame_exact qs).mp h
  match qs with
  | [] => simp at three
  | [_] => simp_all
  | _ :: _ :: _ => simp

/-- Change the task to whether the rule scales. A single question is optimal. -/
def scales (s : StrategyModel) : Bool := decide (s = .scaleWithSeconds)

theorem scale_only_one :
    PrimitiveCore.Abstraction.FactorsThrough (answerSignature frameResponse [4]) scales ∧
    ¬ PrimitiveCore.Abstraction.FactorsThrough (answerSignature frameResponse []) scales := by
  constructor
  · refine ⟨fun answers => decide (answers.val = [120]), ?_⟩
    intro s
    cases s <;> rfl
  · exact PrimitiveCore.Abstraction.collision_prevents_query_factorization _ _
      .scaleWithSeconds .repeatSixty rfl (by decide)

end Learning.Minimum
