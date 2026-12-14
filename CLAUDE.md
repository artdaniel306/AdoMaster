# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

AdoMaster is an Azure DevOps (ADO) Iteration / Work Item viewer plus a Requirement release-flow board. Layers:

- `script/` — Python CLI scripts that call the ADO REST API (**standard library only**, no pip dependencies).
- `app/` — Electron desktop UI; runs the Python scripts via `main/python.js` and PowerShell scripts in `shell/` via `main/powershell.js`.
- `shell/` — PowerShell scripts run by the app (conventions in `shell/CLAUDE.md`).
- `docs/` — `user-guide.md` (end-user manual, shown in-app via 「說明 → 使用手冊」/ F1), `requirement-flow.md` (detailed flow spec — **read it before touching the flow**), `settings.md` (settings dialogs / helpers — read it before touching settings), `flow.pptx` (original flow design), `reference/` (scripts copied from other projects; reference only, never called by the app).
- `feature/restore_workitem/` — standalone older scripts (recycle-bin listing / restore) that do **not** use the `ado` package and read their own `.env` in that folder.

Code comments, docstrings, CLI messages, and UI strings are written in Traditional Chinese; keep that convention.

**Prefer existing packages over home-grown systems.** Before implementing a feature, check whether something existing fits: built-ins / standard library, a well-known npm package (for `app/`), an existing tool's CLI (e.g. `git`), or code already in this repo. Only build your own when nothing fits — and say why. `script/` is stdlib-only, so there "existing" means stdlib. **A failed or denied package install is not a reason to abandon the package** — ask the user to install it (e.g. `! cd app && npm install <pkg>`).

**Communication:** The user prefers Traditional Chinese (繁體中文) — reply in Chinese.

## Commands

```bash
# Configure (required before anything works)
cp templates/env_example.txt data/.env              # connection identity + secrets (AZDO_*, GITHUB_TOKEN, DB passwords…)
cp templates/config_example.json data/config.json   # structured, non-secret settings (repos, upagentRelease…)

# Python scripts (run from script/ so the `ado` package is importable)
cd script
python get_iterations.py                                   # writes data/iterations.{csv,json}, data/iterations_tree.json
python get_iteration_work_items.py --iteration "Proj\\Sprint 1" [--exact] [--out path.json]
python get_requirement_flow.py --iteration "Proj\\Sprint 1" [--exact] [--type Requirement] [--out path.json]
python create_task.py --parent 12345 [--description "..." | --description-file f.txt] [--out task.json]
python create_bug.py --parent 12345 --title "..." [--assigned-to dev@x.com] [--repro "..." | --repro-file f.txt] [--image a.png ...] [--out bug.json]   # 記錄問題 (writes to ADO)
python update_state.py --id 12345 --state Active [--out item.json]
python get_comments.py --id 12345 [--top 3] [--out comments.json]                # latest comments, newest first (Comments API is preview-only)
python update_tags.py --id 12345 [--add env:Test_SaaS ...] [--remove env:Prod_Local ...] [--out result.json]   # writes to ADO
python remind_commit.py --id 12345 [--out result.json]                            # comments "@assignee 請附上 commit" (writes to ADO)
python get_pipeline_runs.py --pipeline "Folder\name" [--top 30] [--out runs.json]   # needs PAT Build (Read)
python get_tasks.py [ids/ranges] [--type Bug] [--state Active] [--assigned-to @Me] [--iteration ...] [--json]   # manual CLI only; the app never calls it

# Electron app
cd app && npm install && npm start    # set PYTHON / POWERSHELL env vars to override the executables
cd app && npm run dist                 # Windows installer → app/dist/AdoMaster-Setup-<version>.exe (electron-builder; `npm run pack` = unpacked folder only)
```

There is no test suite, linter, or build step. Verify JS syntax with `node --check` (main, CommonJS) or `node --input-type=module --check < file.js` (renderer / shared, ESM).

