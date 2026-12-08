/-!
# Lossless Base-3 5-Trit/Byte Packing (`Packed24Ternary.lean`)

Pure-`Init` Lean `4.36.0` formalization of the lossless `3^5 = 243 <= 256` base-3
5-trit-per-byte codec (`pack5` / `unpack5`), fail-closed `UInt8` sentinel disjointness
(`243..255`, `13` free out-of-band tags), exact `-20%` (`4:5`) bit/byte footprint
dominance over 2-bit-per-trit packing with exact `<= 4` arbitrary-length padding bounds,
and exact 243-entry lookup-table (LUT) signed ternary dot-product equivalence.

Zero external packages, zero Mathlib, zero floats, zero `sorry`, zero `admit`,
zero `axiom`, zero `partial`, zero `unsafe`, zero `native_decide`, zero `omega`,
zero `simp`, zero `decide`, zero `Classical.choice`, zero `propext`, zero `Quot.sound`
— literal `[]` axioms on every theorem.
-/

namespace Packed24Ternary

/-! ## Section 0: Constructive `[]`-Axiom `Nat` & Euclidean Radix Helpers -/

theorem nat_add_right_cancel : ∀ (k a b : Nat), a + k = b + k → a = b
  | 0, _, _, h => h
  | k + 1, a, b, h => nat_add_right_cancel k a b (Nat.succ.inj h)

theorem nat_add_left_cancel (k a b : Nat) (h : k + a = k + b) : a = b := by
  rw [Nat.add_comm k a, Nat.add_comm k b] at h
  exact nat_add_right_cancel k a b h

theorem nat_add_mul (a b c : Nat) : (a + b) * c = a * c + b * c := by
  rw [Nat.mul_comm (a + b) c, Nat.mul_add, Nat.mul_comm c a, Nat.mul_comm c b]

theorem nat_mul_assoc : ∀ (a b c : Nat), a * b * c = a * (b * c)
  | _, _, 0 => rfl
  | a, b, c + 1 => by
    change a * b * c + a * b = a * (b * c + b)
    rw [nat_mul_assoc a b c, Nat.mul_add]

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

theorem nat_add_le_add_right : ∀ {a b : Nat}, a ≤ b → ∀ (c : Nat), a + c ≤ b + c
  | _, _, h, 0 => h
  | _, _, h, c + 1 => nat_succ_le_succ (nat_add_le_add_right h c)

theorem nat_add_le_add_left (c : Nat) {a b : Nat} (h : a ≤ b) : c + a ≤ c + b := by
  rw [Nat.add_comm c a, Nat.add_comm c b]
  exact nat_add_le_add_right h c

theorem nat_add_le_add {a b c d : Nat} (h1 : a ≤ b) (h2 : c ≤ d) : a + c ≤ b + d :=
  Nat.le_trans (nat_add_le_add_right h1 c) (nat_add_le_add_left b h2)

theorem nat_le_of_add_le_add_right : ∀ {a b c : Nat}, a + c ≤ b + c → a ≤ b
  | _, _, 0, h => h
  | _, _, _ + 1, h => nat_le_of_add_le_add_right (nat_le_of_succ_le_succ h)

theorem nat_le_of_add_le_add_left {a b c : Nat} (h : c + a ≤ c + b) : a ≤ b := by
  rw [Nat.add_comm c a, Nat.add_comm c b] at h
  exact nat_le_of_add_le_add_right h

theorem nat_mul_le_mul_left : ∀ (c : Nat) {a b : Nat}, a ≤ b → c * a ≤ c * b
  | 0, _, _, _ => by
    rw [Nat.zero_mul, Nat.zero_mul]
    exact Nat.le.refl
  | c + 1, a, b, h => by
    rw [nat_add_mul c 1 a, nat_add_mul c 1 b, Nat.one_mul, Nat.one_mul]
    exact nat_add_le_add (nat_mul_le_mul_left c h) h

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

theorem fin_eq_of_val_eq : ∀ {m : Nat} {x y : Fin m}, x.val = y.val → x = y
  | _, ⟨_, _⟩, ⟨_, _⟩, rfl => rfl

/-! ### Constructive Base-3, Base-4, and Base-5 Euclidean Division (`[]` Axioms) -/

def div3 : Nat → Nat
  | 0 => 0
  | 1 => 0
  | 2 => 0
  | n + 3 => div3 n + 1

def mod3 : Nat → Nat
  | 0 => 0
  | 1 => 1
  | 2 => 2
  | n + 3 => mod3 n

theorem mod3_lt_three : ∀ (n : Nat), mod3 n < 3
  | 0 => Nat.le.step (Nat.le.step Nat.le.refl)
  | 1 => Nat.le.step Nat.le.refl
  | 2 => Nat.le.refl
  | n + 3 => mod3_lt_three n

theorem mod3_add_mul_div3 : ∀ (n : Nat), mod3 n + 3 * div3 n = n
  | 0 => rfl
  | 1 => rfl
  | 2 => rfl
  | n + 3 => by
    change mod3 n + 3 * (div3 n + 1) = n + 3
    rw [Nat.mul_add, Nat.mul_one, ← Nat.add_assoc, mod3_add_mul_div3 n]

theorem mod3_horner_of_lt3 : ∀ (d : Nat), d < 3 → ∀ (q : Nat), mod3 (d + 3 * q) = d
  | 0, _, 0 => rfl
  | 1, _, 0 => rfl
  | 2, _, 0 => rfl
  | _ + 3, hd, 0 =>
    False.elim (nat_not_succ_le_zero _ (nat_le_of_succ_le_succ
      (nat_le_of_succ_le_succ (nat_le_of_succ_le_succ hd))))
  | d, hd, q + 1 => by
    have hstep : d + 3 * (q + 1) = (d + 3 * q) + 3 := by
      rw [Nat.mul_add, Nat.mul_one, Nat.add_assoc]
    rw [hstep]
    exact mod3_horner_of_lt3 d hd q

theorem div3_horner_of_lt3 : ∀ (d : Nat), d < 3 → ∀ (q : Nat), div3 (d + 3 * q) = q
  | 0, _, 0 => rfl
  | 1, _, 0 => rfl
  | 2, _, 0 => rfl
  | _ + 3, hd, 0 =>
    False.elim (nat_not_succ_le_zero _ (nat_le_of_succ_le_succ
      (nat_le_of_succ_le_succ (nat_le_of_succ_le_succ hd))))
  | d, hd, q + 1 => by
    have hstep : d + 3 * (q + 1) = (d + 3 * q) + 3 := by
      rw [Nat.mul_add, Nat.mul_one, Nat.add_assoc]
    rw [hstep]
    change div3 (d + 3 * q) + 1 = q + 1
    exact congrArg Nat.succ (div3_horner_of_lt3 d hd q)

theorem horner3_lt (d q bnd : Nat) (hd : d < 3) (hq : q < bnd) : d + 3 * q < 3 * bnd := by
  have h1 : (d + 3 * q) + 1 = (d + 1) + 3 * q := by
    rw [Nat.add_comm d (3 * q), Nat.add_assoc, Nat.add_comm (3 * q) (d + 1)]
  have h2 : (d + 1) + 3 * q ≤ 3 + 3 * q := nat_add_le_add_right hd (3 * q)
  have h3 : 3 + 3 * q = 3 * (q + 1) := by
    rw [Nat.mul_add, Nat.mul_one, Nat.add_comm]
  have h4 : 3 * (q + 1) ≤ 3 * bnd := nat_mul_le_mul_left 3 hq
  change (d + 3 * q) + 1 ≤ 3 * bnd
  rw [h1]
  exact Nat.le_trans h2 (by rw [h3]; exact h4)

theorem div3_lt_of_lt_mul3 (n bnd : Nat) (h : n < 3 * bnd) : div3 n < bnd := by
  cases hb : ltBool (div3 n) bnd with
  | true => exact lt_of_ltBool_eq_true hb
  | false =>
    have hge : bnd ≤ div3 n := le_of_ltBool_eq_false hb
    have hm : 3 * bnd ≤ 3 * div3 n := nat_mul_le_mul_left 3 hge
    have hsum : 3 * div3 n ≤ mod3 n + 3 * div3 n := by
      have hz := nat_add_le_add_right (nat_zero_le (mod3 n)) (3 * div3 n)
      rw [Nat.zero_add] at hz
      exact hz
    rw [mod3_add_mul_div3 n] at hsum
    exact False.elim (nat_not_lt_of_le (Nat.le_trans hm hsum) h)

def div4 : Nat → Nat
  | 0 => 0
  | 1 => 0
  | 2 => 0
  | 3 => 0
  | n + 4 => div4 n + 1

def mod4 : Nat → Nat
  | 0 => 0
  | 1 => 1
  | 2 => 2
  | 3 => 3
  | n + 4 => mod4 n

theorem mod4_lt_four : ∀ (n : Nat), mod4 n < 4
  | 0 => Nat.le.step (Nat.le.step (Nat.le.step Nat.le.refl))
  | 1 => Nat.le.step (Nat.le.step Nat.le.refl)
  | 2 => Nat.le.step Nat.le.refl
  | 3 => Nat.le.refl
  | n + 4 => mod4_lt_four n

theorem mul4_div4_add_mod4 : ∀ (n : Nat), 4 * div4 n + mod4 n = n
  | 0 => rfl
  | 1 => rfl
  | 2 => rfl
  | 3 => rfl
  | n + 4 => by
    change 4 * (div4 n + 1) + mod4 n = n + 4
    rw [Nat.mul_add, Nat.mul_one, Nat.add_assoc, Nat.add_comm 4 (mod4 n),
      ← Nat.add_assoc, mul4_div4_add_mod4 n]

def div5 : Nat → Nat
  | 0 => 0
  | 1 => 0
  | 2 => 0
  | 3 => 0
  | 4 => 0
  | n + 5 => div5 n + 1

def mod5 : Nat → Nat
  | 0 => 0
  | 1 => 1
  | 2 => 2
  | 3 => 3
  | 4 => 4
  | n + 5 => mod5 n

theorem mod5_lt_five : ∀ (n : Nat), mod5 n < 5
  | 0 => Nat.le.step (Nat.le.step (Nat.le.step (Nat.le.step Nat.le.refl)))
  | 1 => Nat.le.step (Nat.le.step (Nat.le.step Nat.le.refl))
  | 2 => Nat.le.step (Nat.le.step Nat.le.refl)
  | 3 => Nat.le.step Nat.le.refl
  | 4 => Nat.le.refl
  | n + 5 => mod5_lt_five n

theorem mul5_div5_add_mod5 : ∀ (n : Nat), 5 * div5 n + mod5 n = n
  | 0 => rfl
  | 1 => rfl
  | 2 => rfl
  | 3 => rfl
  | 4 => rfl
  | n + 5 => by
    change 5 * (div5 n + 1) + mod5 n = n + 5
    rw [Nat.mul_add, Nat.mul_one, Nat.add_assoc, Nat.add_comm 5 (mod5 n),
      ← Nat.add_assoc, mul5_div5_add_mod5 n]

