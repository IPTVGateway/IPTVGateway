# Changelog

All notable changes to IPTV Gateway. Released versions are also on the
[GitHub releases](https://github.com/IPTVGateway/IPTVGateway/releases) page.

## [Unreleased]

### Added
- **MCP server for AI agents** (Settings → *MCP server (AI agents)*, off by default): an
  AI assistant such as Claude can read the gateway over the Model Context Protocol at
  `/mcp` on the normal port: status, sources and their last refresh, catalog search, new
  counts, bouquets with their groups and channels, the TV guide of a channel, *what's on*
  per bouquet, and the log. **Read-only**: it cannot change anything, and provider URLs,
  passwords and box logins never appear in its answers. Access needs a token made in
  Settings (`Authorization: Bearer <token>`, shown once together with the
  `claude mcp add` command); wrong tokens count towards the failed-login lockout.

### Changed
- **MARS-Curiosity 2.1.0** (was 2.0.3): the REST framework's security release (request
  size limit, malformed URLs and cookies answered 400, a `Host` header can no longer
  change the routed path, JWT and rate-limit hardening) and the MCP support used above.
  Its JWT backend on Windows moved to mORMot 2.
- **Shared code from mvrCommon** (the common library of the author's projects, a git
  submodule like MARS): the failed-login lockout, address checks, random tokens, the
  update check's version handling, the Log tab's memory, the atomic `config.json` save
  and the worker thread now use the shared units. No visible change; `config.json` is
  now written as UTF-8 without a BOM (older files still load). GitHub issues #3 to #9.
- **Windows Service log rotates**: `Logs\iptvgateway-svc.log` under ProgramData no longer grows
  forever; at 5 MB it moves to `iptvgateway-svc.1.log` (3 old files kept). Lines now carry a level,
  and a failed start logs its call stack (module+offset; the build writes a `.map` to look it up).

## [1.2.44] - 2026-11-28

Stream proxy per bouquet, https in the quality probe and the relay, and M3U sources in the catalog.

### Added
- **Stream proxy per bouquet** (Settings → Output lists → *Stream proxy*): **Off**
  (default, the provider's own URLs), **Always** (relayed), or **Direct, and relayed with
  a second login**: the same bouquet answers its normal login with the provider's URLs and
  a separate proxy username/password with relay URLs, e.g. at home and away from home.
  The relay starts by itself when a bouquet needs it. The global proxy switch still
  relays every bouquet. The proxy hints now suggest Plex or Jellyfin for watching away
  from home.

### Fixed
- **Quality probe and stream relay failed on https sources** with "Could not load SSL
  library" (GitHub #2): Delphi's bundled Indy only loads OpenSSL 1.0.x, the Docker image
  ships OpenSSL 3. Both now use TaurusTLS (OpenSSL 3, TLS 1.2/1.3; new git submodule in
  `backend/3thParty`). Ingest and EPG were not affected. On Windows the hosts need
  `libssl-3.dll` / `libcrypto-3.dll` next to the exe for https probes and relays.
- **M3U sources showed no channels in the catalog** ("No groups match"): the M3U reader
  never created the groups. Each `group-title` (per content type) is now a group;
  channels without one go into **Ungrouped**. Existing M3U sources get their groups on
  the next refresh.

## [1.2.43] - 2026-11-21

Save a bouquet as one file, plus a documentation website.

### Added
- **Save a bouquet as one file:** a new **⬇ .zip** button in the Bouquet panel downloads
  the bouquet's playlist and its XMLTV guide together (`<bouquet>.m3u` + `<bouquet>.xml`,
  `GET /api/lists/{id}/export.zip`, behind the same short-lived download token as the
  `.m3u` and EPG downloads).
- GitHub issue forms: a bug report (version, platform, area, Log-tab lines and a
  required "no credentials" check) and a feature request; links to the guides.
- Support thread on the Unraid forum; the Unraid template's Support link and the
  CA profile's Forum link now point to it (GitHub stays the project page).
