// Thin typed wrapper over the admin REST API. Calls go to /api/* which Vite
// proxies to the Delphi backend in dev (see vite.config.ts).

import type {
  Source,
  StreamItem,
  Category,
  CustomList,
  CustomGroup,
  CustomItem,
  ContentType,
  EpgProgramme,
  PrefixCount,
  TvgIdInfo,
  VariantMatch,
  StreamVariant,
  ProbeResult,
  AppConfig,
  IngestStatus,
  MediaGroup,
  MediaStatus,
  MirrorCredential,
  NewCounts,
  UpdateStatus,
} from '../types'
import { DEFAULT_PROBE_SECONDS } from '../lib/constants'
import { ApiError } from '../lib/errors'
import { safeGetItem, safeRemoveItem, safeSetItem } from '../lib/storage'

// ── admin password (optional) ───────────────────────────────────────────────
// When the backend has an admin password set, every /api/* call must carry it.
// We keep it in localStorage and send it as a header. Plain download links can't
// set headers: they carry a short-lived, path-bound download token (?dt=) instead,
// never the password itself (it would end up in history, logs and Referer headers).
// every admin endpoint lives under this path (Vite proxies it to the backend in dev)
const API_BASE = '/api'
const PW_KEY = 'iptv.admin.pw'
const ADMIN_PASSWORD_HEADER = 'X-Admin-Password'
// longest backend error detail we put into an Error message
const MAX_ERROR_DETAIL = 300
export const adminAuth = {
  // safe helpers: blocked storage (private window, site data off) must not make
  // every API call throw - the password is then simply not remembered
  get: () => safeGetItem(PW_KEY) ?? '',
  set: (v: string) => safeSetItem(PW_KEY, v),
  clear: () => safeRemoveItem(PW_KEY),
}

let onUnauthorized: (() => void) | null = null
/** Register a callback fired whenever an /api call returns 401 (drop to login). */
export function setUnauthorizedHandler(fn: (() => void) | null) {
  onUnauthorized = fn
}

export class UnauthorizedError extends Error {
  constructor() {
    super('401 Unauthorized')
    this.name = 'UnauthorizedError'
  }
}

const HTTP_UNAUTHORIZED = 401
const HTTP_TOO_MANY_REQUESTS = 429
// the backend's lockout window, used when a 429 carries no usable Retry-After
export const DEFAULT_LOCKOUT_SEC = 300
const RETRY_AFTER_HEADER = 'Retry-After'
const MS_PER_SECOND = 1000

/** Seconds from a Retry-After header value (delta-seconds or an HTTP date). */
export function parseRetryAfter(value: string | null | undefined, now = Date.now()): number {
  const v = (value ?? '').trim()
  if (!v) return DEFAULT_LOCKOUT_SEC
  if (/^\d+$/.test(v)) return Number(v)
  const at = Date.parse(v)
  if (Number.isNaN(at)) return DEFAULT_LOCKOUT_SEC
  return Math.max(0, Math.ceil((at - now) / MS_PER_SECOND))
}

/**
 * The backend locked this client out after too many failed logins (HTTP 429);
 * every request is refused until `retryAfterSec` (from Retry-After) has passed.
 */
export class TooManyRequestsError extends Error {
  readonly status = HTTP_TOO_MANY_REQUESTS
  readonly retryAfterSec: number
  constructor(retryAfterSec: number) {
    super('429 Too Many Requests')
    this.name = 'TooManyRequestsError'
    this.retryAfterSec = retryAfterSec
  }
}

const CLIENT_HEADER = 'X-IPTV-Client'
const CLIENT_HEADER_VALUE = 'web'