theorem euclidean_div5_unique (n q r : Nat) (hr : r < 5) (heq : 5 * q + r = n) :
    q = div5 n ∧ r = mod5 n := by
  have hbase : 5 * div5 n + mod5 n = n := mul5_div5_add_mod5 n
  have hm : mod5 n < 5 := mod5_lt_five n
  cases hlt1 : ltBool q (div5 n) with
  | true =>
    have hq1 : q + 1 ≤ div5 n := lt_of_ltBool_eq_true hlt1
    have hmul : 5 * (q + 1) ≤ 5 * div5 n := nat_mul_le_mul_left 5 hq1
    rw [Nat.mul_add, Nat.mul_one] at hmul
    have h1 : 5 * q + r < 5 * q + 5 := nat_add_le_add_left (5 * q) hr
    have h2 : 5 * div5 n ≤ 5 * div5 n + mod5 n := by
      have hz := nat_add_le_add_left (5 * div5 n) (nat_zero_le (mod5 n))
      rw [Nat.add_zero] at hz
      exact hz
    have h3 : 5 * q + 5 ≤ n := by
      rw [← hbase]
      exact Nat.le_trans hmul h2
    rw [heq] at h1
    exact False.elim (nat_not_lt_of_le h3 h1)
  | false =>
    cases hlt2 : ltBool (div5 n) q with
    | true =>
      have hq2 : div5 n + 1 ≤ q := lt_of_ltBool_eq_true hlt2
      have hmul : 5 * (div5 n + 1) ≤ 5 * q := nat_mul_le_mul_left 5 hq2
      rw [Nat.mul_add, Nat.mul_one] at hmul
      have h1 : 5 * div5 n + mod5 n < 5 * div5 n + 5 :=
        nat_add_le_add_left (5 * div5 n) hm
      have h2 : 5 * q ≤ 5 * q + r := by
        have hz := nat_add_le_add_left (5 * q) (nat_zero_le r)
        rw [Nat.add_zero] at hz
        exact hz
      have h3 : 5 * div5 n + 5 ≤ 5 * q + r := Nat.le_trans hmul h2
      rw [heq] at h3
      rw [hbase] at h1
      exact False.elim (nat_not_lt_of_le h3 h1)
    | false =>
      have hge1 : div5 n ≤ q := le_of_ltBool_eq_false hlt1
      have hge2 : q ≤ div5 n := le_of_ltBool_eq_false hlt2
      have hqeq : q = div5 n := nat_le_antisymm hge2 hge1
      have hreq : r = mod5 n := by
        have hcomb : 5 * q + r = 5 * div5 n + mod5 n := Eq.trans heq (Eq.symm hbase)
        rw [hqeq] at hcomb
        exact nat_add_left_cancel (5 * div5 n) r (mod5 n) hcomb
      exact ⟨hqeq, hreq⟩

/-! ## Section 1: Ternary Alphabet (`Trit`) & Exact `Fin 243` Bijection (`pack5` / `unpack5`) -/

/-- Exact 3-state alphabet representing `{-1, 0, +1}` weights or `{empty, mobile, fixed}` cells. -/
inductive Trit : Type where
  | neg : Trit
  | zero : Trit
  | pos : Trit

def Trit.toDigit : Trit → Nat
  | .neg => 0
  | .zero => 1
  | .pos => 2

def Trit.ofDigit : Nat → Trit
  | 0 => .neg
  | 1 => .zero
  | _ => .pos

def Trit.toSignedInt : Trit → Int
  | .neg => -1
  | .zero => 0
  | .pos => 1

theorem trit_toDigit_lt_three : ∀ (t : Trit), t.toDigit < 3
  | .neg => Nat.le.step (Nat.le.step Nat.le.refl)
  | .zero => Nat.le.step Nat.le.refl
  | .pos => Nat.le.refl

theorem trit_ofDigit_toDigit : ∀ (t : Trit), Trit.ofDigit t.toDigit = t
  | .neg => rfl
  | .zero => rfl
  | .pos => rfl

theorem trit_toDigit_ofDigit_of_lt3 : ∀ (d : Nat), d < 3 → (Trit.ofDigit d).toDigit = d
  | 0, _ => rfl
  | 1, _ => rfl
  | 2, _ => rfl
  | _ + 3, hd =>
    False.elim (nat_not_succ_le_zero _ (nat_le_of_succ_le_succ
      (nat_le_of_succ_le_succ (nat_le_of_succ_le_succ hd))))

/-- Positional base-3 integer encoding `d0 + 3*d1 + 9*d2 + 27*d3 + 81*d4`. -/
def pack5Horner (t0 t1 t2 t3 t4 : Trit) : Nat :=
  t0.toDigit + 3 * (t1.toDigit + 3 * (t2.toDigit + 3 * (t3.toDigit + 3 * t4.toDigit)))

/-- Flat positional base-3 integer encoding matching C11/C++ `ENC5` table construction. -/
def pack5Positional (t0 t1 t2 t3 t4 : Trit) : Nat :=
  t0.toDigit + 3 * t1.toDigit + 9 * t2.toDigit + 27 * t3.toDigit + 81 * t4.toDigit

theorem pack5Horner_eq_positional (t0 t1 t2 t3 t4 : Trit) :
    pack5Horner t0 t1 t2 t3 t4 = pack5Positional t0 t1 t2 t3 t4 := by
  unfold pack5Horner pack5Positional
  rw [Nat.mul_add 3 (t3.toDigit) (3 * t4.toDigit), ← nat_mul_assoc 3 3 t4.toDigit]
  change t0.toDigit + 3 * (t1.toDigit + 3 * (t2.toDigit + (3 * t3.toDigit + 9 * t4.toDigit))) = _
  rw [Nat.mul_add 3 (t2.toDigit) (3 * t3.toDigit + 9 * t4.toDigit),
    Nat.mul_add 3 (3 * t3.toDigit) (9 * t4.toDigit),
    ← nat_mul_assoc 3 3 t3.toDigit, ← nat_mul_assoc 3 9 t4.toDigit]
  change t0.toDigit + 3 * (t1.toDigit + (3 * t2.toDigit + (9 * t3.toDigit + 27 * t4.toDigit))) = _
  rw [Nat.mul_add 3 (t1.toDigit) (3 * t2.toDigit + (9 * t3.toDigit + 27 * t4.toDigit)),
    Nat.mul_add 3 (3 * t2.toDigit) (9 * t3.toDigit + 27 * t4.toDigit),
    Nat.mul_add 3 (9 * t3.toDigit) (27 * t4.toDigit),
    ← nat_mul_assoc 3 3 t2.toDigit, ← nat_mul_assoc 3 9 t3.toDigit,
    ← nat_mul_assoc 3 27 t4.toDigit]
  change t0.toDigit + (3 * t1.toDigit + (9 * t2.toDigit + (27 * t3.toDigit + 81 * t4.toDigit))) = _
  rw [← Nat.add_assoc, ← Nat.add_assoc, ← Nat.add_assoc]

theorem pack5Horner_lt_243 (t0 t1 t2 t3 t4 : Trit) :
    pack5Horner t0 t1 t2 t3 t4 < 243 := by
  unfold pack5Horner
  have h4 : t4.toDigit < 3 := trit_toDigit_lt_three t4
  have h3 : t3.toDigit + 3 * t4.toDigit < 9 :=
    horner3_lt t3.toDigit t4.toDigit 3 (trit_toDigit_lt_three t3) h4
  have h2 : t2.toDigit + 3 * (t3.toDigit + 3 * t4.toDigit) < 27 :=
    horner3_lt t2.toDigit _ 9 (trit_toDigit_lt_three t2) h3
  have h1 : t1.toDigit + 3 * (t2.toDigit + 3 * (t3.toDigit + 3 * t4.toDigit)) < 81 :=
    horner3_lt t1.toDigit _ 27 (trit_toDigit_lt_three t1) h2
  exact horner3_lt t0.toDigit _ 81 (trit_toDigit_lt_three t0) h1

/-- Exact base-3 5-trit encoder into `Fin 243` (`3^5 = 243`). -/
def pack5 (t0 t1 t2 t3 t4 : Trit) : Fin 243 :=
  ⟨pack5Horner t0 t1 t2 t3 t4, pack5Horner_lt_243 t0 t1 t2 t3 t4⟩

/-- Exact base-3 5-trit decoder from `Fin 243` into `Trit × Trit × Trit × Trit × Trit`. -/
def unpack5 (b : Fin 243) : Trit × Trit × Trit × Trit × Trit :=
  let q0 := b.val
  let q1 := div3 q0
  let q2 := div3 q1
  let q3 := div3 q2
  let q4 := div3 q3
  (Trit.ofDigit (mod3 q0),
   Trit.ofDigit (mod3 q1),
   Trit.ofDigit (mod3 q2),
   Trit.ofDigit (mod3 q3),
   Trit.ofDigit (mod3 q4))

/-- **Theorem A.1 (Left Inverse / Exact Decode of Packed 5-Trit Tuple):**
    `unpack5 (pack5 t0 t1 t2 t3 t4) = (t0, t1, t2, t3, t4)` for all `t_i : Trit`. -/
theorem T_A1_unpack5_pack5 (t0 t1 t2 t3 t4 : Trit) :
    unpack5 (pack5 t0 t1 t2 t3 t4) = (t0, t1, t2, t3, t4) := by
  unfold unpack5 pack5 pack5Horner
  dsimp only
  have hd0 := trit_toDigit_lt_three t0
  have hd1 := trit_toDigit_lt_three t1
  have hd2 := trit_toDigit_lt_three t2
  have hd3 := trit_toDigit_lt_three t3
  have hd4 := trit_toDigit_lt_three t4
  rw [mod3_horner_of_lt3 t0.toDigit hd0, div3_horner_of_lt3 t0.toDigit hd0]
  rw [mod3_horner_of_lt3 t1.toDigit hd1, div3_horner_of_lt3 t1.toDigit hd1]
  rw [mod3_horner_of_lt3 t2.toDigit hd2, div3_horner_of_lt3 t2.toDigit hd2]
  rw [mod3_horner_of_lt3 t3.toDigit hd3, div3_horner_of_lt3 t3.toDigit hd3]
  have h4z : t4.toDigit = t4.toDigit + 3 * 0 := by rw [Nat.mul_zero, Nat.add_zero]
  rw [h4z, mod3_horner_of_lt3 t4.toDigit hd4 0]
  rw [trit_ofDigit_toDigit, trit_ofDigit_toDigit, trit_ofDigit_toDigit,
    trit_ofDigit_toDigit, trit_ofDigit_toDigit]

/-- **Theorem A.2 (Right Inverse / Canonical Reconstruction of Every `Fin 243` Code):**
    Re-packing `unpack5 b` yields the exact original `b : Fin 243` for all 243 valid codes. -/