- Documentation website (MkDocs Material on GitHub Pages,
  https://iptvgateway.github.io/IPTVGateway/): home page, getting started, user guide
  and changelog, rebuilt by the `docs` workflow on every docs change on `main`.
  Linked from the README, the Unraid template (`ReadMe` + Overview), the compose file,
  the issue chooser and the image label `org.opencontainers.image.documentation`.

## [1.2.42] - 2026-11-15

The web app now tells you when a newer version is out.

### Added
- **Update notice.** Once a day the service checks whether a newer version has been
  released and then shows "Update: v…" in the header of the web app, linking to the
  release notes. It downloads a tiny `version.json` file of the latest GitHub release;
  nothing about your setup is sent (GitHub only sees the IP address, as with a
  `docker pull`). A restart does not check again within the day. Switch it off in
  Settings → "Updates" (or `"updateCheck": false` in `config.json`). `GET /api/update`
  returns what the check found.
- Every release now carries `version.json` as a release asset (written by
  `deploy/docker/build.ps1`).

## [1.2.41] - 2026-11-14

Security and robustness release from two rounds of bug and security hunting. Without an
admin password the admin part now only answers your local network; secrets are no
longer sent to the browser; the stream relay, the login lockout and request handling
are hardened; and many smaller bugs are fixed.

### Security
- **Without an admin password, the admin part (web app and API) only answers your local
  network.** Clients are checked by address (through `trustedProxies` behind a reverse
  proxy) and by host name: an IP address, `localhost`, a name without a dot, or one
  ending in `.local`, `.lan`, `.home`, `.box` (e.g. `fritz.box`), `.localdomain`,
  `.home.arpa`, `.internal`, `.ts.net` (Tailscale) or `.myunraid.net`, plus the host of
  `publicBaseUrl`. This stops access from the internet when the port is forwarded, and
  DNS rebinding from a malicious website. Add other names to the new `allowedHosts` list
  in config.json, or set an admin password. A settings change or import that would lock
  you out is refused / keeps your current host.
- **Plex/HDHomeRun endpoints answer only your local network by default** (Tailscale
  addresses count as local). They have no login and hand out the bouquet's box login
  (and, without the relay, provider URLs). With "Allowed media clients" empty, only
  private/local addresses get an answer; a filled list works as before. Behind a reverse
  proxy the real client from `trustedProxies` is checked. The same host-name rule now
  protects these endpoints and login-free box requests; boxes without a login that use a
  public DNS name need it as the `publicBaseUrl` host or in `allowedHosts`.
- **Provider passwords, the Plex token, mirror account passwords and secrets in source /
  EPG URLs are no longer sent to the browser.** Passwords show as "(unchanged)"; URL
  secrets as `***` (saved back unchanged). Leaving a field empty keeps the stored value;
  only "clear" removes it ("will be removed on save", with undo). Settings export/import
  still contain everything (it is a backup). Box logins of the bouquets stay visible.
- **Download links (.m3u / EPG) use a random token bound to that one file and valid for
  60 seconds** instead of the admin password in the URL. `?pw=` is no longer accepted.
- **Admin requests are authenticated before their body is read and parsed**; bodies are
  capped at 1 MB (64 MB for the settings import), chunked uploads get 411, very deeply
  nested JSON is refused, and slow clients time out after 30 seconds.
- **Failed-login lockout:** a fake warm-up header no longer bypasses it; a request
  without a real login (also `username=-`) no longer resets the counter; behind a reverse
  proxy the real client is taken from X-Forwarded-For (all header lines, right to left);
  IPv6 clients count per /64; a flood of new addresses can no longer wipe active lockouts.
- **Relay:** never connects to this machine itself; reaches LAN addresses only for a
  provider whose configured server is on the LAN, checked against the address actually
  connected to on every hop (redirects included); refuses request bodies; catch-up
  requests only accept a numeric id with `.ts` / `.m3u8` (HLS catch-up is redirected);
  portal paths on the relay port are redirected to the `publicBaseUrl` address.
- **The HDHomeRun discovery responder (SSDP) only answers the local network.**
- **Logs hide provider credentials** in short Xtream-style URLs
  (`http://host:port/USER/PASS/123.ts`) and in error messages.
- IP addresses written with leading zeros are no longer treated as addresses; proxy
  redirect URLs are built from the resolved channel id; series episode links escape odd
  characters from the provider.

### Fixed
- **A single malformed character in a provider's playlist or guide made the whole
  refresh of that source fail** ("No mapping for the Unicode character"). It now shows
  as a replacement character.
- **The relay dropped a paused movie or episode after 30 seconds** (introduced during
  this round): the timeout for a box that stops reading is 30 s for live channels and
  10 minutes for movies, series and catch-up.
- **The first refresh after an upgrade emptied the extra EPG guides** (introduced during
  this round). A changed extra EPG URL keeps its guide until the new one has
  downloaded (emptied if that fails); removed URLs disappear immediately.
- **Simultaneous settings saves could interfere**, and a failed media-server change is
  now fully rolled back.
- **Catalog:** the "Mark all as seen" bar refreshes with the sources and never shows the
  previous source's counts; a failed page stays on the requested page with its error; a
  search typed right after clearing no longer brings back the old term.
- **Bouquet exports are buttons** (no 401 from a middle-click / new tab).
- **The web app explains a refused admin API** (no admin password / host not allowed) on
  a full page, and shows 413/411/400 errors readably.
- **Mirror bouquets:** after saving only the provider accounts the editor reloads them.
- **Media Servers:** "Rescan Plex" / "Set up in Plex" follow the saved Plex settings and
  ask to save first; the allowed-clients hint now says an empty list means local network.
- **Importing settings restores the Plex bouquet by its id** (two bouquets with the same
  name no longer get mixed up).
- **The Docker build rebuilds the web app** when `frontend\dist` is older than its
  sources, so an outdated web app can't end up in the image.
- **Changing the relay port to a port that is in use stopped the running relay.** The
  relay keeps running and the setting is refused with "Port N is in use".
- **Saving settings is all-or-nothing when the Plex relay can't start**: a clear 400
  instead of settings that were half applied.
- **Proxy mode with "Live always as HLS"** sent M3U-source and radio streams straight to
  the provider; they now go through the relay when they have no HLS form.
- **Saving a mirror bouquet could wipe its provider accounts** when they were still
  loading or failed to load.
- **Catalog: after deleting the group picked as "Add to" target**, added channels got
  lost in the bouquet; they now go to the upstream group.
- **Settings import mixed up groups, providers or bouquets that share a name** (e.g. a
  Live and a Movies group both called "Kids"). Exports now carry the original ids;
  older export files still import by name. `allowedHosts` is restored too.
- **A double quote typed in a source's filter or strip rules** was removed on every
  restart.
- **Plex discovery (SSDP)** advertises the new address right after `publicBaseUrl`
  changes.
- **Removing or reordering extra EPG sources** could leave a channel with another
  source's old guide.
- **Restarting the service shortly after the daily refresh** started a second full
  refresh that day.
- **Relay port:** boxes that call player_api.php / xmltv.php / get.php on the relay port
  are redirected to the API port. `server_info` now carries `timestamp_now` and
  `time_now`, like real Xtream panels.
- Box requests for unsupported containers (e.g. `/live/…/123.mp4`) get the provider's
  own container instead of a rewritten URL.
- Removing duplicate channels keeps the copy from an active provider, not one from a
  disabled provider or content type.
- Turning a bouquet on or off, changing what it mirrors or a mirror's provider account
  now also shows the "Plex rescan" reminder.
- The catalog's "new" counters no longer include channels and groups the source's
  filters hide.
- The catalog API returns 400 for an unknown content type instead of silently using Live.
- EPG view: shows channels matched to an extra EPG source by name (labelled with the
  channel name), every channel when two overrides share one provider guide id, and the
  names, logos and order of a mirror bouquet.
- Bouquet panel: new sources show up straight away in "Replace by provider", in source
  names and in "Suggest EPG-ids".
- Catalog: a page that fails to load no longer leaves the previous rows and selection;
  "← Back to groups" also works from a search.
- Sources: clicking several content-type switches quickly no longer undoes earlier
  clicks.
- Quality probe: "Stop" marks the channel being measured as stopped.
- Small memory leaks when a database read fails.

## [1.2.40] - 2026-11-14

Catalog: "Only new" keeps groups with new channels, a "+N new" badge per group and
"Mark all as seen".

### Added
- **Catalog: "Mark all as seen"**. The groups view shows how many groups and channels
  are new for the picked source (or all sources) and type, with one button that marks
  them all as seen after a confirmation with the counts. The search and prefix filters
  don't narrow it.
- **Catalog: "+N new" per group**. A group that is not new itself but holds new
  channels shows how many. Marking a group as seen (✓) now also marks its new channels
  as seen.

### Fixed
- **Catalog "Only new" dropped groups with new channels.** It only showed groups that
  were new themselves, so an existing group that got new channels disappeared. It now
  also shows every group that holds at least one new channel.

## [1.2.39] - 2026-11-14

Mirror bouquets, "Set up in Plex", a smarter "Refresh Plex" and a quality filter for
replacing channels.

### Added
- **"Set up in Plex"** (Media Servers tab): the gateway sets itself up in Plex Live TV &
  DVR through the Plex API. It registers the HDHomeRun tuner, creates a DVR with the
  gateway's XMLTV guide, maps every channel to its guide entry and reloads the guide.
  A tuner or DVR Plex already has is re-used, so it can be run again after bouquet
  changes. Needs the HDHomeRun tuner enabled, plus the Plex server URL and token.
  Plex doesn't document this API, so the calls follow what other tuner projects use.
- **Replace channels (⎘±): "Only replace channels with quality"**. Optionally limit the
  swap to the channels that have one quality now, for example only the RAW channels by
  HD. Works for both "by quality" and "by provider". Channels of other qualities are left
  as they are; the review step says how many.
- **Mirror bouquets** (Settings → Bouquets → "Mirror of"). A mirror always shows the
  live content of another bouquet: same groups, channels, order, names, numbers, logos
  and EPG. It is read-only, but has its own name, box login and on/off switch. For each
  source it can use another account at the same provider: server URL, username and
  password, where empty means the source's own value. Only playback uses that account
  (live, movies, episodes and catch-up, in redirect and relay mode, failover included).
  The catalog, EPG and VOD/series info keep the source's account. So two boxes can
  watch the same bouquet without sharing one provider connection. One level only: a
  mirror can't mirror another mirror. A bouquet with mirrors can't be deleted until the
  mirrors are gone. Settings export and import carry mirrors and their credentials.

### Changed
- **"↻ Refresh Plex"** (toolbar) only lights up when the lineup Plex sees changed: the
  Plex bouquet, or a channel in it (added, removed, renumbered, renamed or moved to
  another guide id). Changes to other bouquets, or to channels the media-server group
  filter leaves out, no longer turn it on. With the HDHomeRun tuner, refreshing now also
  updates the channel mapping in Plex, so new channels really show up there. Without a
  Plex server or token it opens the Media Servers tab.

## [1.2.38] - 2026-11-14

Third bug hunt (five separate runs). The big code-style pass of 1.2.36 was checked
rename by rename: no regressions.

### Fixed
- **Cyrillic playlists and guides** (Windows-1251, e.g. RU/UA panels) are decoded
  correctly again. 1.2.36 counted the ASCII of tags and URLs and took them for
  Western text.
- A UTF-8 guide with a single invalid byte is no longer decoded as Western text
  from start to end.
- **Login lockout:**
  - The web app no longer locks itself out. After a 401 it forgets the stale password,
    so background polls stop counting as failed logins.
  - A lockout shows the login screen with a countdown.
  - One good login clears the counter.
  - Admin and boxes are counted separately.
  - Behind a reverse proxy, list it under `trustedProxies` in `config.json` to count
    per real client.
  - The lockout timer ignores daylight-saving changes.
  - The server's own warm-up and a box logging in while the service starts no longer
    count. During startup boxes get 503 instead of "wrong password".
- **Settings:**
  - Saving no longer fails when `config.json` holds an EPG day count above 31.
  - All values are checked before anything is saved.
  - An import is checked before the store is replaced, and a relay that can't bind
    becomes a warning.
- A refresh that finishes after its source was deleted (or replaced by an import) no
  longer leaves channels and guide data behind. Such leftovers are removed on start.
- A stream that is now recognised as another content type keeps its place also when
  the same provider id exists under two types.
- **Container:**
  - When the data folder can't be handed to `PUID:PGID` (SMB/NFS share, read-only),
    the container says so and runs as root instead of restarting forever.
  - TLS keys or a database outside the volume must be readable by that user (or set
    `PUID=0`). Ports below 1024 need `PUID=0`.
- **Shutdown:**
  - It stays within the stop budget (no double wait).
  - A refresh or background job that still hangs is left alone instead of freed under it.
  - Closing the console window on Windows stops cleanly.
- **Proxy mode:** an M3U channel that is HLS (`.m3u8`) is redirected to the provider
  instead of relayed as bytes (also for HEAD), and HLS sources are no longer used as
  failover.
- **Plex:** the tuner and lineup addresses follow the port and scheme of the public base
  URL (Docker port mapping).
- **Bouquet logins:** a `+` in a bouquet password works on the web port too.
- **EPG:**
  - Two channels whose tvg-ids differ only in upper/lower case both get their guide.
  - The box's "now/next" is in time order.
  - `channel_id` matches the guide.
  - A self-closing `<channel/>` no longer hides the next channel.
  - A duplicate programme without an end time gets one.
- **Downloads:** a download stuck in a redirect loop fails instead of storing the
  redirect page.
- **Daily refresh:** a refresh at 02:00 also runs on the spring daylight-saving day.
- **M3U credential swap:** a recovered M3U password with `%`-escapes keeps
  credential-swap ids stable.
- **Movie and series info:** no longer passes the provider's `direct_source` (with its
  login) to boxes.
