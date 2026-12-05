/-!
# Parametric Flow-Cut Duality, Picard–Queyranne `sink_minimal` Cuts, & Conservation Soundness (`FlowCutConservation.lean`)

Pure-`Init` Lean `4.36.0` formalization of the exact discrete optimization and verification
primitives from `ahrazzle/soko`:
1. **Parametric Integer Flow-Cut Weak & Strong Duality (`T_B1`, `T_B2`):**
   Over arbitrary `n`-vertex networks with exact nonnegative integer capacities and flow tables,
   net flow from `s` across any `s-t` cut satisfies `outFlow s + cutIn S = inFlow s + cutOut S`,
   hence `flowVal <= cutCap S` (weak duality). Absence of a residual augmenting `s ->* t` path
   constructively yields a `ResidualClosed` cut certifying `max flow = min cut`.
2. **Parametric Conservation & Quotient Deficit Soundness (`T_B3`, `T_B4`):**
   Path-length induction proving any target `t` with `Phi(t) > Phi(s_0)` under a non-increasing
   potential `Phi` is unreachable in any finite number of transitions, specialized to `soko`'s
   2-sided collar obstacle conservation (`BedrockConserved`) and zero-self-loop pre-funded
   activation deficit composition (`h_quot + (K - m)`).
3. **Submodular Min-Cut Lattice, Picard–Queyranne `sink_minimal` Cut, & Lawler Gadget Obstruction (`T_B5`, `T_B6`, `T_B7`):**
   Exact cut submodularity `cutCap(A ∩ B) + cutCap(A ∪ B) <= cutCap(A) + cutCap(B)`, closure of
   minimum `s-t` cuts under intersection and union, constructive reverse-residual `sink_minimal`
   minimum cut extremality/uniqueness, and the 4-placement shared-predicate hyperedge gadget
   cross-pair obstruction.

Zero external packages, zero Mathlib, zero floats, zero `sorry`, zero `admit`,
zero `axiom`, zero `partial`, zero `unsafe`, zero `native_decide`, zero `omega`,
zero `simp`, zero `decide`, zero `Classical.choice`, zero `propext`, zero `Quot.sound`
— literal `[]` axioms on every theorem.
-/

namespace FlowCutConservation

/-! ## Section 0: Constructive `[]`-Axiom Arithmetic & Finite Summation Helpers -/

theorem nat_add_right_cancel : ∀ (k a b : Nat), a + k = b + k → a = b
  | 0, _, _, h => h
  | k + 1, a, b, h => nat_add_right_cancel k a b (Nat.succ.inj h)

theorem nat_add_left_cancel (k a b : Nat) (h : k + a = k + b) : a = b := by
  rw [Nat.add_comm k a, Nat.add_comm k b] at h
  exact nat_add_right_cancel k a b h

theorem nat_add_four_swap (a b c d : Nat) :
    (a + b) + (c + d) = (a + c) + (b + d) := by
  rw [Nat.add_assoc a b (c + d), ← Nat.add_assoc b c d, Nat.add_comm b c]
  rw [Nat.add_assoc c b d, ← Nat.add_assoc a c (b + d)]

theorem nat_zero_le : ∀ (a : Nat), 0 ≤ a
  | 0 => Nat.le.refl
  | a + 1 => Nat.le.step (nat_zero_le a)

theorem nat_le_succ (a : Nat) : a ≤ a + 1 := Nat.le.step Nat.le.refl

theorem nat_succ_le_succ : ∀ {a b : Nat}, a ≤ b → a + 1 ≤ b + 1
  | _, _, Nat.le.refl => Nat.le.refl
  | _, _, Nat.le.step h => Nat.le.step (nat_succ_le_succ h)

theorem nat_pred_le_pred {a b : Nat} (h : a ≤ b) : Nat.pred a ≤ Nat.pred b := by
  induction h with
  | refl => exact Nat.le.refl
  | @step m _ ih =>
    cases m with
    | zero => exact ih
    | succ _ => exact Nat.le.step ih

theorem nat_le_of_succ_le_succ {a b : Nat} (h : a + 1 ≤ b + 1) : a ≤ b :=
  nat_pred_le_pred h

theorem nat_le_of_succ_le {a b : Nat} (h : a + 1 ≤ b) : a ≤ b :=
  Nat.le_trans (nat_le_succ a) h

def isSuccWitness : Nat → Prop
  | 0 => False
  | _ + 1 => 0 = 0

theorem nat_not_succ_le_zero_aux (a : Nat) : ∀ {b : Nat}, a + 1 ≤ b → b = 0 → False
  | _, Nat.le.refl, hb => Eq.subst (motive := isSuccWitness) hb rfl
  | _, Nat.le.step _, hb => Eq.subst (motive := isSuccWitness) hb rfl

theorem nat_not_succ_le_zero (a : Nat) (h : a + 1 ≤ 0) : False :=
  nat_not_succ_le_zero_aux a h rfl

theorem nat_not_succ_le_self : ∀ (a : Nat), ¬ (a + 1 ≤ a)
  | 0, h => nat_not_succ_le_zero 0 h
  | a + 1, h => nat_not_succ_le_self a (nat_le_of_succ_le_succ h)

theorem nat_lt_irrefl (a : Nat) : ¬ (a < a) := nat_not_succ_le_self a

theorem nat_not_lt_of_le {a b : Nat} (hab : a ≤ b) (hba : b < a) : False :=
  nat_lt_irrefl b (Nat.le_trans hba hab)

theorem nat_le_antisymm : ∀ {a b : Nat}, a ≤ b → b ≤ a → a = b
  | 0, 0, _, _ => rfl
  | 0, _ + 1, _, h2 => False.elim (nat_not_succ_le_zero _ h2)
  | _ + 1, 0, h1, _ => False.elim (nat_not_succ_le_zero _ h1)
  | _ + 1, _ + 1, h1, h2 =>
    congrArg Nat.succ (nat_le_antisymm (nat_le_of_succ_le_succ h1) (nat_le_of_succ_le_succ h2))

theorem nat_eq_zero_of_le_zero {a : Nat} (h : a ≤ 0) : a = 0 :=
  nat_le_antisymm h (nat_zero_le a)

theorem nat_add_le_add_right : ∀ {a b : Nat}, a ≤ b → ∀ (c : Nat), a + c ≤ b + c
  | _, _, h, 0 => h
  | _, _, h, c + 1 => nat_succ_le_succ (nat_add_le_add_right h c)

theorem nat_add_le_add_left (c : Nat) {a b : Nat} (h : a ≤ b) : c + a ≤ c + b := by
  rw [Nat.add_comm c a, Nat.add_comm c b]
  exact nat_add_le_add_right h c

theorem nat_add_le_add {a b c d : Nat} (h1 : a ≤ b) (h2 : c ≤ d) : a + c ≤ b + d :=
  Nat.le_trans (nat_add_le_add_right h1 c) (nat_add_le_add_left b h2)

theorem nat_le_add_right (a b : Nat) : a ≤ a + b := by
  have h := nat_add_le_add_left a (nat_zero_le b)
  rw [Nat.add_zero] at h
  exact h

theorem nat_le_add_left (a b : Nat) : b ≤ a + b := by
  rw [Nat.add_comm]
  exact nat_le_add_right b a

theorem nat_le_of_add_le_add_right : ∀ {a b c : Nat}, a + c ≤ b + c → a ≤ b
  | _, _, 0, h => h
  | _, _, _ + 1, h => nat_le_of_add_le_add_right (nat_le_of_succ_le_succ h)

theorem nat_le_of_add_le_add_left {a b c : Nat} (h : c + a ≤ c + b) : a ≤ b := by
  rw [Nat.add_comm c a, Nat.add_comm c b] at h
  exact nat_le_of_add_le_add_right h

theorem nat_succ_sub_succ : ∀ (a b : Nat), (a + 1) - (b + 1) = a - b
  | _, 0 => rfl
  | a, b + 1 => by
    change Nat.pred ((a + 1) - (b + 1)) = Nat.pred (a - b)
    exact congrArg Nat.pred (nat_succ_sub_succ a b)

theorem nat_add_sub_of_le : ∀ (a b : Nat), a ≤ b → a + (b - a) = b
  | 0, b, _ => by rw [Nat.zero_add]; rfl
  | a + 1, 0, h => False.elim (nat_not_succ_le_zero a h)
  | a + 1, b + 1, h => by
    rw [nat_succ_sub_succ, Nat.succ_add]
    exact congrArg Nat.succ (nat_add_sub_of_le a b (nat_le_of_succ_le_succ h))

theorem nat_zero_sub : ∀ (b : Nat), 0 - b = 0
  | 0 => rfl
  | b + 1 => by
    change Nat.pred (0 - b) = 0
    rw [nat_zero_sub b]
    rfl

theorem nat_sub_eq_zero_of_le : ∀ {a b : Nat}, a ≤ b → a - b = 0
  | 0, b, _ => nat_zero_sub b
  | a + 1, 0, h => False.elim (nat_not_succ_le_zero a h)
  | a + 1, b + 1, h => by
    rw [nat_succ_sub_succ]
    exact nat_sub_eq_zero_of_le (nat_le_of_succ_le_succ h)

theorem nat_sub_le_of_le_add : ∀ {a b c : Nat}, a ≤ b + c → a - b ≤ c
  | a, 0, _, h => by
    rw [Nat.zero_add] at h
    exact h
  | 0, b + 1, c, _ => by
    rw [nat_zero_sub (b + 1)]
    exact nat_zero_le c
  | a + 1, b + 1, _, h => by
    rw [nat_succ_sub_succ]
    rw [Nat.succ_add] at h
    exact nat_sub_le_of_le_add (nat_le_of_succ_le_succ h)

theorem nat_le_add_sub (a b : Nat) : a ≤ b + (a - b) := by
  induction b generalizing a with
  | zero =>
    rw [Nat.zero_add]
    exact Nat.le.refl
  | succ b ih =>
    cases a with
    | zero => exact nat_zero_le _
    | succ a =>
      rw [nat_succ_sub_succ, Nat.succ_add]
      exact nat_succ_le_succ (ih a)

theorem nat_eq_and_eq_of_le_and_add_eq {a1 a2 b1 b2 : Nat}
    (h1 : a1 ≤ b1) (h2 : a2 ≤ b2) (hsum : a1 + a2 = b1 + b2) :
    a1 = b1 ∧ a2 = b2 := by
  have hd1 := nat_add_sub_of_le a1 b1 h1
  have hd2 := nat_add_sub_of_le a2 b2 h2
  have h4 : (a1 + a2) + ((b1 - a1) + (b2 - a2)) = (a1 + (b1 - a1)) + (a2 + (b2 - a2)) :=
    nat_add_four_swap a1 a2 (b1 - a1) (b2 - a2)
  rw [hd1, hd2, hsum] at h4
  have hz : (b1 + b2) + 0 = b1 + b2 := Nat.add_zero (b1 + b2)
  have hrem0 : (b1 - a1) + (b2 - a2) = 0 :=
    nat_add_left_cancel (b1 + b2) ((b1 - a1) + (b2 - a2)) 0 (Eq.trans h4 (Eq.symm hz))
  have hs1_le : b1 - a1 ≤ 0 := by
    have hle := nat_le_add_right (b1 - a1) (b2 - a2)
    rw [hrem0] at hle
    exact hle
  have hs1 : b1 - a1 = 0 := nat_eq_zero_of_le_zero hs1_le
  rw [hs1, Nat.add_zero] at hd1
  have ha1 : a1 = b1 := hd1
  rw [ha1] at hsum
  exact ⟨ha1, nat_add_left_cancel b1 a2 b2 hsum⟩

def leBool : Nat → Nat → Bool
  | 0, _ => true
  | _ + 1, 0 => false
  | a + 1, b + 1 => leBool a b

theorem leBool_eq_true_of_le : ∀ (a b : Nat), a ≤ b → leBool a b = true
  | 0, _, _ => rfl
  | a + 1, 0, h => False.elim (nat_not_succ_le_zero a h)
  | a + 1, b + 1, h => leBool_eq_true_of_le a b (nat_le_of_succ_le_succ h)

theorem le_of_leBool_eq_true : ∀ (a b : Nat), leBool a b = true → a ≤ b
  | 0, b, _ => nat_zero_le b
  | _ + 1, 0, h => Bool.noConfusion h
  | a + 1, b + 1, h => nat_succ_le_succ (le_of_leBool_eq_true a b h)

theorem lt_of_leBool_eq_false : ∀ (a b : Nat), leBool a b = false → b < a
  | 0, _, h => Bool.noConfusion h
  | a + 1, 0, _ => nat_succ_le_succ (nat_zero_le a)
  | a + 1, b + 1, h => nat_succ_le_succ (lt_of_leBool_eq_false a b h)

def ltBool (a b : Nat) : Bool := leBool (a + 1) b

theorem ltBool_eq_true_of_lt {a b : Nat} (h : a < b) : ltBool a b = true :=
  leBool_eq_true_of_le (a + 1) b h

theorem lt_of_ltBool_eq_true {a b : Nat} (h : ltBool a b = true) : a < b :=
  le_of_leBool_eq_true (a + 1) b h

theorem le_of_ltBool_eq_false {a b : Nat} (h : ltBool a b = false) : b ≤ a :=
  nat_le_of_succ_le_succ (lt_of_leBool_eq_false (a + 1) b h)

def eqBool : Nat → Nat → Bool
  | 0, 0 => true
  | _ + 1, 0 => false
  | 0, _ + 1 => false
  | a + 1, b + 1 => eqBool a b

theorem eqBool_refl : ∀ (a : Nat), eqBool a a = true
  | 0 => rfl
  | a + 1 => eqBool_refl a

theorem eq_of_eqBool_eq_true : ∀ {a b : Nat}, eqBool a b = true → a = b
  | 0, 0, _ => rfl
  | _ + 1, 0, h => Bool.noConfusion h
  | 0, _ + 1, h => Bool.noConfusion h
  | _ + 1, _ + 1, h => congrArg Nat.succ (eq_of_eqBool_eq_true h)

theorem ne_of_eqBool_eq_false : ∀ {a b : Nat}, eqBool a b = false → a ≠ b
  | 0, 0, h, _ => Bool.noConfusion h
  | _ + 1, 0, _, heq => Nat.noConfusion heq
  | 0, _ + 1, _, heq => Nat.noConfusion heq
  | a + 1, b + 1, h, heq => @ne_of_eqBool_eq_false a b h (nat_add_right_cancel 1 a b heq)

theorem eqBool_eq_false_of_ne {a b : Nat} (hne : a ≠ b) : eqBool a b = false := by
  cases hb : eqBool a b with
  | false => rfl
  | true => exact False.elim (hne (eq_of_eqBool_eq_true hb))