theorem T_A2_pack5_unpack5 (b : Fin 243) :
    match unpack5 b with
    | (t0, t1, t2, t3, t4) => pack5 t0 t1 t2 t3 t4 = b := by
  unfold unpack5
  dsimp only
  apply fin_eq_of_val_eq
  unfold pack5 pack5Horner
  dsimp only
  have hm0 := mod3_lt_three b.val
  have hm1 := mod3_lt_three (div3 b.val)
  have hm2 := mod3_lt_three (div3 (div3 b.val))
  have hm3 := mod3_lt_three (div3 (div3 (div3 b.val)))
  have hm4 := mod3_lt_three (div3 (div3 (div3 (div3 b.val))))
  rw [trit_toDigit_ofDigit_of_lt3 _ hm0,
    trit_toDigit_ofDigit_of_lt3 _ hm1,
    trit_toDigit_ofDigit_of_lt3 _ hm2,
    trit_toDigit_ofDigit_of_lt3 _ hm3,
    trit_toDigit_ofDigit_of_lt3 _ hm4]
  have hq1 : div3 b.val < 81 := div3_lt_of_lt_mul3 b.val 81 b.isLt
  have hq2 : div3 (div3 b.val) < 27 := div3_lt_of_lt_mul3 _ 27 hq1
  have hq3 : div3 (div3 (div3 b.val)) < 9 := div3_lt_of_lt_mul3 _ 9 hq2
  have hq4 : div3 (div3 (div3 (div3 b.val))) < 3 := div3_lt_of_lt_mul3 _ 3 hq3
  have hq5 : div3 (div3 (div3 (div3 (div3 b.val)))) < 1 := div3_lt_of_lt_mul3 _ 1 hq4
  have hq5_zero : div3 (div3 (div3 (div3 (div3 b.val)))) = 0 :=
    nat_le_antisymm (nat_le_of_succ_le_succ hq5) (nat_zero_le _)
  have he4 := mod3_add_mul_div3 (div3 (div3 (div3 (div3 b.val))))
  rw [hq5_zero, Nat.mul_zero, Nat.add_zero] at he4
  rw [he4]
  rw [mod3_add_mul_div3 (div3 (div3 (div3 b.val)))]
  rw [mod3_add_mul_div3 (div3 (div3 b.val))]
  rw [mod3_add_mul_div3 (div3 b.val)]
  exact mod3_add_mul_div3 b.val

/-- **Theorem A.3 (Full Bijectivity — Injectivity & Surjectivity of `pack5`):**
    `pack5` is both injective on `Trit^5` and surjective onto `Fin 243`. -/
theorem T_A3_pack5_bijective :
    (∀ t0 t1 t2 t3 t4 s0 s1 s2 s3 s4 : Trit,
      pack5 t0 t1 t2 t3 t4 = pack5 s0 s1 s2 s3 s4 →
      (t0, t1, t2, t3, t4) = (s0, s1, s2, s3, s4)) ∧
    (∀ b : Fin 243, ∃ t0 t1 t2 t3 t4 : Trit, pack5 t0 t1 t2 t3 t4 = b) := by
  constructor
  · intro t0 t1 t2 t3 t4 s0 s1 s2 s3 s4 heq
    have hu := congrArg unpack5 heq
    rw [T_A1_unpack5_pack5, T_A1_unpack5_pack5] at hu
    exact hu
  · intro b
    exact ⟨(unpack5 b).1, (unpack5 b).2.1, (unpack5 b).2.2.1, (unpack5 b).2.2.2.1,
      (unpack5 b).2.2.2.2, T_A2_pack5_unpack5 b⟩

/-! ## Section 2: `UInt8` Payload Codec & Sentinel-Code Disjointness (`243..255`) -/

def mkUInt8Exact (n : Nat) (h : n < 256) : UInt8 :=
  UInt8.ofBitVec (BitVec.ofFin ⟨n, h⟩)

theorem uint8_eq_of_toNat_eq : ∀ {a b : UInt8}, a.toNat = b.toNat → a = b
  | ⟨⟨⟨_, _⟩⟩⟩, ⟨⟨⟨_, _⟩⟩⟩, rfl => rfl

theorem lt_256_of_lt_243 {n : Nat} (h : n < 243) : n < 256 :=
  Nat.le_trans h (Nat.le.step (Nat.le.step (Nat.le.step (Nat.le.step
    (Nat.le.step (Nat.le.step (Nat.le.step (Nat.le.step
      (Nat.le.step (Nat.le.step (Nat.le.step (Nat.le.step
        (Nat.le.step Nat.le.refl)))))))))))))

/-- Encode 5 trits into a single `UInt8` byte in `0..242` (`243 <= 256`). -/
def encodeByte5 (t0 t1 t2 t3 t4 : Trit) : UInt8 :=
  let c := pack5 t0 t1 t2 t3 t4
  mkUInt8Exact c.val (lt_256_of_lt_243 c.isLt)

def decodeByte5Aux (m : Nat) : (flag : Bool) → (ltBool m 243 = flag) →
    Option (Trit × Trit × Trit × Trit × Trit)
  | true, h => some (unpack5 ⟨m, lt_of_ltBool_eq_true h⟩)
  | false, _ => none

theorem decodeByte5Aux_of_lt (m : Nat) (hlt : m < 243) :
    ∀ (flag : Bool) (pf : ltBool m 243 = flag),
      decodeByte5Aux m flag pf = some (unpack5 ⟨m, hlt⟩)
  | true, _ => rfl
  | false, pf => False.elim (nat_not_lt_of_le (le_of_ltBool_eq_false pf) hlt)

theorem decodeByte5Aux_of_ge (m : Nat) (hge : 243 ≤ m) :
    ∀ (flag : Bool) (pf : ltBool m 243 = flag),
      decodeByte5Aux m flag pf = none
  | false, _ => rfl
  | true, pf => False.elim (nat_not_lt_of_le hge (lt_of_ltBool_eq_true pf))

theorem decodeByte5Aux_lt_of_some (m : Nat) (res : Trit × Trit × Trit × Trit × Trit) :
    ∀ (flag : Bool) (pf : ltBool m 243 = flag),
      decodeByte5Aux m flag pf = some res → m < 243
  | false, _, h => nomatch h
  | true, pf, _ => lt_of_ltBool_eq_true pf

/-- Fail-closed `UInt8` decoder: returns `some` iff `b.toNat < 243`, and `none` on `243..255`. -/
def decodeByte5? (b : UInt8) : Option (Trit × Trit × Trit × Trit × Trit) :=
  decodeByte5Aux b.toNat (ltBool b.toNat 243) rfl

/-- **Theorem A.4 (`UInt8` Round-Trip & Payload Range `< 243`):**
    Every encoded byte satisfies `toNat < 243` and decodes back to `some (t0, t1, t2, t3, t4)`. -/
theorem T_A4_uint8_roundtrip_and_range (t0 t1 t2 t3 t4 : Trit) :
    (encodeByte5 t0 t1 t2 t3 t4).toNat < 243 ∧
    decodeByte5? (encodeByte5 t0 t1 t2 t3 t4) = some (t0, t1, t2, t3, t4) := by
  have hlt : (encodeByte5 t0 t1 t2 t3 t4).toNat < 243 := pack5Horner_lt_243 t0 t1 t2 t3 t4
  refine ⟨hlt, ?_⟩
  unfold decodeByte5?
  rw [decodeByte5Aux_of_lt _ hlt]
  have hfin : (⟨(encodeByte5 t0 t1 t2 t3 t4).toNat, hlt⟩ : Fin 243) =
      pack5 t0 t1 t2 t3 t4 := fin_eq_of_val_eq rfl
  rw [hfin, T_A1_unpack5_pack5]

/-- **Theorem A.5 (Sentinel-Code Disjointness & Fail-Closed Corrupt-Stream Detection):**
    Every sentinel byte `b : UInt8` with `243 <= b.toNat` (codes `243..255`) is strictly
    disjoint from all valid `encodeByte5` payloads and decodes fail-closed to `none`. -/
theorem T_A5_sentinel_disjoint_and_fail_closed (b : UInt8) (hsent : 243 ≤ b.toNat) :
    decodeByte5? b = none ∧
    (∀ t0 t1 t2 t3 t4 : Trit, encodeByte5 t0 t1 t2 t3 t4 ≠ b) := by
  constructor
  · exact decodeByte5Aux_of_ge b.toNat hsent (ltBool b.toNat 243) rfl
  · intro t0 t1 t2 t3 t4 heq
    have hlt : (encodeByte5 t0 t1 t2 t3 t4).toNat < 243 :=
      (T_A4_uint8_roundtrip_and_range t0 t1 t2 t3 t4).1
    rw [heq] at hlt
    exact nat_not_lt_of_le hsent hlt

/-- **Theorem A.6 (Soundness of Successful `decodeByte5?`):**
    Whenever `decodeByte5? b = some (t0, t1, t2, t3, t4)`, `b.toNat < 243` and
    `encodeByte5 t0 t1 t2 t3 t4 = b`. -/
theorem T_A6_decodeByte5_sound (b : UInt8) (t0 t1 t2 t3 t4 : Trit)
    (hdec : decodeByte5? b = some (t0, t1, t2, t3, t4)) :
    b.toNat < 243 ∧ encodeByte5 t0 t1 t2 t3 t4 = b := by
  have hlt : b.toNat < 243 :=
    decodeByte5Aux_lt_of_some b.toNat (t0, t1, t2, t3, t4) (ltBool b.toNat 243) rfl hdec
  refine ⟨hlt, ?_⟩
  unfold decodeByte5? at hdec
  rw [decodeByte5Aux_of_lt b.toNat hlt] at hdec
  have htuple : unpack5 ⟨b.toNat, hlt⟩ = (t0, t1, t2, t3, t4) := Option.some.inj hdec
  have hpack := T_A2_pack5_unpack5 ⟨b.toNat, hlt⟩
  rw [htuple] at hpack
  apply uint8_eq_of_toNat_eq
  change (pack5 t0 t1 t2 t3 t4).val = b.toNat
  exact congrArg Fin.val hpack

/-- Exact `13` free out-of-band sentinel byte codes (`243..255`) in `UInt8`. -/
def sentinelBytes : List UInt8 :=
  [243, 244, 245, 246, 247, 248, 249, 250, 251, 252, 253, 254, 255]

def allSentinelRejected : List UInt8 → Bool
  | [] => true
  | b :: bs =>
    match decodeByte5? b with
    | none => leBool 243 b.toNat && allSentinelRejected bs
    | some _ => false

/-- **Theorem A.7 (`13/256` Free Out-of-Band Sentinel Capacity):**
    `243 + 13 = 256`, `sentinelBytes.length = 13`, and all 13 sentinel bytes `243..255`
    satisfy `243 <= b.toNat` and fail-closed `decodeByte5? b = none`. -/
theorem T_A7_thirteen_sentinel_capacity :
    243 + 13 = 256 ∧
    sentinelBytes.length = 13 ∧
    allSentinelRejected sentinelBytes = true :=
  ⟨rfl, rfl, rfl⟩

/-! ## Section 3: Exact `-20%` (`4:5`) Bit/Byte Dominance & Arbitrary-`N` Padding Bounds -/