- **Windows Service:** recovers an interrupted settings save.
- **VCL dev host:** the proxy switch no longer turns failover off.
- **Web app:**
  - Confirming "empty group" or a list message no longer carries over to another
    bouquet.
  - A failed bouquet switch no longer shows the previous bouquet.
  - Catalog paging stays in range.
  - The prefix filter works in the groups view.
  - QHD and 2K can be picked.
  - The EPG view reloads its channel names.
  - The limits match the server (EPG days up to 366, Plex tuners up to 100).

## [1.2.37] - 2026-11-14

Hardening release.

### Security
- **The container no longer runs as root.** It starts as `PUID`:`PGID` (default
  `99:100`, Unraid's `nobody:users`); on start the data folder is handed to that
  user, so existing installs keep working. `PUID=0` keeps the old behaviour.
- **Failed logins are rate limited** per client IP: after 10 failures within
  5 minutes that IP gets HTTP 429 for 5 minutes. This covers the admin password and
  bouquet logins on `player_api`, `get.php`, `xmltv.php`, the stream redirects and
  the relay. A client with the right login never notices it.
- **Request flood limit:** MARS's built-in per-IP limiter is now on for the
  web/API port (`rateLimitPerMinute` in `config.json`, default 600 per minute,
  0 = off).
- **CSRF protection:** state-changing admin calls (`POST`/`PUT`/`DELETE` on `/api`)
  must carry the header `X-IPTV-Client`. The web app sends it. Another website
  can't, so it can no longer change settings through your browser (important
  when no admin password is set). Own scripts that call the API must add the header.

