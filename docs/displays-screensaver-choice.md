# Screensaver choice per display: can DotStudio set it?

Research for issue #7, section 5. Question: should DotStudio offer an opt-in "Set it for me"
that writes its screensaver into the wallpaper store for a display or Space, or keep guiding the
user through System Settings? Short answer: keep guiding. Writing is possible but rests on an
undocumented, private format, and the only known way to make it take effect is to kill a system
agent.

## The format

Since macOS 14 the screensaver is part of the wallpaper system. The choice lives in
`~/Library/Application Support/com.apple.wallpaper/Store/Index.plist`, a binary plist owned
by `WallpaperAgent`. The legacy `com.apple.screensaver` `moduleDict` default is no longer read
(Apple DTS confirmed this on the developer forums), so there is no supported API or defaults key
for choosing a screensaver. `NSWorkspace.setDesktopImageURL` (used by tools like desktoppr)
covers wallpaper only.

The root has four keys. DotStudio's reader (`WallpaperStoreReader` in
`App/SetupGuideStore.swift`, used by `Installer.screensaverChoice()`) resolves them in this order:

| Key | Meaning |
| --- | --- |
| `AllSpacesAndDisplays` | `"$null"`, or one entry that applies everywhere ("Show on all Spaces") |
| `Spaces/<space UUID>/Displays/<display UUID>` | that display's choice on that Space |
| `Spaces/<space UUID>/Default` | the Space's choice for displays without their own |
| `Displays/<display UUID>` | a display's own choice |
| `SystemDefault` | the fallback |

The first desktop's Space key is the empty string `""`. Display UUIDs come from
`CGDisplayCreateUUIDFromDisplayID`. The current Space per display comes from
`com.apple.spaces` `SpacesDisplayConfiguration` (`Management Data > Monitors`).

Each entry has a `Type` and some parts:

- `Type = "individual"`: the entry has a `Desktop` part (wallpaper) and an `Idle` part
  (screensaver).
- `Type = "linked"`: the entry has a single `Linked` part instead. On this Mac every linked
  entry is an Aerial that serves as both wallpaper and screensaver ("Show as screen saver").

Each part has the shape `{Content: {Choices: [ {Provider, Configuration, Files} ],
EncodedOptionValues, Shuffle}, LastSet, LastUse}`. For a `.saver` the values are:

- `Provider` is `com.apple.wallpaper.choice.screen-saver`. `default` means "use
  SystemDefault", and Aerials use `com.apple.wallpaper.choice.aerials` with an `assetID`.
- `Configuration` is a nested binary plist (bytes):
  `{module: {relative: "file:///Users/<user>/Library/Screen%20Savers/DotStudio.saver"}}`.
  Built-in savers point to an `.appex` under `/System/Library/ExtensionKit/Extensions/`.
- `EncodedOptionValues` is another nested binary plist holding picker state, for example
  `legacyScreenSaverGenerationCount`. On this Mac it often still holds colour and placement
  values left over from an earlier wallpaper. It may also be an empty or undecodable blob.
- `Files` is `[]`. `Shuffle` is `"$null"`.

The store is never pruned. On this machine (macOS 27.2.1) it held 135 displays and 806 Spaces
(about 2,100 entries, 360 KB). That is why the reader only trusts the current Space of each
connected display.

A possible reader gap: `idleModule` treats `Type = "linked"` as "no choice, fall through". The
data suggests a linked entry is a real choice, an Aerial used as the screensaver. If a linked
entry sits below a level that names DotStudio, the reader could report DotStudio when an Aerial
actually runs. This is worth checking separately.

## What a write would involve

1. Find the target: a connected display's current Space, then `Spaces/<space>/Displays/<uuid>`.
   If you write `Displays/<uuid>` or `Default` instead, the change could be shadowed or could
   spread to other displays.
2. Change only that entry's `Idle` part. Set `Provider` to `screen-saver`, set
   `Configuration` to a freshly encoded `{module:{relative:<file URL of the installed saver>}}`,
   and set `LastSet` and `LastUse` to now. If the entry is `linked`, it has to become
   `individual` with a synthesized `Desktop` part. That changes the wallpaper side too, and the
   user did not ask for that.
3. Write the plist back atomically, in binary format, with every other key untouched.
4. Run `killall WallpaperAgent`. The agent keeps the store in memory, and every published
   recipe (Jamf, Hexnode, iScreensaver) relies on this kill. The agent also rewrites the file
   itself whenever settings change, so a write made while it runs can be overwritten. Killing
   it makes the desktop flash black briefly. It also races System Settings if that window is
   open.

Sandbox and TCC: DotStudio is not sandboxed, and `~/Library/Application Support` is not a
TCC-protected location, so the write and the `killall` of the user's own process are both
allowed today. A future sandboxed or Mac App Store build would lose both.

## How stable the format is

The format has no documentation and no versioning. Its layout has held from 14 through 26, and
iScreensaver reports its edits still work on 26 and 27. But iScreensaver had to ship an update
"for the new plist format" at some point, and Jamf admins describe Sonoma point releases
ignoring or resetting written entries. Admin scripts usually overwrite the whole file (Hexnode
empties `Displays` and `Spaces`), which wipes per-display wallpapers. That is acceptable for a
managed fleet and not for a user's own Mac.

## Risks

- **Silent clobber:** a write can be lost if WallpaperAgent saves its in-memory copy after the
  write.
- **Collateral damage:** linked Aerial entries, per-Space wallpapers, or the whole file if a
  re-encode drops a key or changes a type, such as dates or `"$null"` strings.
- **Visible side effects:** the black flash, and System Settings showing stale state until it
  is reopened.
- **Breakage on update:** a future macOS could rename the keys, move the store into a
  container, or protect it. A failed write could leave the user with no wallpaper or a reset
  store, and the support cost for that would land on DotStudio.
- **Wrong target:** the Space UUID comes from another private plist (`com.apple.spaces`), so
  two undocumented formats would have to agree.

## Recommendation

Keep the Guide Me coach as the only path. It is robust, it uses System Settings (the one
supported writer), and the existing read-only check already confirms the result per display.

If "Set it for me" is ever built, it should be opt-in and defensive:

1. **Version gate:** offer it only on macOS builds tested against the format. Anything else
   gets the guide.
2. **Backup:** copy `Index.plist` aside with a timestamp before touching it, and keep a "Restore
   previous screensaver settings" action.
3. **Structured edit:** load with `PropertyListSerialization`, change only the one
   `Spaces/<current>/Displays/<uuid>` `Idle` part, and refuse when the entry is `linked` or the
   path is missing. In those cases, fall back to the guide.
4. **Apply:** write atomically in binary format, restart WallpaperAgent once, and warn the user
   about the brief flash first.
5. **Verify:** re-read the store after a few seconds and run it through
   `WallpaperStoreReader.resolve`. If DotStudio is not now chosen on that display, or the file
   fails to parse, restore the backup, restart the agent again, and open the guide.

The work and risk are large compared with the benefit, which is saving a few clicks in a
one-time setup. Revisit this only if users keep getting stuck on the per-display or per-Space
step.

Sources: Apple Developer Forums thread 739314; iScreensaver forum topic 718 ("Understanding
the macOS Sonoma screensaver plist"); Hexnode "Script to set screen saver on Mac"; Jamf Nation
"Custom Screensavers in Sonoma". The format details above come from a read-only copy of this
Mac's store.