async function http<T>(path: string, init?: RequestInit): Promise<T> {
  const pw = adminAuth.get()
  const headers: Record<string, string> = {
    'Content-Type': 'application/json',
    // CSRF guard: the backend refuses state-changing /api calls without it (another
    // site can't add a custom header without a CORS preflight the backend never approves)
    [CLIENT_HEADER]: CLIENT_HEADER_VALUE,
    ...((init?.headers as Record<string, string>) ?? {}),
  }
  if (pw) headers[ADMIN_PASSWORD_HEADER] = pw
  const res = await fetch(`${API_BASE}${path}`, { ...init, headers })
  // Read once as text so we tolerate empty bodies (void endpoints) and
  // non-JSON error pages (e.g. a 500 HTML page) without throwing a parse error.
  const text = await res.text()
  if (res.status === HTTP_UNAUTHORIZED) {
    // drop the rejected password FIRST: background polls would otherwise keep
    // sending it, and every such request counts as a failed login (-> lockout)
    adminAuth.clear()
    onUnauthorized?.()
    throw new UnauthorizedError()
  }
  if (res.status === HTTP_TOO_MANY_REQUESTS)
    throw new TooManyRequestsError(parseRetryAfter(res.headers?.get(RETRY_AFTER_HEADER)))
  if (!res.ok) {
    const detail = text.trim().replace(/<[^>]*>/g, ' ').replace(/\s+/g, ' ').trim().slice(0, MAX_ERROR_DETAIL)
    // the status stays readable for the guards' texts (403 access block, 411/413, 400)
    throw new ApiError(res.status, detail || res.statusText)
  }
  if (!text) return undefined as T
  try {
    return JSON.parse(text) as T
  } catch {
    return undefined as T // non-JSON success body (shouldn't happen, but don't crash)
  }
}

// query param a GET download authenticates with (POST /api/download-token)
const DOWNLOAD_TOKEN_PARAM = 'dt'

/** A short-lived download token (valid ~60 s) bound to the exact path it will GET
 *  (e.g. `/api/lists/12/export.m3u`), fetched via the normal header auth. */
function downloadToken(fullPath: string): Promise<{ token: string }> {
  return http<{ token: string }>('/download-token', {
    method: 'POST',
    body: JSON.stringify({ path: fullPath }),
  })
}

/** An admin URL a plain link/new tab can open: a fresh path-bound token is fetched
 *  first and appended as ?dt=. `path` is relative to /api (may carry a query). */
async function tokenUrl(path: string): Promise<string> {
  const fullPath = `${API_BASE}${path}`
  // the token is bound to the path without its query string
  const { token } = await downloadToken(fullPath.split('?')[0])
  const sep = path.includes('?') ? '&' : '?'
  return `${fullPath}${sep}${DOWNLOAD_TOKEN_PARAM}=${encodeURIComponent(token ?? '')}`
}

/** Starts a browser download of an admin GET endpoint (token-authenticated). */
async function downloadFile(path: string): Promise<void> {
  const url = await tokenUrl(path)
  const a = document.createElement('a')
  a.href = url
  a.download = ''
  a.rel = 'noopener'
  document.body.appendChild(a)
  a.click()
  a.remove()
}

/** A portable settings export (config + sources + lists with their groups). */
export interface SettingsBundle {
  version?: number
  config?: Partial<AppConfig>
  sources?: Partial<Source>[]
  lists?: (Partial<CustomList> & {
    groups?: Partial<CustomGroup>[]
    mirrorCredentials?: Partial<MirrorCredential>[] // a mirror's own provider accounts
  })[]
}

/** One line of the service log (GET /api/logs). */
export interface LogLine {
  seq: number
  t: string // ISO-8601 UTC
  text: string
}

export interface CatalogQuery {
  sourceId?: number
  type?: ContentType
  onlyNew?: boolean
  search?: string // name contains
  prefix?: string // name starts-with, e.g. "NL:"
  category?: string // upstream category/group id (drill into one group)
  inCategory?: boolean // drilled: filter on `category` even when it is ''
  limit?: number // page size (streams only)
  offset?: number // page offset
}

function qs(q: CatalogQuery): string {
  const p = new URLSearchParams()
  if (q.sourceId) p.set('sourceId', String(q.sourceId))
  if (q.type) p.set('type', q.type)
  if (q.onlyNew) p.set('onlyNew', '1')
  if (q.search) p.set('search', q.search)
  if (q.prefix) p.set('prefix', q.prefix)
  if (q.category) p.set('category', q.category)
  if (q.inCategory) p.set('inCategory', '1')
  if (q.limit) p.set('limit', String(q.limit))
  if (q.offset) p.set('offset', String(q.offset))
  const s = p.toString()
  return s ? `?${s}` : ''
}

