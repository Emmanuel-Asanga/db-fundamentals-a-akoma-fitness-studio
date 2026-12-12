# Commit history: known flaws (recorded 2026-12-12)

An evaluation of the repository pointed out four commits whose messages or scope do not follow the project's own rules (one
concern per commit, a short subject in the conventional-commit form, a body that says *what* changed and *why* in a few lines).
All four are already on `origin/main`. Correcting them would mean rewriting published history and force-pushing `main`, which
would break every clone and the links in pull requests #1–#8, so they are **left as they are** and described here instead.

| Commit | What is wrong | What it should have been |
|---|---|---|
| `2e24e8c` test: rehearse 007 with 008 after it; HIS-10m books a member with a plan | Two unrelated changes in one commit (the step 5 rehearsal in `run_presubmission.sh`, and a fixture change in `04_history_audit.sql`), and a body that records the investigation (why 33 fingerprint differences appeared, why the fixture moved) rather than just the change | Two commits, each with a one- or two-line body; the investigation belongs in `docs/TESTING.md` |
| `38d9ad4` test: fix fixtures that clashed with the new rules on CI | One commit changes the fixtures of three suites (`02_schema_integrity.sql`, `04_history_audit.sql`, `12_review_fixes_tests.sql`). The cause was shared (the new booking rules), but each suite's fix is separate | One commit per suite, or a body that lists which fixture changed in each suite and why |
| `35cf794` Merge pull request #8 from Emmanuel-Asanga/fix/consistency-audit | The merge body is only the branch name ("Fix/consistency audit"), so the merge does not say what the pull request changed | A body summarising the pull request: the consistency-audit fixes C-01 to C-19, migration 007 and its installer, and the regression log |
| `0221e18` chore: keep the 007 installer script and the regenerated Q capture | The subject names two things, but the commit contains only one file, `apply_consistency_fixes.ps1` (the 007 installer); the "regenerated Q capture" is not in it | Subject: "chore: keep the 007 installer script"; the capture, if wanted, in its own commit |

**Since then.** Commits on `fix/evaluation-hygiene` (2026-12-12) use a conventional-commit subject and a short body stating what
changed, why, and what was verified, and most carry one concern. One exception: `d5552e9` combines evaluation issues 10 and 11 and a
README/TESTING wording fix, because they change the same files (its body lists all three). Merges should use a body that summarises
the pull request.