### Fixed
- A settings import runs in one database transaction: if it fails halfway, the old
  sources and bouquets stay as they were.
- SSDP (Plex auto-discovery): the reply carries the search target that was asked
  for (`ST`/`USN`), answers `ssdp:all` per device type, and ignores searches for
  other device types.

## [1.2.36] - 2026-11-14

Two rounds of five-part bug hunts (output, storage, ingest/EPG, web app,
app/security), series and movie info for boxes, and a code-quality pass.

**After updating:** boxes may forget hidden or favourite categories once, because
category ids are now stable (derived from the group name).

### Security
- The **Log** endpoint (`/api/logs`) now requires the admin password, also while
  the service is still starting.
- Provider credentials are masked in HTTP error messages, so a failed download
  can't leak `username=`/`password=` into the log.
- A box without a login only gets a bouquet **that itself has no login**. A bouquet
  with a username and password is no longer reachable with empty credentials.

### Fixed
- `tools/update-mars.ps1` called itself recursively (PowerShell command names are
  case-insensitive) and never ran.
- The daily refresh could stop for good after an unexpected error (the scheduler
  thread ended); errors are now logged and scheduling continues.
- An empty or garbage EPG download (a panel answering 200 with no data) no longer
  wipes the stored guide; the previous guide is kept. This applies to provider
  guides and extra EPG sources.