/-! ### Finite Summation `sumUpTo` & Pointwise Squeeze Lemmas -/

def sumUpTo (g : Nat → Nat) : Nat → Nat
  | 0 => 0
  | m + 1 => sumUpTo g m + g m

theorem sumUpTo_congr (g1 g2 : Nat → Nat) :
    ∀ (m : Nat), (∀ i, i < m → g1 i = g2 i) → sumUpTo g1 m = sumUpTo g2 m
  | 0, _ => rfl
  | m + 1, h => by
    unfold sumUpTo
    have ih := sumUpTo_congr g1 g2 m (fun i hi => h i (Nat.le.step hi))
    have hm := h m Nat.le.refl
    rw [ih, hm]

theorem sumUpTo_add (g1 g2 : Nat → Nat) :
    ∀ (m : Nat), sumUpTo (fun i => g1 i + g2 i) m = sumUpTo g1 m + sumUpTo g2 m
  | 0 => rfl
  | m + 1 => by
    unfold sumUpTo
    rw [sumUpTo_add g1 g2 m]
    exact nat_add_four_swap (sumUpTo g1 m) (sumUpTo g2 m) (g1 m) (g2 m)

theorem sumUpTo_zero : ∀ (m : Nat), sumUpTo (fun _ => 0) m = 0
  | 0 => rfl
  | m + 1 => by
    unfold sumUpTo
    rw [sumUpTo_zero m]

theorem sumUpTo_le (g1 g2 : Nat → Nat) :
    ∀ (m : Nat), (∀ i, i < m → g1 i ≤ g2 i) → sumUpTo g1 m ≤ sumUpTo g2 m
  | 0, _ => Nat.le.refl
  | m + 1, h => by
    unfold sumUpTo
    exact nat_add_le_add
      (sumUpTo_le g1 g2 m (fun i hi => h i (Nat.le.step hi)))
      (h m Nat.le.refl)

theorem nat_lt_of_lt_succ_of_ne {i m : Nat} (hi : i < m + 1) (hne : i ≠ m) : i < m := by
  have hle : i ≤ m := nat_le_of_succ_le_succ hi
  cases hlt : ltBool i m with
  | true => exact lt_of_ltBool_eq_true hlt
  | false =>
    have hge : m ≤ i := le_of_ltBool_eq_false hlt
    exact False.elim (hne (nat_le_antisymm hle hge))

theorem sumUpTo_eq_imp_pointwise (g1 g2 : Nat → Nat) :
    ∀ (m : Nat), (∀ i, i < m → g1 i ≤ g2 i) → sumUpTo g1 m = sumUpTo g2 m →
      ∀ i, i < m → g1 i = g2 i
  | 0, _, _, _, hi => False.elim (nat_not_succ_le_zero _ hi)
  | m + 1, hle, hsum, i, hi => by
    unfold sumUpTo at hsum
    have hle_init : sumUpTo g1 m ≤ sumUpTo g2 m :=
      sumUpTo_le g1 g2 m (fun j hj => hle j (Nat.le.step hj))
    have hle_last : g1 m ≤ g2 m := hle m Nat.le.refl
    have hpair := nat_eq_and_eq_of_le_and_add_eq hle_init hle_last hsum
    cases h_im : eqBool i m with
    | true =>
      rw [eq_of_eqBool_eq_true h_im]
      exact hpair.2
    | false =>
      have hne : i ≠ m := ne_of_eqBool_eq_false h_im
      exact sumUpTo_eq_imp_pointwise g1 g2 m
        (fun j hj => hle j (Nat.le.step hj)) hpair.1 i (nat_lt_of_lt_succ_of_ne hi hne)

theorem sumUpTo_eq_zero_imp_zero (g : Nat → Nat) (m : Nat) (hz : sumUpTo g m = 0) :
    ∀ i, i < m → g i = 0 := by
  have hz0 : sumUpTo (fun _ => 0) m = sumUpTo g m := by
    rw [sumUpTo_zero m, hz]
  intro i hi
  exact Eq.symm (sumUpTo_eq_imp_pointwise (fun _ => 0) g m (fun j _ => nat_zero_le (g j)) hz0 i hi)

def maskTrue (p : Nat → Bool) (g : Nat → Nat) (i : Nat) : Nat :=
  match p i with
  | true => g i
  | false => 0

def maskFalse (p : Nat → Bool) (g : Nat → Nat) (i : Nat) : Nat :=
  match p i with
  | true => 0
  | false => g i

theorem mask_pointwise_split (p : Nat → Bool) (g : Nat → Nat) (i : Nat) :
    g i = maskTrue p g i + maskFalse p g i := by
  unfold maskTrue maskFalse
  cases p i with
  | true => rw [Nat.add_zero]
  | false => rw [Nat.zero_add]

theorem sumUpTo_split_bool (p : Nat → Bool) (g : Nat → Nat) (m : Nat) :
    sumUpTo g m = sumUpTo (maskTrue p g) m + sumUpTo (maskFalse p g) m := by
  rw [← sumUpTo_add (maskTrue p g) (maskFalse p g) m]
  exact sumUpTo_congr g (fun i => maskTrue p g i + maskFalse p g i) m
    (fun i _ => mask_pointwise_split p g i)

theorem sumUpTo_swap (h : Nat → Nat → Nat) :
    ∀ (m1 m2 : Nat),
      sumUpTo (fun u => sumUpTo (fun v => h u v) m2) m1 =
        sumUpTo (fun v => sumUpTo (fun u => h u v) m1) m2
  | 0, m2 => by
    change 0 = sumUpTo (fun _ => 0) m2
    exact Eq.symm (sumUpTo_zero m2)
  | m1 + 1, m2 => by
    change sumUpTo (fun u => sumUpTo (fun v => h u v) m2) m1 + sumUpTo (fun v => h m1 v) m2 =
      sumUpTo (fun v => sumUpTo (fun u => h u v) m1 + h m1 v) m2
    rw [sumUpTo_swap h m1 m2, ← sumUpTo_add _ _ m2]

theorem sumUpTo_point_indicator (x : Nat) (val : Nat → Nat) :
    ∀ (m : Nat), x < m →
      sumUpTo (fun i => match eqBool i x with | true => val i | false => 0) m = val x
  | 0, hx => False.elim (nat_not_succ_le_zero x hx)
  | m + 1, hx => by
    unfold sumUpTo
    cases hxm : eqBool m x with
    | true =>
      have hm_eq : m = x := eq_of_eqBool_eq_true hxm
      subst hm_eq
      have hz : sumUpTo (fun i => match eqBool i m with | true => val i | false => 0) m = 0 := by
        have hcongr : sumUpTo (fun i => match eqBool i m with | true => val i | false => 0) m =
            sumUpTo (fun _ => 0) m := by
          apply sumUpTo_congr
          intro i hi
          have hne : i ≠ m := fun heq => by
            rw [heq] at hi
            exact nat_lt_irrefl m hi
          rw [eqBool_eq_false_of_ne hne]
        rw [hcongr, sumUpTo_zero m]
      rw [hz, Nat.zero_add]
    | false =>
      have hne : x ≠ m := fun heq => by
        rw [heq, eqBool_refl m] at hxm
        exact Bool.noConfusion hxm
      rw [Nat.add_zero]
      exact sumUpTo_point_indicator x val m (nat_lt_of_lt_succ_of_ne hx hne)

/-! ## Section 1: Exact Integer Flow Networks, Cuts, Weak Duality, & Residual Optimality -/

def outFlow (n : Nat) (f : Nat → Nat → Nat) (u : Nat) : Nat :=
  sumUpTo (fun v => f u v) n

def inFlow (n : Nat) (f : Nat → Nat → Nat) (v : Nat) : Nat :=
  sumUpTo (fun u => f u v) n

/-- Net flow leaving `s` (truncated `Nat` subtraction `outFlow - inFlow`; `T_B1` and `T_B2`
    also prove the untruncated balance `outFlow + cutInFlow = inFlow + cutOutFlow` and
    untruncated bounds `outFlow <= inFlow + cutCap` / `outFlow = inFlow + cutCap`). -/
def netFlowVal (n : Nat) (f : Nat → Nat → Nat) (s : Nat) : Nat :=
  outFlow n f s - inFlow n f s

/-- Feasible conserved integer `s-t` flow on vertices `0..n-1`. -/
structure ValidFlow (n s t : Nat) (cap f : Nat → Nat → Nat) : Prop where
  hs : s < n
  ht : t < n
  hst : s ≠ t
  cap_le : ∀ u v, u < n → v < n → f u v ≤ cap u v
  conserved : ∀ v, v < n → v ≠ s → v ≠ t → outFlow n f v = inFlow n f v

/-- Boolean `s-t` cut indicator `S : Nat → Bool` (`s ∈ S`, `t ∉ S`). -/
def IsSTCut (s t : Nat) (S : Nat → Bool) : Prop :=
  S s = true ∧ S t = false

def cutEdgeVal (S : Nat → Bool) (w : Nat → Nat → Nat) (u v : Nat) : Nat :=
  match S u with
  | true =>
    match S v with
    | false => w u v
    | true => 0
  | false => 0

def internalEdgeVal (S : Nat → Bool) (w : Nat → Nat → Nat) (u v : Nat) : Nat :=
  match S u with
  | true =>
    match S v with
    | true => w u v
    | false => 0
  | false => 0

/-- Forward capacity across cut `S -> V \ S`. -/
def cutCap (n : Nat) (cap : Nat → Nat → Nat) (S : Nat → Bool) : Nat :=
  sumUpTo (fun u => sumUpTo (fun v => cutEdgeVal S cap u v) n) n

/-- Forward flow across cut `S -> V \ S`. -/
def cutOutFlow (n : Nat) (f : Nat → Nat → Nat) (S : Nat → Bool) : Nat :=
  sumUpTo (fun u => sumUpTo (fun v => cutEdgeVal S f u v) n) n

/-- Backward flow across cut `(V \ S) -> S`. -/
def cutInFlow (n : Nat) (f : Nat → Nat → Nat) (S : Nat → Bool) : Nat :=
  sumUpTo (fun u => sumUpTo (fun v => cutEdgeVal S (fun a b => f b a) u v) n) n

def internalFlow (n : Nat) (f : Nat → Nat → Nat) (S : Nat → Bool) : Nat :=
  sumUpTo (fun u => sumUpTo (fun v => internalEdgeVal S f u v) n) n

theorem sum_outFlow_on_S (n : Nat) (f : Nat → Nat → Nat) (S : Nat → Bool) :
    sumUpTo (maskTrue S (outFlow n f)) n = internalFlow n f S + cutOutFlow n f S := by
  unfold internalFlow cutOutFlow
  rw [← sumUpTo_add]
  apply sumUpTo_congr
  intro u _
  unfold maskTrue outFlow
  rw [← sumUpTo_add]
  cases hSu : S u with
  | false =>
    unfold internalEdgeVal cutEdgeVal
    dsimp only
    have hcongr : sumUpTo (fun v =>
        (match S u with | true => (match S v with | true => f u v | false => 0) | false => 0) +
        (match S u with | true => (match S v with | false => f u v | true => 0) | false => 0)) n =
        sumUpTo (fun _ => 0) n := by
      apply sumUpTo_congr
      intro v _
      rw [hSu]
      rfl
    rw [hcongr, sumUpTo_zero n]
  | true =>
    dsimp only
    apply sumUpTo_congr
    intro v _
    unfold internalEdgeVal cutEdgeVal
    rw [hSu]
    cases S v with
    | true => dsimp only; rw [Nat.add_zero]
    | false => dsimp only; rw [Nat.zero_add]

theorem internalFlow_transpose (n : Nat) (f : Nat → Nat → Nat) (S : Nat → Bool) :
    internalFlow n (fun a b => f b a) S = internalFlow n f S := by
  unfold internalFlow
  rw [sumUpTo_swap]
  apply sumUpTo_congr
  intro u _
  apply sumUpTo_congr
  intro v _
  unfold internalEdgeVal
  cases S v <;> cases S u <;> rfl

theorem sum_inFlow_on_S (n : Nat) (f : Nat → Nat → Nat) (S : Nat → Bool) :
    sumUpTo (maskTrue S (inFlow n f)) n = internalFlow n f S + cutInFlow n f S := by
  have htr := sum_outFlow_on_S n (fun a b => f b a) S
  rw [internalFlow_transpose n f S] at htr
  exact htr

theorem cutInFlow_swap (n : Nat) (f : Nat → Nat → Nat) (S : Nat → Bool) :
    cutInFlow n f S =
      sumUpTo (fun u => sumUpTo (fun v =>
        match S u with | false => (match S v with | true => f u v | false => 0) | true => 0) n) n := by
  unfold cutInFlow
  rw [sumUpTo_swap]
  apply sumUpTo_congr
  intro u _
  apply sumUpTo_congr
  intro v _
  unfold cutEdgeVal
  cases S v <;> cases S u <;> rfl

/-- Exact cleared-subtraction flow conservation identity across ANY `s-t` cut `S`:
    `outFlow s + cutInFlow S = inFlow s + cutOutFlow S`. -/
