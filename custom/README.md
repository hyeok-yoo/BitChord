# The custom fork

This branch (`custom`) is [kushagrasinghx/BitChord](https://github.com/kushagrasinghx/BitChord) plus a set of patches, rebuilt and released automatically whenever upstream publishes a release. What the patches are is listed in [PATCHES.md](PATCHES.md), which is also what the release notes show.

## How a release gets built

`.github/workflows/custom-sync-release.yml` runs twice a day, on every push to `custom`, and on demand. It has two jobs, and the logic of both is in [`ci/`](ci), not in the YAML.

1. **plan** (`ci/plan.sh`) finds the latest upstream *release* tag and asks whether this fork already has a release built from that upstream commit and this `custom` commit. If it does, the run ends there.
2. **build** merges that upstream commit into `custom` in the runner's working tree (`ci/merge-upstream.sh`), checks that the fork's hooks are still in place (`ci/check-patches.sh`), adds the WireGuard native libraries (`ci/wireguard-native.sh`), builds and signs (`ci/build.sh`), checks the APKs (`ci/package.sh`) and publishes them (`ci/publish.sh`). If any step fails, `ci/report.sh` opens an issue.

Three decisions in there are deliberate, each because the earlier setup failed without it:

- **Nothing is pushed.** The merge exists only in the runner. `GITHUB_TOKEN` cannot push a commit that touches `.github/workflows/`, and upstream edits its workflows often. What has been built is recorded in the release tag (`v<version>-custom-<run>-u<upstream sha>-c<custom sha>`) instead of in the branch.
- **Upstream is never a git remote in CI.** It is fetched by URL. `gh` treats a remote named `upstream` as the repository to act on, and tried to create this fork's releases and issues there. The workflow also sets `GH_REPO` for every call.
- **Releases are followed, not `main`.** Upstream's `main` carries unreleased work under the previous version number. To build something else, run the workflow by hand with `upstream_ref` set to a branch, tag or SHA.

The `custom` branch therefore only moves when you push to it. It does not need to be kept up to date with upstream for the builds to work.

## When a build fails

An issue titled `[custom-build] …` appears on this repository and is closed by the next successful release. There are two kinds that need you.

**Merge conflict.** Upstream changed lines a patch also changes. The issue lists the files and the commands; in short:

```bash
git checkout custom && git pull
git fetch https://github.com/kushagrasinghx/BitChord.git <sha from the issue>
git merge <sha>          # resolve, commit
git push origin custom   # starts a new build
```

**Compile error.** The merge was clean but upstream renamed or removed something a patch calls. Do the same merge locally, fix the patch, push.

Until `custom` changes, the schedule skips a combination that failed in either of these ways rather than failing again twice a day. Anything else (a download, a runner problem) is retried on the next scheduled run by itself.

## Where the patches live

A patch conflicts when it sits next to a line upstream changes. So the fork's code lives in its own files wherever it can, and upstream's files carry one-line hooks into it:

| Fork-owned (never conflicts) | What it holds |
| --- | --- |
| `custom/` | CI scripts, the WireGuard pins, this document |
| `app/src/main/java/com/music/bitchord/custom/` | Startup hook, the fork's settings and their Settings rows |
| `app/src/main/java/com/music/bitchord/proxy/`, `app/…/wireguard/NativeTunnel.java` | The app-local proxy and WireGuard |
| `shared/…/data/AppProxyRoute.kt` | The proxy route and `AppProxyStartup`, which puts OkHttp clients on it |
| `app/proguard-custom.pro`, `res/values*/strings_custom.xml`, `strings_4pril.xml` | Keep rules, strings |

| Upstream file | What the fork adds to it |
| --- | --- |
| `shared/…/data/Http.kt` | One line: `.let(AppProxyStartup::applyTo)`, which must stay the last call before `.build()` (see below) |
| `BitChordApplication.kt` | `CustomStartup.onProcessStart`, the scoped `ListeningStats.init` |
| `ui/screens/SettingsSheet.kt` | Three lines, one per `CustomSettingsRows` list |
| `app/build.gradle.kts`, `tv/build.gradle.kts` | One block at the end of each file |
| `AndroidManifest.xml` | The two proxy activities |
| `MainActivity.kt`, `MainViewModel.kt` | Open-on-tap, swipe-to-stop, hide Replay, per-account stats scope, onboarding proxy page |
| `data/stats/ListeningStats.kt`, `ListeningRecorder.kt`, `ui/replay/ReplayModel.kt` | Per-account scoping, pause |
| `data/innertube/PlaybackTracker.kt`, `data/settings/SearchHistory.kt` | Pause listening history |
| `ui/components/MiniPlayer.kt`, `GlassNavBar.kt` | Swipe down to stop |
| `ui/onboarding/OnboardingScreen.kt`, `auth/YtMusicLoginScreen.kt`, `sharedUi/…/Common.kt`, `HomeScreen.kt` | Proxy-first onboarding and sign-in |

`AppSettings.kt` is not in that table on purpose: the fork's settings are in `CustomSettings`, stored in the same preference file under the same keys.

When adding to a patch, put the code in a fork-owned file and add the smallest possible call to it in upstream's file. In particular, avoid adding imports to upstream files (write the package out at the call site) and avoid re-indenting upstream lines.

### Upstream's own proxy feature

Since v1.11 upstream has a proxy setting of its own (`ProxyRouter`, under Settings > Network), installed on the same shared client as a `ProxySelector` and a proxy authenticator. The two coexist like this:

- With the fork's route off (direct), upstream's proxy setting works as upstream wrote it.
- With a fork route on (WireGuard, HTTP, SOCKS5), the fork's route carries everything and upstream's proxy setting has no effect: OkHttp ignores a `ProxySelector` once an explicit proxy is set.
- OkHttp keeps the *last* proxy authenticator set on a builder, so the fork's hook in `Http.kt` has to come after upstream's proxy lines. Git merged v1.11 with the hook above them and no conflict; that build would have answered every request through the tunnel with 407. `ci/check-patches.sh` now fails the build when the hook is missing, duplicated or not last, or when some new code builds an `OkHttpClient` of its own, and `AppProxyRouteTest` covers the ordering itself.

When adding a hook to an upstream file, add it to `ci/check-patches.sh` too.

### The 64 KB limit in `MainActivity.kt`

`BitChordApp` in `MainActivity.kt` is about 5,900 lines that compile to one JVM method, and a JVM method cannot exceed 65,535 bytes of code. Upstream v1.11 alone is at 65,471. Past the limit the build fails with `Method too large: …BitChordApp`, which is how v1.11 first failed here. Two things keep the fork under it:

- The fork writes nothing but calls in that body. State and effects live in `custom/CustomPlayerUi.kt` (`TapPreview`, `hideReplay()`, `editablePlaylistFor()`), or inside lambdas that are already methods of their own (the onboarding block).
- One `Isolated { … }` pair wraps upstream's WebDAV and SMB editor blocks, which moves them into a method of their own. That is two added lines and no changed ones, and it is what puts the merged tree about 2 KB under the limit (63,411).

Every CI build prints the current size in its summary and warns above 64,800. If the error comes back, wrap another self-contained `if (show…) { … }` block near the end of `BitChordApp` the same way; a block qualifies if it declares nothing that later code uses and does not use `Modifier.align` from the enclosing `Box`.

## WireGuard native library

`wireguard.env` pins the source repository and commit, the Go version and the NDK version. The first build with a given set of pins compiles the library and stores it as a pre-release named `wireguard-native-<hash>` on this repository; later builds download it from there. Change a pin, or delete that pre-release, to compile again.

## Secrets and variables

| Name | Kind | Purpose |
| --- | --- | --- |
| `CUSTOM_KEYSTORE_BASE64`, `CUSTOM_KEYSTORE_PASSWORD`, `CUSTOM_KEY_ALIAS`, `CUSTOM_KEY_PASSWORD` | secrets | The release signing key. It must never change, or updates stop installing. |
| `CUSTOM_CERT_SHA256` | variable, optional | If set, a build signed by any other certificate fails instead of being published. The value is printed in every release's notes. |

## Running the scripts locally

`ci/plan.sh` only reads, so it is safe to run from a checkout: `GH_REPO=<owner>/BitChord GITHUB_EVENT_NAME=schedule bash custom/ci/plan.sh`. `ci/merge-upstream.sh <sha>` performs a real merge in the current working tree, so run it in a scratch worktree.