- An EPG failure no longer skips saving the source's refresh time, account
  status and clock offset after a successful catalog refresh.
- "Update EPG" now waits for a running refresh's guide parse (one guide in memory
  at a time).
- `config.json` is written safely: temp file and swap, one save at a time. A file
  that can't be parsed is kept as `config.json.corrupt-<time>` instead of being
  replaced by defaults, and the problem is logged.
- `ADMIN_PASSWORD` from the environment is no longer written into `config.json`.
- Web app, Settings: only changed fields are saved, so saving no longer switches
  the stream proxy back off after it was toggled from the header.
- Web app: clearing a source's User-Agent, Referer, EPG URL, username or password,
  or a channel's name or logo override, now really clears it.
- Web app: after a source refresh the bouquet panel no longer empties or shows
  another list (stale callback).
- Web app: closing the include/exclude filter dialog saves only the filters, not
  other unsaved edits in the source form.
- **Series** play on boxes: `get_series_info` now returns the seasons and episodes.
  For Xtream sources they come from the provider; each episode gets a stable id
  of our own that only resolves through a bouquet that has the series. An M3U
  series item is offered as one episode. **Movies**: `get_vod_info` answers, and
  `get_vod_streams` carries the real `container_extension`. A movie or episode
  keeps its own container (`.mkv` stays `.mkv`); only live follows the box's
  `.ts`/`.m3u8` choice.
