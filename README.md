# mcomp-vm

mcomp-vm is [Lume](https://github.com/trycua/cua/tree/main/libs/lume), Cua's
macOS VM runner on Apple's Virtualization framework, with additions that
keep a VM apart from your Mac:

- flags that leave out the devices connecting a VM to your Mac's clipboard,
  audio, Rosetta and folders, which the VM's window follows too;
- a macOS install and setup that never put the VM on a network you didn't
  choose, and a stored network mode, "none", that makes a run without
  `--network` fail instead of falling back to NAT;
- two setup helps, paste and typing, for a macOS VM's first approvals in a
  run with no VNC server;
- a live view of a VM's display on 127.0.0.1 only (`run --vnc loopback`),
  for your other devices through a tunnel, with a password from a file.

It's [metacomputer](https://github.com/metavert-io/metacomputer)'s build of
Lume, made by Metavert, not by Cua, and not endorsed by them. The name Lume
appears here only to say what mcomp-vm is built from.

## The sharing flags

Lume connects every VM to your Mac in four ways. mcomp-vm keeps that default
and adds a flag to leave out each one:

| Flag | Leaves out | What it shares |
| --- | --- | --- |
| `--no-share-clipboard` | the SPICE agent console port, Lume's clipboard sync, and the window's Copy and Paste | your Mac's clipboard, both ways |
| `--no-share-audio` | the virtio sound device | your Mac's speakers **and microphone** |
| `--no-share-rosetta` | the Rosetta directory share (Linux guests) | Apple's Rosetta translator |
| `--no-share-folders` | the window's Share Folder and file drops, and the macOS live-share device they use | folders and files you pick while the VM runs |
| `--no-host-sharing` | all four | |

```bash
mcomp-vm run my-vm --no-host-sharing          # isolated from the host
mcomp-vm run my-vm --no-share-clipboard       # just no clipboard sharing
mcomp-vm run my-vm                            # Lume's defaults: all four shared
```

**Why.** Inside a guest, any process with root can start a SPICE agent and
read or set your Mac's clipboard, or open the sound device and listen to the
microphone. A guest that runs untrusted software (a browser, downloads, an
AI agent's tasks) shouldn't have those paths at all. metacomputer runs its
VMs with all four off unless the user turns one on.

The VM window (`--display native`) follows the flags:

- Without clipboard sharing, no clipboard sync starts, and the window's Copy
  and Paste refuse and say why. Command-C and Command-V then go to the guest,
  as on any Mac. `--clipboard` (Lume's SSH clipboard sync) can't be combined
  with `--no-share-clipboard`.
- Without folder sharing, a macOS VM gets no live-share device, and the
  window's Share Folder and file drops refuse. Folders you name with
  `--shared-dir` are shared either way.
- Lume's clipboard sync reaches a guest over SSH at its address in vmnet's
  DHCP leases, so it doesn't start for a guest behind a network gateway
  (`--network gateway:...`), which isn't in them.

Listing devices one by one? Add `--no-share-folders`: unlike
`--no-host-sharing`, the three older flags leave folder sharing on.

A VM suspended with different devices can't resume from that saved state,
so it boots instead.

## macOS without NAT

Lume's `create --os macos --unattended` runs the installer with the VM's
stored network (NAT), your Mac's audio and the clipboard, then boots the VM
twice on that network to finish setup. mcomp-vm can do both steps without a
network:

```bash
mcomp-vm create my-mac --os macos --ipsw ./restore.ipsw --isolated-install
# Boot it once, on a network you choose, to its first setup screen, then stop it.
mcomp-vm setup my-mac --no-boot --admin-password-file ./admin-password \
  --overlay ./overlay --first-login-script ./first-login.sh
# Boot it again. At the admin's first login, before anything else, run the script as root:
{ cat ./admin-password; echo; cat ./first-login.sh; } | ssh lume@my-mac 'sudo -S -p "" /bin/sh -s'
```

- **`create --isolated-install`**: the installer VM has no network device and
  shares nothing with your Mac (no audio, clipboard or folder devices). It
  stores network "none" (below) and can't be combined with `--unattended`.
- **`setup --no-boot`**: Lume's offline patch only, so the VM isn't booted.
  - The setup admin (`lume`, uid 501) gets your password, from standard input
    (`--admin-password-stdin`, not echoed at a terminal) or from a file only
    you can read (`--admin-password-file`, mode 0600 or 0400). Never from the
    command line, the environment or Lume's default.
  - `--overlay DIR` copies a folder's files into the VM's Data volume at the
    same paths: for example an SSH host key, a file in
    `private/etc/ssh/sshd_config.d/` and key lists.
    - They're installed owned by root, with their modes; folders the VM
      didn't have get the overlay folder's mode.
    - The overlay folder and every folder in it must be yours and not
      writable by group or others.
    - Symbolic links, setuid files, files others can write and anything in
      the homes (`Users/`, in any case) are refused.
    - It's all read before the VM's disk is touched, through checked file
      descriptors, so nothing can be swapped in after the checks.
  - It never writes through a symbolic link on the VM's disk.
  - The VM must have booted once first: macOS makes its first-boot state then,
    the admin group among it.
- **File owners, at the first login.** Your Mac mounts the VM's disk with
  file owners ignored, so the files written there belong to "unknown", which
  macOS shows every user but root as their own. Until that's fixed, any user
  in the VM could read the admin's autologin password in `/etc/kcpassword`.
  - Nothing in the VM runs a file written this way as root by itself: launchd
    refuses a job that isn't root's, and macOS 27.2.1 ran no login hook in
    our tests.
  - So `--first-login-script PATH` (required with `--no-boot`) writes a
    script on your Mac, with each file's path and owner in it (root, or the
    admin in its home).
  - Run it as root in the VM at the admin's first login, before anything
    else, as in the example. It also updates the Recovery environment's user
    list. `/var/db/mcomp-vm/first-login.done` in the VM records the result.
  - Each path goes into the script before it's written, with the folders on
    the way, and the script is rewritten after each one. A run that fails
    partway still leaves a script that covers what it wrote.
  - The script changes only what is still at uid 99, i.e. what your Mac
    made, so folders macOS made keep their owners.
  - Running `--no-boot` again before that first login, after a failure or
    not? Give it the same script path: the script keeps its earlier entries.
  - It leaves the admin's Desktop, Documents and Downloads for macOS to make:
    they're privacy-protected, so not even root over SSH could give them an
    owner afterwards.

Without these flags, `create` and `setup` behave as Lume's do.

### No stored network: "none"

A VM's stored network is what `run` uses when it isn't given `--network`:
NAT, unless you chose otherwise at `create`. Forget `--network` once and an
isolated VM is on NAT. Network "none" makes that fail closed:

```bash
mcomp-vm create my-vm --network none          # or: mcomp-vm set my-vm --network none
mcomp-vm run my-vm                            # refused: "... add --network gateway:<socket path> ..."
mcomp-vm run my-vm --network gateway:/path/to/net.sock   # runs
```

- `create --network none` and `set NAME --network none` store it;
  `create --isolated-install` stores it too. `set --network nat` (or
  `bridged`) changes it back. `set --network` needs the VM stopped: it
  takes the run lock, whatever network the VM is on. Gateway networking is
  per run, never stored.
- A run of such a VM without `--network` is refused before anything starts.
  `run --network none` is refused too: "none" is stored, not run.
- Other VMs are unchanged.

## Setup help: paste and typing

Approving a macOS VM's privacy prompts takes an admin's password, typed in
the VM's window. With `--vnc disabled` a run opens no network listener, and
Lume's own paste can't work: it puts your Mac's clipboard on the VM's
pasteboard over SSH, then sends Command-V through its VNC connection. Two
helps work without either.

**Paste.** In a run with no VNC server, the window's Paste (its toolbar,
Edit menu, or Command-V in the window) types the clipboard's text with the
window's own keyboard: one line of printable ASCII, on a US keyboard layout,
up to 512 characters. Nothing goes onto the VM's pasteboard. It needs
clipboard sharing, which is on by default (`--share-clipboard`).

**Typing channel.**

```bash
mcomp-vm run my-mac --display native --vnc disabled \
  --setup-typing-socket ~/.lume/my-mac/setup-typing.sock
mcomp-vm type --socket ~/.lume/my-mac/setup-typing.sock < ./admin-password
```

- The socket exists only when the run is given `--setup-typing-socket`. It's
  an owner-only (0600) Unix socket in the VM's directory. The run checks the
  user of every connection and removes the socket when it ends.
- `type` reads the text from standard input, never the command line, and
  doesn't echo it at a terminal. Neither side logs it.
- It types letters, digits and hyphens (a typeable password) on a US layout
  and refuses anything else. It refuses when the VM's window isn't open.

Both helps refuse while Caps Lock is on or a modifier key is held on your
Mac. They check again before every character, so if either changes while
typing, typing stops at once and says how far it got (never what). The VM
must use a US (or ABC) keyboard layout.

**Setup only, and why.** These keystrokes reach the VM as its own USB
keyboard, which macOS can't tell from real hardware. Whatever can type
through them can answer the VM's privacy and password prompts, the very
approvals those prompts exist for. So they're for setting a VM up, by its
owner:

- metacomputer decides when a run gets the typing channel, and never offers
  it to agents while they use the VM;
- don't leave it on in everyday runs, and don't give the socket to programs
  that run in or drive the VM.

## The loopback live view

```bash
mcomp-vm run my-mac --display none --vnc loopback --vnc-port 5977 \
  --vnc-password-file ~/.lume/my-mac/vnc-pass        # mode 0600; 6-64 printable characters, no spaces
open vnc://127.0.0.1:5977                            # or: ssh -L 5977:127.0.0.1:5977 this-mac, from another device
```

`--vnc loopback` is `--vnc disabled` in every respect (no URL or password
published, logged or written to the guest, no `lume-config` share, no SSH to
the guest, Paste types into the window), plus one VNC server for the VM's
display that listens on **127.0.0.1 only**, at `--vnc-port` (1024-65535),
with the password read once, at the start, from `--vnc-password-file` (a file
of yours only you can read: never the command line). It works headless
(`--display none`) or beside the window (`--display native`); `--display vnc`,
`--vnc-password` and a password file without `loopback` are refused. `lume
serve` and its MCP tool refuse `loopback` (its password comes from a file).
VNC's own authentication uses the password's first 8 characters and doesn't
encrypt: keep the port on loopback and reach it through SSH or a tunnel you
choose.

**It uses a private Apple API.** No public API serves a VM's display; this is
Virtualization.framework's own VNC server, `_VZVNCServer` (the class Lume's
`--vnc enabled` uses). No viewer talks to it, though: the run's **front door**
is the one listener on `127.0.0.1:PORT`. It does the VNC handshake and
authentication itself (DES through CommonCrypto), and only for a viewer that
gave the password and sent its ClientInit does it connect to Apple's server,
do that whole handshake itself (with a password of the server's own, made for
the run, that never leaves the process) through ServerInit, send the server a
SetEncodings with DesktopSize, and then relay: the server's bytes as they are,
the viewer's message by message, each whole, DesktopSize added to every
SetEncodings, and any message type it doesn't know (RFB 3.8's and the common
extensions' are known; a clipboard text's length is taken as unsigned, 1 MB at
most, so the extended clipboard's negative lengths are refused too) ending
that viewer's connection. It speaks RFB 3.3, 3.7 and 3.8 to viewers, takes
eight at once and gives each 10 s to authenticate. A handshake with Apple's
server that can't be finished (no answer in 60 s, a reply it doesn't take) is
never closed halfway, since that's what traps the server on the next
connection: that connection is kept open until the live view stops, and from
then on every viewer is turned away (the VM runs on; the next run has a live
view again).

