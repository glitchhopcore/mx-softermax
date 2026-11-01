# How we work on this repo

A short guide so we don't step on each other's work. Please read it once before your first commit.

## The basics

- **Don't push straight to `main`.** `main` should always work. Make your changes on your own branch and merge them through a pull request.
- **One branch per task.** Name it after what you're working on, like `rtl/score-conv` or `model/golden`.
- **Each file has one owner.** If you need to change someone else's file, ask them first.
- **Commit often, in small pieces.** One change per commit is easier to review and easier to undo.
- **Get a teammate to look over your pull request** before you merge it.
- **Test before you merge.** If you changed hardware code, your testbench should pass against the Python model.
- **If you change a rule, update the spec first** — then update both the Python model and the RTL together, so they never disagree.

## Everyday steps

```bash
git checkout main
git pull                              # get the latest work
git checkout -b rtl/score-conv        # make a branch for your task

# ...make your changes, then save them:
git add rtl/score_conv.v
git commit -m "feat(score_conv): add rounding"

git pull origin main                  # bring in your teammates' latest work
git push -u origin rtl/score-conv     # upload your branch
```

Then open a pull request on GitHub. Once a teammate approves it, click **Squash and merge** and delete the branch.

## Writing commit messages

Use this pattern:

```
type(where): what you did
```

For example: `fix(softermax_p1): correct shift direction`

The common types:

| Type | When to use it |
| --- | --- |
| `feat` | Adding something new |
| `fix` | Fixing a bug |
| `test` | Adding or changing tests |
| `docs` | Changing documentation or the spec |
| `perf` | Making the design faster or smaller |
| `chore` | Housekeeping, like folders or settings |

Write the message as an instruction — "add rounding", not "added rounding" — and keep it short.

## Please don't upload

- **PDK or standard-cell library files.** These are licensed and must never be shared.
- Waveforms, logs, or tool output folders.
- Synthesis and layout results (netlists, GDS, reports). Write a short summary in `docs/` instead.
- Large generated test files. Upload the script that makes them instead.

## Marking milestones

When a big piece is finished and working on `main`, tag it so we can always come back to it:

```bash
git tag -a v0.1.0 -m "python model done"
git push origin v0.1.0
```

Our milestones: `v0.1.0` Python model, `v0.2.0` dot-product RTL, `v0.3.0` Softermax RTL, `v0.4.0` full design, `v0.5.0` synthesis, `v1.0.0` final layout.
