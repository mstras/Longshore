# Shipping Longshore to TestFlight with Codemagic

No Mac required. Codemagic builds on a hosted macOS machine using
[`codemagic.yaml`](../codemagic.yaml). You do the one-time setup below once;
after that, every `v*` tag (or a manual "Start new build") produces a TestFlight
build.

## What the build needs to sign

Longshore has **two** code-signed targets, both using one App Group:

| Target | Bundle ID |
|--------|-----------|
| App | `pro.longshore.ios` |
| Widget extension | `pro.longshore.ios.widgets` |
| App Group (shared) | `group.pro.longshore.ios` |

The App Group is how the widget reads the app's snapshot, so it must be enabled
on **both** App IDs or the build won't sign.

## One-time setup

### 1. Apple — App Store Connect API key
App Store Connect → **Users and Access** → **Integrations** → **App Store Connect API**
→ generate a key with the **App Manager** role. Download the `.p8` (you only get
one chance) and note the **Issuer ID** and **Key ID**.

### 2. Apple — App Group on both App IDs
Developer portal → **Identifiers**. For `pro.longshore.ios` **and**
`pro.longshore.ios.widgets`, enable the **App Groups** capability and assign the
group `group.pro.longshore.ios` (create the group if it doesn't exist).
> `codemagic.yaml` creates the App IDs and profiles automatically on first run,
> but it does **not** toggle the App Group capability — do that here so the
> generated profiles include it.

### 3. Apple — create the app record
App Store Connect → **Apps** → **+** → New App, bundle ID `pro.longshore.ios`.
Note the numeric **Apple ID** shown under App Information — that's the value for
`APP_STORE_APP_ID` in `codemagic.yaml` (enables build-number auto-increment).

### 4. Codemagic — connect the repo
Codemagic → **Add application** → connect GitHub → pick **mstras/Longshore**.
Codemagic will detect `codemagic.yaml`.

### 5. Codemagic — add the API key integration
Codemagic → **Teams** → *your team* → **Integrations** → **App Store Connect** →
**Add key**. Paste the Issuer ID, Key ID, and `.p8` contents. Name it exactly:

```
LongshoreASC
```

(that name is referenced in `codemagic.yaml` under `integrations.app_store_connect`).

## Run it

- **Manual:** open the **Longshore → TestFlight** workflow in Codemagic and press
  **Start new build**.
- **On release:** `git tag v1.3.0 && git push origin v1.3.0` — the `tag` trigger
  with pattern `v*` kicks off a build.

The build runs `xcodegen generate` → fetches/creates signing files for both
bundle IDs → builds the IPA → uploads to TestFlight. First TestFlight processing
takes a few minutes on Apple's side; after that it appears for your internal
testers.

## Notes

- **Export compliance:** if the build sticks in "Processing", add
  `ITSAppUsesNonExemptEncryption = NO` to `LongshoreApp/Resources/Info.plist`
  (the app uses only standard HTTPS), or answer the encryption question in
  App Store Connect.
- **Bundle-number collisions:** set `APP_STORE_APP_ID` (step 3) so each build
  auto-increments past the latest TestFlight build; otherwise bump
  `CURRENT_PROJECT_VERSION` in `project.yml` yourself before tagging.
- **Signing errors about the App Group:** almost always step 2 not done on both
  App IDs — re-check, then rebuild.
