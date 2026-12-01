# mcomp-vm: notes for maintainers

## What this repository is

mcomp-vm is metacomputer's build of Lume, Cua's macOS VM runner
(`libs/lume` in github.com/trycua/cua). It's kept as a pinned upstream
release plus patches:

- **There is no Lume source here.** `build.sh` clones the pinned Lume commit
  into a temporary folder, applies `patches/`, builds and signs. Every change
  to Lume is a patch in `patches/`; never vendor or copy Lume's source into
  this repository.
- What the patches change (Lume's defaults stay as they are without the new
  flags):
  - `0001`: `run --no-share-clipboard`, `--no-share-audio`,
    `--no-share-rosetta` and `--no-host-sharing`.
  - `0002`: the binary shows its own name and version: `mcomp-vm` in usage
    lines, help and the VM window's title, and `--version` =
    `<Lume version>-mcomp.<revision>`.
  - `0003`: `run --no-share-folders` (and `--no-host-sharing` now includes
    it), and the native window follows the sharing flags: no clipboard sync
    and refusing Copy/Paste without clipboard sharing, no live-share device
    and refusing Share Folder and file drops without folder sharing. The SSH
    clipboard sync doesn't start behind a network gateway. `--clipboard`
    with `--no-share-clipboard` is refused.
  - `0004`: `create --isolated-install` (the macOS installer gets no network
    device and no host sharing) and `setup --no-boot` (the offline patch
    only: the admin's password from stdin or an owner-only file, an overlay
    folder, and `--first-login-script`, a script written on the host that
    the setup tooling runs as root at the admin's first login to give the
    files it wrote their owners).
  - `0005`: setup help for runs with `--vnc disabled`: the window's Paste
    types the clipboard's text through the view, and `run
    --setup-typing-socket PATH` with `mcomp-vm type --socket PATH` types
    stdin into the window. Both send key events to VZVirtualMachineView
    in-process; no VNC server, no network.
  - `0006`: network mode "none" (`create --network none`,
    `set --network`, stored by `create --isolated-install`): a run of such
    a VM without `--network` is refused, so it never falls back to NAT.
    `run --network none` is refused.
  - `0007`: the loopback live view, `run --vnc loopback --vnc-port PORT
    --vnc-password-file FILE`: a front door (`src/VNC/LoopbackFrontDoor.swift`)
    on 127.0.0.1:PORT that does the VNC handshake and authentication itself
    and only then connects that viewer to Virtualization's own VNC server
    (the private `_VZVNCServer`), finishing that handshake itself and relaying
    whole messages, DesktopSize added to every SetEncodings. The server runs
    on a free loopback port inside its guards (the private classes looked up
    first; the loopback guard library's interposers on
    `nw_parameters_set_local_endpoint`, `nw_listener_create` and
    `nw_listener_create_with_port`, checked to take effect: the endpoint
    rewrite armed around its start, the listener rewrite and the filter for
    the live view's whole life; its wrapper on
    `nw_listener_set_new_connection_handler`, which lets through only the
    front door's listed source ports; the process's listeners read back with
    libproc, then every 5 s), the VM started only once they hold (a saved
    state: the checks with no VM before it's used; a resumed VM isn't stopped
    for the live view); otherwise exactly `--vnc disabled`. `lume serve` and MCP refuse it. The
    hidden `vnc-loopback-check` runs it with no VM, a viewer through to
    ServerInit. The guard's C source is `libs/lume/mcomp/vnc-loopback-guard.c`
    (outside SwiftPM's targets: `build.sh` builds it).
  - `0008`: `ls` and `get` with `--format json` reserve stdout for the JSON
    (`Console.reserveStdout(for:)`): log lines go to stderr. Lume writes info
    lines to stdout, and a stale session marker cleaned up during `ls` used
    to land in front of the JSON. `Logger` writes to `Console.current`, a
    task-local tests can replace.
- Everything else stays Lume's, and users depend on it: the `~/.lume` VM
  storage, the settings file (`~/.config/lume/config.yaml`), the `LUME_*`
  environment variables, the `lume serve` API, `Lume.Version.current` (the
  API, the update check and telemetry report it), and the binary's file
  name, `lume`, inside the install folder, which the wrapper runs. (Lume
  also reads its own file name to pick a channel: `lume-local` would switch
  it to a separate home.)

## Layout

| Path | What it is |
| --- | --- |
| `UPSTREAM` | the Lume release (repository, tag, exact commit, version) and `MCOMP_REVISION`; sourced by `build.sh` |
| `patches/` | `000N-*.patch`, applied in order; each adds its unit tests |
| `build.sh` | clone the tag, refuse any other commit, apply the patches, optionally run their tests, build the loopback guard library (`clang`), `swift build -c release` linked to it, ad-hoc sign both (the binary with Lume's `lume.local.entitlements`), check the binary (with `--test`, its `vnc-loopback-check` too), write `BUILD_INFO` |
| `install.sh` | build if `UPSTREAM` or a patch changed (`dist/.inputs`), copy to `~/.local/share/mcomp-vm`, write the `~/.local/bin/mcomp-vm` wrapper; `--uninstall` removes both |
| `scripts/check-public.sh` | pre-publication check, a copy of a shared script: replace it with a newer copy, don't edit it here |
| `NOTICE` | Lume's MIT license notice |
| `LICENSE` | MIT, Metavert LLC |
| `dist/` | build output, gitignored; never commit it |

## Build and test

```bash
./build.sh            # dist/mcomp-vm/: lume, libmcomp-vnc-loopback.dylib, lume_lume.bundle, BUILD_INFO
./build.sh --test     # the same, after running the patches' unit tests, then vnc-loopback-check
```

Both need the network (the Lume clone and SwiftPM's dependencies) and Swift
from Apple's Command Line Tools. A build takes about two minutes; `--test`
adds about a minute.

`--test` runs `swift test` in the patched source, filtered to the tests the
patches add: the top-level `@Test` functions and `@Suite` structs in the test
files the patches touch under `libs/lume/tests/`. A new patch's tests go in a
new test file in one of those two forms, or `--test` won't find them. It
doesn't run Lume's whole suite: some of those tests use the real
`~/.config/lume` settings and `~/.lume` (Foundation ignores `$HOME`), so run
the whole suite only on a Mac whose Lume setup you can afford to disturb.

`build.sh` already fails unless `--version` is exactly
`$LUME_VERSION-mcomp.$MCOMP_REVISION`, `run --help` lists
`--no-host-sharing`, `--no-share-folders` and `--setup-typing-socket`,
`create --help` lists `--isolated-install`, `setup --help` lists `--no-boot`,
`set --help` lists `--network`, `type --help` runs, `run --help` lists
`--vnc-password-file` and the binary names the loopback guard as a library
it loads at launch. `--test` then runs `vnc-loopback-check` on the built
binary: Virtualization's VNC server inside its guards, no VM, a free port of
127.0.0.1 for a moment (never another address). To look at the binary yourself (all read-only):

```bash
export LUME_TELEMETRY_ENABLED=0
dist/mcomp-vm/lume --version        # 0.7.2-mcomp.4
dist/mcomp-vm/lume run --help       # banner, "USAGE: mcomp-vm run ...", the --no-share-* flags
dist/mcomp-vm/lume ls               # lists the VMs in ~/.lume
cat dist/mcomp-vm/BUILD_INFO
```

Don't run `install.sh` on someone's Mac unless they ask: it replaces the
runner their VMs use.

### Working on a patch

```bash
. ./UPSTREAM
W=$(mktemp -d)
git clone --filter=blob:none --no-checkout --depth 1 --branch "$UPSTREAM_TAG" "$UPSTREAM_REPO" "$W"
git -C "$W" sparse-checkout set libs/lume && git -C "$W" checkout -q
git -C "$W" -c user.name="Metavert LLC" -c user.email=jon@metavert.io \
  am "$PWD"/patches/*.patch         # one commit per patch
# edit, test (cd "$W/libs/lume" && swift test --filter ...), amend that patch's commit, then
# write it back in the same form as the others (no "From <sha>" or Date line):
git -C "$W" format-patch -1 --stdout --no-signature <commit> \
  | sed -e '1{/^From [0-9a-f]\{40\} /d;}' -e '/^Date: /d' > patches/000N-name.patch
```

Patch commits are authored `Metavert LLC <jon@metavert.io>`, with a subject
and a short body saying what changes and what doesn't.

Things that bit before:
- Lume builds in the Swift 6 language mode. A closure made inside a
  `@MainActor` method (a `DispatchSource` handler, say) is main-actor
  isolated, and the runtime traps (SIGTRAP) when it runs on another queue.
  Build such handlers in a `nonisolated static` function.
- `VZVirtualMachineView` reads a modifier key's state from the
  device-dependent bits of a `flagsChanged` event as well: a synthesized
  Shift needs `NX_DEVICELSHIFTKEYMASK` (0x2) next to `.shift`, or the guest
  never sees it.
- The typing path can only be tested with a VM whose window is open;
  `swift test` covers the key map, the socket and its checks, not the view.
- Files written to a guest's disk from the host belong to uid 99, which
  macOS shows every user but root as their own, and the guest won't run
  them as root: launchd refuses such a LaunchDaemon ("bad
  ownership/permissions") and macOS 27.2.1 runs no login hooks. Owners have
  to be fixed by root inside the guest, which is why `setup --no-boot`
  writes a first-login script on the host.
- Root over SSH can't change the privacy-protected folders in a home
  (Desktop, Documents, Downloads: "Operation not permitted"; sshd has no
  Full Disk Access), so `--no-boot` doesn't create them.
- Compare file paths, not `URL`s: two URLs of one folder can differ by a
  trailing slash (that once left new no-boot folders at 0755).
- The Data volume is case-insensitive and normalization-insensitive APFS:
  "users" and "U\u{017F}ers" (a long s) both open `/Users`. Compare guest
  names with `MacOSOfflineSetupPatcher.volumeFolded`.
- "Is the VM stopped?" means the run lock on its config file is free;
  `isRunning` guesses from DHCP leases and ping.
- `_VZVNCServer` (private) has no bind address: it binds `::`/0.0.0.0
  through Network.framework. dyld applies an `__interpose` section only from
  a library loaded at launch (not the main executable, not `dlopen`), which
  is why the loopback guard is a separate dylib, linked with
  `-needed_library`. Holding the port first doesn't work: Network.framework
  (NECP) refuses a listener on a port any socket has bound, whatever its
  address; Seatbelt can't tell a loopback bind from a wildcard one either
  (`(local ip "localhost:*")` matches both). The unit tests
  can't load the guard (the test bundle is loaded with `dlopen`):
  `vnc-loopback-check` on the built binary is its test.
- `_VZVNCServer` traps (ending the run, the VM with it) on a SetEncodings
  without DesktopSize (-223) and on a connection that follows one that left
  before its handshake; with no VM given, a client's late disconnect crashes
  it too (the check exits before). Give it the VM before `start`, as Lume
  does. That's why no viewer reaches it except through the front door: keep
  every connection to it a whole handshake (the front door finishes it even
  when its viewer has gone), every SetEncodings with DesktopSize, every
  message whole. It takes `initWithPort:0` (a free port, read back from
  `port`), sets its handler with `nw_listener_set_new_connection_handler`
  (the filter wraps it; a listener given a handler any other way fails the
  run's "wrapped" check), greets with `RFB 003.008`, offers VNC
  authentication, and with no VM still answers ServerInit (1280x720). With
  no VM, a viewer that leaves crashes it a while later (seen within 90 s;
  not with no viewer, nor with one still connected): vnc-loopback-check's
  viewer is its last step and stays connected until the process exits.
- Never close a connection to Apple's server halfway through its handshake
  (the front door parks it and turns every later viewer away instead).
- Every socket the front door uses sets `SO_NOSIGPIPE`: a write to a viewer
  that went would otherwise end the process, and the VM with it.
- A fresh disk's `/private/var/db/dslocal/nodes/Default` has no search bit
  (`drw-------`): nothing under it is visible from the host until
  `ensureDirectoryExecutable` runs.

## Moving to a new Lume release

1. Find the release tag (`lume-vX.Y.Z`) and its commit:
   `git ls-remote https://github.com/trycua/cua.git 'refs/tags/lume-vX.Y.Z*'`
   (for an annotated tag, the commit is the `^{}` line).
2. Check the license at that commit: the repository's `LICENSE.md` is MIT
   (Cua AI, Inc.), and nothing under `libs/lume` says otherwise (no license
   file of its own, no FSL). If that changed, stop and ask before building
   on it. Update `NOTICE` if Lume's notice changed.
3. Re-pin `UPSTREAM`: `UPSTREAM_TAG`, `UPSTREAM_COMMIT`, and `LUME_VERSION`
   (`libs/lume/VERSION` at that commit).
4. Rebase the patches: `am -3` them in a clone of the new tag (as in
   "Working on a patch"), resolve conflicts, and write each patch back.
5. Bump `MCOMP_REVISION` in `UPSTREAM` and `MCompVM.revision` in
   `patches/0002-mcomp-vm-name-and-version.patch` to the same number. The
   revision goes up by one with every release (a new Lume version or a
   change to a patch) and never resets, so every tag is unique.
6. `./build.sh --test`, then check the binary as above.
7. Update the version numbers in `README.md` (and here, in the examples).
8. `scripts/check-public.sh -a`: 0 findings.
9. Commit on a branch and open a pull request. Once it's merged, tag the
   merge commit on `main`, `git tag -a v<lume>-mcomp.<n> -m "mcomp-vm <lume>-mcomp.<n>"`,
   and push the tag.
10. Update metacomputer (next section).

## The release contract with metacomputer

metacomputer pins this repository in its `config/defaults.env`:
`MCOMP_VM_REPO`, `MCOMP_VM_TAG` and `MCOMP_VM_COMMIT`. Its installer clones
`MCOMP_VM_TAG`, refuses any commit other than `MCOMP_VM_COMMIT`, and runs
this repository's `install.sh`.

- After tagging here, open a pull request in metavert-io/metacomputer that
  updates both `MCOMP_VM_TAG` and `MCOMP_VM_COMMIT`. The commit is the
  tagged commit, `git rev-parse v<lume>-mcomp.<n>^{commit}`, not the
  annotated tag object. If the Lume version changed, say whether
  metacomputer's own Lume pins should move too.
- Never move or delete a pushed tag: every installer pinned to it would
  refuse the new commit. Fix forward with a new revision.
- metacomputer's macOS setup relies on `create --isolated-install`,
  `setup --no-boot` (`--admin-password-file`, `--overlay`,
  `--first-login-script` and the script's
  `/var/db/mcomp-vm/first-login.done`), `run --no-share-folders`,
  `run --setup-typing-socket` and `type --socket`. Runs that list the
  devices one by one need `--no-share-folders` to keep folders off.
- A macOS VM made with `--isolated-install` is stored with network "none":
  every run, including metacomputer's, must pass `--network`. Keep a run
  without it refused; never default it back to NAT.
- The typing channel is for setup only: keystrokes through it look like real
  hardware to macOS. Never expose it through `serve`, the MCP server or any
  other API, and never start a socket unless a run asks for one.
- The loopback live view: metacomputer runs macOS VMs with `run --vnc
  loopback --vnc-port PORT --vnc-password-file FILE` once `run --help` lists
  `--vnc-password-file` and `vnc-loopback-check` exits 0 (else with `--vnc
  disabled`), and its host agent relays a VM's live view only to a run whose
  command line has `run NAME`, `--vnc loopback` and `--vnc-port PORT`. Keep
  those words, the 127.0.0.1-only listener and the check's exit status. Never
  publish its password or URL (`lume ls`, the session file, logs, the guest).
- metacomputer relies on these, so keep them working: `BUILD_INFO`'s
  `upstream=lume-v<version> <commit>` line; `run --help` listing
  `--no-host-sharing`; `--version` output containing the Lume version
  (`0.7.2`); the wrapper `~/.local/bin/mcomp-vm` and the install folder
  `~/.local/share/mcomp-vm` with the binary named `lume` inside, and
  `BUILD_INFO`'s `version=<lume>-mcomp.<n>` line: metacomputer's installer
  treats an existing install as current only when that line matches its
  `MCOMP_VM_TAG` (and `run --help` lists `--no-host-sharing`), so every new
  revision replaces older installs.

## Naming

- The product, its command, repository, tags and packages are mcomp-vm.
  Never give any of them a Lume-based name: Cua's trademark policy asks a
  modified version to use another name.
- Saying what it's built from is fine: "metacomputer's build of Lume",
  "based on Lume", "Lume 0.7.2 plus patches". Keep "made by Metavert, not by
  Cua, and not endorsed by them" in the README, and don't use Cua's or
  Lume's logos.
- Lume's names in internals (`~/.lume`, `LUME_*`, the `lume` file name, the
  `Lume` Swift types, Lume's own messages that suggest `lume <command>`)
  stay: they're compatibility, not branding.

## Licensing

- MIT (`LICENSE`, Metavert LLC). Keep `NOTICE`, which carries Lume's MIT
  notice; Lume is © Cua AI, Inc.
- Never copy code from the FSL-licensed parts of trycua/cua: some crates
  under `libs/cua` are FSL-1.1-MIT. Patches touch `libs/lume` only.
- At every new pin, check that Lume itself (`libs/lume`) is still MIT (step 2
  above).

## Publishing

- Before every push, `scripts/check-public.sh -a` must report 0 findings.
  Run it on its own, not piped into `tail` or `grep`, and gate on its exit
  code. It also runs gitleaks when it's installed.
- Commit as jon@metavert.io (`git config user.email jon@metavert.io` in this
  repository).
- Telemetry stays off: the `mcomp-vm` wrapper that `install.sh` writes sets
  `LUME_TELEMETRY_ENABLED=0`, and `build.sh` sets it for its checks. Don't
  install a background service (LaunchAgent) either.
