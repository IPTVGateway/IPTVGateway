---
name: mvrcommon
description: Use and update the shared mvrCommon library (git submodule backend\3thParty\mvrCommon, branch stable) in this project. Use when the user types /mvrcommon, asks to update/sync mvrCommon, asks whether shared code exists for something (logging, atomic files, versions, update check, crypto, HTTP, autostart, theme, worker threads, console host), or wants to move code from this project into mvrCommon.
---

# mvrCommon in this project

mvrCommon (https://github.com/mvanrijnen/mvrCommon) holds the code, tools and rules shared by the mvanrijnen
Delphi projects. It is a git submodule at `backend\3thParty\mvrCommon`, tracking branch `stable`. Its own rules are in
`backend\3thParty\mvrCommon\CLAUDE.md`; read that file before changing anything in it. The unit catalogue is
`backend\3thParty\mvrCommon\docs\units.md`.

## Before writing new code

Check `backend\3thParty\mvrCommon\docs\units.md` first. If a unit there covers the need, use it instead of writing a new
local version. If a local unit duplicates an mvrCommon unit, prefer migrating to the shared one, in its own commit
and its own issue.

## /mvrcommon status

1. `git submodule status backend/3thParty/mvrCommon` and `git -C backend/3thParty/mvrCommon log --oneline -1`.
2. `git -C backend/3thParty/mvrCommon fetch origin` and `git -C backend/3thParty/mvrCommon log --oneline HEAD..origin/stable`:
   the commits on stable that this project does not have yet.
3. Report both, in the language the user wrote in.

## /mvrcommon update (move this project to the newest stable)

1. `git submodule update --remote backend/3thParty/mvrCommon` (follows `stable`, set in `.gitmodules`).
2. Read `backend\3thParty\mvrCommon\CHANGELOG.md` for the commits in between: breaking changes are marked **Breaking**.
3. Build and run this project's tests. Fix the project for breaking changes.
4. Commit the new submodule pointer (with any fixes) in this project, in its own commit:
   `Update mvrCommon to <short sha>`, following this project's commit rules (issue, author, co-author).

## Changing mvrCommon from this project

A fix or a new shared unit is made IN mvrCommon, never in a copy in this project:

1. `cd backend\3thParty\mvrCommon`, `git checkout main`, `git pull`.
2. Create an issue in mvanrijnen/mvrCommon (English), make the change following `backend\3thParty\mvrCommon\CLAUDE.md`,
   run `build.cmd` there (tests Win64/Win32 + Linux64 compile check; no warnings or hints), and commit with
   `Fixes #n`. Add a line to its CHANGELOG.md. Push `main`.
3. This project may test against main meanwhile (the submodule checkout is then on main), but it must only
   ever commit a pointer that is on `stable`.
4. Promote: `powershell -File tools\promote-stable.ps1` in mvrCommon (builds the tests and every consumer on this
   machine against main, then moves stable). Then do "/mvrcommon update" above.

Never commit a submodule pointer to a commit that is not on mvrCommon's `stable` branch.