theorem flow_balance_across_cut {n s t : Nat} {cap f : Nat → Nat → Nat}
    (hvf : ValidFlow n s t cap f) {S : Nat → Bool} (hcut : IsSTCut s t S) :
    outFlow n f s + cutInFlow n f S = inFlow n f s + cutOutFlow n f S := by
  -- Split `maskTrue S (outFlow)` into `u = s` vs `u != s`
  have hout_split := sumUpTo_split_bool (fun u => eqBool u s) (maskTrue S (outFlow n f)) n
  have hin_split := sumUpTo_split_bool (fun u => eqBool u s) (maskTrue S (inFlow n f)) n
  have hs_out : sumUpTo (maskTrue (fun u => eqBool u s) (maskTrue S (outFlow n f))) n = outFlow n f s := by
    have hcongr : sumUpTo (maskTrue (fun u => eqBool u s) (maskTrue S (outFlow n f))) n =
        sumUpTo (fun u => match eqBool u s with | true => outFlow n f u | false => 0) n := by
      apply sumUpTo_congr
      intro u _
      unfold maskTrue
      dsimp only
      cases heq : eqBool u s with
      | false => rfl
      | true =>
        rw [eq_of_eqBool_eq_true heq, hcut.1]
    rw [hcongr]
    exact sumUpTo_point_indicator s (outFlow n f) n hvf.hs
  have hs_in : sumUpTo (maskTrue (fun u => eqBool u s) (maskTrue S (inFlow n f))) n = inFlow n f s := by
    have hcongr : sumUpTo (maskTrue (fun u => eqBool u s) (maskTrue S (inFlow n f))) n =
        sumUpTo (fun u => match eqBool u s with | true => inFlow n f u | false => 0) n := by
      apply sumUpTo_congr
      intro u _
      unfold maskTrue
      dsimp only
      cases heq : eqBool u s with
      | false => rfl
      | true =>
        rw [eq_of_eqBool_eq_true heq, hcut.1]
    rw [hcongr]
    exact sumUpTo_point_indicator s (inFlow n f) n hvf.hs
  have hrest_eq : sumUpTo (maskFalse (fun u => eqBool u s) (maskTrue S (outFlow n f))) n =
      sumUpTo (maskFalse (fun u => eqBool u s) (maskTrue S (inFlow n f))) n := by
    apply sumUpTo_congr
    intro u hu
    unfold maskFalse maskTrue
    dsimp only
    cases heq : eqBool u s with
    | true => rfl
    | false =>
      cases hSu : S u with
      | false => rfl
      | true =>
        dsimp only
        have h_ne_s : u ≠ s := ne_of_eqBool_eq_false heq
        have h_ne_t : u ≠ t := fun hut => by
          rw [hut, hcut.2] at hSu
          exact Bool.noConfusion hSu
        exact hvf.conserved u hu h_ne_s h_ne_t
  rw [hs_out] at hout_split
  rw [hs_in, ← hrest_eq] at hin_split
  -- Combine `sum_outFlow_on_S` and `sum_inFlow_on_S`
  let R := sumUpTo (maskFalse (fun u => eqBool u s) (maskTrue S (outFlow n f))) n
  have h1 : internalFlow n f S + cutOutFlow n f S = outFlow n f s + R := by
    rw [← sum_outFlow_on_S]
    exact hout_split
  have h2 : internalFlow n f S + cutInFlow n f S = inFlow n f s + R := by
    rw [← sum_inFlow_on_S]
    exact hin_split
  have hcomb : (internalFlow n f S + cutInFlow n f S) + outFlow n f s =
      (internalFlow n f S + cutOutFlow n f S) + inFlow n f s := by
    rw [h1, h2]
    rw [Nat.add_assoc (inFlow n f s) R (outFlow n f s),
      Nat.add_comm R (outFlow n f s),
      ← Nat.add_assoc (inFlow n f s) (outFlow n f s) R,
      Nat.add_comm (inFlow n f s) (outFlow n f s),
      Nat.add_assoc (outFlow n f s) R (inFlow n f s),
      Nat.add_comm R (inFlow n f s),
      ← Nat.add_assoc (outFlow n f s) (inFlow n f s) R]
  rw [Nat.add_assoc (internalFlow n f S) (cutInFlow n f S) (outFlow n f s),
    Nat.add_comm (cutInFlow n f S) (outFlow n f s),
    Nat.add_assoc (internalFlow n f S) (cutOutFlow n f S) (inFlow n f s),
    Nat.add_comm (cutOutFlow n f S) (inFlow n f s)] at hcomb
  exact nat_add_left_cancel (internalFlow n f S)
    (outFlow n f s + cutInFlow n f S) (inFlow n f s + cutOutFlow n f S) hcomb

theorem cutOutFlow_le_cutCap {n s t : Nat} {cap f : Nat → Nat → Nat}
    (hvf : ValidFlow n s t cap f) (S : Nat → Bool) :
    cutOutFlow n f S ≤ cutCap n cap S := by
  unfold cutOutFlow cutCap
  apply sumUpTo_le
  intro u hu
  apply sumUpTo_le
  intro v hv
  unfold cutEdgeVal
  cases S u with
  | false => exact Nat.le.refl
  | true =>
    cases S v with
    | true => exact Nat.le.refl
    | false => exact hvf.cap_le u v hu hv

/-- **Theorem B.1 (Parametric Weak Duality — Every `s-t` Cut Upper-Bounds Every Feasible Flow):**
    For EVERY feasible conserved integer flow `f` and EVERY `s-t` cut `S` on an arbitrary
    `n`-vertex graph, `outFlow s <= inFlow s + cutCap S` and `netFlowVal n f s <= cutCap n cap S`. -/
theorem T_B1_weak_duality_flow_le_cut {n s t : Nat} {cap f : Nat → Nat → Nat}
    (hvf : ValidFlow n s t cap f) {S : Nat → Bool} (hcut : IsSTCut s t S) :
    outFlow n f s + cutInFlow n f S = inFlow n f s + cutOutFlow n f S ∧
    outFlow n f s ≤ inFlow n f s + cutCap n cap S ∧
    netFlowVal n f s ≤ cutCap n cap S := by
  have hbal := flow_balance_across_cut hvf hcut
  have hcap := cutOutFlow_le_cutCap hvf S
  have h1 : outFlow n f s ≤ outFlow n f s + cutInFlow n f S :=
    nat_le_add_right (outFlow n f s) (cutInFlow n f S)
  rw [hbal] at h1
  have h2 : outFlow n f s ≤ inFlow n f s + cutCap n cap S :=
    Nat.le_trans h1 (nat_add_le_add_left (inFlow n f s) hcap)
  exact ⟨hbal, h2, nat_sub_le_of_le_add h2⟩

/-! ### Residual Graph, Constructive Reachability Closure, & Strong Optimality Certificate -/

/-- Boolean residual edge predicate: forward unsaturated (`f u v < cap u v`) or backward positive (`0 < f v u`). -/
def resAdj (cap f : Nat → Nat → Nat) (u v : Nat) : Bool :=
  ltBool (f u v) (cap u v) || ltBool 0 (f v u)

/-- Reverse residual edge predicate (`resAdj` transposed) for Picard–Queyranne sink reachability. -/
def revResAdj (cap f : Nat → Nat → Nat) (u v : Nat) : Bool :=
  resAdj cap f v u

/-- Inductive directed path on vertices `0..n-1` under boolean adjacency `adj`. -/
inductive AdjPath (n : Nat) (adj : Nat → Nat → Bool) : Nat → Nat → Prop where
  | refl {u : Nat} : u < n → AdjPath n adj u u
  | step {u v w : Nat} : AdjPath n adj u v → w < n → adj v w = true → AdjPath n adj u w

theorem adjPath_right_lt {n : Nat} {adj : Nat → Nat → Bool} {u v : Nat} :
    AdjPath n adj u v → v < n
  | .refl hu => hu
  | .step _ hw _ => hw

theorem adjPath_trans {n : Nat} {adj : Nat → Nat → Bool} {u v w : Nat}
    (h1 : AdjPath n adj u v) (h2 : AdjPath n adj v w) : AdjPath n adj u w := by
  induction h2 with
  | refl _ => exact h1
  | step _ hw hadj ih => exact AdjPath.step ih hw hadj

theorem revPath_iff_fwdPath {n : Nat} {adj : Nat → Nat → Bool} {u v : Nat} :
    AdjPath n (fun x y => adj y x) u v ↔ AdjPath n adj v u := by
  constructor
  · intro hp
    induction hp with
    | refl hu => exact AdjPath.refl hu
    | step hab hc hcb ih =>
      have hb : _ < n := adjPath_right_lt hab
      exact adjPath_trans (AdjPath.step (AdjPath.refl hc) hb hcb) ih
  · intro hp
    induction hp with
    | refl hu => exact AdjPath.refl hu
    | step hab hc hbc ih =>
      have hb : _ < n := adjPath_right_lt hab
      exact adjPath_trans (AdjPath.step (AdjPath.refl hc) hb hbc) ih

def IsAdjClosed (n : Nat) (adj : Nat → Nat → Bool) (R : Nat → Bool) : Prop :=
  ∀ u v, u < n → v < n → R u = true → adj u v = true → R v = true

/-- Residual closure of a cut `S` (`no residual edge leaves S`). -/
def ResidualClosed (n : Nat) (cap f : Nat → Nat → Nat) (S : Nat → Bool) : Prop :=
  ∀ u v, u < n → v < n → S u = true → S v = false → resAdj cap f u v = false

theorem residualClosed_of_adjClosed {n : Nat} {cap f : Nat → Nat → Nat} {S : Nat → Bool}
    (hcl : IsAdjClosed n (resAdj cap f) S) : ResidualClosed n cap f S := by
  intro u v hu hv hSu hSv
  cases hres : resAdj cap f u v with
  | false => rfl
  | true =>
    have hSv' : S v = true := hcl u v hu hv hSu hres
    rw [hSv] at hSv'
    exact Bool.noConfusion hSv'

theorem saturated_and_zero_back_of_residualClosed {n s t : Nat} {cap f : Nat → Nat → Nat}
    (hvf : ValidFlow n s t cap f) {S : Nat → Bool} (hrcl : ResidualClosed n cap f S) :
    cutOutFlow n f S = cutCap n cap S ∧ cutInFlow n f S = 0 := by
  constructor
  · unfold cutOutFlow cutCap
    apply sumUpTo_congr
    intro u hu
    apply sumUpTo_congr
    intro v hv
    unfold cutEdgeVal
    cases hSu : S u with
    | false => rfl
    | true =>
      cases hSv : S v with
      | true => rfl
      | false =>
        have hres := hrcl u v hu hv hSu hSv
        unfold resAdj at hres
        cases hlt : ltBool (f u v) (cap u v) with
        | true =>
          rw [hlt] at hres
          exact Bool.noConfusion hres
        | false =>
          exact nat_le_antisymm (hvf.cap_le u v hu hv) (le_of_ltBool_eq_false hlt)
  · unfold cutInFlow
    rw [← sumUpTo_zero n]
    apply Eq.symm
    apply sumUpTo_congr
    intro u hu
    rw [← sumUpTo_zero n]
    apply sumUpTo_congr
    intro v hv
    unfold cutEdgeVal
    cases hSu : S u with
    | false => rfl
    | true =>
      cases hSv : S v with
      | true => rfl
      | false =>
        have hres := hrcl u v hu hv hSu hSv
        unfold resAdj at hres
        cases hlt : ltBool (f u v) (cap u v) with
        | true =>
          rw [hlt] at hres
          exact Bool.noConfusion hres
        | false =>
          rw [hlt] at hres
          have hge : f v u ≤ 0 := le_of_ltBool_eq_false hres
          exact Eq.symm (nat_eq_zero_of_le_zero hge)

theorem flow_eq_cut_of_residualClosed {n s t : Nat} {cap f : Nat → Nat → Nat}
    (hvf : ValidFlow n s t cap f) {S : Nat → Bool} (hcut : IsSTCut s t S)
    (hrcl : ResidualClosed n cap f S) :
    outFlow n f s = inFlow n f s + cutCap n cap S ∧
    netFlowVal n f s = cutCap n cap S := by
  have hbal := flow_balance_across_cut hvf hcut
  have hsat := saturated_and_zero_back_of_residualClosed hvf hrcl
  rw [hsat.1, hsat.2, Nat.add_zero] at hbal
  refine ⟨hbal, ?_⟩
  unfold netFlowVal
  rw [hbal]
  have hsub : inFlow n f s + ((inFlow n f s + cutCap n cap S) - inFlow n f s) =
      inFlow n f s + cutCap n cap S :=
    nat_add_sub_of_le (inFlow n f s) (inFlow n f s + cutCap n cap S)
      (nat_le_add_right (inFlow n f s) (cutCap n cap S))
  exact nat_add_left_cancel (inFlow n f s) _ (cutCap n cap S) hsub

/-- Converse Complementary Slackness: ANY `s-t` cut `C` achieving `outFlow s = inFlow s + cutCap C`
    must saturate all forward cut edges and carry zero flow on all backward cut edges,
    and is therefore `ResidualClosed`! -/
theorem residualClosed_of_tight_cut {n s t : Nat} {cap f : Nat → Nat → Nat}
    (hvf : ValidFlow n s t cap f) {C : Nat → Bool} (hcut : IsSTCut s t C)
    (htight : outFlow n f s = inFlow n f s + cutCap n cap C) :
    ResidualClosed n cap f C := by
  have hbal := flow_balance_across_cut hvf hcut
  rw [htight, Nat.add_assoc] at hbal
  have hsum : cutCap n cap C + cutInFlow n f C = cutOutFlow n f C :=
    nat_add_left_cancel (inFlow n f s) _ _ hbal
  have hcap_le : cutOutFlow n f C ≤ cutCap n cap C := cutOutFlow_le_cutCap hvf C
  have hle_self : cutCap n cap C + cutInFlow n f C ≤ cutCap n cap C + 0 := by
    rw [Nat.add_zero, hsum]
    exact hcap_le
  have hin0 : cutInFlow n f C = 0 :=
    nat_eq_zero_of_le_zero (nat_le_of_add_le_add_left hle_self)
  rw [hin0, Nat.add_zero] at hsum
  have hout_eq : cutOutFlow n f C = cutCap n cap C := Eq.symm hsum
  intro u v hu hv hCu hCv
  unfold resAdj
  -- 1. Show `f u v = cap u v` via `sumUpTo_eq_imp_pointwise`
  have hrow_eq := sumUpTo_eq_imp_pointwise
    (fun x => sumUpTo (fun y => cutEdgeVal C f x y) n)
    (fun x => sumUpTo (fun y => cutEdgeVal C cap x y) n)
    n
    (fun x hx => sumUpTo_le _ _ n (fun y hy => by
      unfold cutEdgeVal
      cases C x with
      | false => exact Nat.le.refl
      | true =>
        cases C y with
        | true => exact Nat.le.refl
        | false => exact hvf.cap_le x y hx hy))
    hout_eq u hu
  have hcol_eq := sumUpTo_eq_imp_pointwise
    (fun y => cutEdgeVal C f u y)
    (fun y => cutEdgeVal C cap u y)
    n
    (fun y hy => by
      unfold cutEdgeVal
      rw [hCu]
      cases C y with
      | true => exact Nat.le.refl
      | false => exact hvf.cap_le u y hu hy)
    hrow_eq v hv
  unfold cutEdgeVal at hcol_eq
  rw [hCu, hCv] at hcol_eq
  dsimp only at hcol_eq
  -- 2. Show `f v u = 0` via `sumUpTo_eq_zero_imp_zero`
  have hrow0 := sumUpTo_eq_zero_imp_zero
    (fun x => sumUpTo (fun y => cutEdgeVal C (fun a b => f b a) x y) n) n hin0 u hu
  have hcol0 := sumUpTo_eq_zero_imp_zero
    (fun y => cutEdgeVal C (fun a b => f b a) u y) n hrow0 v hv
  unfold cutEdgeVal at hcol0
  rw [hCu, hCv] at hcol0
  dsimp only at hcol0
  rw [hcol_eq, hcol0]
  cases h1 : ltBool (cap u v) (cap u v) with
  | true => exact False.elim (nat_lt_irrefl (cap u v) (lt_of_ltBool_eq_true h1))
  | false =>
    cases h2 : ltBool 0 0 with
    | true => exact False.elim (nat_lt_irrefl 0 (lt_of_ltBool_eq_true h2))
    | false => rfl