/-- Exact bit count of `k` blocks of 5 trits in `Packed24` (`1` byte = `8` bits per 5 trits). -/
def packed24BitsBlock5 (k : Nat) : Nat := 8 * k

/-- Exact bit count of `n` trits in standard 2-bit/trit packing (`2.00` bits/trit). -/
def twoBitBits (n : Nat) : Nat := 2 * n

/-- Exact byte count for `n` trits in 5-trit/byte `Packed24`: `ceil(n / 5) = div5 (n + 4)`. -/
def packed24Bytes (n : Nat) : Nat := div5 (n + 4)

/-- Exact byte count for `n` trits in 2-bit/trit packing: `ceil(2*n / 8) = div4 (n + 3)`. -/
def twoBitBytes (n : Nat) : Nat := div4 (n + 3)

/-- **Theorem A.8 (Exact `-20%` / `4:5` Bit-Width Dominance on Every `5k`-Trit Block):**
    `8` bits per 5 trits (`1.60` bits/trit) vs `10` bits per 5 trits (`2.00` bits/trit):
    `5 * packed24BitsBlock5 k = 4 * twoBitBits (5 * k)` and exact savings `2 * k` bits (`1/5`). -/
theorem T_A8_block5k_exact_20pct_bit_reduction (k : Nat) :
    twoBitBits (5 * k) = 10 * k ∧
    5 * packed24BitsBlock5 k = 4 * twoBitBits (5 * k) ∧
    packed24BitsBlock5 k + 2 * k = twoBitBits (5 * k) := by
  unfold packed24BitsBlock5 twoBitBits
  have h10 : 2 * (5 * k) = 10 * k := by
    rw [← nat_mul_assoc 2 5 k]
  have h40L : 5 * (8 * k) = 40 * k := by
    rw [← nat_mul_assoc 5 8 k]
  have h40R : 4 * (10 * k) = 40 * k := by
    rw [← nat_mul_assoc 4 10 k]
  have hsum : 8 * k + 2 * k = 10 * k := by
    rw [← nat_add_mul 8 2 k]
  refine ⟨h10, ?_, ?_⟩
  · rw [h10, h40L, h40R]
  · rw [h10, hsum]

theorem packed24Bytes_mul5 : ∀ (k : Nat), packed24Bytes (5 * k) = k
  | 0 => rfl
  | k + 1 => by
    unfold packed24Bytes
    have hstep : 5 * (k + 1) + 4 = (5 * k + 4) + 5 := by
      rw [Nat.mul_add, Nat.mul_one, Nat.add_assoc, Nat.add_comm 5 4, ← Nat.add_assoc]
    rw [hstep]
    change div5 (5 * k + 4) + 1 = k + 1
    exact congrArg Nat.succ (packed24Bytes_mul5 k)

theorem twoBitBytes_mul4 : ∀ (k : Nat), twoBitBytes (4 * k) = k
  | 0 => rfl
  | k + 1 => by
    unfold twoBitBytes
    have hstep : 4 * (k + 1) + 3 = (4 * k + 3) + 4 := by
      rw [Nat.mul_add, Nat.mul_one, Nat.add_assoc, Nat.add_comm 4 3, ← Nat.add_assoc]
    rw [hstep]
    change div4 (4 * k + 3) + 1 = k + 1
    exact congrArg Nat.succ (twoBitBytes_mul4 k)

/-- **Theorem A.9 (Exact `-20%` / `1/5` Byte Reduction on Aligned Blocks):**
    Every `5k` trits pack into exact `k` bytes (`8k` bits vs `10k` 2-bit bits), and every
    `20m` trits (`k = 4m`) occupy `4m` bytes vs `5m` bytes in 2-bit packing (`-20%` bytes). -/
theorem T_A9_exact_byte_reduction_aligned (k m : Nat) :
    packed24Bytes (5 * k) = k ∧
    packed24Bytes (20 * m) = 4 * m ∧
    twoBitBytes (20 * m) = 5 * m ∧
    5 * packed24Bytes (20 * m) = 4 * twoBitBytes (20 * m) ∧
    packed24Bytes (20 * m) + m = twoBitBytes (20 * m) := by
  have h20_5 : 20 * m = 5 * (4 * m) := by
    rw [← nat_mul_assoc 5 4 m]
  have h20_4 : 20 * m = 4 * (5 * m) := by
    rw [← nat_mul_assoc 4 5 m]
  have hb5 : packed24Bytes (20 * m) = 4 * m := by
    rw [h20_5]
    exact packed24Bytes_mul5 (4 * m)
  have hb4 : twoBitBytes (20 * m) = 5 * m := by
    rw [h20_4]
    exact twoBitBytes_mul4 (5 * m)
  refine ⟨packed24Bytes_mul5 k, hb5, hb4, ?_, ?_⟩
  · rw [hb5, hb4, ← nat_mul_assoc 5 4 m, ← nat_mul_assoc 4 5 m]
  · rw [hb5, hb4]
    have hadd : 4 * m + 1 * m = 5 * m := by
      rw [← nat_add_mul 4 1 m]
    rw [Nat.one_mul] at hadd
    exact hadd

/-- **Theorem A.10 (Universal Byte Dominance & Exact `<= 4` Padding Bounds for Arbitrary `N`):**
    For EVERY length `n : Nat`:
    1. `packed24Bytes n <= twoBitBytes n` (strictly non-worse byte count at every `n`),
    2. `n <= 5 * packed24Bytes n` and `5 * packed24Bytes n - n <= 4` (`<= 4` tail-trit padding),
    3. `5 * packed24Bytes n <= 4 * twoBitBytes n + 4` (`4:5` byte law within `<= 4` across all `n`). -/
theorem T_A10_arbitrary_length_dominance_and_padding (n : Nat) :
    packed24Bytes n ≤ twoBitBytes n ∧
    n ≤ 5 * packed24Bytes n ∧
    5 * packed24Bytes n - n ≤ 4 ∧
    5 * packed24Bytes n ≤ 4 * twoBitBytes n + 4 := by
  unfold packed24Bytes twoBitBytes
  have he5 := mul5_div5_add_mod5 (n + 4)
  have hr5 : mod5 (n + 4) ≤ 4 := nat_le_of_succ_le_succ (mod5_lt_five (n + 4))
  have he4 := mul4_div4_add_mod4 (n + 3)
  have hr4 : mod4 (n + 3) ≤ 3 := nat_le_of_succ_le_succ (mod4_lt_four (n + 3))
  -- 1. 5 * div5(n+4) <= n + 4
  have h5_upper : 5 * div5 (n + 4) ≤ n + 4 := by
    have hz := nat_add_le_add_left (5 * div5 (n + 4)) (nat_zero_le (mod5 (n + 4)))
    rw [Nat.add_zero, he5] at hz
    exact hz
  -- 2. n <= 5 * div5(n+4)
  have h5_lower : n ≤ 5 * div5 (n + 4) := by
    have hstep : 5 * div5 (n + 4) + mod5 (n + 4) ≤ 5 * div5 (n + 4) + 4 :=
      nat_add_le_add_left (5 * div5 (n + 4)) hr5
    rw [he5] at hstep
    exact nat_le_of_add_le_add_right hstep
  -- 3. 5 * div5(n+4) - n <= 4
  have h5_pad : 5 * div5 (n + 4) - n ≤ 4 := by
    have hsub : n + (5 * div5 (n + 4) - n) = 5 * div5 (n + 4) :=
      nat_add_sub_of_le n (5 * div5 (n + 4)) h5_lower
    have hle : n + (5 * div5 (n + 4) - n) ≤ n + 4 := by
      rw [hsub]
      exact h5_upper
    exact nat_le_of_add_le_add_left hle
  -- 4. n <= 4 * div4(n+3)
  have h4_lower : n ≤ 4 * div4 (n + 3) := by
    have hstep : 4 * div4 (n + 3) + mod4 (n + 3) ≤ 4 * div4 (n + 3) + 3 :=
      nat_add_le_add_left (4 * div4 (n + 3)) hr4
    rw [he4] at hstep
    exact nat_le_of_add_le_add_right hstep
  -- 5. 5 * div5(n+4) <= 4 * div4(n+3) + 4
  have hratio : 5 * div5 (n + 4) ≤ 4 * div4 (n + 3) + 4 :=
    Nat.le_trans h5_upper (nat_add_le_add_right h4_lower 4)
  -- 6. div5(n+4) <= div4(n+3) because 5*(b+1) = (4*b+4) + (b+1) > 4*b+4
  have hdom : div5 (n + 4) ≤ div4 (n + 3) := by
    cases hle : leBool (div5 (n + 4)) (div4 (n + 3)) with
    | true => exact le_of_leBool_eq_true _ _ hle
    | false =>
      have hgt : div4 (n + 3) + 1 ≤ div5 (n + 4) := lt_of_leBool_eq_false _ _ hle
      have hm5 : 5 * (div4 (n + 3) + 1) ≤ 5 * div5 (n + 4) := nat_mul_le_mul_left 5 hgt
      have h5split : 5 * (div4 (n + 3) + 1) = (4 * div4 (n + 3) + 4) + (div4 (n + 3) + 1) := by
        have h41 : 5 * (div4 (n + 3) + 1) = 4 * (div4 (n + 3) + 1) + 1 * (div4 (n + 3) + 1) := by
          rw [← nat_add_mul 4 1 (div4 (n + 3) + 1)]
        rw [h41, Nat.mul_add 4 (div4 (n + 3)) 1, Nat.mul_one, Nat.one_mul]
      have h1le : 1 ≤ div4 (n + 3) + 1 := nat_succ_le_succ (nat_zero_le (div4 (n + 3)))
      have hcontra1 : (4 * div4 (n + 3) + 4) + 1 ≤ 5 * (div4 (n + 3) + 1) := by
        rw [h5split]
        exact nat_add_le_add_left (4 * div4 (n + 3) + 4) h1le
      have hcontra2 : (4 * div4 (n + 3) + 4) + 1 ≤ 4 * div4 (n + 3) + 4 :=
        Nat.le_trans hcontra1 (Nat.le_trans hm5 hratio)
      exact False.elim (nat_not_succ_le_self (4 * div4 (n + 3) + 4) hcontra2)
  exact ⟨hdom, h5_lower, h5_pad, hratio⟩

/-! ## Section 4: Concrete 243-Entry Precomputed LUT, Tail-Padded GEMV, Bounded Overflow, & Reciprocal Bridge -/

def buildTableAux {α : Type} (f : Nat → α) (start : Nat) : Nat → List α
  | 0 => []
  | len + 1 => f start :: buildTableAux f (start + 1) len

def listGetD {α : Type} : List α → Nat → α → α
  | [], _, d => d
  | a :: _, 0, _ => a
  | _ :: as, i + 1, d => listGetD as i d

theorem buildTableAux_length {α : Type} (f : Nat → α) :
    ∀ (len start : Nat), (buildTableAux f start len).length = len
  | 0, _ => rfl
  | len + 1, start => congrArg Nat.succ (buildTableAux_length f len (start + 1))

