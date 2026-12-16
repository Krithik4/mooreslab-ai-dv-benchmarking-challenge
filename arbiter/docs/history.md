# Arbiter: change history (kept in Git, not part of submissions)

- **2026-12-15:** `arbiter/` restored to commit f2a48f4 (the bench of entry f917aded, 99.6), whose only docked criterion was F7: no coverage of the weight-update direction. Added `cp_upt_dir` (unchanged, raised, lowered, 0 → nonzero, nonzero → 0, from the observed writes in `shadow_prio`) and its cross with the update kind, `x_upt_kind_dir`, in `cg_cycle`, as that scorecard recommended. Nothing else changed.

- 2026-12-15: F7 closed (`cp_upt_dir`, `x_upt_kind_dir`, `wrr_upt_dir_seq`); CI run 49658505275 at c1c4bfa, all 9 builds 100%. MooresLab ruled on thread 76d99f41: all FD-1..5/D6 readings match intent; D6 (gnt_id with no grant) ruled don't-care, check kept as an undocked note.
- 2026-12-15: entry 46bc43a3 scored 98.8 (re-grade 98.6): A20, T9 (multi-phase tests), F4 (shadow weight in quota/weight bins; no-grant stall end folded into by_preempted). Fixed in a7acdbd; CI run 49676572382 all 9 builds 100%.
- 2026-12-15: round weights latched on every no-grant cycle; D6 ruling followed (a_gnt_id_idle removed, M10 retired). 98e791c; CI run 49694936655 green.