/-! ### Constructive `n`-Step Boolean Reachability Fixed-Point Closure (`[]` Axioms) -/

def anyUpTo (p : Nat → Bool) : Nat → Bool
  | 0 => false
  | m + 1 => anyUpTo p m || p m

theorem anyUpTo_eq_true_of_witness (p : Nat → Bool) :
    ∀ (m u : Nat), u < m → p u = true → anyUpTo p m = true
  | 0, u, hu, _ => False.elim (nat_not_succ_le_zero u hu)
  | m + 1, u, hu, hpu => by
    unfold anyUpTo
    cases hum : eqBool u m with
    | true =>
      rw [← eq_of_eqBool_eq_true hum, hpu]
      cases anyUpTo p u <;> rfl
    | false =>
      have hne : u ≠ m := ne_of_eqBool_eq_false hum
      rw [anyUpTo_eq_true_of_witness p m u (nat_lt_of_lt_succ_of_ne hu hne) hpu]
      rfl

theorem exists_of_anyUpTo_eq_true (p : Nat → Bool) :
    ∀ (m : Nat), anyUpTo p m = true → ∃ u, u < m ∧ p u = true
  | 0, h => Bool.noConfusion h
  | m + 1, h => by
    unfold anyUpTo at h
    cases hp : anyUpTo p m with
    | true =>
      obtain ⟨u, hu, hpu⟩ := exists_of_anyUpTo_eq_true p m hp
      exact ⟨u, Nat.le.step hu, hpu⟩
    | false =>
      rw [hp] at h
      exact ⟨m, Nat.le.refl, h⟩

def stepSet (n : Nat) (adj : Nat → Nat → Bool) (R : Nat → Bool) (v : Nat) : Bool :=
  ltBool v n && (R v || anyUpTo (fun u => R u && adj u v) n)

def iterSet : Nat → (Nat → Nat → Bool) → Nat → (Nat → Bool) → (Nat → Bool)
  | 0, _, _, R => R
  | k + 1, adj, n, R => iterSet k adj n (stepSet n adj R)

def reachFrom (n : Nat) (adj : Nat → Nat → Bool) (src : Nat) : Nat → Bool :=
  iterSet n adj n (fun v => ltBool v n && eqBool v src)

def countSet (R : Nat → Bool) (m : Nat) : Nat :=
  sumUpTo (fun i => match R i with | true => 1 | false => 0) m

theorem countSet_le_bound (R : Nat → Bool) : ∀ (m : Nat), countSet R m ≤ m
  | 0 => Nat.le.refl
  | m + 1 => by
    unfold countSet sumUpTo
    have ih := countSet_le_bound R m
    cases R m with
    | true => exact nat_succ_le_succ ih
    | false =>
      rw [Nat.add_zero]
      exact Nat.le_trans ih (nat_le_succ m)

theorem stepSet_bounded (n : Nat) (adj : Nat → Nat → Bool) (R : Nat → Bool) :
    ∀ v, stepSet n adj R v = true → v < n := by
  intro v hs
  unfold stepSet at hs
  cases hlt : ltBool v n with
  | false =>
    rw [hlt] at hs
    exact Bool.noConfusion hs
  | true => exact lt_of_ltBool_eq_true hlt

theorem stepSet_mono {n : Nat} {adj : Nat → Nat → Bool} {R : Nat → Bool}
    (hbnd : ∀ v, R v = true → v < n) :
    ∀ v, R v = true → stepSet n adj R v = true := by
  intro v hRv
  unfold stepSet
  rw [ltBool_eq_true_of_lt (hbnd v hRv), hRv]
  rfl

theorem countSet_step_ge {n : Nat} {adj : Nat → Nat → Bool} {R : Nat → Bool}
    (hbnd : ∀ v, R v = true → v < n) :
    countSet R n ≤ countSet (stepSet n adj R) n := by
  unfold countSet
  apply sumUpTo_le
  intro i _
  cases hRi : R i with
  | false => exact nat_zero_le _
  | true =>
    rw [stepSet_mono hbnd i hRi]
    exact Nat.le.refl

theorem stepSet_pointwise_eq_of_count_eq {n : Nat} {adj : Nat → Nat → Bool} {R : Nat → Bool}
    (hbnd : ∀ v, R v = true → v < n)
    (hceq : countSet R n = countSet (stepSet n adj R) n) :
    (∀ v, stepSet n adj R v = R v) ∧ IsAdjClosed n adj R := by
  have hpt := sumUpTo_eq_imp_pointwise
    (fun i => match R i with | true => 1 | false => 0)
    (fun i => match stepSet n adj R i with | true => 1 | false => 0)
    n
    (fun i _ => by
      cases hRi : R i with
      | false => exact nat_zero_le _
      | true => rw [stepSet_mono hbnd i hRi]; exact Nat.le.refl)
    hceq
  have hall : ∀ v, stepSet n adj R v = R v := by
    intro v
    cases hlt : ltBool v n with
    | false =>
      have hge : n ≤ v := le_of_ltBool_eq_false hlt
      have hRf : R v = false := by
        cases hRv : R v with
        | false => rfl
        | true => exact False.elim (nat_not_lt_of_le hge (hbnd v hRv))
      unfold stepSet
      rw [hlt, hRf]
      rfl
    | true =>
      have hv : v < n := lt_of_ltBool_eq_true hlt
      have hi := hpt v hv
      cases hRv : R v <;> cases hSv : stepSet n adj R v
      · rfl
      · rw [hRv, hSv] at hi; exact False.elim (Nat.noConfusion hi)
      · rw [hRv, hSv] at hi; exact False.elim (Nat.noConfusion hi)
      · rfl
  refine ⟨hall, ?_⟩
  intro u v hu hv hRu hadj
  have hSv : stepSet n adj R v = true := by
    unfold stepSet
    rw [ltBool_eq_true_of_lt hv]
    have hw : anyUpTo (fun x => R x && adj x v) n = true :=
      anyUpTo_eq_true_of_witness (fun x => R x && adj x v) n u hu (by rw [hRu, hadj]; rfl)
    rw [hw]
    cases R v <;> rfl
  rw [hall v] at hSv
  exact hSv

theorem iterSet_congr (adj : Nat → Nat → Bool) (n : Nat) :
    ∀ (k : Nat) (R1 R2 : Nat → Bool),
      (∀ v, R1 v = R2 v) → ∀ v, iterSet k adj n R1 v = iterSet k adj n R2 v
  | 0, _, _, h, v => h v
  | k + 1, R1, R2, h, v => by
    unfold iterSet
    apply iterSet_congr adj n k
    intro x
    unfold stepSet
    rw [h x]
    have hany : anyUpTo (fun u => R1 u && adj u x) n = anyUpTo (fun u => R2 u && adj u x) n := by
      clear v
      induction n with
      | zero => rfl
      | succ m ih =>
        unfold anyUpTo
        rw [ih, h m]
    rw [hany]

theorem iterSet_closed_of_fuel (n : Nat) (adj : Nat → Nat → Bool) :
    ∀ (k : Nat) (R : Nat → Bool),
      (∀ v, R v = true → v < n) →
      n - countSet R n ≤ k →
      IsAdjClosed n adj (iterSet k adj n R)
  | 0, R, hbnd, hfuel => by
    unfold iterSet
    have hle_n : countSet R n ≤ n := countSet_le_bound R n
    have hge_n : n ≤ countSet R n := by
      have h1 := nat_le_add_sub n (countSet R n)
      have h2 := nat_add_le_add_left (countSet R n) hfuel
      rw [Nat.add_zero] at h2
      exact Nat.le_trans h1 h2
    have hcn : countSet R n = n := nat_le_antisymm hle_n hge_n
    have hstep_le : countSet (stepSet n adj R) n ≤ countSet R n := by
      rw [hcn]
      exact countSet_le_bound (stepSet n adj R) n
    have hceq : countSet R n = countSet (stepSet n adj R) n :=
      nat_le_antisymm (countSet_step_ge hbnd) hstep_le
    exact (stepSet_pointwise_eq_of_count_eq hbnd hceq).2
  | k + 1, R, hbnd, hfuel => by
    cases hceq_b : eqBool (countSet R n) (countSet (stepSet n adj R) n) with
    | true =>
      have hceq := eq_of_eqBool_eq_true hceq_b
      have hfix := stepSet_pointwise_eq_of_count_eq hbnd hceq
      have hiter_eq : ∀ v, iterSet (k + 1) adj n R v = R v := by
        clear hfuel
        induction k with
        | zero =>
          intro v
          exact hfix.1 v
        | succ m ih =>
          intro v
          unfold iterSet
          have h1 := iterSet_congr adj n (m + 1) (stepSet n adj R) R hfix.1 v
          exact Eq.trans h1 (ih v)
      intro u v hu hv hRu hadj
      rw [hiter_eq u] at hRu
      rw [hiter_eq v]
      exact hfix.2 u v hu hv hRu hadj
    | false =>
      have hne := ne_of_eqBool_eq_false hceq_b
      have hge := @countSet_step_ge n adj R hbnd
      have hlt : countSet R n + 1 ≤ countSet (stepSet n adj R) n := by
        cases hlt_b : ltBool (countSet R n) (countSet (stepSet n adj R) n) with
        | true => exact lt_of_ltBool_eq_true hlt_b
        | false =>
          have hle := le_of_ltBool_eq_false hlt_b
          exact False.elim (hne (nat_le_antisymm hge hle))
      have hfuel_next : n - countSet (stepSet n adj R) n ≤ k := by
        have h1 : n ≤ countSet R n + (k + 1) := by
          have ha := nat_le_add_sub n (countSet R n)
          exact Nat.le_trans ha (nat_add_le_add_left (countSet R n) hfuel)
        have h2 : countSet R n + (k + 1) = (countSet R n + 1) + k := by
          rw [Nat.add_comm k 1, ← Nat.add_assoc]
        rw [h2] at h1
        have h3 : n ≤ countSet (stepSet n adj R) n + k :=
          Nat.le_trans h1 (nat_add_le_add_right hlt k)
        exact nat_sub_le_of_le_add h3
      unfold iterSet
      exact iterSet_closed_of_fuel n adj k (stepSet n adj R)
        (stepSet_bounded n adj R) hfuel_next

theorem reachFrom_closed (n : Nat) (adj : Nat → Nat → Bool) (src : Nat) :
    IsAdjClosed n adj (reachFrom n adj src) := by
  unfold reachFrom
  apply iterSet_closed_of_fuel n adj n
  · intro v hv
    cases hlt : ltBool v n with
    | false => rw [hlt] at hv; exact Bool.noConfusion hv
    | true => exact lt_of_ltBool_eq_true hlt
  · exact nat_sub_le_of_le_add (nat_le_add_left (countSet _ n) n)

theorem iterSet_preserves_true (n : Nat) (adj : Nat → Nat → Bool) :
    ∀ (k : Nat) (R : Nat → Bool),
      (∀ v, R v = true → v < n) →
      ∀ v, R v = true → iterSet k adj n R v = true
  | 0, _, _, _, hRv => hRv
  | k + 1, R, hbnd, v, hRv =>
    iterSet_preserves_true n adj k (stepSet n adj R) (stepSet_bounded n adj R)
      v (stepSet_mono hbnd v hRv)

theorem reachFrom_src {n src : Nat} (adj : Nat → Nat → Bool) (hsrc : src < n) :
    reachFrom n adj src src = true := by
  unfold reachFrom
  apply iterSet_preserves_true n adj n
  · intro v hv
    cases hlt : ltBool v n with
    | false => rw [hlt] at hv; exact Bool.noConfusion hv
    | true => exact lt_of_ltBool_eq_true hlt
  · rw [ltBool_eq_true_of_lt hsrc, eqBool_refl src]
    rfl

theorem iterSet_sound_path (n : Nat) (adj : Nat → Nat → Bool) (src : Nat) :
    ∀ (k : Nat) (R : Nat → Bool),
      (∀ v, R v = true → v < n ∧ AdjPath n adj src v) →
      ∀ v, iterSet k adj n R v = true → v < n ∧ AdjPath n adj src v
  | 0, R, hR, v, hv => hR v hv
  | k + 1, R, hR, v, hv => by
    apply iterSet_sound_path n adj src k (stepSet n adj R) ?_ v hv
    intro w hw
    unfold stepSet at hw
    cases hlt : ltBool w n with
    | false => rw [hlt] at hw; exact Bool.noConfusion hw
    | true =>
      have hw_lt : w < n := lt_of_ltBool_eq_true hlt
      rw [hlt] at hw
      cases hRw : R w with
      | true => exact hR w hRw
      | false =>
        rw [hRw] at hw
        obtain ⟨u, _, hru⟩ := exists_of_anyUpTo_eq_true (fun x => R x && adj x w) n hw
        cases hRu : R u with
        | false => rw [hRu] at hru; exact Bool.noConfusion hru
        | true =>
          rw [hRu] at hru
          exact ⟨hw_lt, AdjPath.step (hR u hRu).2 hw_lt hru⟩

theorem reachFrom_iff_adjPath {n src v : Nat} {adj : Nat → Nat → Bool} (hsrc : src < n) :
    reachFrom n adj src v = true ↔ AdjPath n adj src v := by
  constructor
  · intro hr
    unfold reachFrom at hr
    exact (iterSet_sound_path n adj src n (fun x => ltBool x n && eqBool x src) (by
      intro x hx
      cases hlt : ltBool x n with
      | false => rw [hlt] at hx; exact Bool.noConfusion hx
      | true =>
        rw [hlt] at hx
        have heq := eq_of_eqBool_eq_true hx
        rw [heq]
        exact ⟨hsrc, AdjPath.refl hsrc⟩) v hr).2
  · intro hp
    induction hp with
    | refl _ => exact reachFrom_src adj hsrc
    | step hab hc hbc ih =>
      have hb : _ < n := adjPath_right_lt hab
      exact reachFrom_closed n adj src _ _ hb hc ih hbc

/-- Constructive source-minimal residual cut (`source_minimal` in `ahrazzle/soko`). -/
def sourceMinimalCut (n : Nat) (cap f : Nat → Nat → Nat) (s : Nat) : Nat → Bool :=
  reachFrom n (resAdj cap f) s

/-- **Theorem B.2 (Strong Max-Flow = Min-Cut Optimality Certificate):**
    Whenever there is zero residual augmenting path from `s` to `t` (`¬ AdjPath n (resAdj cap f) s t`),
    `S_src := sourceMinimalCut n cap f s` is a valid `s-t` cut satisfying:
    1. Exact primal-dual equality: `netFlowVal n f s = cutCap n cap S_src`,
    2. Global flow optimality: `netFlowVal n f' s <= netFlowVal n f s` for EVERY valid flow `f'`,
    3. Global cut optimality: `cutCap n cap S_src <= cutCap n cap C` for EVERY `s-t` cut `C`. -/