export const api = {
  health: () => http<{ status: string; version?: string; hasApp?: boolean }>('/health'),
  // the in-memory service log: lines after `since` (a seq), oldest first
  logs: (since = 0) => http<{ next: number; lines: LogLine[] }>(`/logs?since=${since}`),

  // sources
  listSources: () => http<Source[]>('/sources'),
  saveSource: (s: Partial<Source>) => http<Source>('/sources', { method: 'POST', body: JSON.stringify(s) }),
  deleteSource: (id: number) => http<void>(`/sources/${id}`, { method: 'DELETE' }),
  refreshSource: (id: number) => http<void>(`/sources/${id}/refresh`, { method: 'POST' }),
  refreshAll: () => http<void>('/refresh', { method: 'POST' }),
  // re-apply every source's strip-prefixes to all channels already on lists
  restripPrefixes: () => http<{ updated: number }>('/restrip-prefixes', { method: 'POST' }),
  // live ingest progress per source (busy/done/error + counts)
  refreshStatus: () => http<IngestStatus[]>('/refresh/status'),
  // re-fetch EPG for the channels currently on a list (no full catalog refresh)
  refreshEpg: () => http<{ started: boolean }>('/epg/refresh', { method: 'POST' }),
  // distinct leading name-prefixes (e.g. "NL|") found in this source's streams,
  // most common first — powers the filter-prefix picker
  sourcePrefixes: (id: number) => http<PrefixCount[]>(`/sources/${id}/prefixes`),
  // distinct guide ids (tvg-id) in the catalog, for the per-channel tvg-id picker
  tvgIds: () => http<TvgIdInfo[]>('/tvg-ids'),

  // add-on UI languages dropped into the mounted lang/ folder (en/nl are built in).
  // list them ({code,name}) and fetch one's translation dictionary.
  languages: () => http<{ code: string; name: string }[]>('/languages'),
  language: (code: string) => http<Record<string, string>>(`/languages/${encodeURIComponent(code)}`),

  // catalog + change tracking
  categories: (q: CatalogQuery = {}) => http<Category[]>(`/catalog/categories${qs(q)}`),
  streams: (q: CatalogQuery = {}) => http<StreamItem[]>(`/catalog/streams${qs(q)}`),
  countStreams: (q: CatalogQuery = {}) => http<{ count: number }>(`/catalog/streams/count${qs(q)}`),
  markCategoriesSeen: (ids: number[]) =>
    http<void>('/catalog/categories/seen', { method: 'POST', body: JSON.stringify({ ids }) }),
  markStreamsSeen: (ids: number[]) =>
    http<void>('/catalog/streams/seen', { method: 'POST', body: JSON.stringify({ ids }) }),
  /** New groups + channels of one source (or all) and content type. */
  newCounts: (q: Pick<CatalogQuery, 'sourceId' | 'type'>) =>
    http<NewCounts>(`/catalog/new-counts${qs({ sourceId: q.sourceId, type: q.type })}`),
  /** Marks every new group + channel of one source (or all) and content type as seen. */
  markAllSeen: (q: Pick<CatalogQuery, 'sourceId' | 'type'>) =>
    http<NewCounts>('/catalog/seen-all', {
      method: 'POST',
      body: JSON.stringify({ sourceId: q.sourceId ?? 0, type: q.type ?? '' }),
    }),

  // EPG
  epg: (tvgId: string) => http<EpgProgramme[]>(`/epg?tvgId=${encodeURIComponent(tvgId)}`), // source EPG for one channel
  listEpg: (listId: number) => http<EpgProgramme[]>(`/lists/${listId}/epg`), // curated EPG (chosen channels)

  // settings (config.json)
  getConfig: () => http<AppConfig>('/config'),
  saveConfig: (c: Partial<AppConfig>) =>
    http<AppConfig>('/config', { method: 'POST', body: JSON.stringify(c) }),
  // a new MCP bearer token (replaces the old one at once); shown only in this answer
  newMcpToken: () => http<{ token: string }>('/mcp/token', { method: 'POST' }),
  // media servers (Plex/Jellyfin): selectable group-titles + filter status
  mediaGroups: () => http<MediaGroup[]>('/media/groups'),
  mediaStatus: () => http<MediaStatus>('/media/status'),
  // regenerate the HDHomeRun DeviceID (Plex then re-imports as a fresh device)
  resetDeviceId: () => http<{ deviceId: string }>('/media/device-id/reset', { method: 'POST' }),
  // tell the configured Plex server to reload its DVR guide/lineup
  plexRescan: () => http<{ dvrs: number }>('/plex/rescan', { method: 'POST' }),
  // register the tuner + a DVR with our guide in Plex, map the channels, reload
  plexSetup: () =>
    http<{ dvr: string; channels: number; steps: string[] }>('/plex/setup', { method: 'POST' }),
  // reminder state: is a Plex rescan due, is a tuner enabled, is the API configured
  plexStatus: () => http<{ pending: boolean; enabled: boolean; configured: boolean }>('/plex/status'),
  // the daily update check (latest GitHub release vs the running version)
  updateStatus: () => http<UpdateStatus>('/update'),

  // portable settings bundle: config + sources + lists + groups (NOT the picked
  // channels). Export returns the JSON object; import replaces the whole config.
  exportSettings: () => http<SettingsBundle>('/export'),
  importSettings: (bundle: SettingsBundle) =>
    http<{ sources: number; lists: number; groups: number }>('/import', {
      method: 'POST',
      body: JSON.stringify(bundle),
    }),

  // output lists / curation
  listLists: () => http<CustomList[]>('/lists'),
  saveList: (l: Partial<CustomList>) =>
    http<CustomList>('/lists', { method: 'POST', body: JSON.stringify(l) }),
  deleteList: (id: number) => http<void>(`/lists/${id}`, { method: 'DELETE' }),
  // a mirror bouquet's own provider account per source (only stored rows)
  getMirrorCredentials: (listId: number) =>
    http<MirrorCredential[]>(`/lists/${listId}/mirror-credentials`),
  // replaces all of the mirror's credential rows; returns the stored list
  saveMirrorCredentials: (listId: number, credentials: MirrorCredential[]) =>
    http<MirrorCredential[]>(`/lists/${listId}/mirror-credentials`, {
      method: 'POST',
      body: JSON.stringify({ credentials }),
    }),
  listGroups: (listId: number) => http<CustomGroup[]>(`/lists/${listId}/groups`),
  saveGroup: (listId: number, g: Partial<CustomGroup>) =>
    http<CustomGroup>(`/lists/${listId}/groups`, { method: 'POST', body: JSON.stringify(g) }),
  deleteGroup: (groupId: number) => http<void>(`/groups/${groupId}`, { method: 'DELETE' }),
  // proposed quality-variant mapping for a group's channels (SD/HD/UHD/4K/…): for
  // each channel, the same channel at the target quality (0 = none found). The
  // client reviews, then creates a new group + bulk-adds the chosen candidates.
  groupVariants: (listId: number, groupId: number, quality: string) =>
    http<VariantMatch[]>(
      `/lists/${listId}/groups/${groupId}/variants?quality=${encodeURIComponent(quality)}`,
    ),
  // proposed mapping to the SAME channels from another provider/source (matched by
  // tvg-id then exact name): "duplicate group from another provider"
  groupProviderVariants: (listId: number, groupId: number, sourceId: number) =>
    http<VariantMatch[]>(
      `/lists/${listId}/groups/${groupId}/provider-variants?sourceId=${sourceId}`,
    ),
  // every quality variant of ONE channel (self included), own source unless allSources
  streamVariants: (streamId: number, opts: { allSources?: boolean; listId?: number } = {}) =>
    http<StreamVariant[]>(
      `/catalog/streams/${streamId}/variants?allSources=${opts.allSources ? 1 : 0}&listId=${opts.listId ?? 0}`,
    ),
  // measure a channel: the backend pulls ~seconds of it from the provider (serialised)
  probeStream: (streamId: number, seconds = DEFAULT_PROBE_SECONDS) =>
    http<ProbeResult>(`/catalog/streams/${streamId}/probe?seconds=${seconds}`, { method: 'POST' }),
  // renumber the whole bouquet across all groups in one transaction (plan computed client-side)
  renumberList: (listId: number, numbers: { itemId: number; channelNumber: number }[]) =>
    http<{ numbered: number }>(`/lists/${listId}/renumber`, {
      method: 'POST',
      body: JSON.stringify({ numbers }),
    }),
  // set the manual drag-order of a list's GROUPS (favorites still pinned on top)
  reorderGroups: (listId: number, groupIds: number[]) =>
    http<{ ordered: number }>(`/lists/${listId}/groups/order`, {
      method: 'POST',
      body: JSON.stringify({ groupIds }),
    }),
  listItems: (listId: number) => http<CustomItem[]>(`/lists/${listId}/items`),
  saveItem: (listId: number, i: Partial<CustomItem>) =>
    http<CustomItem>(`/lists/${listId}/items`, { method: 'POST', body: JSON.stringify(i) }),
  // remove a single channel from the list entirely (one-click "throw out of group")
  deleteItem: (id: number) => http<void>(`/items/${id}`, { method: 'DELETE' }),
  // checkbox multi-select: add many catalog streams to a list (and optional group) at once
  addItems: (listId: number, streamItemIds: number[], customGroupId = 0) =>
    http<{ added: number }>(`/lists/${listId}/items/bulk`, {
      method: 'POST',
      body: JSON.stringify({ streamItemIds, customGroupId }),
    }),
  // swap the stream behind existing items IN PLACE (variant replace inside a group):
  // keeps group, channel number and overrides; skipped when the new stream is already listed
  replaceItems: (listId: number, replacements: { itemId: number; streamId: number }[]) =>
    http<{ replaced: number }>(`/lists/${listId}/items/replace`, {
      method: 'POST',
      body: JSON.stringify({ replacements }),
    }),
  // clean the names of a group's channels after the fact: the sources' strip
  // prefixes/suffixes + one-off extra tokens; dryRun = preview only
  restripGroup: (
    listId: number,
    groupId: number,
    opts: { extraPrefixes?: string[]; extraSuffixes?: string[]; dryRun?: boolean },
  ) =>
    http<{ itemId: number; oldName: string; newName: string; original: string }[]>(
      `/lists/${listId}/groups/${groupId}/restrip`,
      { method: 'POST', body: JSON.stringify(opts) },
    ),
  // remove every item in one group of a list (customGroupId 0 = upstream group)
  clearGroupItems: (listId: number, customGroupId: number) =>
    http<{ removed: number }>(`/lists/${listId}/items/clear`, {
      method: 'POST',
      body: JSON.stringify({ customGroupId }),
    }),
  // remove duplicate channels (same upstream URL) from a list, keeping one
  dedupeList: (listId: number) =>
    http<{ removed: number }>(`/lists/${listId}/dedupe`, { method: 'POST' }),
  // renumber one group's channels A→Z (channel_number = 1,2,3…)
  sortGroup: (listId: number, customGroupId: number) =>
    http<{ sorted: number }>(`/lists/${listId}/groups/sort`, {
      method: 'POST',
      body: JSON.stringify({ customGroupId }),
    }),
  // set channel numbers (1,2,3…) following an explicit drag-and-drop order of item ids
  reorderGroup: (listId: number, customGroupId: number, itemIds: number[]) =>
    http<{ numbered: number }>(`/lists/${listId}/groups/reorder`, {
      method: 'POST',
      body: JSON.stringify({ customGroupId, itemIds }),
    }),

  // a download token (valid ~60 s) for ONE path (e.g. '/api/lists/1/export.m3u'): GET path?dt=<token>
  downloadToken,
  /** An admin GET URL with a fresh download token, for a link or a new tab. */
  tokenUrl,
  // downloads of the curated list: the list as M3U_plus (raw upstream URLs), the
  // curated EPG as XMLTV, or both in one zip (<name>.m3u + <name>.xml). Each fetches
  // a fresh download token first.
  downloadExportM3u: (listId: number) => downloadFile(`/lists/${listId}/export.m3u`),
  downloadExportXmltv: (listId: number) => downloadFile(`/lists/${listId}/export.xmltv`),
  downloadExportZip: (listId: number) => downloadFile(`/lists/${listId}/export.zip`),
}
