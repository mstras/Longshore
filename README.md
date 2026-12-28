<p align="center">
  <img src="screenshots/banner.png" width="820" alt="Longshore — native iOS Docker management">
</p>

<p align="center">
  A native <b>SwiftUI</b> (iOS 17+) client for <a href="https://dockhand.pro">Dockhand</a> —
  server-at-a-glance dashboards, full container lifecycle controls, live logs, terminal, stacks,
  images, resources and widgets, all native on iPhone &amp; iPad.
</p>

<p align="center">
  Redesigned around a warm <b>black &amp; orange</b> palette with first-class <b>Light</b> and <b>Dark</b> modes.
</p>

This is an **independent, third-party client**. It is not affiliated with or endorsed by the
Dockhand project. It talks to your own self-hosted Dockhand instance over its REST/WebSocket API.

---

## Screenshots

> High-fidelity UI mockups rendered at 3× (demo-mode data). Source in [`screenshots/mock.html`](screenshots/mock.html).

<table>
  <tr>
    <td align="center"><img src="screenshots/dashboard.png" width="200"><br><sub>Dashboard — host switcher</sub></td>
    <td align="center"><img src="screenshots/containers.png" width="200"><br><sub>Containers</sub></td>
    <td align="center"><img src="screenshots/environments.png" width="200"><br><sub>Hawser hosts</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="screenshots/detail.png" width="200"><br><sub>Container detail &amp; inspect</sub></td>
    <td align="center"><img src="screenshots/logs.png" width="200"><br><sub>Live logs</sub></td>
    <td align="center"><img src="screenshots/terminal.png" width="200"><br><sub>Terminal / exec</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="screenshots/stack-detail.png" width="200"><br><sub>Stack detail &amp; compose</sub></td>
    <td align="center"><img src="screenshots/images.png" width="200"><br><sub>Images &amp; reclaim</sub></td>
    <td></td>
  </tr>
</table>

**Widgets**

<table>
  <tr>
    <td align="center"><img src="screenshots/widgets.png" width="240"><br><sub>Home Screen, Lock Screen &amp; Control Center widgets</sub></td>
  </tr>
</table>

**Light mode**

<table>
  <tr>
    <td align="center"><img src="screenshots/dashboard-light.png" width="200"><br><sub>Dashboard</sub></td>
    <td align="center"><img src="screenshots/detail-light.png" width="200"><br><sub>Container detail</sub></td>
    <td align="center"><img src="screenshots/more-light.png" width="200"><br><sub>Appearance switcher</sub></td>
  </tr>
</table>

---

## What's inside

| Area | Feature |
|------|---------|
| **Servers** | Add/edit multiple Dockhand servers, API-token or username/password auth, self-signed TLS toggle, secrets stored in the **Keychain**, connection test |
| **Dashboard** | Animated live CPU/Memory rings with core & GB readouts, 4-up tappable KPI strip (Running/Stopped/Images/Stacks), pending updates callout, recent containers with live CPU%, and host info |
| **Updates** | "Check for updates" button, **update-available** pill on affected containers, confirmation-guarded **update all**, or single-container update (list, swipe action, context menu, or detail screen) |
| **Containers** | Searchable + filterable chip bar (All/Running/Stopped/Updates) with counts, sort menu, swipe actions, rich context menus, live CPU% readout, and floating `+` create button |
| **Container detail** | Live-refreshing state, CPU/memory bars with rolling **sparklines**, 5-up quick action bar, **Container Inspect** (ports with tap-to-copy, volume mounts with RW/RO, networks & IPs, secret-masked env vars, restart policy & command) |
| **Terminal / exec** | Interactive WebSocket shell (`/bin/sh`, `bash`, `ash`) with auto-reconnect on shell switch, ANSI stripping, command history, and a mobile **quick-key bar** (`Ctrl+C`, `Tab`, `↑`, `↓`, `ls -la`, `ps`, `df -h`, `clear`) |
| **Create / recreate** | Form to run a new container with quick image presets; "Duplicate / Recreate" inspects the source container to prefill env vars, volume mounts, ports, and restart policy |
| **Logs** | Live SSE streaming with ANSI stripping, scrollable level filter pills with counts, inline search, pause/resume buffering, wrap toggle, and copy/share |
| **Stacks** | Searchable Compose stack cards with start/stop/restart/pull-update, **Stack Detail** listing its containers, and an inline **compose.yaml** viewer & editor |
| **Images / Volumes / Networks** | Disk & reclaimable space summary, In Use / Unused filters, **Pull Image**, swipe-to-delete, and **Prune Unused** actions (+ System Prune in More) |
| **Multi-host (Hawser)** | One Dockhand instance can front several Docker hosts via Hawser. Longshore lists them as environments with a sleek status chip in the toolbar and rich host cards in **More ▸ Environments** |
| **Widgets** | Home-screen widgets (Small + Medium with live CPU/RAM and update badges), **Lock Screen** circular/rectangular widgets, and Control Center widget (iOS 18+) |
| **Appearance** | First-class Light Mode and Dark Mode with an instant **Light / Dark / System** switcher in **More** and in the Dashboard toolbar, plus adaptive Home/Lock Screen widget palettes |
| **Demo mode** | Explore the whole app — including multi-host Hawser switching, inspect details, compose YAML, logs, and terminal — with no server required |