- A **disabled source**, or a content type switched off on a source, is no longer
  offered to boxes (lists, redirects, relay, failover). The channels stay in the
  bouquet and come back when it is switched on again.
- Catalog with **"All sources"**: opening a group shows that group's streams from
  its own source. A group with an empty id (M3U entries without a group) opens too.
- Proxy mode with HTTPS: boxes are told the relay port is plain `http`
  (`https_port=0`), so streams connect.
- The relay also serves catch-up in the query form (`streaming/timeshift.php`).
- Stream failover (proxy mode) now also switches source when the provider answers
  with an HTTP error (4xx/5xx), not only when it can't be reached.
- **Radio**: Xtream `radio_streams` are recognised as radio (and follow the radio
  switch of the source). Radio channels on a bouquet are listed for boxes with the
  live channels, the way Xtream portals do it.
- M3U content type: the `/live/`, `/movie/` and `/series/` URL path decides first,
  and group names count as whole words only. "NL| FILM" (live) and "VODAFONE" are
  no longer taken for movies.
- Dummy EPG no longer fails at the spring daylight-saving change (blocks are
  computed in UTC).
- XMLTV output drops control characters that strict guide parsers reject.
- XMLTV input: single-quoted attributes, a time zone without a space
  (`20261113120000+0100`), encoded channel ids (`&amp;`) and programmes without a
  `stop` (they end at the next programme) are understood.
- Extra EPG sources are filtered while reading, so a big guide no longer sits in
  memory as a whole.
- Extra EPG matching: an id's last part is only dropped when it is a real country
  code (`bbc.one` stays `bbcone`, `sport.hd` stays `sporthd`). Ties between guide
  channels are resolved deterministically. The "prefer own EPG" check reads only
  the guide ids of the bouquet's own channels.