theorem listGetD_buildTableAux {α : Type} (f : Nat → α) (d : α) :
    ∀ (len start i : Nat), i < len →
      listGetD (buildTableAux f start len) i d = f (start + i)
  | 0, _, _, hi => False.elim (nat_not_succ_le_zero _ hi)
  | _ + 1, start, 0, _ => by
    unfold buildTableAux listGetD
    rw [Nat.add_zero]
  | len + 1, start, i + 1, hi => by
    unfold buildTableAux listGetD
    have hih := listGetD_buildTableAux f d len (start + 1) i (nat_le_of_succ_le_succ hi)
    have hadd : start + 1 + i = start + (i + 1) := by
      rw [Nat.add_assoc, Nat.add_comm 1 i]
    rw [hadd] at hih
    exact hih

def tritScaleInt (t : Trit) (x : Int) : Int :=
  match t with
  | .neg => -x
  | .zero => 0
  | .pos => x

def naiveDot5 (t0 t1 t2 t3 t4 : Trit) (x0 x1 x2 x3 x4 : Int) : Int :=
  tritScaleInt t0 x0 + tritScaleInt t1 x1 + tritScaleInt t2 x2 +
    tritScaleInt t3 x3 + tritScaleInt t4 x4

def unpack5Nat (c : Nat) : Trit × Trit × Trit × Trit × Trit :=
  let q1 := div3 c
  let q2 := div3 q1
  let q3 := div3 q2
  let q4 := div3 q3
  (Trit.ofDigit (mod3 c),
   Trit.ofDigit (mod3 q1),
   Trit.ofDigit (mod3 q2),
   Trit.ofDigit (mod3 q3),
   Trit.ofDigit (mod3 q4))

theorem unpack5Nat_eq_unpack5 (b : Fin 243) : unpack5Nat b.val = unpack5 b := rfl

/-- Concrete precomputed 243-entry weight-decode table (`DEC5_LUT[243]`). -/
def weightDecodeLut243 : List (Trit × Trit × Trit × Trit × Trit) :=
  buildTableAux unpack5Nat 0 243

theorem weightDecodeLut243_length : weightDecodeLut243.length = 243 :=
  buildTableAux_length unpack5Nat 243 0

theorem weightDecodeLut243_lookup (b : Fin 243) :
    listGetD weightDecodeLut243 b.val (.zero, .zero, .zero, .zero, .zero) = unpack5 b := by
  unfold weightDecodeLut243
  rw [listGetD_buildTableAux unpack5Nat (.zero, .zero, .zero, .zero, .zero) 243 0 b.val b.isLt,
    Nat.zero_add]
  rfl

def lutDot5 (x0 x1 x2 x3 x4 : Int) (code : Fin 243) : Int :=
  match unpack5 code with
  | (t0, t1, t2, t3, t4) => naiveDot5 t0 t1 t2 t3 t4 x0 x1 x2 x3 x4

/-- Concrete precomputed 243-entry activation dot-product table (`ACT_LUT[243]`). -/
def actDotLut243 (x0 x1 x2 x3 x4 : Int) : List Int :=
  buildTableAux (fun c =>
    match unpack5Nat c with
    | (t0, t1, t2, t3, t4) => naiveDot5 t0 t1 t2 t3 t4 x0 x1 x2 x3 x4) 0 243

theorem actDotLut243_length (x0 x1 x2 x3 x4 : Int) :
    (actDotLut243 x0 x1 x2 x3 x4).length = 243 :=
  buildTableAux_length _ 243 0

/-- Indexed lookup `actDotLut243[code]` into the concrete 243-entry precomputed LUT. -/
def lut243Lookup (x0 x1 x2 x3 x4 : Int) (code : Fin 243) : Int :=
  listGetD (actDotLut243 x0 x1 x2 x3 x4) code.val 0

theorem lut243Lookup_eq_lutDot5 (x0 x1 x2 x3 x4 : Int) (code : Fin 243) :
    lut243Lookup x0 x1 x2 x3 x4 code = lutDot5 x0 x1 x2 x3 x4 code := by
  unfold lut243Lookup actDotLut243 lutDot5
  rw [listGetD_buildTableAux _ 0 243 0 code.val code.isLt, Nat.zero_add]
  rfl

theorem lut243Lookup_pack5 (t0 t1 t2 t3 t4 : Trit) (x0 x1 x2 x3 x4 : Int) :
    lut243Lookup x0 x1 x2 x3 x4 (pack5 t0 t1 t2 t3 t4) =
      naiveDot5 t0 t1 t2 t3 t4 x0 x1 x2 x3 x4 := by
  rw [lut243Lookup_eq_lutDot5]
  unfold lutDot5
  rw [T_A1_unpack5_pack5]

/-- Fail-closed `UInt8`-indexed lookup into the concrete 243-entry activation LUT
    (returns `none` on all 13 reserved sentinel bytes `243..255`). -/
def lut243LookupByte? (x0 x1 x2 x3 x4 : Int) (b : UInt8) : Option Int :=
  match ltBool b.toNat 243 with
  | true => some (listGetD (actDotLut243 x0 x1 x2 x3 x4) b.toNat 0)
  | false => none

theorem lut243LookupByte_encodeByte5 (t0 t1 t2 t3 t4 : Trit) (x0 x1 x2 x3 x4 : Int) :
    lut243LookupByte? x0 x1 x2 x3 x4 (encodeByte5 t0 t1 t2 t3 t4) =
      some (naiveDot5 t0 t1 t2 t3 t4 x0 x1 x2 x3 x4) := by
  unfold lut243LookupByte?
  have hlt : (encodeByte5 t0 t1 t2 t3 t4).toNat < 243 := pack5Horner_lt_243 t0 t1 t2 t3 t4
  rw [ltBool_eq_true_of_lt hlt]
  have hfin : (⟨(encodeByte5 t0 t1 t2 t3 t4).toNat, hlt⟩ : Fin 243) =
      pack5 t0 t1 t2 t3 t4 := fin_eq_of_val_eq rfl
  have hval : listGetD (actDotLut243 x0 x1 x2 x3 x4) (encodeByte5 t0 t1 t2 t3 t4).toNat 0 =
      lut243Lookup x0 x1 x2 x3 x4 (pack5 t0 t1 t2 t3 t4) := by
    unfold lut243Lookup
    exact congrArg (fun k : Fin 243 => listGetD (actDotLut243 x0 x1 x2 x3 x4) k.val 0) hfin
  rw [hval, lut243Lookup_pack5]

theorem lut243LookupByte_sentinel (x0 x1 x2 x3 x4 : Int) (b : UInt8) (hsent : 243 ≤ b.toNat) :
    lut243LookupByte? x0 x1 x2 x3 x4 b = none := by
  unfold lut243LookupByte?
  cases hb : ltBool b.toNat 243 with
  | false => rfl
  | true => exact False.elim (nat_not_lt_of_le hsent (lt_of_ltBool_eq_true hb))

structure Block5Input where
  t0 : Trit
  t1 : Trit
  t2 : Trit
  t3 : Trit
  t4 : Trit
  x0 : Int
  x1 : Int
  x2 : Int
  x3 : Int
  x4 : Int

def naiveGemvBlocks : List Block5Input → Int
  | [] => 0
  | blk :: rest =>
    naiveDot5 blk.t0 blk.t1 blk.t2 blk.t3 blk.t4 blk.x0 blk.x1 blk.x2 blk.x3 blk.x4 +
      naiveGemvBlocks rest

def lutGemvBlocks : List Block5Input → Int
  | [] => 0
  | blk :: rest =>
    lutDot5 blk.x0 blk.x1 blk.x2 blk.x3 blk.x4 (pack5 blk.t0 blk.t1 blk.t2 blk.t3 blk.t4) +
      lutGemvBlocks rest

/-- Multi-block GEMV accumulating directly from the concrete 243-entry precomputed LUT `actDotLut243`. -/
def lut243GemvBlocks : List Block5Input → Int
  | [] => 0
  | blk :: rest =>
    lut243Lookup blk.x0 blk.x1 blk.x2 blk.x3 blk.x4 (pack5 blk.t0 blk.t1 blk.t2 blk.t3 blk.t4) +
      lut243GemvBlocks rest

/-! ### Arbitrary-Length (`N % 5 != 0` Inclusive) Zero-Padded Slice Packing & LUT GEMV -/

def naiveDotList : List Trit → List Int → Int
  | [], _ => 0
  | _, [] => 0
  | t :: ts, x :: xs => tritScaleInt t x + naiveDotList ts xs

def packList5 : List Trit → List (Fin 243)
  | [] => []
  | [t0] => [pack5 t0 .zero .zero .zero .zero]
  | [t0, t1] => [pack5 t0 t1 .zero .zero .zero]
  | [t0, t1, t2] => [pack5 t0 t1 t2 .zero .zero]
  | [t0, t1, t2, t3] => [pack5 t0 t1 t2 t3 .zero]
  | t0 :: t1 :: t2 :: t3 :: t4 :: rest =>
      pack5 t0 t1 t2 t3 t4 :: packList5 rest

def headIntD : List Int → Int
  | [] => 0
  | x :: _ => x

def tailInt : List Int → List Int
  | [] => []
  | _ :: xs => xs

def lut243DotPacked : List (Fin 243) → List Int → Int
  | [], _ => 0
  | c :: cs, xs =>
    let x0 := headIntD xs
    let xs1 := tailInt xs
    let x1 := headIntD xs1
    let xs2 := tailInt xs1
    let x2 := headIntD xs2
    let xs3 := tailInt xs2
    let x3 := headIntD xs3
    let xs4 := tailInt xs3
    let x4 := headIntD xs4
    let xs5 := tailInt xs4
    lut243Lookup x0 x1 x2 x3 x4 c + lut243DotPacked cs xs5

theorem packList5_length : ∀ (ws : List Trit), (packList5 ws).length = packed24Bytes ws.length
  | [] => rfl
  | [_] => rfl
  | [_, _] => rfl
  | [_, _, _] => rfl
  | [_, _, _, _] => rfl
  | _ :: _ :: _ :: _ :: _ :: rest => by
    unfold packList5 packed24Bytes
    change (packList5 rest).length + 1 = div5 (rest.length + 5 + 4)
    have hstep : rest.length + 5 + 4 = (rest.length + 4) + 5 := by
      rw [Nat.add_assoc, Nat.add_comm 5 4, ← Nat.add_assoc]
    rw [hstep]
    change (packList5 rest).length + 1 = div5 (rest.length + 4) + 1
    exact congrArg Nat.succ (packList5_length rest)

theorem nat_zero_sub : ∀ (b : Nat), 0 - b = 0
  | 0 => rfl
  | b + 1 => congrArg Nat.pred (nat_zero_sub b)

theorem int_subNatNat_succ_succ (m n : Nat) :
    Int.subNatNat (m + 1) (n + 1) = Int.subNatNat m n := by
  unfold Int.subNatNat
  rw [nat_succ_sub_succ n m, nat_succ_sub_succ m n]