## Architecture

### Python (`script/`)
- Entry points only parse args and write output; all logic lives in the `ado/` package (`config`, `client`, `work_items`, `iterations`, `pipelines`, `output`, `cli`). Raise `AdoError` for user-facing failures; `cli.run(main)` prints it to stderr with exit 1.
- `config.py` reads `data/.env` (legacy fallback `script/.env`); environment variables override the file.
- `client.py`: PAT Basic auth; a non-JSON response (ADO returns 203 + HTML login page for a bad PAT) is treated as an error.
- Gotcha: `workitemsbatch` without a field list does **not** return `System.Parent` — use `get_work_items(..., relations=True)` and `child_ids` / `parent_id`.
- `iterations.to_iteration_path` strips the `\Iteration\` segment so paths match `System.IterationPath`.
- Output goes to `data/` at repo root (the whole `data/` folder is gitignored).
- The data folder can be overridden with `ADOMASTER_DATA_DIR` (Python `config.DATA_DIR`, PowerShell `$dataRoot`); the app always sets it for child processes.

### Electron (`app/src/`)
- `main/` — `index.js` (window, runs `migrateLegacyConfig()`), `ipc.js` (channel → `services/*`), `python.js` (`runScriptJson(script, args)`: appends `--out <temp>`, returns parsed JSON, deletes the temp file), `powershell.js`, `paths.js`, `atomicWrite.js` (temp file + rename), `menu.js`.
- `preload/index.js` — exposes `window.api` via `contextBridge` (contextIsolation on, nodeIntegration off, sandboxed: can only `require('electron')`).
- `renderer/` — plain ES modules, no bundler/framework, strict CSP (`'self'` only, no inline scripts/styles — set dynamic styles via CSSOM / CSS variables). `api.js` wraps `window.api`; `cleanError` strips the IPC error prefix.
- `shared/flow-rules.js` — flow-state keys, pure rules **and shared display text / constants** (env & target labels, step names = the ps1 `::step::` keys, Pipeline run text / poll timing, version / remark limits) shared by main (`require()` of ESM) and renderer. Change them here, never duplicate them.
- Git: `services/git.js` is the low-level layer (`git`, `fetchOrigin`, `resolveRepo`, `trialMerge`, `commitAndPush`…); `gitCommit.js` = Confirm Commit, `deployMerge.js` = deploy / back merges, `branchGraph.js` = branch graph. Every `git()` call, `Sync-Repos.ps1` and `Deploy-Local.ps1` queue per folder via `main/pathLock.js` (`withPathLock`; never take a lock on a path you already hold). A merge fetches once at the outermost call and passes `fetch: false` inward; `commitAndPush` updates the remote-tracking ref so post-push checks don't fetch. Main-process background jobs with progress broadcast (manual deploy) use `services/jobs.js` (`createJobStore`).
- Long-running "one at a time" jobs (Local deploy, UpAgent release, repo sync) use `main/exclusiveRunner.js` (busy = error; manual deploy passes `{ wait: true }` to queue instead); look up a repo with `repoConfig.findRepo` / `requireRepo`.
- Content area has two tabs: **Requirement 流程** (default, `requirement-flow.js`) and **Work Items** (`work-items.js`); only refetches when iteration/exact changed.
- Iteration picker (`iteration-tree.js`): sidebar shows pinned iterations; full tree in a `<dialog>`. Pins live in `localStorage` (`pinnedIterations`) keyed by iteration GUID.
- Work item links (`description-dialog.js`): click = show the main text in-app (Bug → Repro Steps, others → Description; per-type field in `BODY_FIELD`); Ctrl/⌘ + click = open in browser.
- **No usage-explanation text in the UI** (instruction paragraphs, field hints, "how to" empty states): keep the UI to labels, state, warnings and errors, and document usage in `docs/user-guide.md` — update it when a feature changes. Tooltips (`title`) are fine. The manual opens in its own window (`main/helpWindow.js` → `renderer/help.html` + `js/help.js`; `main/services/userGuide.js` renders the Markdown with `marked` via `help:load`); it ships as an `extraResources` file (`resources/docs/user-guide.md`, path `USER_GUIDE_FILE` in `paths.js`).
- Shared renderer building blocks — use them instead of re-writing: `dom.js` (`errorSetter`, `notify` = system notification when the window is in the background), `form-dialog.js` (settings dialogs, see `docs/settings.md`), `log-view.js` (`createLogView`: capped output that only auto-scrolls when already at the bottom), `background-job-dialog.js` (confirm → run → background → done skeleton used by Local deploy / UpAgent release), `image-attachments.js` (Ctrl+V / drag-drop / picker image list used by the test record and 記錄問題 dialogs), `work-item-copy.js` (`copyWorkItemButton`: ADO-style copy = text/plain `Type id: title` + text/html with the `Type id` part linked).
- Every `<dialog>` in `index.html` gets `class="app-dialog"` (shared border / radius / shadow / backdrop in `styles.css`); its `#id` rule only sets the size (`width`, `max-height`…).
- Notices / confirmations use the in-app `confirm-dialog.js` (`alert` mode = OK only) — not Electron's `dialog.showMessageBox`; native dialogs are only for file/folder pickers.
- **Adding a feature**: logic in `main/services/` (+ a Python script if it needs ADO, or a `shell/*.ps1`) → channel in `main/ipc.js` → method in `preload/index.js` → call via `api` in the renderer.

### Local settings & data
- **Installed build** (`app.isPackaged`, see `main/paths.js`): `script/` and `shell/` ship as electron-builder `extraResources` (outside asar) under `resources/`; data lives in `%APPDATA%\AdoMaster\data` (or `ADOMASTER_DATA_DIR`), not in the repo. Always build data paths from `paths.js`, never from `ROOT_DIR + 'data'`. Python must still be installed on the machine. Icon: `feature/build/icon.ico`.
- **Settings = exactly two files** in `data/`, owned by `main/services/appConfig.js`:
  - `data/config.json` — non-secret, **one section per feature** (`repos`, `upagentRelease`, `localDeploy`, …); Node uses `readSection(name)` / `updateSection(name, mutate)` (or `readConfig()` / `updateConfig(mutate)` for the whole file; serialized, atomic, other sections preserved) and the shared `str` / `isObj` / `assertSingleLine` from `appConfig.js`. Template `templates/config_example.json`.
  - `data/.env` — identity and secrets as flat `KEY=VALUE`; read by Python and PowerShell; a same-named **environment variable always wins**. Template `templates/env_example.txt`.
  - A new feature adds a section to `config.json` and/or keys to `.env` — **never a new config file**.
  - In-app editors (menu 「設定」): one dialog per section (`.env`, `repos`, `upagentConnection`, `upagentRelease.db`, `prodRestart`); details, save rules and which sections have no UI yet are in **`docs/settings.md`**. **A new `.env` key must be added to `ENV_GROUPS`** in `appConfig.js`.
  - Legacy files (`script/.env`, `data/repos.json`, `data/upagent_release.config`) are converted by `migrateLegacyConfig()` / `applyLegacy` (see `docs/settings.md`).
- 「設定 → 匯出 / 匯入本地資料」(`main/services/localData.js`, `adm-zip`; renderer `local-data.js`) zips data that is neither in git nor recoverable from the API: `data/.env`, `data/config.json`, `data/requirement_flow_state.json`, `data/reminders.json`, `data/test_records/`, `data/local_deploy_env/` (per-environment env files for Local deploy), `feature/restore_workitem/.env`, plus renderer `localStorage`. Import accepts only a whitelist, validates JSON before writing, and writes flow state through `replaceFlowState`. **New local-only data must be added to `FILES` there** (settings don't need this).

### Requirement 流程
Full spec: **`docs/requirement-flow.md`**. Key invariants:
- Stages: Pending → Implement + 規劃 (`plan`) → Test deploy → Test → Prod deploy → Release recap. Manual steps are checkboxes in `data/requirement_flow_state.json`, read/written only through `main/services/flowState.js` (serialized queue).
- Only these flow actions write to ADO: creating the default Task, updating the Requirement state, 記錄問題 (creating a Bug under the Requirement, `services/bugReport.js` → `create_bug.py`), and the deploy **env tags** (`env:Test_SaaS`… added when a deploy check is actually deployed, removed on uncheck; `requirementFlow.updateWithEnvTags` → `update_tags.py`) (plus the Work Item content dialog's「提醒 Commit」comment, `services/reminders.js` → `remind_commit.py`). Pipelines are only read; SaaS deploys are triggered by git push. Local (on-prem) deploys run `shell/Deploy-Local.ps1` (Docker build + ssh) from a dedicated deploy clone, never the dev clone.
- Deploy merges never touch the local working tree and never `--force` push; conflicting merges are refused.
- Flow deploy merges always go developer branch → plan feature branch → env branch (`deployMerge.mergeViaFeature`), never a dev commit straight into an env branch; upagent merges its version tag after the release bumps it.
- Menu「版本控制」: **手動佈版** (`manualDeploy.js`, runs in main) deploys one repo/commit to SaaS/Local × test/prod with the same actions but no Requirement and no flow-state writes; its third environment **客戶環境** only builds an image tar for a customer (`customerDeploy` in `config.json`, commit must be in `prodBranch`, SaaS without `envFile` removes `.env`); **佈版進度** lists manual jobs + the flow's background deploy jobs (`deploy-jobs.js`); **查看客戶發佈版本** (`customer-images-dialog.js`, `services/customerImages.js`) is read-only: lists a customer's built tars in `data/customer_build/` with the commit parsed from the file name (format defined in `Deploy-Local.ps1`); **監視 SaaS 佈版狀態** (`saas-monitor-dialog.js`, `pipelines.monitorPipelineRuns`) is read-only: latest Run of every configured test / prod Pipeline, a manual test App Service restart (`afterDeploy.restartTestAppService`), and prod only links to the restart-schedule dialog. See the spec's last section.
- Prod deploy **never restarts** the App Service immediately (customers are live); there is deliberately no `prodAppService` field. Restarts are only **scheduled** in Azure Automation at fixed slots (`RESTART_SLOTS`) via `shell/Restart-Schedule.ps1` (`prodRestart` in `config.json`; menu「版本控制 → 正式環境排程重啟…」) — see the spec's「正式環境排程重啟」section.
- Menu「版本控制 → 同步所有 Repository…」runs `shell/Sync-Repos.ps1` (fetch + fast-forward-only of all configured dev / deploy clones; never merges or pushes).
- Menu「版本控制 → 同步 prod 至 feature…」(`services/prodSync.js`, renderer `prod-sync-dialog.js`) manually runs the same `deployMerge.mergeBackToFeatures` as a Prod deploy (prodBranch → all feature branches) for the selected repos.
- Menu「開發指標 → 流程提醒…」(`reminders-dialog.js`) lists reminders per person × type with the reminded Task ids. Every reminder is one event `{ type, email, name, workItemId, url, at }` in `data/reminders.json`, written only through `services/reminders.js` (serialized queue). **A new reminder type is added to `REMINDER_TYPES` in `shared/flow-rules.js`.**
- A repo's `key` in `repos` is what the flow state stores — renaming it orphans old records. Saving a renamed key also renames it in the other repo-keyed sections (`repoConfig.renameRepoKeys`: `localDeploy.repos`, `prodRestart.repos`, `customerDeploy.*.*.repos`) — **a new repo-keyed section must be added to `repoKeyedMaps` there**.