theorem T_B2_zero_augmenting_path_certifies_maxflow_mincut
    {n s t : Nat} {cap f : Nat → Nat → Nat}
    (hvf : ValidFlow n s t cap f)
    (hno_aug : ¬ AdjPath n (resAdj cap f) s t) :
    let S_src := sourceMinimalCut n cap f s
    IsSTCut s t S_src ∧
    netFlowVal n f s = cutCap n cap S_src ∧
    (∀ f', ValidFlow n s t cap f' → netFlowVal n f' s ≤ netFlowVal n f s) ∧
    (∀ C, IsSTCut s t C → cutCap n cap S_src ≤ cutCap n cap C) := by
  intro S_src
  have hSs : S_src s = true := reachFrom_src (resAdj cap f) hvf.hs
  have hSt : S_src t = false := by
    cases hbt : S_src t with
    | false => rfl
    | true =>
      have hp : AdjPath n (resAdj cap f) s t := (reachFrom_iff_adjPath hvf.hs).1 hbt
      exact False.elim (hno_aug hp)
  have hcut : IsSTCut s t S_src := ⟨hSs, hSt⟩
  have hrcl : ResidualClosed n cap f S_src :=
    residualClosed_of_adjClosed (reachFrom_closed n (resAdj cap f) s)
  have heq := (flow_eq_cut_of_residualClosed hvf hcut hrcl).2
  refine ⟨hcut, heq, ?_, ?_⟩
  · intro f' hvf'
    rw [heq]
    exact (T_B1_weak_duality_flow_le_cut hvf' hcut).2.2
  · intro C hcutC
    rw [← heq]
    exact (T_B1_weak_duality_flow_le_cut hvf hcutC).2.2

/-! ## Section 2: Parametric Conservation Invariant & `BedrockConserved` Quotient Bounds -/

/-- Exact `k`-step transition path in an arbitrary state-transition system. -/
inductive ReachSteps {State : Type} (Step : State → State → Prop) : Nat → State → State → Prop where
  | zero (u : State) : ReachSteps Step 0 u u
  | succ {k : Nat} {u v w : State} : Step u v → ReachSteps Step k v w → ReachSteps Step (k + 1) u w

/-- Finite-horizon reachability (`exists k, ReachSteps Step k u v`). -/
def Reachable {State : Type} (Step : State → State → Prop) (u v : State) : Prop :=
  ∃ k : Nat, ReachSteps Step k u v

theorem potential_nonincreasing_on_steps {State : Type} {Step : State → State → Prop}
    {Phi : State → Nat} (hinv : ∀ u v, Step u v → Phi v ≤ Phi u)
    {k : Nat} {u w : State} (hp : ReachSteps Step k u w) : Phi w ≤ Phi u := by
  induction hp with
  | zero _ => exact Nat.le.refl
  | succ hstep _ ih => exact Nat.le_trans ih (hinv _ _ hstep)

/-- **Theorem B.3 (Parametric Potential Conservation & Unreachability Soundness):**
    For ANY transition system `(State, Step)` and nonnegative integer potential `Phi`:
    1. If `Phi(v) <= Phi(u)` on every legal step `u -> v`, then `Phi(w) <= Phi(s0)` along every
       `k`-step path, and EVERY target `t` with `Phi(s0) < Phi(t)` (`Phi(t) > Phi(s0)`) is
       provably unreachable at every finite length `k` (`¬ Reachable Step s0 t`).
    2. If `Phi(v) = Phi(u)` (exact conservation), then ANY `t` with `Phi(t) != Phi(s0)` is
       provably unreachable (`¬ Reachable Step s0 t`). -/
theorem T_B3_conservation_invariant_unreachability
    {State : Type} (Step : State → State → Prop) (Phi : State → Nat) :
    ((∀ u v, Step u v → Phi v ≤ Phi u) →
      (∀ k s0 w, ReachSteps Step k s0 w → Phi w ≤ Phi s0) ∧
      (∀ s0 t, Phi s0 < Phi t → ¬ Reachable Step s0 t)) ∧
    ((∀ u v, Step u v → Phi v = Phi u) →
      ∀ s0 t, Phi t ≠ Phi s0 → ¬ Reachable Step s0 t) := by
  constructor
  · intro hinv
    refine ⟨fun k s0 w hp => potential_nonincreasing_on_steps hinv hp, ?_⟩
    intro s0 t hgt ⟨k, hp⟩
    have hle : Phi t ≤ Phi s0 := potential_nonincreasing_on_steps hinv hp
    exact nat_not_lt_of_le hle hgt
  · intro heq s0 t hne ⟨k, hp⟩
    have hconst : ∀ {m : Nat} {a b : State}, ReachSteps Step m a b → Phi b = Phi a := by
      intro m a b hpath
      induction hpath with
      | zero _ => rfl
      | succ hs _ ih => exact Eq.trans ih (heq _ _ hs)
    exact hne (hconst hp)

/-- Weighted finite-path relation accumulating exact nonnegative integer step costs. -/
inductive WeightedPath {State : Type} (WStep : State → State → Nat → Prop) :
    State → State → Nat → Prop where
  | refl (u : State) : WeightedPath WStep u u 0
  | cons {u v w : State} {c total : Nat} :
      WStep u v c → WeightedPath WStep v w total → WeightedPath WStep u w (c + total)

/-- **Theorem B.4 (`BedrockConserved` 2-Sided Collar Bound & Zero-Self-Loop Deficit Lower Bound):**
    Formalizes the two core soundness invariants of `BedrockConservedSwitch3x3_15PDB`:
    1. **2-Sided Collar Conservation:** When `kIn(s) + ((inc0+blk0)+(inc1+blk1)+(inc2+blk2)) <= Phi(s)`,
       `Phi` is non-increasing on `Step`, and `Phi(s0) <= M`, every reachable state `s` satisfies
       `(inc0+blk0)+(inc1+blk1)+(inc2+blk2) <= M - kIn(s)`, and any state violating `kIn + collar <= M`
       is unreachable from `s0`.
    2. **Zero-Self-Loop Pre-Funded Deficit (`h(proj s) + (K - m s)`):** When quotient distance `h`
       satisfies `h(proj u) <= c + h(proj v)` and activation count `m` satisfies `m(v) <= m(u)` on
       quotient-changing steps (`proj u != proj v`) and `m(v) <= m(u) + c` on quotient self-loops
       (`proj u = proj v`), then `h(proj s0) + (K - m s0) <= totalCost` for EVERY weighted path from
       `s0` to any goal `g` with `h(proj g) = 0` and `K <= m(g)`. -/
theorem T_B4_bedrock_collar_and_deficit_bounds :
    -- Part 1: 2-sided collar obstacle conservation (`M = 9` in Room III-14 when `nbud = 0`)
    (∀ {State : Type} (Step : State → State → Prop)
       (Phi kIn inc0 blk0 inc1 blk1 inc2 blk2 : State → Nat) (M : Nat) (s0 : State),
       (∀ u v, Step u v → Phi v ≤ Phi u) →
       (∀ s, kIn s + ((inc0 s + blk0 s) + (inc1 s + blk1 s) + (inc2 s + blk2 s)) ≤ Phi s) →
       Phi s0 ≤ M →
       (∀ s, Reachable Step s0 s →
         (inc0 s + blk0 s) + (inc1 s + blk1 s) + (inc2 s + blk2 s) ≤ M - kIn s) ∧
       (∀ t, M < kIn t + ((inc0 t + blk0 t) + (inc1 t + blk1 t) + (inc2 t + blk2 t)) →
         ¬ Reachable Step s0 t)) ∧
    -- Part 2: Zero-self-loop pre-funded activation deficit lower bound (`h_quot + max(0, K - m)`)
    (∀ {State : Type} (WStep : State → State → Nat → Prop)
       (proj : State → Nat) (h : Nat → Nat) (m : State → Nat) (K : Nat),
       (∀ u v c, WStep u v c → h (proj u) ≤ c + h (proj v)) →
       (∀ u v c, WStep u v c →
         (proj u = proj v ∧ m v ≤ m u + c) ∨ (proj u ≠ proj v ∧ m v ≤ m u)) →
       ∀ s0 g totalCost,
         WeightedPath WStep s0 g totalCost →
         h (proj g) = 0 → K ≤ m g →
         h (proj s0) + (K - m s0) ≤ totalCost) := by
  constructor
  · intro State Step Phi kIn inc0 blk0 inc1 blk1 inc2 blk2 M s0 hinv hpart hM
    refine ⟨?_, ?_⟩
    · intro s ⟨k, hp⟩
      have hphi : Phi s ≤ M := Nat.le_trans (potential_nonincreasing_on_steps hinv hp) hM
      have hsum : kIn s + ((inc0 s + blk0 s) + (inc1 s + blk1 s) + (inc2 s + blk2 s)) ≤ M :=
        Nat.le_trans (hpart s) hphi
      have hsum2 : (inc0 s + blk0 s) + (inc1 s + blk1 s) + (inc2 s + blk2 s) ≤ M := by
        have hz := nat_le_add_left (kIn s) ((inc0 s + blk0 s) + (inc1 s + blk1 s) + (inc2 s + blk2 s))
        exact Nat.le_trans hz hsum
      have hsubM : kIn s + (M - kIn s) = M := by
        have hkM : kIn s ≤ M := by
          have hz := nat_le_add_right (kIn s) ((inc0 s + blk0 s) + (inc1 s + blk1 s) + (inc2 s + blk2 s))
          exact Nat.le_trans hz hsum
        exact nat_add_sub_of_le (kIn s) M hkM
      rw [← hsubM] at hsum
      exact nat_le_of_add_le_add_left hsum
    · intro t hviol hreach
      obtain ⟨k, hp⟩ := hreach
      have hphi : Phi t ≤ M := Nat.le_trans (potential_nonincreasing_on_steps hinv hp) hM
      have hsum : kIn t + ((inc0 t + blk0 t) + (inc1 t + blk1 t) + (inc2 t + blk2 t)) ≤ M :=
        Nat.le_trans (hpart t) hphi
      exact nat_not_lt_of_le hsum hviol
  · intro State WStep proj h m K hstep hmstep s0 g totalCost hpath hg0 hKg
    -- Prove step consistency of combined potential `H(s) := h(proj s) + (K - m s)`:
    have hcomb_step : ∀ u v c, WStep u v c →
        h (proj u) + (K - m u) ≤ c + (h (proj v) + (K - m v)) := by
      intro u v c hw
      cases hmstep u v c hw with
      | inl hself =>
        -- Self-loop in quotient (`proj u = proj v`) with `m v <= m u + c`
        have hproj : proj u = proj v := hself.1
        have hmv : m v ≤ m u + c := hself.2
        rw [hproj]
        -- Show `K - m u <= c + (K - m v)`:
        have hdef : K - m u ≤ c + (K - m v) := by
          have hk1 : K ≤ m v + (K - m v) := nat_le_add_sub K (m v)
          have hk2 : m v + (K - m v) ≤ (m u + c) + (K - m v) :=
            nat_add_le_add_right hmv (K - m v)
          rw [Nat.add_assoc (m u) c (K - m v)] at hk2
          exact nat_sub_le_of_le_add (Nat.le_trans hk1 hk2)
        have hadd := nat_add_le_add_left (h (proj v)) hdef
        rw [← Nat.add_assoc (h (proj v)) c (K - m v),
          Nat.add_comm (h (proj v)) c,
          Nat.add_assoc c (h (proj v)) (K - m v)] at hadd
        exact hadd
      | inr hchg =>
        -- Quotient-changing step (`m v <= m u`) with `h(proj u) <= c + h(proj v)`
        have hmv : m v ≤ m u := hchg.2
        have hdef : K - m u ≤ K - m v := by
          have hk1 : K ≤ m v + (K - m v) := nat_le_add_sub K (m v)
          have hk2 : m v + (K - m v) ≤ m u + (K - m v) :=
            nat_add_le_add_right hmv (K - m v)
          exact nat_sub_le_of_le_add (Nat.le_trans hk1 hk2)
        have hh : h (proj u) ≤ c + h (proj v) := hstep u v c hw
        have hsum := nat_add_le_add hh hdef
        rw [Nat.add_assoc c (h (proj v)) (K - m v)] at hsum
        exact hsum
    -- Induct along `WeightedPath`
    have hind : ∀ {u w tot}, WeightedPath WStep u w tot →
        h (proj u) + (K - m u) ≤ tot + (h (proj w) + (K - m w)) := by
      intro u w tot hp
      induction hp with
      | refl _ =>
        rw [Nat.zero_add]
        exact Nat.le.refl
      | @cons a b d c rem hw _ ih =>
        have hs := hcomb_step a b c hw
        have h2 := nat_add_le_add_left c ih
        rw [← Nat.add_assoc c rem _] at h2
        exact Nat.le_trans hs h2
    have hfin := hind hpath
    rw [hg0, nat_sub_eq_zero_of_le hKg, Nat.add_zero] at hfin
    exact hfin

/-! ### Concrete `BedrockConserved` 2D Grid & 2-Sided Collar Push Instantiation -/

/-- Eight disjoint cell zones of a concrete 2-sided collar Sokoban board (`BedrockConserved`):
    interior room (`interior`), 3 two-sided collar channels (`inc0/blk0`, `inc1/blk1`, `inc2/blk2`),
    and exterior / dead-end drain alcove (`exterior`). -/
inductive BedrockZone : Type where
  | interior : BedrockZone
  | inc0 : BedrockZone
  | blk0 : BedrockZone
  | inc1 : BedrockZone
  | blk1 : BedrockZone
  | inc2 : BedrockZone
  | blk2 : BedrockZone
  | exterior : BedrockZone

def BedrockZone.isInOrCollar : BedrockZone → Bool
  | .interior => true
  | .inc0 => true
  | .blk0 => true
  | .inc1 => true
  | .blk1 => true
  | .inc2 => true
  | .blk2 => true
  | .exterior => false

def BedrockZone.toNat : BedrockZone → Nat
  | .interior => 0
  | .inc0 => 1
  | .blk0 => 2
  | .inc1 => 3
  | .blk1 => 4
  | .inc2 => 5
  | .blk2 => 6
  | .exterior => 7

def BedrockZone.eqZone (a b : BedrockZone) : Bool :=
  eqBool a.toNat b.toNat

/-- Four cardinal grid movement/push directions. -/
inductive GridDir : Type where
  | up : GridDir
  | down : GridDir
  | left : GridDir
  | right : GridDir

def GridDir.opp : GridDir → GridDir
  | .up => .down
  | .down => .up
  | .left => .right
  | .right => .left

/-- Concrete 2D Sokoban room geometry with walls, collar zone partition, 4-neighbor adjacency,
    and dead-end exterior pocket geometry (no player can stand behind an exterior box to push it
    back into the conserved interior + collar region). -/
structure BedrockGeometry where
  rows : Nat
  cols : Nat
  isWall : Nat → Bool
  zoneOf : Nat → BedrockZone
  stepCell : Nat → GridDir → Option Nat
  step_in_bounds : ∀ c d c', stepCell c d = some c' → c' < rows * cols
  step_ne : ∀ c d c', stepCell c d = some c' → c ≠ c'
  step_symm : ∀ c d c', stepCell c d = some c' → stepCell c' d.opp = some c
  exterior_pocket_irreversible :
    ∀ b d dst p,
      b < rows * cols →
      isWall b = false →
      (zoneOf b).isInOrCollar = false →
      stepCell b d = some dst →
      (zoneOf dst).isInOrCollar = true →
      stepCell b d.opp = some p →
      isWall p = true

/-- Concrete dynamic Sokoban board state: player cell index and box occupancy predicate. -/
structure BedrockConservedState where
  player : Nat
  hasBox : Nat → Bool

def movedBoxes (hasBox : Nat → Bool) (src dst : Nat) (i : Nat) : Bool :=
  match eqBool i src with
  | true => false
  | false =>
    match eqBool i dst with
    | true => true
    | false => hasBox i

/-- Genuine 2D Sokoban legal transition relation (cardinal walk or cardinal box push). -/
inductive BedrockStep (g : BedrockGeometry) :
    BedrockConservedState → BedrockConservedState → Prop where
  | walk {s : BedrockConservedState} {d : GridDir} {p' : Nat}
      (hp_in : s.player < g.rows * g.cols)
      (hp_floor : g.isWall s.player = false)
      (hstep : g.stepCell s.player d = some p')
      (hwall : g.isWall p' = false)
      (hempty : s.hasBox p' = false) :
      BedrockStep g s ⟨p', s.hasBox⟩
  | push {s : BedrockConservedState} {d : GridDir} {b dst : Nat}
      (hp_in : s.player < g.rows * g.cols)
      (hp_floor : g.isWall s.player = false)
      (hb_step : g.stepCell s.player d = some b)
      (hb_wall : g.isWall b = false)
      (hb_box : s.hasBox b = true)
      (hdst_step : g.stepCell b d = some dst)
      (hdst_wall : g.isWall dst = false)
      (hdst_empty : s.hasBox dst = false) :
      BedrockStep g s ⟨b, movedBoxes s.hasBox b dst⟩

def boolNat : Bool → Nat
  | true => 1
  | false => 0

def countBoxPred (n : Nat) (hasBox pred : Nat → Bool) : Nat :=
  sumUpTo (fun i => boolNat (hasBox i && pred i)) n

def bedrockTotalBoxes (g : BedrockGeometry) (s : BedrockConservedState) : Nat :=
  countBoxPred (g.rows * g.cols) s.hasBox (fun _ => true)

def bedrockPhi (g : BedrockGeometry) (s : BedrockConservedState) : Nat :=
  countBoxPred (g.rows * g.cols) s.hasBox (fun i => (g.zoneOf i).isInOrCollar)

def bedrockZoneCount (g : BedrockGeometry) (z : BedrockZone) (s : BedrockConservedState) : Nat :=
  countBoxPred (g.rows * g.cols) s.hasBox (fun i => (g.zoneOf i).eqZone z)

def bedrockCollar (g : BedrockGeometry) (s : BedrockConservedState) : Nat :=
  (bedrockZoneCount g .inc0 s + bedrockZoneCount g .blk0 s) +
  (bedrockZoneCount g .inc1 s + bedrockZoneCount g .blk1 s) +
  (bedrockZoneCount g .inc2 s + bedrockZoneCount g .blk2 s)

theorem countBoxPred_movedBoxes (n src dst : Nat) (hasBox pred : Nat → Bool)
    (hsrc : src < n) (hdst : dst < n) (hne : src ≠ dst)
    (hbox_src : hasBox src = true) (hbox_dst : hasBox dst = false) :
    countBoxPred n (movedBoxes hasBox src dst) pred + boolNat (pred src) =
      countBoxPred n hasBox pred + boolNat (pred dst) := by
  unfold countBoxPred
  have hind_src := sumUpTo_point_indicator src (fun _ => boolNat (pred src)) n hsrc
  have hind_dst := sumUpTo_point_indicator dst (fun _ => boolNat (pred dst)) n hdst
  rw [← hind_src, ← hind_dst, ← sumUpTo_add, ← sumUpTo_add]
  apply sumUpTo_congr
  intro i _
  cases his : eqBool i src with
  | true =>
    have heq : i = src := eq_of_eqBool_eq_true his
    have hnd : eqBool i dst = false := eqBool_eq_false_of_ne (fun h => hne (Eq.trans (Eq.symm heq) h))
    unfold movedBoxes
    rw [his, hnd, heq, hbox_src]
    change 0 + boolNat (pred src) = boolNat (pred src) + 0
    rw [Nat.zero_add, Nat.add_zero]
  | false =>
    cases hid : eqBool i dst with
    | true =>
      have heq : i = dst := eq_of_eqBool_eq_true hid
      unfold movedBoxes
      rw [his, hid, heq, hbox_dst]
      change boolNat (pred dst) + 0 = 0 + boolNat (pred dst)
      rw [Nat.add_zero, Nat.zero_add]
    | false =>
      unfold movedBoxes
      rw [his, hid]

theorem bedrockStep_conserves_totalBoxes (g : BedrockGeometry) {u v : BedrockConservedState}
    (hstep : BedrockStep g u v) :
    bedrockTotalBoxes g v = bedrockTotalBoxes g u := by
  cases hstep with
  | walk _ _ _ _ _ => rfl
  | @push d b dst _ _ hb_step _ hb_box hdst_step _ hdst_empty =>
    unfold bedrockTotalBoxes
    have hb_in : b < g.rows * g.cols := g.step_in_bounds u.player d b hb_step
    have hdst_in : dst < g.rows * g.cols := g.step_in_bounds b d dst hdst_step
    have hne : b ≠ dst := g.step_ne b d dst hdst_step
    have hcnt := countBoxPred_movedBoxes (g.rows * g.cols) b dst u.hasBox (fun _ => true)
      hb_in hdst_in hne hb_box hdst_empty
    exact nat_add_right_cancel 1 _ _ hcnt

theorem bedrockStep_phi_nonincreasing (g : BedrockGeometry) {u v : BedrockConservedState}
    (hstep : BedrockStep g u v) :
    bedrockPhi g v ≤ bedrockPhi g u := by
  cases hstep with
  | walk _ _ _ _ _ => exact Nat.le.refl
  | @push d b dst _ hp_floor hb_step hb_wall hb_box hdst_step _ hdst_empty =>
    unfold bedrockPhi
    have hb_in : b < g.rows * g.cols := g.step_in_bounds u.player d b hb_step
    have hdst_in : dst < g.rows * g.cols := g.step_in_bounds b d dst hdst_step
    have hne : b ≠ dst := g.step_ne b d dst hdst_step
    have hcnt := countBoxPred_movedBoxes (g.rows * g.cols) b dst u.hasBox
      (fun i => (g.zoneOf i).isInOrCollar) hb_in hdst_in hne hb_box hdst_empty
    cases hzb : (g.zoneOf b).isInOrCollar with
    | true =>
      cases hzd : (g.zoneOf dst).isInOrCollar with
      | true =>
        rw [hzb, hzd] at hcnt
        have heq := nat_add_right_cancel 1 _ _ hcnt
        rw [heq]
        exact Nat.le.refl
      | false =>
        rw [hzb, hzd] at hcnt
        change countBoxPred (g.rows * g.cols) (movedBoxes u.hasBox b dst)
          (fun i => (g.zoneOf i).isInOrCollar) + 1 =
          countBoxPred (g.rows * g.cols) u.hasBox (fun i => (g.zoneOf i).isInOrCollar) at hcnt
        dsimp only
        rw [← hcnt]
        exact nat_le_succ _
    | false =>
      cases hzd : (g.zoneOf dst).isInOrCollar with
      | false =>
        rw [hzb, hzd] at hcnt
        change countBoxPred (g.rows * g.cols) (movedBoxes u.hasBox b dst)
          (fun i => (g.zoneOf i).isInOrCollar) =
          countBoxPred (g.rows * g.cols) u.hasBox (fun i => (g.zoneOf i).isInOrCollar) at hcnt
        dsimp only
        rw [hcnt]
        exact Nat.le.refl
      | true =>
        have hback : g.stepCell b d.opp = some u.player := g.step_symm u.player d b hb_step
        have hwall_p : g.isWall u.player = true :=
          g.exterior_pocket_irreversible b d dst u.player hb_in hb_wall hzb hdst_step hzd hback
        rw [hp_floor] at hwall_p
        exact Bool.noConfusion hwall_p

theorem bedrockZone_pointwise_partition (hasB : Bool) (z : BedrockZone) :
    boolNat (hasB && z.eqZone .interior) +
    ((boolNat (hasB && z.eqZone .inc0) + boolNat (hasB && z.eqZone .blk0)) +
     (boolNat (hasB && z.eqZone .inc1) + boolNat (hasB && z.eqZone .blk1)) +
     (boolNat (hasB && z.eqZone .inc2) + boolNat (hasB && z.eqZone .blk2))) =
    boolNat (hasB && z.isInOrCollar) := by
  cases hasB <;> cases z <;> rfl

theorem bedrock_collar_partition_exact (g : BedrockGeometry) (s : BedrockConservedState) :
    bedrockZoneCount g .interior s + bedrockCollar g s = bedrockPhi g s := by
  unfold bedrockCollar bedrockZoneCount bedrockPhi countBoxPred
  rw [← sumUpTo_add, ← sumUpTo_add, ← sumUpTo_add, ← sumUpTo_add, ← sumUpTo_add, ← sumUpTo_add]
  apply sumUpTo_congr
  intro i _
  exact bedrockZone_pointwise_partition (s.hasBox i) (g.zoneOf i)

/-- Concrete 4x5 (20-cell) 2-sided collar Sokoban room geometry (`roomIII14Geom`):
    Row 0 (0..4): `interior` floor cells (`0..4`)
    Row 1 (5..9): `interior` (`5, 6`), `inc0` (`7`), `blk0` (`8`), `inc1` (`9`)
    Row 2 (10..14): `blk1` (`10`), `inc2` (`11`), `blk2` (`12`), `interior` (`13, 14`)
    Row 3 (15..19): walls (`15, 16, 18, 19`) surrounding the dead-end `exterior` drain alcove `17`. -/
def optIsSome {α : Type} : Option α → Prop
  | none => False
  | some _ => 0 = 0

theorem opt_none_ne_some {α : Type} {x : α} (h : (none : Option α) = some x) : False :=
  Eq.subst (motive := optIsSome) (Eq.symm h) rfl

theorem opt_some_inj {α : Type} {x y : α} (h : some x = some y) : x = y :=
  congrArg (fun o => match o with | some v => v | none => x) h

def mod5Local : Nat → Nat
  | 0 => 0
  | 1 => 1
  | 2 => 2
  | 3 => 3
  | 4 => 4
  | n + 5 => mod5Local n

def boolCond {α : Type} : Bool → α → α → α
  | true, a, _ => a
  | false, _, b => b

def roomIII14IsWall (c : Nat) : Bool :=
  eqBool c 15 || eqBool c 16 || eqBool c 18 || eqBool c 19

def roomIII14Zone (c : Nat) : BedrockZone :=
  boolCond (eqBool c 7) .inc0
    (boolCond (eqBool c 8) .blk0
      (boolCond (eqBool c 9) .inc1
        (boolCond (eqBool c 10) .blk1
          (boolCond (eqBool c 11) .inc2
            (boolCond (eqBool c 12) .blk2
              (boolCond (leBool 15 c && ltBool c 20) .exterior .interior))))))

def roomIII14Step (c : Nat) (d : GridDir) : Option Nat :=
  match d with
  | .up => boolCond (leBool 5 c && ltBool c 20) (some (c - 5)) none
  | .down => boolCond (ltBool c 15) (some (c + 5)) none
  | .left => boolCond (ltBool c 20 && !(eqBool (mod5Local c) 0)) (some (c - 1)) none
  | .right => boolCond (ltBool c 20 && !(eqBool (mod5Local c) 4)) (some (c + 1)) none

def checkAllNat (P : Nat → Bool) : Nat → Bool
  | 0 => true
  | n + 1 => P n && checkAllNat P n

theorem of_checkAllNat (P : Nat → Bool) :
    ∀ (m : Nat), checkAllNat P m = true → ∀ (k : Nat), k < m → P k = true
  | 0, _, _, hk => False.elim (nat_not_succ_le_zero _ hk)
  | m + 1, hall, k, hk => by
    cases hpm : P m with
    | false =>
      unfold checkAllNat at hall
      rw [hpm] at hall
      exact Bool.noConfusion hall
    | true =>
      unfold checkAllNat at hall
      rw [hpm] at hall
      cases hlt : ltBool k m with
      | true => exact of_checkAllNat P m hall k (lt_of_ltBool_eq_true hlt)
      | false =>
        have hge : m ≤ k := le_of_ltBool_eq_false hlt
        have hle : k ≤ m := nat_le_of_succ_le_succ hk
        have heq : k = m := nat_le_antisymm hle hge
        rw [heq]
        exact hpm

theorem roomIII14_step_none_of_ge20 (c : Nat) (d : GridDir) (hge : 20 ≤ c) :
    roomIII14Step c d = none := by
  have hlt20 : ltBool c 20 = false := by
    cases hb : ltBool c 20 with
    | false => rfl
    | true => exact False.elim (nat_not_lt_of_le hge (lt_of_ltBool_eq_true hb))
  have hlt15 : ltBool c 15 = false := by
    cases hb : ltBool c 15 with
    | false => rfl
    | true =>
      have h15_20 : 15 ≤ 20 := le_of_leBool_eq_true 15 20 rfl
      exact False.elim (nat_not_lt_of_le (Nat.le_trans h15_20 hge) (lt_of_ltBool_eq_true hb))
  cases d with
  | up =>
    unfold roomIII14Step
    rw [hlt20]
    cases leBool 5 c <;> rfl
  | down =>
    unfold roomIII14Step
    rw [hlt15]
    rfl
  | left =>
    unfold roomIII14Step
    rw [hlt20]
    rfl
  | right =>
    unfold roomIII14Step
    rw [hlt20]
    rfl

def checkStepBoundsAt (c : Nat) (d : GridDir) : Bool :=
  match roomIII14Step c d with
  | none => true
  | some c' => ltBool c' 20

def checkStepNeAt (c : Nat) (d : GridDir) : Bool :=
  match roomIII14Step c d with
  | none => true
  | some c' => !(eqBool c c')

def checkStepSymmAt (c : Nat) (d : GridDir) : Bool :=
  match roomIII14Step c d with
  | none => true
  | some c' =>
    match roomIII14Step c' d.opp with
    | none => false
    | some c'' => eqBool c'' c

def checkPocketAt (b : Nat) (d : GridDir) : Bool :=
  match roomIII14IsWall b with
  | true => true
  | false =>
    match (roomIII14Zone b).isInOrCollar with
    | true => true
    | false =>
      match roomIII14Step b d with
      | none => true
      | some dst =>
        match (roomIII14Zone dst).isInOrCollar with
        | false => true
        | true =>
          match roomIII14Step b d.opp with
          | none => true
          | some p => roomIII14IsWall p

def allDirsCheck (f : Nat → GridDir → Bool) (c : Nat) : Bool :=
  f c .up && f c .down && f c .left && f c .right

theorem bool_and_elim {a b : Bool} (h : (a && b) = true) : a = true ∧ b = true := by
  cases a with
  | true => exact ⟨rfl, h⟩
  | false => exact Bool.noConfusion h

theorem of_allDirsCheck (f : Nat → GridDir → Bool) (c : Nat)
    (h : allDirsCheck f c = true) (d : GridDir) : f c d = true := by
  unfold allDirsCheck at h
  have h123 := (bool_and_elim h).1
  have h4 := (bool_and_elim h).2
  have h12 := (bool_and_elim h123).1
  have h3 := (bool_and_elim h123).2
  have h1 := (bool_and_elim h12).1
  have h2 := (bool_and_elim h12).2
  cases d with
  | up => exact h1
  | down => exact h2
  | left => exact h3
  | right => exact h4

theorem roomIII14_step_in_bounds (c : Nat) (d : GridDir) (c' : Nat)
    (h : roomIII14Step c d = some c') : c' < 20 := by
  cases hlt : ltBool c 20 with
  | false =>
    have hnone := roomIII14_step_none_of_ge20 c d (le_of_ltBool_eq_false hlt)
    rw [hnone] at h
    exact False.elim (opt_none_ne_some h)
  | true =>
    have hchk : checkStepBoundsAt c d = true :=
      of_allDirsCheck checkStepBoundsAt c
        (of_checkAllNat (allDirsCheck checkStepBoundsAt) 20 rfl c (lt_of_ltBool_eq_true hlt)) d
    unfold checkStepBoundsAt at hchk
    rw [h] at hchk
    exact lt_of_ltBool_eq_true hchk

theorem roomIII14_step_ne (c : Nat) (d : GridDir) (c' : Nat)
    (h : roomIII14Step c d = some c') : c ≠ c' := by
  cases hlt : ltBool c 20 with
  | false =>
    have hnone := roomIII14_step_none_of_ge20 c d (le_of_ltBool_eq_false hlt)
    rw [hnone] at h
    exact False.elim (opt_none_ne_some h)
  | true =>
    have hchk : checkStepNeAt c d = true :=
      of_allDirsCheck checkStepNeAt c
        (of_checkAllNat (allDirsCheck checkStepNeAt) 20 rfl c (lt_of_ltBool_eq_true hlt)) d
    unfold checkStepNeAt at hchk
    rw [h] at hchk
    dsimp only at hchk
    cases heq : eqBool c c' with
    | false => exact ne_of_eqBool_eq_false heq
    | true => rw [heq] at hchk; exact Bool.noConfusion hchk

theorem roomIII14_step_symm (c : Nat) (d : GridDir) (c' : Nat)
    (h : roomIII14Step c d = some c') : roomIII14Step c' d.opp = some c := by
  cases hlt : ltBool c 20 with
  | false =>
    have hnone := roomIII14_step_none_of_ge20 c d (le_of_ltBool_eq_false hlt)
    rw [hnone] at h
    exact False.elim (opt_none_ne_some h)
  | true =>
    have hchk : checkStepSymmAt c d = true :=
      of_allDirsCheck checkStepSymmAt c
        (of_checkAllNat (allDirsCheck checkStepSymmAt) 20 rfl c (lt_of_ltBool_eq_true hlt)) d
    unfold checkStepSymmAt at hchk
    rw [h] at hchk
    dsimp only at hchk
    cases hrev : roomIII14Step c' d.opp with
    | none => rw [hrev] at hchk; exact Bool.noConfusion hchk
    | some c'' =>
      rw [hrev] at hchk
      dsimp only at hchk
      have heq : c'' = c := eq_of_eqBool_eq_true hchk
      rw [heq]

theorem roomIII14_pocket_irreversible
    (b : Nat) (d : GridDir) (dst p : Nat)
    (hb : b < 20)
    (hw : roomIII14IsWall b = false)
    (hz : (roomIII14Zone b).isInOrCollar = false)
    (hdst : roomIII14Step b d = some dst)
    (hzd : (roomIII14Zone dst).isInOrCollar = true)
    (hback : roomIII14Step b d.opp = some p) :
    roomIII14IsWall p = true := by
  have hchk : checkPocketAt b d = true :=
    of_allDirsCheck checkPocketAt b
      (of_checkAllNat (allDirsCheck checkPocketAt) 20 rfl b hb) d
  unfold checkPocketAt at hchk
  rw [hw] at hchk; dsimp only at hchk
  rw [hz] at hchk; dsimp only at hchk
  rw [hdst] at hchk; dsimp only at hchk
  rw [hzd] at hchk; dsimp only at hchk
  rw [hback] at hchk; dsimp only at hchk
  exact hchk

def roomIII14Geom : BedrockGeometry where
  rows := 4
  cols := 5
  isWall := roomIII14IsWall
  zoneOf := roomIII14Zone
  stepCell := roomIII14Step
  step_in_bounds := roomIII14_step_in_bounds
  step_ne := roomIII14_step_ne
  step_symm := roomIII14_step_symm
  exterior_pocket_irreversible := roomIII14_pocket_irreversible

/-- Concrete initial board (`M = 9` boxes: 5 in `interior` {0,1,2,3,5}, 4 in collar {8,9,10,12};
    player at cell `7`, ready to push box `12` down into the dead-end exterior drain `17`). -/
def roomIII14InitBoxes (c : Nat) : Bool :=
  eqBool c 0 || eqBool c 1 || eqBool c 2 || eqBool c 3 || eqBool c 5 ||
  eqBool c 8 || eqBool c 9 || eqBool c 10 || eqBool c 12

def roomIII14Init : BedrockConservedState := ⟨7, roomIII14InitBoxes⟩

/-- State obtained after one legal Sokoban push of box `12 -> 17` (`Phi` drops `9 -> 8`). -/
def roomIII14AfterDrain : BedrockConservedState :=
  ⟨12, movedBoxes roomIII14InitBoxes 12 17⟩

/-- Concrete over-budget deficit target (`10` boxes in `interior ∪ collar`, violating `M = 9`). -/
def roomIII14Deficit10Boxes (c : Nat) : Bool :=
  eqBool c 0 || eqBool c 1 || eqBool c 2 || eqBool c 3 || eqBool c 4 || eqBool c 5 ||
  eqBool c 8 || eqBool c 9 || eqBool c 10 || eqBool c 12

def roomIII14Deficit10 : BedrockConservedState := ⟨7, roomIII14Deficit10Boxes⟩

/-- **Theorem B.4b (Concrete `BedrockConserved` 2D Sokoban Instantiation of `T_B4`):**
    1. On ANY concrete 2D `BedrockGeometry g`, instantiating `T_B4_bedrock_collar_and_deficit_bounds`
       with genuine Sokoban walk/push transitions `BedrockStep g` proves (without assumed invariants):
       - Exact total box conservation (`bedrockTotalBoxes g s = bedrockTotalBoxes g s0`),
       - 2-sided collar bound `bedrockCollar g s <= M - bedrockZoneCount g .interior s` on all
         reachable boards when `bedrockPhi g s0 <= M`,
       - Unreachability of every target board with `M < kIn + collar`.
    2. On concrete 4x5 room `roomIII14Geom` (`M = 9`): `roomIII14Init` has `Phi = 9`, a legal
       Sokoban push reaches `roomIII14AfterDrain` (`Phi = 8`, exact total boxes `9`), and the
       10-box deficit board `roomIII14Deficit10` (`kIn + collar = 10 > 9`) is provably unreachable. -/
theorem T_B4b_bedrock_conserved_concrete_grid :
    (∀ (g : BedrockGeometry) (M : Nat) (s0 : BedrockConservedState),
      bedrockPhi g s0 ≤ M →
      (∀ s, Reachable (BedrockStep g) s0 s →
        bedrockTotalBoxes g s = bedrockTotalBoxes g s0 ∧
        bedrockCollar g s ≤ M - bedrockZoneCount g .interior s) ∧
      (∀ t, M < bedrockZoneCount g .interior t + bedrockCollar g t →
        ¬ Reachable (BedrockStep g) s0 t)) ∧
    (bedrockPhi roomIII14Geom roomIII14Init = 9 ∧
     bedrockPhi roomIII14Geom roomIII14AfterDrain = 8 ∧
     bedrockTotalBoxes roomIII14Geom roomIII14AfterDrain = 9 ∧
     Reachable (BedrockStep roomIII14Geom) roomIII14Init roomIII14AfterDrain ∧
     ¬ Reachable (BedrockStep roomIII14Geom) roomIII14Init roomIII14Deficit10) := by
  have hgen : ∀ (g : BedrockGeometry) (M : Nat) (s0 : BedrockConservedState),
      bedrockPhi g s0 ≤ M →
      (∀ s, Reachable (BedrockStep g) s0 s →
        bedrockTotalBoxes g s = bedrockTotalBoxes g s0 ∧
        bedrockCollar g s ≤ M - bedrockZoneCount g .interior s) ∧
      (∀ t, M < bedrockZoneCount g .interior t + bedrockCollar g t →
        ¬ Reachable (BedrockStep g) s0 t) := by
    intro g M s0 hM
    have htb4 := T_B4_bedrock_collar_and_deficit_bounds.1
      (BedrockStep g) (bedrockPhi g)
      (bedrockZoneCount g .interior)
      (bedrockZoneCount g .inc0) (bedrockZoneCount g .blk0)
      (bedrockZoneCount g .inc1) (bedrockZoneCount g .blk1)
      (bedrockZoneCount g .inc2) (bedrockZoneCount g .blk2)
      M s0
      (fun _ _ hs => bedrockStep_phi_nonincreasing g hs)
      (fun s => by
        change bedrockZoneCount g .interior s + bedrockCollar g s ≤ bedrockPhi g s
        rw [bedrock_collar_partition_exact g s]
        exact Nat.le.refl)
      hM
    refine ⟨?_, htb4.2⟩
    intro s hreach
    have htot : bedrockTotalBoxes g s = bedrockTotalBoxes g s0 := by
      have hconst := T_B3_conservation_invariant_unreachability
        (BedrockStep g) (bedrockTotalBoxes g)
      cases hne : eqBool (bedrockTotalBoxes g s) (bedrockTotalBoxes g s0) with
      | true => exact eq_of_eqBool_eq_true hne
      | false =>
        exact False.elim (hconst.2 (fun _ _ hs => bedrockStep_conserves_totalBoxes g hs)
          s0 s (ne_of_eqBool_eq_false hne) hreach)
    exact ⟨htot, htb4.1 s hreach⟩
  refine ⟨hgen, rfl, rfl, rfl, ?_, ?_⟩
  · -- Concrete 1-step legal Sokoban push `roomIII14Init -> roomIII14AfterDrain`:
    have hpush : BedrockStep roomIII14Geom roomIII14Init roomIII14AfterDrain :=
      BedrockStep.push (d := .down) (b := 12) (dst := 17)
        (lt_of_ltBool_eq_true rfl) rfl rfl rfl rfl rfl rfl rfl
    exact ⟨1, ReachSteps.succ hpush (ReachSteps.zero roomIII14AfterDrain)⟩
  · -- Concrete unreachability of `roomIII14Deficit10` (`10 > 9`):
    exact (hgen roomIII14Geom 9 roomIII14Init Nat.le.refl).2
      roomIII14Deficit10 Nat.le.refl

/-! ## Section 3: Cut Submodularity, Min-Cut Lattice, & Picard–Queyranne `sink_minimal` Cut -/

def cutInter (A B : Nat → Bool) (v : Nat) : Bool := A v && B v
def cutUnion (A B : Nat → Bool) (v : Nat) : Bool := A v || B v

def boolCutTerm (a b : Bool) (x : Nat) : Nat :=
  match a with
  | true =>
    match b with
    | false => x
    | true => 0
  | false => 0

theorem cutEdge_submodular_bool (x : Nat) :
    ∀ (au bu av bv : Bool),
      boolCutTerm (au && bu) (av && bv) x + boolCutTerm (au || bu) (av || bv) x ≤
        boolCutTerm au av x + boolCutTerm bu bv x
  | false, false, false, false => Nat.le.refl
  | false, false, false, true => Nat.le.refl
  | false, false, true, false => Nat.le.refl
  | false, false, true, true => Nat.le.refl
  | false, true, false, false => Nat.le.refl
  | false, true, false, true => nat_zero_le _
  | false, true, true, false => nat_zero_le _
  | false, true, true, true => Nat.le.refl
  | true, false, false, false => by
    change 0 + x ≤ x + 0
    rw [Nat.zero_add, Nat.add_zero]
    exact Nat.le.refl
  | true, false, false, true => nat_zero_le _
  | true, false, true, false => nat_zero_le _
  | true, false, true, true => Nat.le.refl
  | true, true, false, false => Nat.le.refl
  | true, true, false, true => Nat.le.refl
  | true, true, true, false => by
    change x + 0 ≤ 0 + x
    rw [Nat.add_zero, Nat.zero_add]
    exact Nat.le.refl
  | true, true, true, true => Nat.le.refl

theorem cutEdge_submodular (cap : Nat → Nat → Nat) (A B : Nat → Bool) (u v : Nat) :
    cutEdgeVal (cutInter A B) cap u v + cutEdgeVal (cutUnion A B) cap u v ≤
      cutEdgeVal A cap u v + cutEdgeVal B cap u v :=
  cutEdge_submodular_bool (cap u v) (A u) (B u) (A v) (B v)

/-- Predicate stating that `C` is a minimum `s-t` cut on `(n, cap)`. -/
def IsMinSTCut (n s t : Nat) (cap : Nat → Nat → Nat) (C : Nat → Bool) : Prop :=
  IsSTCut s t C ∧ ∀ D, IsSTCut s t D → cutCap n cap C ≤ cutCap n cap D

/-- **Theorem B.5 (Submodular Cut Law & Intersection/Union Lattice Closure of Min `s-t` Cuts):**
    1. Every finite directed graph satisfies `cutCap(A ∩ B) + cutCap(A ∪ B) <= cutCap(A) + cutCap(B)`.
    2. Whenever `A` and `B` are minimum `s-t` cuts, BOTH `A ∩ B` and `A ∪ B` are minimum `s-t` cuts! -/
theorem T_B5_min_st_cut_lattice_closure (n s t : Nat) (cap : Nat → Nat → Nat) :
    (∀ A B : Nat → Bool,
      cutCap n cap (cutInter A B) + cutCap n cap (cutUnion A B) ≤
        cutCap n cap A + cutCap n cap B) ∧
    (∀ A B : Nat → Bool,
      IsMinSTCut n s t cap A → IsMinSTCut n s t cap B →
      IsMinSTCut n s t cap (cutInter A B) ∧ IsMinSTCut n s t cap (cutUnion A B)) := by
  have hsub : ∀ A B : Nat → Bool,
      cutCap n cap (cutInter A B) + cutCap n cap (cutUnion A B) ≤
        cutCap n cap A + cutCap n cap B := by
    intro A B
    unfold cutCap
    rw [← sumUpTo_add, ← sumUpTo_add]
    apply sumUpTo_le
    intro u _
    rw [← sumUpTo_add, ← sumUpTo_add]
    apply sumUpTo_le
    intro v _
    exact cutEdge_submodular cap A B u v
  refine ⟨hsub, ?_⟩
  intro A B hminA hminB
  have hcutI : IsSTCut s t (cutInter A B) := by
    unfold IsSTCut cutInter
    rw [hminA.1.1, hminB.1.1, hminA.1.2, hminB.1.2]
    exact ⟨rfl, rfl⟩
  have hcutU : IsSTCut s t (cutUnion A B) := by
    unfold IsSTCut cutUnion
    rw [hminA.1.1, hminB.1.1, hminA.1.2, hminB.1.2]
    exact ⟨rfl, rfl⟩
  have heqAB : cutCap n cap A = cutCap n cap B :=
    nat_le_antisymm (hminA.2 B hminB.1) (hminB.2 A hminA.1)
  have hlowI : cutCap n cap A ≤ cutCap n cap (cutInter A B) := hminA.2 (cutInter A B) hcutI
  have hlowU : cutCap n cap A ≤ cutCap n cap (cutUnion A B) := hminA.2 (cutUnion A B) hcutU
  have hsum_le : cutCap n cap (cutInter A B) + cutCap n cap (cutUnion A B) ≤
      cutCap n cap A + cutCap n cap A := by
    have hs := hsub A B
    rw [← heqAB] at hs
    exact hs
  have hsum_ge : cutCap n cap A + cutCap n cap A ≤
      cutCap n cap (cutInter A B) + cutCap n cap (cutUnion A B) :=
    nat_add_le_add hlowI hlowU
  have hsum_eq : cutCap n cap A + cutCap n cap A =
      cutCap n cap (cutInter A B) + cutCap n cap (cutUnion A B) :=
    nat_le_antisymm hsum_ge hsum_le
  have hboth := nat_eq_and_eq_of_le_and_add_eq hlowI hlowU hsum_eq
  exact ⟨⟨hcutI, fun D hD => by rw [← hboth.1]; exact hminA.2 D hD⟩,
         ⟨hcutU, fun D hD => by rw [← hboth.2]; exact hminA.2 D hD⟩⟩

/-- Constructive reverse-residual sink reachability (`reached` from `sink` in `universal_flow.py`). -/
def sinkResidualReach (n : Nat) (cap f : Nat → Nat → Nat) (t : Nat) : Nat → Bool :=
  reachFrom n (revResAdj cap f) t

/-- Constructive Picard–Queyranne `sink_minimal` cut source side (`V \ sinkResidualReach`). -/
def sinkMinimalCut (n : Nat) (cap f : Nat → Nat → Nat) (t : Nat) (v : Nat) : Bool :=
  ltBool v n && !(sinkResidualReach n cap f t v)

/-- **Theorem B.6 (Picard–Queyranne `sink_minimal` Cut Soundness, Extremality, & Uniqueness):**
    Given any maximum flow `f` certified by zero residual augmenting `s ->* t` path, let
    `S_pq := sinkMinimalCut n cap f t`:
    1. **Minimum-Cut Soundness:** `S_pq` is a certified minimum `s-t` cut with
       `cutCap n cap S_pq = netFlowVal n f s`.
    2. **Sink-Minimal / Source-Maximal Extremality:** For EVERY minimum `s-t` cut `C`,
       every source-side vertex `v < n` of `C` lies in `S_pq` (`C v = true -> S_pq v = true`),
       and equivalently `S_pq`'s sink side `sinkResidualReach` is contained in `C`'s sink side
       (`sinkResidualReach v = true -> C v = false`).
    3. **Uniqueness (Source-Maximal / Sink-Minimal Minimum Cut):** Any minimum `s-t` cut `S'`
       containing every minimum `s-t` cut on `0..n-1` (`∀ C, IsMinSTCut C → ∀ v < n, C v = true → S' v = true`)
       is pointwise identical to `S_pq` on `0..n-1` (`∀ v < n, S' v = S_pq v`). -/
theorem T_B6_picard_queyranne_sink_minimal_cut
    {n s t : Nat} {cap f : Nat → Nat → Nat}
    (hvf : ValidFlow n s t cap f)
    (hno_aug : ¬ AdjPath n (resAdj cap f) s t) :
    let S_pq := sinkMinimalCut n cap f t
    IsMinSTCut n s t cap S_pq ∧
    cutCap n cap S_pq = netFlowVal n f s ∧
    (∀ C, IsMinSTCut n s t cap C →
      (∀ v, v < n → C v = true → S_pq v = true) ∧
      (∀ v, v < n → sinkResidualReach n cap f t v = true → C v = false)) ∧
    (∀ S', IsMinSTCut n s t cap S' →
      (∀ C, IsMinSTCut n s t cap C → ∀ v, v < n → C v = true → S' v = true) →
      ∀ v, v < n → S' v = S_pq v) := by
  intro S_pq
  -- 1. `S_pq` is a valid `s-t` cut
  have h_s_not_reach : sinkResidualReach n cap f t s = false := by
    cases hb : sinkResidualReach n cap f t s with
    | false => rfl
    | true =>
      have hrev : AdjPath n (revResAdj cap f) t s := (reachFrom_iff_adjPath hvf.ht).1 hb
      have hfwd : AdjPath n (resAdj cap f) s t := revPath_iff_fwdPath.1 hrev
      exact False.elim (hno_aug hfwd)
  have h_t_reach : sinkResidualReach n cap f t t = true :=
    reachFrom_src (revResAdj cap f) hvf.ht
  have hSpq_s : S_pq s = true := by
    unfold S_pq sinkMinimalCut
    rw [ltBool_eq_true_of_lt hvf.hs, h_s_not_reach]
    rfl
  have hSpq_t : S_pq t = false := by
    unfold S_pq sinkMinimalCut
    rw [ltBool_eq_true_of_lt hvf.ht, h_t_reach]
    rfl
  have hcut_pq : IsSTCut s t S_pq := ⟨hSpq_s, hSpq_t⟩
  -- 2. `S_pq` is `ResidualClosed` because `sinkResidualReach` is closed under `revResAdj`
  have hrev_closed : IsAdjClosed n (revResAdj cap f) (sinkResidualReach n cap f t) :=
    reachFrom_closed n (revResAdj cap f) t
  have hrcl_pq : ResidualClosed n cap f S_pq := by
    intro u v hu hv hSu hSv
    unfold S_pq sinkMinimalCut at hSu hSv
    rw [ltBool_eq_true_of_lt hu] at hSu
    rw [ltBool_eq_true_of_lt hv] at hSv
    cases hres : resAdj cap f u v with
    | false => rfl
    | true =>
      have hRv : sinkResidualReach n cap f t v = true := by
        cases h : sinkResidualReach n cap f t v with
        | true => rfl
        | false => rw [h] at hSv; exact Bool.noConfusion hSv
      have hRu : sinkResidualReach n cap f t u = true :=
        hrev_closed v u hv hu hRv hres
      rw [hRu] at hSu
      exact Bool.noConfusion hSu
  have hpq_eq := flow_eq_cut_of_residualClosed hvf hcut_pq hrcl_pq
  have hmin_pq : IsMinSTCut n s t cap S_pq := by
    refine ⟨hcut_pq, ?_⟩
    intro D hD
    rw [← hpq_eq.2]
    exact (T_B1_weak_duality_flow_le_cut hvf hD).2.2
  -- 3. Extremality over EVERY minimum `s-t` cut `C`
  have hextremal : ∀ C, IsMinSTCut n s t cap C →
      (∀ v, v < n → C v = true → S_pq v = true) ∧
      (∀ v, v < n → sinkResidualReach n cap f t v = true → C v = false) := by
    intro C hminC
    have hcap_eq : cutCap n cap C = cutCap n cap S_pq :=
      nat_le_antisymm (hminC.2 S_pq hcut_pq) (hmin_pq.2 C hminC.1)
    have htightC : outFlow n f s = inFlow n f s + cutCap n cap C := by
      rw [hcap_eq]
      exact hpq_eq.1
    have hrclC : ResidualClosed n cap f C :=
      residualClosed_of_tight_cut hvf hminC.1 htightC
    -- Induction along reverse residual path from `t`: if `t ->*rev v`, then `C v = false`!
    have hpath_false : ∀ v, AdjPath n (revResAdj cap f) t v → C v = false := by
      intro v hp
      induction hp with
      | refl _ => exact hminC.1.2
      | @step b c hab hc hbc ih =>
        have hb : b < n := adjPath_right_lt hab
        cases hCc : C c with
        | false => rfl
        | true =>
          -- `C c = true`, `C b = false`, and `revResAdj cap f b c = resAdj cap f c b = true`!
          have hfalse : resAdj cap f c b = false := hrclC c b hc hb hCc ih
          unfold revResAdj at hbc
          rw [hfalse] at hbc
          exact Bool.noConfusion hbc
    have hsink_sub : ∀ v, v < n → sinkResidualReach n cap f t v = true → C v = false := by
      intro v _ hreach
      exact hpath_false v ((reachFrom_iff_adjPath hvf.ht).1 hreach)
    refine ⟨?_, hsink_sub⟩
    intro v hv hCv
    unfold S_pq sinkMinimalCut
    rw [ltBool_eq_true_of_lt hv]
    cases hr : sinkResidualReach n cap f t v with
    | false => rfl
    | true =>
      have hCf := hsink_sub v hv hr
      rw [hCv] at hCf
      exact Bool.noConfusion hCf
  -- 4. Uniqueness
  refine ⟨hmin_pq, Eq.symm hpq_eq.2, hextremal, ?_⟩
  intro S' hminS' hsup v hv
  have h1 : S' v = true → S_pq v = true := (hextremal S' hminS').1 v hv
  have h2 : S_pq v = true → S' v = true := hsup S_pq hmin_pq v hv
  cases hs1 : S' v <;> cases hs2 : S_pq v
  · rfl
  · have ht := h2 hs2; rw [hs1] at ht; exact ht
  · have ht := h1 hs1; rw [hs2] at ht; exact Eq.symm ht
  · rfl

/-! ## Section 4: Lawler 2-Node Shared-Predicate Hyperedge Gadget Cross-Pair Obstruction -/

/-- Original shared-predicate cut cost for 2 directed pairs `(u1, v1), (u2, v2)`:
    charges `w` iff `(u1 ∈ S ∧ v1 ∉ S) ∨ (u2 ∈ S ∧ v2 ∉ S)`. -/
def sharedPredTrueCost (su1 sv1 su2 sv2 : Bool) (w : Nat) : Nat :=
  match (su1 && !sv1) || (su2 && !sv2) with
  | true => w
  | false => 0

/-- Auxiliary 2-node Lawler hyperedge gadget cost:
    arcs `u1 -> pred_in (M)`, `u2 -> pred_in (M)`, `pred_in -> pred_out (w)`,
    `pred_out -> v1 (M)`, `pred_out -> v2 (M)` under placement `(inSrc, outSrc : Bool)`. -/
def lawlerGadgetPlacementCost (su1 sv1 su2 sv2 inSrc outSrc : Bool) (w M : Nat) : Nat :=
  boolCutTerm su1 inSrc M +
  boolCutTerm su2 inSrc M +
  boolCutTerm inSrc outSrc w +
  boolCutTerm outSrc sv1 M +
  boolCutTerm outSrc sv2 M

/-- **Theorem B.7 (Lawler Shared-Predicate Hyperedge Cross-Pair Obstruction):**
    On partition `su1 = true, sv1 = true, su2 = false, sv2 = false` (`S = {s, u1, v1}`),
    neither `(u1, v1)` nor `(u2, v2)` crosses the cut (`sharedPredTrueCost = 0`), yet the
    spurious cross-pair path `u1 -> pred_in -> pred_out -> v2` forces EVERY auxiliary
    placement `(inSrc, outSrc)` to pay `>= w` whenever `w <= M` (and strictly `> 0` for `0 < w`,
    achieving exact minimum `10 > 0` for `w = 10, M = 1000`). -/
theorem T_B7_lawler_shared_predicate_gadget_obstruction (w M : Nat) (hwM : w ≤ M) :
    sharedPredTrueCost true true false false w = 0 ∧
    (∀ inSrc outSrc : Bool,
      w ≤ lawlerGadgetPlacementCost true true false false inSrc outSrc w M) ∧
    lawlerGadgetPlacementCost true true false false true false 10 1000 = 10 := by
  refine ⟨rfl, ?_, rfl⟩
  intro inSrc outSrc
  unfold lawlerGadgetPlacementCost boolCutTerm
  cases inSrc <;> cases outSrc
  · -- inSrc = false, outSrc = false: pays M on `u1 -> pred_in`
    rw [Nat.add_zero, Nat.add_zero, Nat.add_zero, Nat.add_zero]
    exact hwM
  · -- inSrc = false, outSrc = true: pays M on `u1 -> pred_in` + M on `pred_out -> v2`
    rw [Nat.add_zero, Nat.add_zero, Nat.add_zero]
    exact Nat.le_trans hwM (nat_le_add_right M M)
  · -- inSrc = true, outSrc = false: pays w on `pred_in -> pred_out`
    rw [Nat.zero_add, Nat.zero_add, Nat.add_zero, Nat.add_zero]
    exact Nat.le.refl
  · -- inSrc = true, outSrc = true: pays M on `pred_out -> v2`
    rw [Nat.zero_add, Nat.zero_add, Nat.zero_add, Nat.zero_add]
    exact hwM

end FlowCutConservation
