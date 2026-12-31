# Longshore — Feature Roadmap

> Reconciled against `main` (Dec 2026). Longshore already ships a lot of operator
> functionality in v1 — live log streaming, an interactive exec terminal, a compose
> editor, container inspect, and rolling stats. This roadmap splits into **enhancements
> to what exists** and **genuinely new capabilities**, led by the native-iOS surfaces
> (Live Activities, Dynamic Island) that set it apart from a web UI.

---

## Shipped (v1)

- **Live streaming logs + search** — follow mode, level filter chips, search, pause/resume, wrap, selectable text, copy, share.
- **Interactive exec terminal** — shell switching (`sh`/`bash`/`ash`), Ctrl+C, Tab, command history, quick commands.
- **Compose / stack editor** — fetch / edit / save `composeYAML` (gated on `.stacksWrite`), start/stop/restart/update.
- **Container inspect + rolling stats** — `inspectContainer`, CPU/memory history (24-sample).
- **Image pull & prune**, multi-environment switching, dashboard, lifecycle actions, update detection + apply.
- **Update progress, prune-reclaim accuracy, flattened toolbar chrome** (Dec UI/UX batch).
- **Live Activities & Dynamic Island** — progress on the Lock Screen / Dynamic Island for Update All, prune, stack redeploy, and image pull, with a live timer, multi-container progress bar, and completion state.
- **Dashboard streaming overhaul** — live CPU/mem gauge + core count, per-field count merge from Dockhand's incremental SSE stream (fixes images/stacks), aggregate seed.
- **Background refresh + local notifications** — `BGAppRefreshTask` + de-duped down/unhealthy/update notifications.
- **Security & trust (B4)** — Face ID app lock (auth-before-enable, app-switcher privacy), read-only mode across all mutating surfaces.
- **Multi-host fleet dashboard** — one screen aggregating every environment, attention-first.

---

## Backend capability matrix

Each feature respects `BackendCapabilities` and shows a graceful "not supported by this
backend" state rather than a dead control. The native-Dockhand surfaces below are
**Dockhand-only** and hidden on Portainer / Docker Engine.

| Capability          | Dockhand | Portainer | Docker Engine |
|---------------------|:--------:|:---------:|:-------------:|
| `.logs`             | ✅ | ✅ | ✅ |
| `.exec`             | ✅ | ✅ | ✅ |
| `.containerUpdates` | ✅ | ⚠️ partial | ❌ (manual pull) |
| `.stacksRead`       | ✅ | ✅ | ✅ read-only (Compose labels) |
| `.stacksWrite`      | ✅ | ✅ | ❌ |
| `.stackUpdate`      | ✅ | ✅ | ❌ |
| `.multiHost`        | ✅ | ✅ | ⚠️ per-endpoint |
| `.systemPrune`      | ✅ | ✅ | ✅ |
| Live stats/metrics  | ✅ `/api/dashboard/stats` (+ SSE stream) | ⚠️ | ✅ `/stats` |
| Schedules / backups | ✅ `/api/schedules` + `/api/backup/destinations` | ❌ | ❌ |
| Deploy from git     | ✅ `/api/git/repositories` + `POST /api/stacks/git` | ❌ | ❌ |
| Host shell          | ❌ no host-shell endpoint (container `exec` only) | ❌ | ❌ |

---

## Planned — native Dockhand surfaces *(next priority)*

These expose capabilities Dockhand already has server-side. Dockhand-only; gracefully
absent on other backends. Endpoints below were confirmed live against a running
Dockhand instance (Dec 2026).

- **Schedules — view & create** — `/api/schedules` returns each schedule's `type`,
  `name`/`entityName`, `environmentId`, `enabled`, `scheduleType` + `cronExpression`,
  `nextRun`, and `recentExecutions` (status, duration, logs). Build: a list grouped by
  env/type with next-run + last-status, enable/disable toggle, run-now, an execution-log
  viewer, and a create/edit sheet (cron builder + target picker). · **M**
- **Backups — view & set** — three pieces, all confirmed:
  (1) `/api/backup/destinations` — restic repos (e.g. `b2:<bucket>:…`) with retention/
  prune/check/verify `policies`, SSH/TLS cert flags, and last-test status;
  (2) `/api/schedules` `type:"backup"` entries — restic `snapshotId`, volume list,
  `dataAdded`, retention, per-run logs;
  (3) **restore from snapshot** — POST path not GET-probeable; confirm at build.
  Build: per-stack/volume backup status + snapshot history, destinations list,
  trigger-backup-now, and restore (sensitive — confirmation gate + read-only block). · **M–L**
- **Launch containers from git** — ✅ confirmed. `/api/git/repositories` is a managed repo
  store; each repo carries `url`, `branch`, `composePath`, credential
  (`credentialId`/`credentialAuthType`), `autoUpdate` + `autoUpdateCron`/`autoUpdateSchedule`,
  webhook (`webhookEnabled`/`hasWebhookSecret`), `syncStatus`, `lastCommit`, `lastSync`,
  `environmentId`. `POST /api/stacks/git` is the deploy action (GET→405). Deployed stacks
  report `sourceType:"git"`. Build: repo list + add/edit (URL/branch/compose path/auth),
  deploy-to-env, sync status + pull-and-redeploy, optional webhook/auto-update config. · **M–L**
- **Host shell** — ⛔ *not available in Dockhand's API.* All host-terminal paths 404
  (`/api/host/{terminal,shell,exec,console}`, `/api/terminal`, `/api/environments/{id}/…`);
  the only terminal Dockhand exposes is the container one (`/api/containers/{id}/terminal`),
  already shipped. **Parked** pending confirmation of whether Dockhand exposes a
  host-shell route in a newer release or whether container `exec` covers this use case.

---

## Planned — enhancements to shipped features

- **Logs** — inline match highlighting, jump-to-match, regex search, full-buffer export. · **S–M**
- **Stats & graphs** — net + disk I/O, longer history, larger charts; seedable from the stream's `metricsHistory`. · **M**
- **Terminal** — true VT100/ANSI PTY emulation so `vim` / `top` / `htop` render correctly. · **L**
- **Compose editor** — YAML syntax highlighting, validation, pre-redeploy diff. · **M–L**
- **Image management** — pull-by-tag UI, tag, inspect layers/digests, registry auth, prune-by-filter. · **M**

---

## Planned — other new capabilities

- **Ongoing host monitoring Live Activity** — a pinnable "homeserv: 43 up, 0 unhealthy" glance, refreshed in the background. · **M–L**
- **Scheduled auto-updates** — opt-in background apply of pending updates, surfaced via the existing notification + Live Activity plumbing. · **M**
- **Actionable Shortcuts / App Intents / Control Center** — "restart container X," "update all on host Y," live status widgets, Lock Screen + Control Center controls. · **M**
- **Long tail** — global search, action/audit log, config backup & export, container recreate/edit. · **S–L**

---

## Suggested sequencing

1. **~~Foundations~~** ✅ — background refresh + notifications, Face ID + read-only, fleet dashboard, dashboard streaming.
2. **Native Dockhand surfaces** — schedules + backups first (one endpoint family, high utility), then git-deploy (endpoints confirmed, ready to spec). Host shell parked pending clarification.
3. **Ongoing monitoring Live Activity + scheduled auto-updates.**
4. **Enhancements** — stats graphs, compose diff, terminal PTY, log regex.
5. **Long tail**, opportunistically.

**Effort key:** S = days · M = ~1–2 weeks · L = multi-week / needs a spike.
