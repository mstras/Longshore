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
- **⭐ In-progress Live Activities & Dynamic Island** — progress on the Lock Screen / Dynamic Island for Update All, prune, stack redeploy, and image pull, with a live timer, multi-container progress bar, and completion state. *(just landed)*

---

## Backend capability matrix

Each feature respects `BackendCapabilities` and shows a graceful "not supported by this
backend" state rather than a dead control.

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
| Live stats/metrics  | ❓ verify Dockhand endpoint | ⚠️ | ✅ `/stats` |

---

## Planned — enhancements to shipped features

- **Logs** — inline match highlighting, jump-to-match, regex search, full-buffer export. · **S–M**
- **Stats & graphs** — net + disk I/O, longer history, larger charts; first verify what Dockhand's stats endpoint actually serves (its `/metrics` 404'd). Docker-Engine-first via `/stats`. · **M**
- **Terminal** — true VT100/ANSI PTY emulation so `vim` / `top` / `htop` render correctly. · **L**
- **Compose editor** — YAML syntax highlighting, validation, pre-redeploy diff. · **M–L**
- **Image management** — pull-by-tag UI, tag, inspect layers/digests, registry auth, prune-by-filter. · **M**

---

## Planned — new capabilities

- **Ongoing host monitoring Live Activity** — a pinnable "homeserv: 23 up, 1 unhealthy" glance, refreshed in the background. *(builds on the shipped in-progress Live Activity)* · **M–L**
- **Multi-host fleet dashboard** — one screen aggregating every environment/server: totals, anything down/unhealthy, all pending updates. · **M**
- **Background refresh + local notifications** *(foundation)* — `BGAppRefreshTask` + local notifications under scheduled auto-updates, down/unhealthy alerts, and Live Activity refresh. · **M–L**
- **Security & trust** — optional Face ID lock (app + per-server), read-only mode, confirmation gates on destructive actions. · **S–M**
- **Actionable Shortcuts / App Intents / Control Center** — "restart container X," "update all on host Y," live status widgets, Lock Screen + Control Center controls. · **M**
- **Long tail** — global search, action/audit log, config backup & export, container recreate/edit. · **S–L**

---

## Suggested sequencing

1. **Foundations** — `BGAppRefreshTask` + local notifications, Face ID + read-only mode.
2. **~~In-progress Live Activity~~** ✅ shipped.
3. **Ongoing monitoring Live Activity + multi-host fleet dashboard.**
4. **Enhancements** — stats graphs (after the endpoint check), compose diff, terminal PTY, log regex.
5. **Long tail**, opportunistically.

**Effort key:** S = days · M = ~1–2 weeks · L = multi-week / needs a spike.