- Plex / HDHomeRun and relay URLs encode the bouquet login. An empty login is
  written as `-`, instead of an empty path segment (`/live///12`) that players
  drop. `lineup.post` also accepts POST.
- Catalog paging is stable with equal names (no repeated or skipped rows).
- Deleting a source, bouquet or group happens in one transaction. Deleting a
  source also removes its guide channel list.
- Windows Service: a relative `databasePath` is placed under
  `C:\ProgramData\IPTVGateway`, not in the service's working folder.
- Web app: drag-reordering a channel **down** drops it after the target row, so
  dropping on the next row moves it.
- Web app: a dialog only closes on a click that started on the backdrop, so
  selecting text and releasing outside no longer closes it.
- Web app: the Log tab skips a poll while the previous one is still running, so no
  duplicate lines.
- Web app: after a settings import the sources, bouquets and the open bouquet are
  reloaded.
- Build: the WSL Docker step fails properly when `docker save` fails.

Second bug hunt (five separate runs):
- Streams whose content type is now recognised differently (Xtream radio, M3U groups
  such as "NL| FILM") keep their id and their place in the bouquet; before, the
  first refresh created duplicates and left the bouquet on the old row.
- A guide with single-quoted attributes no longer makes the EPG parse crawl.
- `publicBaseUrl` is checked when saved, also via the API and a settings import
  (`http://` is added when missing). A wrong value can no longer break every box
  login or the service start.
- Linux: the default database path no longer has a backslash in it. It used to
  end up outside the data folder. A config file that fails to load is no longer
  overwritten with defaults at start.
- Relay: a `/` in a bouquet password works, and `-` stands for any empty login
  field (also a bouquet with only a username).
- Stream extensions: only Xtream live `.ts`/`.m3u8` URLs follow the box's choice.
  M3U HLS playlists, radio `.mp3` and `play.php` URLs stay as they are. In proxy
  mode boxes are offered `ts` only, and an HLS request is redirected to the
  provider.
- `player_api` honours `category_id`; `epg_channel_id` matches `xmltv.php` for
  channels without a tvg-id.
- Series and movies no longer appear as channels in the Plex/HDHomeRun lineup
  and the guide. Series containers are left out of `get.php`.
- `get_series_info` answers from the read side (it no longer waits for a running
  refresh) and frees the provider's answer on errors.
- Login-free bouquet: the login cache keeps one entry, not one per password tried.
- Windows: bouquet passwords and filter tokens with characters outside Windows-1252
  (Cyrillic, emoji) work.
- Replacing channels by another quality/provider never picks a switched-off source.
- The login cache is also cleared when a save fails halfway.
- Faster EPG cleanup and stream failover (new indexes).
- Startup errors in schema upgrades are no longer hidden.
- EPG: the guide URL is trimmed. A `url-tvg` list uses its first URL. Matching tvg-ids
  is case-insensitive end to end. Latin-1 guides and playlists are no longer read as
  Cyrillic, and UTF-16 files are recognised. Times without seconds and `+01` zones
  are understood. A failed download no longer leaks memory. Large extra guides load
  faster.
- An http source that redirects to https now works.
- Adopting an M3U `url-tvg` no longer undoes edits made to the source during the
  refresh.
- Extra EPG URLs are masked in the log.
- No empty live categories are stored when only radio is switched on; radio gets its
  own categories.
- A failed start (for example a port in use) now really fails:
  - the API port is released;
  - the Windows Service reports the error in the Event Log;
  - the daemon exits with code 1, so systemd and Docker restart it.
- `config.json` is replaced in one step. A save that was cut off is recovered on
  the next start.
- Stopping during the daily refresh no longer waits for all sources: the refresh
  stops after the current one.
- Settings: out-of-range values (hour 24, port 0, the same port as the web
  interface) are refused with a message. A failed relay restart no longer leaves
  half-applied settings behind.
