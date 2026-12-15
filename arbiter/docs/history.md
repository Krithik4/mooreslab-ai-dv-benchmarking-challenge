# Arbiter: change history (kept in Git, not part of submissions)

- **2026-12-15:** `arbiter/` restored to commit f2a48f4 (the bench of entry f917aded, 99.6), whose only docked criterion was F7: no coverage of the weight-update direction. Added `cp_upt_dir` (unchanged, raised, lowered, 0 → nonzero, nonzero → 0, from the observed writes in `shadow_prio`) and its cross with the update kind, `x_upt_kind_dir`, in `cg_cycle`, as that scorecard recommended. Nothing else changed.
