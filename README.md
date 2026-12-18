# Driftland

Animated desktop scenery for macOS 14+. Islands grow around your desktop icons and widgets,
and follow them when you move things around. 32 scenes, from tropical atolls and neon cities
to deep space and frosted glass over your own wallpaper.

## Install

1. Download the latest `Driftland-x.y.z.dmg` from the Releases page.
2. Open it and drag **Driftland** into **Applications**.
3. Open Driftland. The first time, macOS says it can't check the app, because it isn't
   notarized by Apple. Go to **System Settings › Privacy & Security**, scroll down, click
   **Open Anyway** next to the Driftland message, and confirm.
4. Click **Allow** when Driftland asks to talk to Finder, so islands can find your icons.

You only do step 3 once. Driftland updates itself from inside the app after that.

## Control it from Raycast or Shortcuts

Open `driftland://next`, `driftland://random`, `driftland://scene/neon-city` or
`driftland://toggle-pause`. Ready-made Raycast script commands are in [`raycast/`](raycast).

## Build

```bash
./scripts/build-app.sh --install     # build, install to /Applications and launch
./scripts/release.sh 0.2.0           # universal dmg + update feed in dist/
./scripts/release.sh 0.2.0 --publish # same, then upload it as a GitHub release
```

The release script signs with a Developer ID certificate and notarizes when one is available.
Without one it signs with your first codesigning identity; set `SIGN_IDENTITY=-` to sign ad-hoc
instead. Updates use [Sparkle](https://sparkle-project.org): the first release creates an
update-signing key in your login keychain. Back it up with
`.build/artifacts/sparkle/Sparkle/bin/generate_keys -x driftland-key.txt` and keep that file private;
every future update must be signed with the same key.