theorem int_subNatNat_zero_right (m : Nat) : Int.subNatNat m 0 = Int.ofNat m := by
  unfold Int.subNatNat
  rw [nat_zero_sub m]
  rfl

theorem int_add_zero : ∀ (a : Int), a + 0 = a
  | Int.ofNat _ => rfl
  | Int.negSucc _ => rfl

theorem int_add_comm : ∀ (a b : Int), a + b = b + a
  | Int.ofNat m, Int.ofNat n => congrArg Int.ofNat (Nat.add_comm m n)
  | Int.ofNat _, Int.negSucc _ => rfl
  | Int.negSucc _, Int.ofNat _ => rfl
  | Int.negSucc m, Int.negSucc n => by
    change Int.negSucc (m + n + 1) = Int.negSucc (n + m + 1)
    rw [Nat.add_comm m n]

theorem int_subNatNat_add_ofNat :
    ∀ (n m k : Nat), Int.subNatNat m n + Int.ofNat k = Int.subNatNat (m + k) n
  | 0, m, k => by
    rw [int_subNatNat_zero_right m, int_subNatNat_zero_right (m + k)]
    rfl
  | n + 1, 0, k => by
    change Int.negSucc n + Int.ofNat k = Int.subNatNat (0 + k) (n + 1)
    rw [Nat.zero_add]
    rfl
  | n + 1, m + 1, k => by
    rw [int_subNatNat_succ_succ m n, int_subNatNat_add_ofNat n m k]
    have hmk : (m + 1) + k = (m + k) + 1 := by
      rw [Nat.add_assoc m 1 k, Nat.add_comm 1 k, ← Nat.add_assoc m k 1]
    rw [hmk, int_subNatNat_succ_succ (m + k) n]

theorem int_subNatNat_add_negSucc :
    ∀ (m n k : Nat), Int.subNatNat m n + Int.negSucc k = Int.subNatNat m (n + (k + 1))
  | 0, 0, k => by
    rw [int_subNatNat_zero_right 0, Nat.zero_add]
    rfl
  | 0, n + 1, k => by
    change Int.negSucc n + Int.negSucc k = Int.subNatNat 0 ((n + 1) + (k + 1))
    have hnk : (n + 1) + (k + 1) = (n + k + 1) + 1 := by
      rw [← Nat.add_assoc (n + 1) k 1, Nat.add_assoc n 1 k, Nat.add_comm 1 k,
        ← Nat.add_assoc n k 1]
    rw [hnk]
    rfl
  | m + 1, 0, k => by
    rw [int_subNatNat_zero_right (m + 1), Nat.zero_add]
    rfl
  | m + 1, n + 1, k => by
    rw [int_subNatNat_succ_succ m n, int_subNatNat_add_negSucc m n k]
    have hnk : (n + 1) + (k + 1) = (n + (k + 1)) + 1 := by
      rw [Nat.add_assoc n 1 (k + 1), Nat.add_comm 1 (k + 1), ← Nat.add_assoc n (k + 1) 1]
    rw [hnk, int_subNatNat_succ_succ m (n + (k + 1))]

theorem int_add_assoc : ∀ (a b c : Int), (a + b) + c = a + (b + c)
  | Int.ofNat m, Int.ofNat n, Int.ofNat k => congrArg Int.ofNat (Nat.add_assoc m n k)
  | Int.ofNat m, Int.ofNat n, Int.negSucc k => by
    change Int.subNatNat (m + n) (k + 1) = Int.ofNat m + Int.subNatNat n (k + 1)
    rw [int_add_comm (Int.ofNat m) (Int.subNatNat n (k + 1)),
      int_subNatNat_add_ofNat (k + 1) n m, Nat.add_comm n m]
  | Int.ofNat m, Int.negSucc n, Int.ofNat k => by
    change Int.subNatNat m (n + 1) + Int.ofNat k = Int.ofNat m + Int.subNatNat k (n + 1)
    rw [int_subNatNat_add_ofNat (n + 1) m k,
      int_add_comm (Int.ofNat m) (Int.subNatNat k (n + 1)),
      int_subNatNat_add_ofNat (n + 1) k m, Nat.add_comm k m]
  | Int.ofNat m, Int.negSucc n, Int.negSucc k => by
    change Int.subNatNat m (n + 1) + Int.negSucc k = Int.subNatNat m ((n + k + 1) + 1)
    rw [int_subNatNat_add_negSucc m (n + 1) k]
    have hnk : (n + 1) + (k + 1) = (n + k + 1) + 1 := by
      rw [← Nat.add_assoc (n + 1) k 1, Nat.add_assoc n 1 k, Nat.add_comm 1 k,
        ← Nat.add_assoc n k 1]
    rw [hnk]
  | Int.negSucc m, Int.ofNat n, Int.ofNat k => by
    change Int.subNatNat n (m + 1) + Int.ofNat k = Int.subNatNat (n + k) (m + 1)
    exact int_subNatNat_add_ofNat (m + 1) n k
  | Int.negSucc m, Int.ofNat n, Int.negSucc k => by
    change Int.subNatNat n (m + 1) + Int.negSucc k = Int.negSucc m + Int.subNatNat n (k + 1)
    rw [int_subNatNat_add_negSucc n (m + 1) k,
      int_add_comm (Int.negSucc m) (Int.subNatNat n (k + 1)),
      int_subNatNat_add_negSucc n (k + 1) m, Nat.add_comm (k + 1) (m + 1)]
  | Int.negSucc m, Int.negSucc n, Int.ofNat k => by
    change Int.subNatNat k ((m + n + 1) + 1) = Int.negSucc m + Int.subNatNat k (n + 1)
    rw [int_add_comm (Int.negSucc m) (Int.subNatNat k (n + 1)),
      int_subNatNat_add_negSucc k (n + 1) m]
    have hmn : (m + n + 1) + 1 = (n + 1) + (m + 1) := by
      rw [← Nat.add_assoc (n + 1) m 1, Nat.add_assoc n 1 m, Nat.add_comm 1 m,
        ← Nat.add_assoc n m 1, Nat.add_comm n m]
    rw [hmn]
  | Int.negSucc m, Int.negSucc n, Int.negSucc k => by
    change Int.negSucc ((m + n + 1) + k + 1) = Int.negSucc (m + (n + k + 1) + 1)
    have h : (m + n + 1) + k = m + (n + k + 1) := by
      rw [Nat.add_assoc (m + n) 1 k, Nat.add_comm 1 k, ← Nat.add_assoc (m + n) k 1,
        Nat.add_assoc m n k, Nat.add_assoc m (n + k) 1]
    rw [h]

theorem lut243DotPacked_packList5_eq_naiveDotList :
    ∀ (ws : List Trit) (xs : List Int), ws.length = xs.length →
      lut243DotPacked (packList5 ws) xs = naiveDotList ws xs
  | [], [], _ => rfl
  | [], _ :: _, h => Nat.noConfusion h
  | _ :: _, [], h => Nat.noConfusion h
  | [t0], [x0], _ => by
    unfold packList5 lut243DotPacked headIntD tailInt
    dsimp only
    rw [lut243Lookup_pack5]
    change (tritScaleInt t0 x0 + 0 + 0 + 0 + 0) + 0 = tritScaleInt t0 x0 + 0
    rw [int_add_zero, int_add_zero, int_add_zero, int_add_zero]
  | [_], _ :: _ :: _, h => Nat.noConfusion (Nat.succ.inj h)
  | [t0, t1], [x0, x1], _ => by
    unfold packList5 lut243DotPacked headIntD tailInt
    dsimp only
    rw [lut243Lookup_pack5]
    change (tritScaleInt t0 x0 + tritScaleInt t1 x1 + 0 + 0 + 0) + 0 =
      tritScaleInt t0 x0 + (tritScaleInt t1 x1 + 0)
    rw [int_add_zero, int_add_zero, int_add_zero, int_add_zero, int_add_zero]
  | [_, _], [_], h => Nat.noConfusion (Nat.succ.inj h)
  | [_, _], _ :: _ :: _ :: _, h => Nat.noConfusion (Nat.succ.inj (Nat.succ.inj h))
  | [t0, t1, t2], [x0, x1, x2], _ => by
    unfold packList5 lut243DotPacked headIntD tailInt
    dsimp only
    rw [lut243Lookup_pack5]
    change (tritScaleInt t0 x0 + tritScaleInt t1 x1 + tritScaleInt t2 x2 + 0 + 0) + 0 =
      tritScaleInt t0 x0 + (tritScaleInt t1 x1 + (tritScaleInt t2 x2 + 0))
    rw [int_add_zero, int_add_zero, int_add_zero, int_add_zero, int_add_assoc]
  | [_, _, _], [_], h => Nat.noConfusion (Nat.succ.inj h)
  | [_, _, _], [_, _], h => Nat.noConfusion (Nat.succ.inj (Nat.succ.inj h))
  | [_, _, _], _ :: _ :: _ :: _ :: _, h =>
      Nat.noConfusion (Nat.succ.inj (Nat.succ.inj (Nat.succ.inj h)))
  | [t0, t1, t2, t3], [x0, x1, x2, x3], _ => by
    unfold packList5 lut243DotPacked headIntD tailInt
    dsimp only
    rw [lut243Lookup_pack5]
    change (tritScaleInt t0 x0 + tritScaleInt t1 x1 + tritScaleInt t2 x2 + tritScaleInt t3 x3 + 0) + 0 =
      tritScaleInt t0 x0 + (tritScaleInt t1 x1 + (tritScaleInt t2 x2 + (tritScaleInt t3 x3 + 0)))
    rw [int_add_zero, int_add_zero, int_add_zero, int_add_assoc, int_add_assoc]
  | [_, _, _, _], [_], h => Nat.noConfusion (Nat.succ.inj h)
  | [_, _, _, _], [_, _], h => Nat.noConfusion (Nat.succ.inj (Nat.succ.inj h))
  | [_, _, _, _], [_, _, _], h =>
      Nat.noConfusion (Nat.succ.inj (Nat.succ.inj (Nat.succ.inj h)))
  | [_, _, _, _], _ :: _ :: _ :: _ :: _ :: _, h =>
      Nat.noConfusion (Nat.succ.inj (Nat.succ.inj (Nat.succ.inj (Nat.succ.inj h))))
  | _ :: _ :: _ :: _ :: _ :: _, [_], h => Nat.noConfusion (Nat.succ.inj h)
  | _ :: _ :: _ :: _ :: _ :: _, [_, _], h => Nat.noConfusion (Nat.succ.inj (Nat.succ.inj h))
  | _ :: _ :: _ :: _ :: _ :: _, [_, _, _], h =>
      Nat.noConfusion (Nat.succ.inj (Nat.succ.inj (Nat.succ.inj h)))
  | _ :: _ :: _ :: _ :: _ :: _, [_, _, _, _], h =>
      Nat.noConfusion (Nat.succ.inj (Nat.succ.inj (Nat.succ.inj (Nat.succ.inj h))))
  | t0 :: t1 :: t2 :: t3 :: t4 :: ws, x0 :: x1 :: x2 :: x3 :: x4 :: xs, h => by
    have hlen : ws.length = xs.length :=
      Nat.succ.inj (Nat.succ.inj (Nat.succ.inj (Nat.succ.inj (Nat.succ.inj h))))
    unfold packList5 lut243DotPacked headIntD tailInt
    dsimp only
    rw [lut243Lookup_pack5, lut243DotPacked_packList5_eq_naiveDotList ws xs hlen]
    change ((((tritScaleInt t0 x0 + tritScaleInt t1 x1) + tritScaleInt t2 x2) +
      tritScaleInt t3 x3) + tritScaleInt t4 x4) + naiveDotList ws xs =
      tritScaleInt t0 x0 + (tritScaleInt t1 x1 + (tritScaleInt t2 x2 +
        (tritScaleInt t3 x3 + (tritScaleInt t4 x4 + naiveDotList ws xs))))
    rw [int_add_assoc, int_add_assoc, int_add_assoc, int_add_assoc]