---

## Building

You need **Xcode 15+** on a Mac. Two ways to open it:

### Option A — XcodeGen (recommended)
```bash
brew install xcodegen          # if you don't have it
cd Longshore
xcodegen generate              # creates Longshore.xcodeproj
open Longshore.xcodeproj
```
Select a simulator or your device, set your signing team, and run.

### Option B — Manual project
1. In Xcode: **File ▸ New ▸ Project ▸ iOS App** (SwiftUI, name it `Longshore`).
2. Delete the auto-generated `ContentView.swift` and `LongshoreApp.swift`.
3. Drag the entire `LongshoreApp` folder **and** the top-level `Shared` folder into the project (✔ *Copy items*, ✔ *Create groups*).
4. In target settings, set **Info.plist** to `LongshoreApp/Resources/Info.plist`,
   and confirm the asset catalog's **AccentColor** / **AppIcon** are picked up.
5. Deployment target **iOS 17.0**. Build & run.

#### Adding the widgets (manual)
1. **File ▸ New ▸ Target ▸ Widget Extension**, name it `LongshoreWidgets`.
2. Replace its generated files with the ones in the `LongshoreWidgets` folder, and add the `Shared` folder to the **widget target's** membership too (the snapshot bridge is shared by both).
3. On **both** the app and widget targets: **Signing & Capabilities ▸ + App Group**, and enable `group.pro.longshore.ios` (or change the id in `Shared/WidgetShared.swift` → `WidgetBridge.appGroup` and both `.entitlements` files to match).

> The widgets read a small snapshot the app writes to the shared App Group after each dashboard refresh — no credentials live in the widget process.

> First launch shows a welcome screen — tap **Explore Demo** to see it working immediately,
> or **Add a Server** to connect to your Dockhand instance.

---

## ⚙️ Adapting to the real Dockhand API

The networking layer is aligned to the Dockhand REST API, verified against **Dockhand v1.0.58** (Nov 2026). Dockhand now ships an OpenAPI spec: enable it on your instance with `FEAT_API_DOCS=true` and browse it at `<your-host>/api/docs` — that's the authoritative reference if any path drifts. Key points baked in:

- **Base path** `/api`, served from the same host as the web UI (default port `3000`).
- **Multi-host via Hawser**: the Docker host is a `?env=<id>` query param (`env=1` = local). Longshore fetches `GET /api/environments` on connect, defaults to the first, and lets you switch hosts from the toolbar — no need to type an env id. The *Environment ID* field in the add-server form just seeds the initial selection.
- **Auth is session-cookie based.** Username & password posts to `/api/auth/login`; the returned `session` cookie is then sent automatically on every request. This is the fully-documented path — prefer it.
- **API tokens** (generated under Profile → API tokens in Dockhand, prefixed `dh_`) are sent as `Authorization: Bearer <token>`. If your instance expects the token in a different header, that's the one thing to adjust — see `makeRequest` in `APIClient.swift`.

