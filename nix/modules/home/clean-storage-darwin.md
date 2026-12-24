## Developer caches

- iOS DeviceSupport: in `~/Library/Developer/Xcode/iOS DeviceSupport`, keep the
  newest folder for each model `xcrun devicectl list devices` shows and remove
  the rest.
- pnpm: in each store directory above, remove every version folder other than
  the one `pnpm store path` prints. `pnpm store prune` never touches them.

## App caches

Remove these too. Skip an app's caches while it is running, and never quit it.

- Figma: `Cache`, `Code Cache`, `GPUCache`, `DawnGraphiteCache` and
  `DawnWebGPUCache` under `~/Library/Application Support/Figma/DesktopProfile/v*/`.
  Keep everything else in the profile.
- Adobe: `~/Library/Caches/Adobe`. Only apps under `/Applications/Adobe *` count
  as running; the Creative Cloud background services do not.
- Dart: `~/.dartServer/.analysis-driver`, unless a Dart analysis server is running.
- `~/Library/Application Support/Google/GoogleUpdater/crx_cache`, unless
  GoogleUpdater is running.

## Temporary folders

Run `./stale-temp` from this skill's directory. It only reports. List its
`would remove:` rows in your report and leave the choice to the user. Run
`./stale-temp --remove <path>...`, which checks each folder again, only for
paths the user has named. Never remove temporary folders any other way: another
agent may be using them.