/-! ### Machine-Integer Overflow Bounds (`int16_t` LUT Entry & `int32_t` Row Accumulator) -/

def intAbsNat : Int → Nat
  | Int.ofNat n => n
  | Int.negSucc n => n + 1

theorem intAbsNat_neg : ∀ (x : Int), intAbsNat (-x) = intAbsNat x
  | Int.ofNat 0 => rfl
  | Int.ofNat (_ + 1) => rfl
  | Int.negSucc _ => rfl

theorem intAbsNat_tritScaleInt (t : Trit) (x : Int) :
    intAbsNat (tritScaleInt t x) ≤ intAbsNat x := by
  cases t with
  | neg =>
    unfold tritScaleInt
    rw [intAbsNat_neg]
    exact Nat.le.refl
  | zero =>
    unfold tritScaleInt intAbsNat
    exact nat_zero_le _
  | pos =>
    unfold tritScaleInt
    exact Nat.le.refl

theorem nat_sub_le_self : ∀ (a b : Nat), a - b ≤ a
  | _, 0 => Nat.le.refl
  | 0, b + 1 => by
    rw [nat_zero_sub (b + 1)]
    exact Nat.le.refl
  | a + 1, b + 1 => by
    rw [nat_succ_sub_succ]
    exact Nat.le_trans (nat_sub_le_self a b) (nat_le_succ a)

theorem intAbsNat_subNatNat_le (m n : Nat) :
    intAbsNat (Int.subNatNat m n) ≤ m + n := by
  unfold Int.subNatNat
  cases h : n - m with
  | zero =>
    change m - n ≤ m + n
    have h1 : m - n ≤ m := nat_sub_le_self m n
    have h2 : m ≤ m + n := by
      have hz := nat_add_le_add_left m (nat_zero_le n)
      rw [Nat.add_zero] at hz
      exact hz
    exact Nat.le_trans h1 h2
  | succ k =>
    change k + 1 ≤ m + n
    have hk : k + 1 = n - m := Eq.symm h
    rw [hk]
    have h1 : n - m ≤ n := nat_sub_le_self n m
    have h2 : n ≤ m + n := by
      have hz := nat_add_le_add_right (nat_zero_le m) n
      rw [Nat.zero_add] at hz
      exact hz
    exact Nat.le_trans h1 h2

theorem intAbsNat_add_le : ∀ (a b : Int), intAbsNat (a + b) ≤ intAbsNat a + intAbsNat b
  | Int.ofNat m, Int.ofNat n => Nat.le.refl
  | Int.ofNat m, Int.negSucc n => intAbsNat_subNatNat_le m (n + 1)
  | Int.negSucc m, Int.ofNat n => by
    have h := intAbsNat_subNatNat_le n (m + 1)
    rw [Nat.add_comm n (m + 1)] at h
    exact h
  | Int.negSucc m, Int.negSucc n => by
    change m + n + 1 + 1 ≤ (m + 1) + (n + 1)
    have h : (m + 1) + (n + 1) = m + n + 1 + 1 := by
      rw [← Nat.add_assoc (m + 1) n 1, Nat.add_assoc m 1 n, Nat.add_comm 1 n,
        ← Nat.add_assoc m n 1]
    rw [h]
    exact Nat.le.refl

theorem naiveDot5_abs_le (t0 t1 t2 t3 t4 : Trit) (x0 x1 x2 x3 x4 : Int) (B : Nat)
    (h0 : intAbsNat x0 ≤ B) (h1 : intAbsNat x1 ≤ B) (h2 : intAbsNat x2 ≤ B)
    (h3 : intAbsNat x3 ≤ B) (h4 : intAbsNat x4 ≤ B) :
    intAbsNat (naiveDot5 t0 t1 t2 t3 t4 x0 x1 x2 x3 x4) ≤ 5 * B := by
  unfold naiveDot5
  have s0 : intAbsNat (tritScaleInt t0 x0) ≤ B := Nat.le_trans (intAbsNat_tritScaleInt t0 x0) h0
  have s1 : intAbsNat (tritScaleInt t1 x1) ≤ B := Nat.le_trans (intAbsNat_tritScaleInt t1 x1) h1
  have s2 : intAbsNat (tritScaleInt t2 x2) ≤ B := Nat.le_trans (intAbsNat_tritScaleInt t2 x2) h2
  have s3 : intAbsNat (tritScaleInt t3 x3) ≤ B := Nat.le_trans (intAbsNat_tritScaleInt t3 x3) h3
  have s4 : intAbsNat (tritScaleInt t4 x4) ≤ B := Nat.le_trans (intAbsNat_tritScaleInt t4 x4) h4
  have a01 : intAbsNat (tritScaleInt t0 x0 + tritScaleInt t1 x1) ≤ B + B :=
    Nat.le_trans (intAbsNat_add_le _ _) (nat_add_le_add s0 s1)
  have a02 : intAbsNat (tritScaleInt t0 x0 + tritScaleInt t1 x1 + tritScaleInt t2 x2) ≤
      (B + B) + B :=
    Nat.le_trans (intAbsNat_add_le _ _) (nat_add_le_add a01 s2)
  have a03 : intAbsNat (tritScaleInt t0 x0 + tritScaleInt t1 x1 + tritScaleInt t2 x2 +
      tritScaleInt t3 x3) ≤ ((B + B) + B) + B :=
    Nat.le_trans (intAbsNat_add_le _ _) (nat_add_le_add a02 s3)
  have a04 : intAbsNat (tritScaleInt t0 x0 + tritScaleInt t1 x1 + tritScaleInt t2 x2 +
      tritScaleInt t3 x3 + tritScaleInt t4 x4) ≤ (((B + B) + B) + B) + B :=
    Nat.le_trans (intAbsNat_add_le _ _) (nat_add_le_add a03 s4)
  have h5B : (((B + B) + B) + B) + B = 5 * B := by
    rw [Nat.mul_comm 5 B]
    change (((B + B) + B) + B) + B = ((((0 + B) + B) + B) + B) + B
    rw [Nat.zero_add B]
  rw [h5B] at a04
  exact a04

def allIntAbsLe (B : Nat) : List Int → Prop
  | [] => 0 = 0
  | x :: xs => intAbsNat x ≤ B ∧ allIntAbsLe B xs

theorem naiveDotList_abs_le (B : Nat) :
    ∀ (ws : List Trit) (xs : List Int), allIntAbsLe B xs →
      intAbsNat (naiveDotList ws xs) ≤ ws.length * B
  | [], _, _ => by
    change 0 ≤ 0 * B
    rw [Nat.zero_mul]
    exact Nat.le.refl
  | _ :: _, [], _ => nat_zero_le _
  | t :: ws, x :: xs, ⟨hx, hxs⟩ => by
    unfold naiveDotList
    have ht : intAbsNat (tritScaleInt t x) ≤ B := Nat.le_trans (intAbsNat_tritScaleInt t x) hx
    have hrest := naiveDotList_abs_le B ws xs hxs
    have hadd := Nat.le_trans (intAbsNat_add_le _ _) (nat_add_le_add ht hrest)
    have hlen : (t :: ws).length * B = B + ws.length * B := by
      change (ws.length + 1) * B = B + ws.length * B
      rw [nat_add_mul ws.length 1 B, Nat.one_mul, Nat.add_comm]
    rw [hlen]
    exact hadd

/-- **Theorem A.11 (Concrete 243-Entry LUT Indexing, Arbitrary-Length Tail-Padded GEMV, & Bounded Overflow):**
    1. Concrete 243-entry precomputed LUT `actDotLut243` has length `243` and indexed lookup
       `lut243Lookup x0..x4 (pack5 t0..t4)` equals `naiveDot5 t0..t4 x0..x4` (and `lutDot5`).
    2. Multi-block GEMV `lut243GemvBlocks` and arbitrary-length (`N % 5 != 0` inclusive) zero-padded
       slice GEMV `lut243DotPacked (packList5 ws) xs` equal `naiveGemvBlocks` and `naiveDotList`.
    3. Exact machine-integer non-overflow bounds: for `int8_t` inputs (`|x_i| <= 128`), every 243-LUT
       entry satisfies `|lut243Lookup| <= 640 <= 32767` (fits `int16_t`) and every row dot product
       of width `N <= 16777215` satisfies `|dot| <= N * 128 <= 2147483520 <= 2147483647` (fits `int32_t`). -/
theorem T_A11_lut_gemv_exact_equivalence :
    (∀ (x0 x1 x2 x3 x4 : Int), (actDotLut243 x0 x1 x2 x3 x4).length = 243) ∧
    (∀ (t0 t1 t2 t3 t4 : Trit) (x0 x1 x2 x3 x4 : Int),
      lut243Lookup x0 x1 x2 x3 x4 (pack5 t0 t1 t2 t3 t4) =
        naiveDot5 t0 t1 t2 t3 t4 x0 x1 x2 x3 x4) ∧
    (∀ (blocks : List Block5Input),
      lut243GemvBlocks blocks = naiveGemvBlocks blocks ∧
      lutGemvBlocks blocks = naiveGemvBlocks blocks) ∧
    (∀ (ws : List Trit) (xs : List Int), ws.length = xs.length →
      lut243DotPacked (packList5 ws) xs = naiveDotList ws xs) ∧
    (∀ (code : Fin 243) (x0 x1 x2 x3 x4 : Int),
      intAbsNat x0 ≤ 128 → intAbsNat x1 ≤ 128 → intAbsNat x2 ≤ 128 →
      intAbsNat x3 ≤ 128 → intAbsNat x4 ≤ 128 →
      intAbsNat (lut243Lookup x0 x1 x2 x3 x4 code) ≤ 640) ∧
    (∀ (ws : List Trit) (xs : List Int),
      ws.length = xs.length → allIntAbsLe 128 xs → ws.length ≤ 16777215 →
      intAbsNat (lut243DotPacked (packList5 ws) xs) ≤ 2147483520) := by
  refine ⟨actDotLut243_length, lut243Lookup_pack5, ?_, lut243DotPacked_packList5_eq_naiveDotList, ?_, ?_⟩
  · intro blocks
    induction blocks with
    | nil => exact ⟨rfl, rfl⟩
    | cons blk rest ih =>
      unfold lut243GemvBlocks lutGemvBlocks naiveGemvBlocks
      have hdot : lutDot5 blk.x0 blk.x1 blk.x2 blk.x3 blk.x4
          (pack5 blk.t0 blk.t1 blk.t2 blk.t3 blk.t4) =
          naiveDot5 blk.t0 blk.t1 blk.t2 blk.t3 blk.t4
          blk.x0 blk.x1 blk.x2 blk.x3 blk.x4 := by
        rw [← lut243Lookup_eq_lutDot5, lut243Lookup_pack5]
      rw [lut243Lookup_pack5, hdot, ih.1, ih.2]
      exact ⟨rfl, rfl⟩
  · intro code x0 x1 x2 x3 x4 h0 h1 h2 h3 h4
    rw [lut243Lookup_eq_lutDot5]
    unfold lutDot5
    exact naiveDot5_abs_le _ _ _ _ _ x0 x1 x2 x3 x4 128 h0 h1 h2 h3 h4
  · intro ws xs hlen habs hcols
    rw [lut243DotPacked_packList5_eq_naiveDotList ws xs hlen]
    have h1 : intAbsNat (naiveDotList ws xs) ≤ ws.length * 128 :=
      naiveDotList_abs_le 128 ws xs habs
    have h2 : ws.length * 128 ≤ 16777215 * 128 := by
      rw [Nat.mul_comm ws.length 128, Nat.mul_comm 16777215 128]
      exact nat_mul_le_mul_left 128 hcols
    exact Nat.le_trans h1 h2

