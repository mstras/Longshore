# Longshore — Pro & Power-User Roadmap

> **Reconciled against `main` (Dec 2026).** An audit of the codebase showed Longshore
> already ships much more operator functionality in v1 than a feature list suggests —
> live log streaming, an interactive exec terminal, a compose editor, container inspect,
> and rolling stats are all present. So this roadmap is split into two tracks:
> **(A) upgrade shipped v1 features to Pro-grade**, and **(B) net-new capabilities** —
> led by the native-iOS surfaces (Live Activities, Dynamic Island) that no web UI or
> Portainer can match.

---

## Current state — already shipped in `main` (v1)

Keep these **free**. They're the baseline that makes the app good; clawing them back
behind a paywall would punish existing testers.

- **Live streaming logs + search** — follow mode, level filter chips, search, pause/resume, wrap, selectable text, copy, share. *(`ContainerLogsView` + `LogStream`)*
- **Interactive exec terminal** — shell switching (`sh`/`bash`/`ash`), Ctrl+C, Tab, command history, quick commands. *(`ContainerTerminalView` + `ExecStream`)*
- **Compose / stack editor** — fetch / edit / save `composeYAML` (gated on `.stacksWrite`), start/stop/restart/update. *(`StackDetailView`)*
- **Container inspect + rolling stats** — `inspectContainer(id:)`, `stats(for:)` polling with 24-sample CPU/memory history. *(`ContainerDetailView`)*
- **Image pull** — `pullImage(_:)` exists in the API client.
- **Basic Control Center widget** — an iOS 18 button that launches the app (`OpenLongshoreIntent`).
- Plus the earlier baseline: multi-environment switching, dashboard, lifecycle actions, prune, update detection + apply (incl. the Dec batch: update progress, prune reclaim, flattened pills).

---

## The Free / Pro split (revised)

**Free:** everything shipped in v1 above, unchanged.

**Pro (one-time unlock or low annual — self-hosters avoid subscriptions):** the Track A
upgrades and the Track B net-new work. Gate it with **StoreKit 2**.

The line to hold: *free gets the working version, Pro gets the power version.* You keep
your basic exec terminal and compose editor free; Pro adds the PTY emulator, YAML
diff/validation, fleet view, alerts, scheduled updates, and Live Activities.

---

## Backend capability matrix

Gate every Pro tool on its `BackendCapabilities` flag; show a graceful "not supported by
this backend" state instead of a dead control.

| Capability          | Dockhand | Portainer | Docker Engine |
|---------------------|:--------:|:---------:|:-------------:|
| `.logs`             | ✅ | ✅ | ✅ |
| `.exec`             | ✅ | ✅ | ✅ |
| `.containerUpdates` | ✅ | ⚠️ partial | ❌ (manual pull) |
| `.stacksRead`       | ✅ | ✅ | ✅ (read-only via Compose labels) |
| `.stacksWrite`      | ✅ | ✅ | ❌ |
| `.stackUpdate`      | ✅ | ✅ | ❌ |
| `.multiHost`        | ✅ | ✅ | ⚠️ per-endpoint |
| `.systemPrune`      | ✅ | ✅ | ✅ |
| Live stats/metrics  | ❓ verify Dockhand endpoint | ⚠️ | ✅ `/stats` |

---

## Track A — Upgrade shipped v1 features to Pro-grade

Lower risk: the plumbing exists, you're adding depth.

- **A1 · Logs pro** — inline match highlighting, jump-to-match, regex search, full-buffer export. *(delta on existing streaming logs)* · **S–M**
- **A2 · Stats & graphs** — net + disk I/O, longer history, bigger charts; **first verify what Dockhand's stats endpoint actually serves** (its `/metrics` 404'd before). Docker-Engine-first via `/stats`. *(delta on existing rolling stats)* · **M**
- **A3 · Terminal pro** — true VT100/ANSI PTY emulation so `vim` / `top` / `htop` render correctly. *(delta on existing exec)* · **L**
- **A4 · Compose editor pro** — YAML syntax highlighting, validation, and a pre-redeploy diff. *(delta on existing editor)* · **M–L**
- **A5 · Image management pro** — pull-by-tag UI (API already there), tag, inspect layers/digests, registry auth, prune-by-filter. · **M**

---

## Track B — Net-new (highest leverage)

These don't exist yet and carry the most differentiation.

- **B1 · ⭐ Live Activities & Dynamic Island** — `ActivityKit` + `NSSupportsLiveActivities`.
  - *In-progress ops* (free delight): progress on Lock Screen / Dynamic Island for Update All, prune, stack redeploy, image pull → "Updating 4 containers… 2/4" then "Done ✓". Pairs directly with the update flow just shipped; completion driven by polling (`pending-updates` empty, reclaimable → 0). Reuses the existing WidgetKit target. · **M**
  - *Ongoing host monitoring* (Pro): a pinnable "homeserv: 23 up, 1 unhealthy" glance, refreshed via B3. · **M–L**
- **B2 · Multi-host fleet dashboard** — one screen aggregating every environment/server: totals, anything down/unhealthy, all pending updates. High value with several Dockhand instances. Feeds B1's monitoring activity. · **M**
- **B3 · Background refresh + local notifications** *(foundation)* — `BGAppRefreshTask` + local notifications under scheduled auto-updates, down/unhealthy alerts, and Live Activity refresh. Build once; everything time-based leans on it. · **M–L**
- **B4 · Security & trust** — optional Face ID lock (app + per-server), **read-only mode**, confirmation gates on destructive actions. Cheap, and a real trust signal for pointing a phone at production homelab services. · **S–M**
- **B5 · Actionable Shortcuts / App Intents / Control Center** — upgrade the launch-only widget into real controls: "restart container X," "update all on host Y," live status widgets, Lock Screen + Control Center controls. · **M**
- **B6 · The long tail** — global search (containers/images/stacks by name/image/label), action/audit log, config backup & export (ties into the recovery-wiki idea), container recreate/edit. · **S–L**

---

## Monetization — StoreKit 2 Pro gating

- Add a **StoreKit 2** entitlement check and a lightweight paywall.
- **Decision to make:** v1 terminal and compose editor stay **free**; their upgraded forms
  (PTY emulator A3, YAML diff/validation A4) are **Pro**. Recommended — it rewards buyers
  without taking anything away.
- Clear-cut **Pro** signatures: Live Activities (B1 monitoring), alerts + scheduled
  updates (B3), fleet dashboard (B2), PTY terminal (A3), compose diff/validation (A4),
  resource graphs (A2).

---

## Suggested sequencing

1. **Foundations** — `BGAppRefreshTask` + local notifications (B3), StoreKit 2 scaffolding, Face ID + read-only (B4).
2. **Flagship net-new** — Live Activities, in-progress ops first (B1). Best delight-per-effort and it rides the update flow you just shipped.
3. **Fleet dashboard** (B2) — then wire B1's ongoing monitoring activity on top.
4. **Pro upgrades** — stats graphs (A2, after the endpoint check), compose diff (A4), terminal PTY (A3), log regex (A1).
5. **Long tail** (B6) opportunistically.

**Effort key:** S = days · M = ~1–2 weeks · L = multi-week / needs a spike.
Every Pro tool gated on its `BackendCapabilities` flag with a graceful unsupported state.