The front door's port is taken first (bound and listening), so Apple's
server, started on a free port after it, can't be given that one.

Apple's server has no bind address: started as Lume starts it, it listens on
every interface. So the run starts it on a free port, inside its guards, before
the VM starts (given the VM's object, as Lume gives it, with nothing to show
yet), and starts the VM only once they hold. A VM with a saved state (`lume
suspend`) runs as soon as it resumes, so its run does all of these checks first,
with no VM, before the state is used (a run that can't serve the live view fails
there, the state kept); once it has resumed, a live view that can't start then
is logged, and the VM isn't stopped for it.

1. **The private classes and methods** it calls are looked up first, with the
   Objective-C runtime (a call to one that's gone would end the process).
2. **The loopback guard**, `libmcomp-vnc-loopback.dylib` beside the binary
   (built by `build.sh` from `libs/lume/mcomp/vnc-loopback-guard.c` and linked
   so dyld loads it at launch), interposes Network.framework's
   `nw_parameters_set_local_endpoint`, `nw_listener_create` and
   `nw_listener_create_with_port`. Armed for the live view's whole life, from
   its start until it stops, a listener's local address, unless it's a loopback
   one, becomes 127.0.0.1 with the same port, so a listener the server makes
   again later (after a network change, say) is held the same way; the first
   call's wildcard addresses are rewritten only around the server's start
   (parameters are set that way for outgoing connections too). The run checks
   that the interposer takes effect (a wildcard address set and read back)
   before it arms it.
3. **The connection filter**: the same library interposes
   `nw_listener_set_new_connection_handler` and wraps the handler of every
   listener made while it was armed (kept, retained, until the live view stops:
   32 at most, one more refused and the run failed). A connection reaches
   Apple's server only
   when it comes from 127.0.0.1 and from a source port the front door listed
   for it just before connecting (each listed once, for 10 s); any other is
   cancelled before the server's code sees it. So no other program on this Mac
   can talk to Apple's server, and nothing can leave it a half-finished
   handshake. The run checks the handler was wrapped, and that a connection
   it didn't list is closed with nothing sent.
4. **The listeners are read back** from the kernel (libproc): every one the
   run holds on 127.0.0.1 or ::1, the front door's and the server's among
   them, and none other new since the start began (one the filter might not
   cover). Anything else stops everything and the run, before the VM starts.
   While the live view lives, they're read back every 5 s: one off loopback
   stops the live view (the VM runs on), saying so.

While armed, the guard acts on every Network.framework listener of the
process, not only Apple's server's: in a `--vnc loopback` run there is no other
(Lume's own VNC server is off, `serve` refuses loopback and uses SwiftNIO, the
vsock forwarder and the front door use plain sockets). Every call while it's
disarmed, and every other Network.framework call, goes through unchanged.

**If Apple changes them:** a missing class or method refuses before anything is
made. A change in how the server binds or takes connections that the guard
doesn't see is stopped by these checks, and the run fails, saying why: for
that moment a listener on another address could have existed, behind a
password nobody has and showing nothing (no VM attached yet). That's why
metacomputer runs the check below first. (Network.framework refuses a listener
on a port another socket has bound, so the port can't be held on every address
beforehand.)

**Why the front door.** Apple's server traps (ending the run's process, and the
VM with it, as a power cut) in cases seen here when viewers reached it
directly: a viewer whose SetEncodings leaves out DesktopSize (-223), and a
connection that comes after another one went away before finishing its
handshake, which needed no password (any program on this Mac, or a web page's
request to 127.0.0.1, could stop the VM that way). Behind the front door
neither reaches it. Tested live on a macOS VM: a connection opened and
closed, an HTTP request (curl), a wrong password, a viewer sending raw-only
encodings, a drop mid-handshake then a viewer, two viewers at once, a viewer
killed mid-session then another, and another program connecting to Apple's
server's own port; the VM ran through all of them, and its pixels still came.