/-! ### Exact Fixed-Point Reciprocal Multiplier Bridge (`21846 / 7282 / 2428 / 810` >> 16) -/

theorem nat_lt_of_add_succ_eq {a k b : Nat} (h : a + (k + 1) = b) : a < b := by
  change a + 1 ≤ b
  rw [← h]
  exact nat_add_le_add_left a (nat_succ_le_succ (nat_zero_le k))

theorem nat_mul_le_mul_right {a b : Nat} (h : a ≤ b) (c : Nat) : a * c ≤ b * c := by
  rw [Nat.mul_comm a c, Nat.mul_comm b c]
  exact nat_mul_le_mul_left c h

theorem recip_euclidean_lemma (b q r D M E : Nat)
    (hdiv : b = r + D * q)
    (hDM : D * M = 65536 + E)
    (herr : r * M + E * q < 65536) :
    65536 * q ≤ b * M ∧ b * M < 65536 * (q + 1) := by
  have hexpand : b * M = 65536 * q + (r * M + E * q) := by
    rw [hdiv, nat_add_mul r (D * q) M, nat_mul_assoc D q M,
      Nat.mul_comm q M, ← nat_mul_assoc D M q, hDM, nat_add_mul 65536 E q]
    rw [Nat.add_comm (r * M) (65536 * q + E * q), Nat.add_assoc (65536 * q) (E * q) (r * M),
      Nat.add_comm (E * q) (r * M)]
  constructor
  · rw [hexpand]
    have hz := nat_add_le_add_left (65536 * q) (nat_zero_le (r * M + E * q))
    rw [Nat.add_zero] at hz
    exact hz
  · rw [hexpand, Nat.mul_add, Nat.mul_one]
    exact nat_add_le_add_left (65536 * q) herr

/-- **Theorem A.12 (Exact C11/AVX2 `uint16` Reciprocal Division Multipliers across All `0..242`):**
    For EVERY valid `Packed24` byte `b : Fin 243`, the four C11/AVX2 `vpmulhuw` fixed-point
    multipliers `21846`, `7282`, `2428`, and `810` satisfy exact Euclidean quotient bounds
    `2^16 * q <= b * M < 2^16 * (q + 1)`, proving `floor((b * M) / 2^16)` equals `b/3`, `b/9`,
    `b/27`, and `b/81` with zero approximation error on all 243 codes. -/
theorem T_A12_reciprocal_mulhi16_exact (b : Fin 243) :
    let q1 := div3 b.val
    let q2 := div3 q1
    let q3 := div3 q2
    let q4 := div3 q3
    (65536 * q1 ≤ b.val * 21846 ∧ b.val * 21846 < 65536 * (q1 + 1)) ∧
    (65536 * q2 ≤ b.val * 7282 ∧ b.val * 7282 < 65536 * (q2 + 1)) ∧
    (65536 * q3 ≤ b.val * 2428 ∧ b.val * 2428 < 65536 * (q3 + 1)) ∧
    (65536 * q4 ≤ b.val * 810 ∧ b.val * 810 < 65536 * (q4 + 1)) := by
  dsimp only
  have hq1_lt : div3 b.val < 81 := div3_lt_of_lt_mul3 b.val 81 b.isLt
  have hq2_lt : div3 (div3 b.val) < 27 := div3_lt_of_lt_mul3 _ 27 hq1_lt
  have hq3_lt : div3 (div3 (div3 b.val)) < 9 := div3_lt_of_lt_mul3 _ 9 hq2_lt
  have hq4_lt : div3 (div3 (div3 (div3 b.val))) < 3 := div3_lt_of_lt_mul3 _ 3 hq3_lt
  have hq1_le : div3 b.val ≤ 80 := nat_le_of_succ_le_succ hq1_lt
  have hq2_le : div3 (div3 b.val) ≤ 26 := nat_le_of_succ_le_succ hq2_lt
  have hq3_le : div3 (div3 (div3 b.val)) ≤ 8 := nat_le_of_succ_le_succ hq3_lt
  have hq4_le : div3 (div3 (div3 (div3 b.val))) ≤ 2 := nat_le_of_succ_le_succ hq4_lt
  have hr0_le : mod3 b.val ≤ 2 := nat_le_of_succ_le_succ (mod3_lt_three b.val)
  have hr1_le : mod3 (div3 b.val) ≤ 2 := nat_le_of_succ_le_succ (mod3_lt_three _)
  have hr2_le : mod3 (div3 (div3 b.val)) ≤ 2 := nat_le_of_succ_le_succ (mod3_lt_three _)
  have hr3_le : mod3 (div3 (div3 (div3 b.val))) ≤ 2 := nat_le_of_succ_le_succ (mod3_lt_three _)
  -- Base-3 / 9 / 27 / 81 decompositions of `b.val`:
  have hb1 : b.val = mod3 b.val + 3 * div3 b.val := Eq.symm (mod3_add_mul_div3 b.val)
  have hb2 : b.val = (mod3 b.val + 3 * mod3 (div3 b.val)) + 9 * div3 (div3 b.val) := by
    have h1 := Eq.symm (mod3_add_mul_div3 (div3 b.val))
    have h2 := hb1
    rw [h1, Nat.mul_add 3, ← nat_mul_assoc 3 3, ← Nat.add_assoc] at h2
    exact h2
  have hr01_le : mod3 b.val + 3 * mod3 (div3 b.val) ≤ 8 :=
    nat_add_le_add hr0_le (nat_mul_le_mul_left 3 hr1_le)
  have hb3 : b.val =
      ((mod3 b.val + 3 * mod3 (div3 b.val)) + 9 * mod3 (div3 (div3 b.val))) +
      27 * div3 (div3 (div3 b.val)) := by
    have h1 := Eq.symm (mod3_add_mul_div3 (div3 (div3 b.val)))
    have h2 := hb2
    rw [h1, Nat.mul_add 9, ← nat_mul_assoc 9 3, ← Nat.add_assoc] at h2
    exact h2
  have hr012_le : (mod3 b.val + 3 * mod3 (div3 b.val)) + 9 * mod3 (div3 (div3 b.val)) ≤ 26 :=
    nat_add_le_add hr01_le (nat_mul_le_mul_left 9 hr2_le)
  have hb4 : b.val =
      (((mod3 b.val + 3 * mod3 (div3 b.val)) + 9 * mod3 (div3 (div3 b.val))) +
        27 * mod3 (div3 (div3 (div3 b.val)))) +
      81 * div3 (div3 (div3 (div3 b.val))) := by
    have h1 := Eq.symm (mod3_add_mul_div3 (div3 (div3 (div3 b.val))))
    have h2 := hb3
    rw [h1, Nat.mul_add 27, ← nat_mul_assoc 27 3, ← Nat.add_assoc] at h2
    exact h2
  have hr0123_le : ((mod3 b.val + 3 * mod3 (div3 b.val)) + 9 * mod3 (div3 (div3 b.val))) +
      27 * mod3 (div3 (div3 (div3 b.val))) ≤ 80 :=
    nat_add_le_add hr012_le (nat_mul_le_mul_left 27 hr3_le)
  -- Error bounds (`< 65536`) via closed-form `nat_lt_of_add_succ_eq rfl`:
  have herr1 : mod3 b.val * 21846 + 2 * div3 b.val < 65536 :=
    Nat.le_trans
      (nat_succ_le_succ (nat_add_le_add (nat_mul_le_mul_right hr0_le 21846) (nat_mul_le_mul_left 2 hq1_le)))
      (nat_lt_of_add_succ_eq (k := 21683) rfl)
  have herr2 : (mod3 b.val + 3 * mod3 (div3 b.val)) * 7282 + 2 * div3 (div3 b.val) < 65536 :=
    Nat.le_trans
      (nat_succ_le_succ (nat_add_le_add (nat_mul_le_mul_right hr01_le 7282) (nat_mul_le_mul_left 2 hq2_le)))
      (nat_lt_of_add_succ_eq (k := 7227) rfl)
  have herr3 : ((mod3 b.val + 3 * mod3 (div3 b.val)) + 9 * mod3 (div3 (div3 b.val))) * 2428 +
      20 * div3 (div3 (div3 b.val)) < 65536 :=
    Nat.le_trans
      (nat_succ_le_succ (nat_add_le_add (nat_mul_le_mul_right hr012_le 2428) (nat_mul_le_mul_left 20 hq3_le)))
      (nat_lt_of_add_succ_eq (k := 2247) rfl)
  have herr4 : (((mod3 b.val + 3 * mod3 (div3 b.val)) + 9 * mod3 (div3 (div3 b.val))) +
      27 * mod3 (div3 (div3 (div3 b.val)))) * 810 +
      74 * div3 (div3 (div3 (div3 b.val))) < 65536 :=
    Nat.le_trans
      (nat_succ_le_succ (nat_add_le_add (nat_mul_le_mul_right hr0123_le 810) (nat_mul_le_mul_left 74 hq4_le)))
      (nat_lt_of_add_succ_eq (k := 587) rfl)
  exact ⟨
    recip_euclidean_lemma b.val _ _ 3 21846 2 hb1 rfl herr1,
    recip_euclidean_lemma b.val _ _ 9 7282 2 hb2 rfl herr2,
    recip_euclidean_lemma b.val _ _ 27 2428 20 hb3 rfl herr3,
    recip_euclidean_lemma b.val _ _ 81 810 74 hb4 rfl herr4
  ⟩

end Packed24Ternary
