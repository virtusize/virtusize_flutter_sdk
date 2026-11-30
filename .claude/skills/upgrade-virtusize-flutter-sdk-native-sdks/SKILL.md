---
name: upgrade-virtusize-flutter-sdk-native-sdks
description: Upgrade the Virtusize Flutter SDK (virtusize_flutter_sdk) to the latest published native Android and iOS SDK versions - the Android pin in android/build.gradle and the integration_ios pin in ios/virtusize_flutter_sdk/Package.swift - and record it as one line under the pending "### Changes:" heading of CHANGELOG.md. Does not bump the Flutter SDK version, commit, tag, or push; releasing is the increment-virtusize-flutter-sdk-version skill. Use when asked to upgrade, update, or sync the Flutter SDK with the latest (or given) native Android / iOS SDKs.
argument-hint: "[--android X.Y.Z] [--ios X.Y.Z] [--dry-run]"
allowed-tools: Bash(.claude/skills/increment-virtusize-flutter-sdk-version/scripts/bump-version.sh *), Bash(git diff *), Bash(git ls-remote *)
---

# Upgrade virtusize_flutter_sdk to the latest native SDKs

The Flutter SDK wraps the native Android SDK (`com.virtusize.android:virtusize`, Maven Central)
and the native iOS SDK (`integration_ios`, Swift Package Manager). This skill moves both pins to
their newest published versions and notes it in the changelog. That is all it does:

- The Flutter SDK's own version is **not** bumped, and no version heading is added to the
  changelog.
- Nothing is committed, tagged, or pushed.

Releasing the upgrade is a separate step: `increment-virtusize-flutter-sdk-version` bumps the
version, turns the pending changelog heading into that version, commits, tags, and pushes.

The skill has no script of its own. It runs the bump script of that other skill in its
`--pins-only` mode.

## Run

From the `virtusize_flutter_sdk` repo root:

```bash
S=.claude/skills/increment-virtusize-flutter-sdk-version/scripts/bump-version.sh
$S --pins-only --dry-run                    # plan: both platforms to their latest version
$S --pins-only                              # apply
$S --pins-only --android 2.12.30            # a chosen Android version; iOS still goes to latest
$S --pins-only --ios 2.12.42 --dry-run      # a chosen iOS version; Android still goes to latest
```

Pass `$ARGUMENTS` through after `--pins-only`. `--native-latest` is accepted and means the same as
no option. Always run the `--dry-run` first and show the user the `native :` line of the plan.
The lookup needs network access (Maven Central and the `integration_ios` git tags).

## What "latest" means

- **Android:** the newest version on Maven Central. A version that is only tagged in
  `integration_android` is not published until its GitHub release is created, and Maven Central
  then takes a while to show it. Do not pin an unpublished version by hand: Gradle could not
  resolve it.
- **iOS:** the newest `X.Y.Z` git tag of `integration_ios`. Swift Package Manager resolves tags
  directly, so a pushed tag is usable straight away.

Read the `native :` line of the plan before applying:

- It shows `old -> new` for each platform that moves and says which one is already there.
- If a platform does not move, check whether a newer version is on its way: a newer `X.Y.Z` tag
  in `integration_android` (`git ls-remote --tags`) than the Maven Central version means a
  release that is not published yet or still syncing. Tell the user which version is pending
  and stop for their decision instead of upgrading with one platform left behind.
- If both platforms are already on their latest version the script prints `Nothing to upgrade.`
  and changes nothing. Tell the user; there is nothing else to do.

## What changes

| File | What |
| --- | --- |
| `android/build.gradle` | `ext.virtusize_version`, when Android moves |
| `ios/virtusize_flutter_sdk/Package.swift` | the `integration_ios` package version (`from: "X.Y.Z"`), when iOS moves |
| `CHANGELOG.md` | one line under the pending `Changes` heading |

Nothing else: `pubspec.yaml`, the READMEs, and the released changelog sections stay as they are.

### The changelog record

One line, naming only the platforms that moved:

```markdown
### Changes:
* Update native SDK support to Android 2.12.30 & iOS 2.12.42

## 2.2.17
```

- A pending `Changes` heading already on top (`## Changes`, `### Changes`, with or without a
  colon) is kept as it is and the line is added as the last bullet under it. Other pending notes
  stay.
- A native-support line that is already in the pending section is replaced, so running the skill
  twice before a release leaves one line with the newest versions.
- With no pending heading, the script creates `### Changes:` above the newest version.
- The script writes the line. Do not add what the native SDKs changed, in the changelog or in the
  reply; their own changelogs carry that.

## After applying

1. Show the result: `git diff -- android/build.gradle ios/virtusize_flutter_sdk/Package.swift CHANGELOG.md`.
2. Stop there. Do not bump the version, commit, tag, or push. Tell the user the upgrade is released
   by the next run of `increment-virtusize-flutter-sdk-version` (bump, then `--commit`).

## Gotchas

- `--pins-only` cannot be combined with `--commit`, `--release`, or `--flutter X.Y.Z`.
- The plain `--native-latest` / `--android` / `--ios` options without `--pins-only` belong to the
  increment skill: they bump the Flutter version in the same run. Do not use them here.
- After the iOS pin changes, rebuild the example with the Flutter tool (`flutter run` or
  `flutter build ios`), not raw Xcode, so the Swift package is re-resolved; the `Package.resolved`
  files under `example/ios` then show the new version.
- `android/build.gradle` has `version = "1.0-SNAPSHOT"` at the top. That is the Gradle module
  version, not a Virtusize version; leave it.
