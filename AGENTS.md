# AGENTS.md

Instructions for AI coding agents working in this repo. CONTRIBUTING.md applies to agents too.

## Layout

- `client/`: Godot 4 game client (GDScript)
- `server/`: Node.js game server
- `shared/`: specs both sides follow, such as the message format
- `loadtest/`: fake players for load testing

## Rules

- Do not commit, push or open a PR until the person you are working with has reviewed the changes.
- Never push to `main`. Follow the branch and PR rules in CONTRIBUTING.md.
- Do not edit a Godot scene (`.tscn`) that someone else owns. Owners are listed in `client/README.md`.
- Do not add AI attribution to commits, PRs or issues: no `Co-Authored-By` lines and no "Generated with" notes.

Add rules here as the team agrees on them.

## Review guidelines

When you review a pull request, follow [REVIEW.md](REVIEW.md): give each finding a level from P0 to P3 and a category, and start the review with the verdict.
