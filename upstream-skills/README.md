# Upstream design docs

Upstream VimAction's architecture notes, decision records and plans, in English.

## Source

Everything here except this README is an unmodified copy of `.claude/skills/` from
[pilyang/vim-action](https://github.com/pilyang/vim-action) at commit
[`5e4b29a`](https://github.com/pilyang/vim-action/tree/5e4b29a78350cdd5d05b37d5361b10f6661c5df4/.claude/skills)
(`5e4b29a78350cdd5d05b37d5361b10f6661c5df4`).

## How to read them

These files are **background, not instructions**. They describe **upstream's design, which this
repo is replacing**, so check any claim against the code here.

The `SKILL.md`, `_template.md` and `evals/` files are written as agent skills. Don't follow their
rules or load them as skills: that is why this directory is `upstream-skills/`, which no agent
harness loads. Files and paths they mention, such as `CLAUDE.md` or `.claude/skills/`, are
upstream's and may not exist here.

Why they're still worth reading: they record measured behavior of macOS and of individual apps.

## Old citations

Code comments here cite documents by their old filenames, for example
`20260813_auto-trusted-runtime-demotion-and-observability`. Upstream has since condensed many
records into fewer ones, so most of those files are no longer here. Commit `3924469` of this repo
still has them, in Korean:

```bash
git show 3924469:upstream-skills/decisions/references/<file>.md
```

For the current version of a topic, look it up in the tables in
[`decisions/SKILL.md`](decisions/SKILL.md).

One citation is older still: the plan `20260906_onscreen-mode-indicator.md` was deleted before
that commit. Read it with:

```bash
git show 545678b~1:.claude/skills/plans/references/20260906_onscreen-mode-indicator.md
```
