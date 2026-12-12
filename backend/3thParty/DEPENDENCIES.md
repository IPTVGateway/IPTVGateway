# Third-party dependencies

## MARS-Curiosity (REST framework): git submodule

| | |
|---|---|
| Folder | `backend/3thParty/MARS` (git submodule, shallow) |
| Upstream | https://github.com/andrea-magni/MARS |
| Tag | <!--mars-tag-->v.2.1.0<!--/mars-tag--> |
| Commit | <!--mars-commit-->f8b5595726eee12eadb5c4f917382cf9c702ed7f<!--/mars-commit--> |
| Updated | <!--mars-date-->2026-11-29<!--/mars-date--> |
| Licence | MPL 2.0 (`MARS/LICENSE`) |

MARS has its own submodules. **delphi-jose-jwt** (JWT on Linux64) is required;
Delphi-Mocks is fetched too but not used.

| | |
|---|---|
| Folder | `backend/3thParty/MARS/ThirdParty/delphi-jose-jwt` |
| Upstream | https://github.com/paolo-rossi/delphi-jose-jwt |
| Commit | <!--jose-commit-->0c538d028532414db36ec2be6f6f832ee77adb55<!--/jose-commit--> |
| Licence | Apache 2.0 |

Search paths in the host `.dproj` files: `MARS\Source`,
`MARS\ThirdParty\mORMot2\src` plus `\core`, `\crypt` and `\lib` (JWT on Windows,
mORMot 2 since MARS 2.1.0; vendored in the MARS tree, no submodule), and
`MARS\ThirdParty\delphi-jose-jwt\Source` plus `\Common` and `\JOSE` (JWT on Linux).

### Getting it

```bash
git clone --recursive https://github.com/IPTVGateway/IPTVGateway.git
# already cloned without --recursive:
git submodule update --init --recursive --depth 1
```

The "Download ZIP" / release source archives on GitHub do **not** contain
submodules; use git. `deploy/docker/build.ps1` stops with this hint when the MARS
folder is empty.

### Upgrading

```powershell
powershell -File tools\update-mars.ps1 -Tag v.2.0.4
```

The script checks out the tag (MARS's submodules included), updates this file and
prints the release notes; read the **Upgrade notes**. Then clear the DCU folder,
build Win32 + Linux64, run the tests, and commit the new submodule pointer **on its
own** ("MARS 2.0.3 -> 2.0.4").

## TaurusTLS (TLS for Indy on OpenSSL 3): git submodule

| | |
|---|---|
| Folder | `backend/3thParty/TaurusTLS` (git submodule, shallow) |
| Upstream | https://github.com/JPeterMugaas/TaurusTLS |
| Tag | 1.1.0.59 |
| Commit | f4cc4e344d6aa4e2a44744193f6fc02af12306ec |
| Updated | 2026-11-28 |
| Licence | Modified BSD or MPL 1.1 (dual; `TaurusTLS/LICENSE.md`) |

Delphi 13's bundled Indy can only load OpenSSL 1.0.x, which no current Linux ships.
TaurusTLS is a drop-in Indy IOHandler for OpenSSL 3.x/4.x, used by the quality probe
and the stream relay (`IPTV.Source.Tls`). Search path (unit + include):
`TaurusTLS\Source` in the three host projects and the tests.

Runtime: Linux (Docker) uses the system's `libssl.so.3` / `libcrypto.so.3` (in the
image via libcurl4). The Windows hosts need `libssl-3.dll` and `libcrypto-3.dll`
(32-bit, for the Win32 builds) next to the exe; without them only https probes and
relays fail, everything else works.

Upgrade: `cd backend/3thParty/TaurusTLS`, `git fetch --depth 1 origin tag <tag>`,
`git checkout <tag>`, update this table, rebuild Win32 + Linux64, run the tests, and
commit the submodule pointer on its own.

## mvrCommon (shared code of the mvanrijnen projects): git submodule

| | |
|---|---|
| Folder | `backend/3thParty/mvrCommon` (git submodule, branch `stable`) |
| Upstream | https://github.com/mvanrijnen/mvrCommon |
| Branch | `stable` (no releases; the submodule pointer pins the commit) |
| Licence | MIT (`mvrCommon/LICENSE`) |

RTL-only shared units (`mvr.Core.*`, Win32/Win64/Linux64) and Windows units
(`mvr.Win.*`). Search paths: `mvrCommon\src\core` in all three host projects and the
tests, `mvrCommon\src\win` in the Windows hosts only (`IPTVPlayDev`,
`IPTVGateway_svc`). Catalogue: `mvrCommon/docs/units.md`.

Update: `git -C backend/3thParty/mvrCommon pull` (stays on `stable`), rebuild Win32 +
Linux64, run the tests, and commit the submodule pointer on its own. Changes to the
shared code are made in mvrCommon itself (its `CLAUDE.md`), never in this copy.

## Not vendored here

- **Indy, FireDAC, RTL**: part of RAD Studio 13.
- **Linux64 sysroot** (`deploy/linux-sysroot`): glibc link stubs for building the
  daemon without the RAD Studio Linux SDK.
