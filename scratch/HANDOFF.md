# Handoff: the radio's rings, held at stage 4 since 2026-12-29 4:08 PM PT

No pull request is open, because opening one starts CI. This note stands in for it. `scratch/` and `.github/workflows/scratch.yml` never go into the pull request.

Done
- The feature: `mac/App/RadioRings.swift`, `RadioMix.swift`, `SuggestAddon.swift`, the queue in `ETAPlayer.swift`, the tests and the changelog. This branch has main as of #110, with the listening log (#111) and resume (#118): a song handed over by the radio starts at its beginning, and Play goes on where the last song was.
- An independent review: six bugs found, all fixed, with tests. A comment pass is done too.
- On Linux: `radio_suggest_test`, the radio section of `playlist_test` and 24 random runs passed. `scratch/linux` has the stubs; its scripts name paths of the session that wrote them.

Not done
- 12 random runs after the merge all passed, but 4 hand-overs of 314 counted as late, against none before. Whether that is this computer's load or the merge is still being checked.
- It has never compiled completely or been tested on a Mac: every Mac run was cancelled or failed on eta-library before #115. The views and the real etad are unchecked, and there are no screenshots.

Next, once eta-bulletin marks stage 4 GO, and after the CI fixes (#131, #129)
1. Merge main and push without "[skip ci]": `scratch.yml` runs one Intel job (build, screenshots of the made-up library, test-app).
2. Fix what it finds and look at the screenshots.
3. Take `mac`, `tests` and `CHANGELOG.md` onto current main as two commits, without scratch, and open the pull request with `scratch/pr.md`, the results and the pictures.
4. Merge with a merge commit when the required checks pass.

The cancelled runs of this branch needn't be rerun.