**What still doesn't hold:** a viewer that can't handle a DesktopSize
rectangle (which the server may now always send) can drop: the VM doesn't. A
program on this Mac can keep the front door's eight places busy and keep
viewers out for as long as it does (the live view, not the VM). Apple's server
still has its traps; the front door and the filter keep everything that set
them off away from it. VNC's authentication is weak and doesn't encrypt.

`mcomp-vm vnc-loopback-check` (not in the help) starts the live view as a run
does, with no VM, on a free port and a throwaway password; has a wrong
password turned away; checks that this Mac's other IPv4 addresses reach
neither port (a connection made at all counts as reached; refused, or dropped
by a firewall, doesn't); checks that a listener made after the start is held
to 127.0.0.1 and filtered too; and last takes a viewer through the front door
to Apple's server's ServerInit and exits with it still connected (with no VM,
Apple's server crashes a while after a viewer leaves: seen within 90 s, never
with one still there). metacomputer runs it before every start and, when it
fails, runs the VM without a live view.
`./build.sh --test` runs it too.

## Install

Needs an Apple-silicon Mac, git, and Swift (Apple's Command Line Tools:
`xcode-select --install`).

```bash
git clone https://github.com/metavert-io/metacomputer-vm.git
cd metacomputer-vm
./install.sh            # builds (about two minutes) and installs ~/.local/bin/mcomp-vm
```

It installs as its own command, `mcomp-vm`, next to any standard `lume`;
both use the same VM storage (`~/.lume`). The `mcomp-vm` command turns
Lume's telemetry off, and no background service is installed.
`./install.sh --uninstall` removes it and leaves your VMs alone.

You don't need these steps for metacomputer: its installer installs mcomp-vm
automatically, from a pinned tag of this repository.

Everything else is Lume's: the other commands, the `serve` API, the VM
storage in `~/.lume`, the settings file and the `LUME_*` environment
variables. Only the name and version it shows are its own (the help banner,
usage lines, `--version` and the VM window's title).

## How it's made

This repository holds no copy of Lume, only:

| File | Contents |
| --- | --- |
| `UPSTREAM` | the Lume release it builds from (tag and exact commit) and mcomp-vm's revision |
| `patches/` | the changes, as readable patches, each with unit tests |
| `build.sh` | clones that tag, refuses any other commit, applies the patches, runs `swift build`, signs, and checks the result |

The patches:

- `0001-run-host-sharing-flags.patch`: `--no-share-clipboard`,
  `--no-share-audio`, `--no-share-rosetta` and `--no-host-sharing`.
- `0002-mcomp-vm-name-and-version.patch`: the name and version the binary
  shows (`mcomp-vm` and `0.7.2-mcomp.4`), with no change to its storage,
  settings, environment variables or API.
- `0003-native-window-honours-sharing-flags.patch`: `--no-share-folders`,
  and the VM window following the sharing flags.
- `0004-macos-isolated-install-and-no-boot-setup.patch`:
  `create --isolated-install` and `setup --no-boot`.
- `0005-setup-help-paste-and-typing.patch`: Paste with VNC off,
  `--setup-typing-socket` and `type`.
- `0006-network-none-fails-closed.patch`: network "none"
  (`create --network none`, `set --network`, and `--isolated-install`).
- `0007-loopback-live-view.patch`: `run --vnc loopback`, `--vnc-password-file`,
  its front door, the loopback guard's source and the hidden
  `vnc-loopback-check`.
- `0008-json-output-log-lines-to-stderr.patch`: `ls` and `get` with
  `--format json` keep stdout for the JSON (log lines, such as a stale session
  marker cleaned up, go to stderr).

The binary is signed locally (ad hoc) with Lume's own virtualization
entitlement, the way Lume's `install-local.sh` builds it; the loopback guard
library beside it is signed ad hoc too.

## Versions

A version is the Lume version, then `-mcomp.` and mcomp-vm's revision:
**0.7.2-mcomp.4** is Lume 0.7.2 with this repository's eight patches, tagged
`v0.7.2-mcomp.4`. The revision goes up with every release.

`mcomp-vm --version` prints the version. `BUILD_INFO` in the install folder
(`~/.local/share/mcomp-vm`) records it, with the Lume tag and commit and a
checksum of each patch and of the loopback guard library.

## License

MIT ([LICENSE](LICENSE)): the patches and scripts are © Metavert LLC. Lume
is © Cua AI, Inc., under the MIT license in [NOTICE](NOTICE).