Everything routable lives in the `Endpoint` struct in `APIClient.swift`. Confirmed endpoints: containers list/create (`/api/containers`), lifecycle via `PATCH /api/containers/{id}/{action}`, remove via `DELETE /api/containers/{id}`, stats (`/api/containers/{id}/stats`), images/volumes/networks/stacks lists, stack start/stop by **name** (`/api/stacks/{name}/start`), and the terminal WebSocket (`/api/containers/{id}/terminal`).

A few paths aren't individually documented (system info, the log/terminal WS frame format); these follow the same `?env=` pattern and are best-effort. If a specific screen shows "Couldn't read the server response," open the Dockhand web UI's DevTools → Network tab, compare the real JSON, and tweak the matching model's `CodingKeys` — the container and stats decoders already accept both Docker-native (`Id`/`Names`) and Dockhand-shaped (`id`/`name`) responses.

**Live usage** on the dashboard is aggregated from the documented per-container stats (`/api/containers/{id}/stats`), summing CPU% and memory — no reliance on an undocumented host-metrics shape. **Updates**: the "update available" flag is read from the container list (keys `updateAvailable`/`hasUpdate`/`update`); the check / update-one / update-all actions post to `/api/containers/check-updates`, `/api/containers/{id}/update`, and `/api/containers/update`. Those three action paths follow Dockhand's conventions but aren't spelled out in the public API docs, so if updates misbehave, confirm them in DevTools and adjust the `Endpoint.checkUpdates` / `updateContainer` / `updateAll` factories.

The decoder tries both Unix-epoch and ISO-8601 dates, and the networking layer surfaces clear errors (including a friendly message for the login rate-limit), so mismatches show up as readable messages rather than silent failures.

---

## Security

- **Secrets** (API tokens, passwords) are stored only in the iOS **Keychain**, keyed by server UUID, with `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` (not in backups, not restored to other devices). They are never written to UserDefaults/plists and never logged.
- **Transport**: App Transport Security enforces HTTPS for public hosts; only local networking (`.local`, raw IPs, unqualified names) is exempted — there is no blanket cleartext allowance.
- **Self-signed TLS**: paste the server's **PEM certificate** in the add-server form to *pin* it — TLS is then validated strictly against that cert (rejecting any other/MITM chain). A blanket "allow any certificate" toggle exists for trusted internal networks but is discouraged and ignored when a pinned cert is set.
- **Sessions**: the login session cookie is held by the system cookie store (file-data-protected). Deleting a server clears its cookie and best-effort calls `/api/auth/logout`.
- The token is sent only as an `Authorization: Bearer` header — never in a URL/query, so it can't leak into server access logs or proxies.

## Project structure
```
LongshoreApp/
├── App/            LongshoreApp (entry), RootView, AppState
├── DesignSystem/   Theme + reusable components (Card, StatusBadge, MetricTile…)
├── Models/         Codable models + ContainerSpec + formatting helpers
├── Networking/     APIClient (+ Endpoint, APIError), LogStream, ExecStream (WebSocket)
├── Storage/        KeychainStore, ServerStore
├── Shared/         SampleData (demo + previews)
├── Features/
│   ├── Servers/    Add/edit + server switcher
│   ├── Dashboard/  Overview (writes widget snapshot)
│   ├── Containers/ List, detail, logs, terminal, create/recreate
│   ├── Stacks/     Compose stacks
│   ├── Images/     Image browser
│   ├── Resources/  Volumes + networks
│   └── Settings/   More tab + About
└── Resources/      Info.plist, entitlements, Assets.xcassets

Shared/             WidgetShared — snapshot model + App Group bridge (app + widget)
LongshoreWidgets/    WidgetBundle, home-screen status widget, Control Center widget
```

## Notes & next steps
- Architecture is plain SwiftUI + `@Observable` view models, no third-party dependencies.
- Already modeled on Yomo: live logs, **interactive terminal (exec)**, **container create / recreate**, and **WidgetKit** home-screen + Control Center widgets.
- Further extensions: **Live Activities** for long-running image pulls, image pull/prune actions, and stack YAML editing.
- TLS bypass is strictly opt-in per server and intended only for trusted internal networks.

## License

Copyright © 2026 Michael Strasser. All rights reserved. The source code is published for viewing only: it may not be used, copied, modified, hosted or redistributed without written permission. See [LICENSE](LICENSE).