- Settings import also restores the extra EPG sources and the Plex bouquet.
- Daemon log lines from several threads no longer get mixed up.
- Web app:
  - unsaved edits in other bouquet rows survive a save or refresh (no more
    "Loading…" flash);
  - deleting a source or a group asks for confirmation;
  - a wrong admin password is reported;
  - pasting several filter tokens keeps all of them;
  - a failed "new bouquet" shows its error;
  - the EPG view handles very large guides and shows lanes in bouquet order;
  - after an import the settings and bouquet editors show the imported values;
  - a cancelled drag no longer sticks;
  - add-on languages load after login;
  - the proxy port field can be cleared while typing;
  - "only new" hides items once they are marked as seen.

### Added
- **Media servers: allowed clients** (Settings): the Plex/Jellyfin tuner and
  HDHomeRun endpoints have no login. They can now be limited to known IP addresses
  or a network prefix such as `192.168.1.`. Empty = every client, as before.

### Changed
- Xtream category ids are derived from the group name, not its position, so boxes
  keep hidden, favourite or locked categories after groups are added or moved.
  Boxes may forget those settings once after the update.
- `player_api` account info carries `username`, `password`, `exp_date` and
  `created_at` like real panels. A wrong login answers `auth: 0` with HTTP 200
  instead of a 401 (some boxes showed that as a network error).
- The admin password is compared in constant time. `?pw=` in the URL is only
  accepted on the M3U/XMLTV download links.
- A request during startup answers 503 "service not started" (was 500).
- `docker-compose.yml` no longer ships an example admin password. A warning is
  logged while `publicBaseUrl` still holds the template's placeholder.
- Times: "now" comes straight from the system UTC clock, so it is no longer an hour
  off in the autumn daylight-saving hour. On the spring daylight-saving day, a
  daily refresh time that falls inside the skipped hour now still runs.
- Faster "replace by another quality": the candidate search is filtered in SQL first.
- Relay: a stream that fails on every source answers 502 instead of an empty reply.
  HEAD requests are answered without pulling the stream.
- Removing duplicates keeps the copy that comes first in the bouquet as the box
  sees it.
- An extra EPG guide is stored in one transaction.
- Deleting a bouquet marks the lineup as changed for Plex.
- The quality probe also finds variants whose names use decorative letters.
- The daemon's stop signal handler only sets a flag. The main loop does the rest,
  because a signal handler must not take locks.
- Provider logins with `/`, `?`, `#`, `%` or a space no longer break the upstream
  stream, episode and catch-up URLs.
- The quality probe also matches tvg-ids with non-ASCII capital letters.
- The M3U id migration no longer hides real database errors.
- Removing duplicates only flags the lineup as changed for Plex when something was
  actually removed.
- Settings import restores the public base URL, dummy EPG and name options also when
  the file has no group filter.
- Extra EPG guides are refreshed also when no source is enabled, and removed guides
  are cleared.
- Stopping while a background refresh hangs no longer frees the store under it.
- Windows Service: a start that takes longer than the SCM wait is logged.
- An M3U source URL with a leading space is fetched over http instead of read as a file.
- Relay: only `/live`, `/movie`, `/series`, `/stream` and `/timeshift` paths are served.
- XMLTV: a self-closing `<programme/>` no longer swallows the next programme.
- Web app: the EPG lanes follow a changed bouquet sort order right away. Width, sort
  and collapse preferences no longer break the page when browser storage is blocked
  (private mode).
- Internal: the code base now follows one coding style (named constants instead of
  magic values; uniform naming, `uses` and formatting). No functional change.

## [1.2.35] - 2026-11-13

- `config.json` lives in the data folder and is created on first start; older
  installs are migrated automatically. One volume is enough.
- Unraid Community Apps: `ca_profile.xml` and complete template metadata.
- Release binaries no longer contain the build machine's Windows user path.

## [1.2.34] - 2026-11-13

- Log tab in the web app; zap cache; MARS-Curiosity 2.0.3; extra EPG sources with
  automatic channel matching; one-click Unraid updates via ghcr.io.
