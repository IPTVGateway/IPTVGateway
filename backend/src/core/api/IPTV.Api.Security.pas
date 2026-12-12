unit IPTV.Api.Security;

{ Pure, testable security helpers of the HTTP surfaces (no MARS, no Indy):
  - the LAN-only default rules and the relay's redirect guard, on the address
    classification of mvr.Core.Url (TUrl.IsPrivateAddress / IsIpLiteral);
  - the Host-header rule against DNS rebinding (admin API without an admin password,
    login-free box and Plex/HDHomeRun surfaces);
  - the request-body cap checked before a body is read, and the JSON nesting-depth
    scan run before MARS parses a body;
  - short-lived download tokens (?dt=), each bound to the one path it was issued for,
    so download links never carry the admin password;
  - the startup warm-up token (its requests never count as failed logins). }

interface

uses
  // RTL
  System.SysUtils,
  System.SyncObjs,
  System.Generics.Collections;

const
  /// <summary>Largest request body accepted on most routes; a bigger Content-Length is
  /// answered 413 before the body is read.</summary>
  cMaxRequestBodyBytes = Int64(1) * 1024 * 1024;
  /// <summary>Largest body of the settings import (POST /api/import), the one route
  /// whose legit body (a full settings bundle) can be big.</summary>
  cMaxImportBodyBytes = Int64(64) * 1024 * 1024;
  /// <summary>Request path of the settings import (the route allowed cMaxImportBodyBytes).</summary>
  cImportPath = '/api/import';
  /// <summary>Deepest JSON nesting ([ and {) accepted in an admin request body.</summary>
  cMaxJsonDepth = 64;
  /// <summary>Lifetime of a download token, milliseconds (usable several times within
  /// it: download managers fetch a link twice).</summary>
  cDownloadTokenLifetimeMs = 60000;
  /// <summary>Random bytes of a download / warm-up token (hex: twice as many chars).</summary>
  cTokenRandomBytes = 32;

/// <summary>May this client use the login-free Plex/HDHomeRun endpoints? With an
/// allow-list: only its entries (exact IPs or prefixes ending in '.'); without one:
/// only private/local addresses.</summary>
function IsMediaClientPermitted(const AClientIp: string; const AAllowed: TArray<string>): Boolean;

/// <summary>The host name of a Host header value: lower case, port, brackets and a
/// trailing dot removed ('[::1]:7777' -> '::1', 'NAS.lan:9000' -> 'nas.lan').</summary>
function HostHeaderName(const AHostHeader: string): string;

/// <summary>The DNS-rebinding rule of the admin API without an admin password (and of
/// the login-free box / Plex surfaces): the Host must be an IP literal, localhost, a
/// single-label name, a name under .local / .lan / .home.arpa / .internal / .box /
/// .home / .localdomain / .ts.net / .myunraid.net, the host of APublicBaseUrl or one of
/// AAllowedHosts. An empty Host (no browser omits it) passes.</summary>
function IsAllowedAdminHost(const AHostHeader, APublicBaseUrl: string;
  const AAllowedHosts: TArray<string>): Boolean;

/// <summary>AAllowedHosts plus the host name of AHostHeader when that Host would
/// otherwise not pass IsAllowedAdminHost (keeps the admin from locking himself out with
/// an import). Unchanged for an empty Host or one allowed anyway.</summary>
function HostsKeepingCurrent(const AHostHeader, APublicBaseUrl: string;
  const AAllowedHosts: TArray<string>): TArray<string>;

/// <summary>Does AHost (a name or IP literal) point at a loopback / private /
/// link-local address? Names other than localhost are resolved with AResolve (name ->
/// IP; nil = names count as public); a failed lookup counts as public.</summary>
function HostIsInternal(const AHost: string; const AResolve: TFunc<string, string>): Boolean;

/// <summary>May the relay follow a provider redirect from AOriginalHost to ATargetHost?
/// Not to an internal address - unless the original upstream is internal itself (a
/// provider on the LAN). An empty target host (relative redirect) stays on the
/// original host and is allowed.</summary>
function IsRedirectAllowed(const AOriginalHost, ATargetHost: string;
  const AResolve: TFunc<string, string>): Boolean;

/// <summary>True when a Content-Length header value is a number above AMax.</summary>
function ContentLengthExceeds(const AValue: string; AMax: Int64): Boolean;

/// <summary>The body cap of a request target (raw URI, path or absolute form; a query is
/// ignored): cMaxImportBodyBytes for the settings import, else cMaxRequestBodyBytes.</summary>
function MaxBodyBytesFor(const AUri: string): Int64;

/// <summary>True when the JSON text in ABody nests [ / { deeper than AMaxDepth
/// (brackets inside strings, also after escapes, don't count). Not a validator: any
/// byte sequence is scanned.</summary>
function JsonNestingExceeds(const ABody: TBytes; AMaxDepth: Integer): Boolean;

/// <summary>A box login name that proves a login: not empty and not the '-' placeholder
/// of the login-free default list.</summary>
function IsRealLoginName(const AUser: string): Boolean;

/// <summary>The token of an "Authorization: Bearer <token>" header value (scheme
/// case-insensitive, token trimmed); '' for any other or an empty header.</summary>
function BearerToken(const AAuthorization: string): string;

/// <summary>Does the Authorization header carry the MCP token? False while no token is
/// set (AToken = ''). Constant-time compare.</summary>
function IsMcpAuthorized(const AAuthorization, AToken: string): Boolean;

/// <summary>The host[:port] of an Origin header ("http://nas.local:9000" ->
/// "nas.local:9000"), for the Host rule; '' for "null" or a value without scheme.</summary>
function OriginHostHeader(const AOrigin: string): string;

/// <summary>May a download token be issued for APath? Only the bouquet export
/// downloads: /api/lists/{id}/export.m3u, .../export.xmltv and .../export.zip.</summary>
function IsDownloadTokenPath(const APath: string): Boolean;

/// <summary>APath without a query string or fragment.</summary>
function PathWithoutQuery(const APath: string): string;

/// <summary>The URLs ANewUrls as the web app sent them back, each masked secret ('***',
/// from MaskUrlQuerySecrets) replaced by the stored value (RestoreMaskedUrlSecrets).
/// The stored URL of entry i is AStoredUrls[i] when it has the same URL without query,
/// else the first stored URL that has; none = the masked parameter is dropped (a
/// secret is never moved onto another host).</summary>
function RestoreMaskedUrlList(const ANewUrls, AStoredUrls: TArray<string>): TArray<string>;

/// <summary>Starts a new warm-up run: a fresh random token in GWarmToken.</summary>
procedure NewWarmupToken;

/// <summary>Is AHeaderValue (of the warm-up header) the current warm-up token? False
/// while no warm-up token exists and for any other value.</summary>
function IsWarmupRequest(const AHeaderValue: string): Boolean;

type
  /// <summary>Short-lived tokens that authenticate an admin GET of ONE path (a download
  /// link) instead of the admin password. Usable several times until they expire. In
  /// memory only; thread-safe.</summary>
  TDownloadTokens = class
  private
    type
      TTokenEntry = record
        Path: string;
        ExpiryMs: UInt64; // monotonic ms
      end;
  private
    FLock: TCriticalSection;
    FTokens: TDictionary<string, TTokenEntry>;
    FLifetimeMs: UInt64;
    procedure PruneLocked(ANowMs: UInt64);
  public
    /// <summary>Tokens live ALifetimeMs milliseconds.</summary>
    constructor Create(ALifetimeMs: Integer = cDownloadTokenLifetimeMs);
    /// <summary>Frees the table.</summary>
    destructor Destroy; override;
    /// <summary>A fresh random token, valid for APath only (its query is ignored).</summary>
    function Issue(const APath: string): string;
    /// <summary>True for a known, unexpired token issued for APath (query ignored).
    /// The token stays valid until it expires.</summary>
    function IsValid(const AToken, APath: string): Boolean;
  end;

var
  /// <summary>The process-wide download tokens (created in initialization).</summary>
  GDownloadTokens: TDownloadTokens;
  /// <summary>Token of the server's own startup warm-up requests ('' = none yet).</summary>
  GWarmToken: string;

implementation

uses
  // RTL
  System.Classes,
  System.RegularExpressions,
  // mvrCommon
  mvr.Core.Crypto,
  mvr.Core.Url,
  // own units
  IPTV.Core.Utils;

const
  // host names
  cLocalhost = 'localhost';
  cLocalhostSuffix = '.localhost';
  // LAN / home-router / VPN names: .box = fritz.box, .ts.net = Tailscale MagicDNS,
  // .myunraid.net = Unraid Connect
  cLocalSuffixes: array[0..8] of string = ('.local', '.lan', '.home.arpa', '.internal', '.box',
    '.home', '.localdomain', '.ts.net', '.myunraid.net');

  // download tokens
  cMaxTokens = 1000;
  cDownloadPathPattern = '^/api/lists/[0-9]+/export\.(m3u|xmltv|zip)$';

  // URIs
  cSchemeSeparator = '://';
  cQueryMark = '?';
  cFragmentMark = '#';
  cPathRoot = '/';
  cLoginPlaceholder = '-';
  // host:port in a Host header (an IPv6 literal has more colons and comes in brackets)
  cHostPortSeparator = ':';
  // scheme of an Authorization header carrying a bearer token (with its space)
  cBearerScheme = 'Bearer ';

  // JSON scan
  cJsonQuote = Ord('"');
  cJsonEscape = Ord('\');
  cJsonOpenArray = Ord('[');
  cJsonOpenObject = Ord('{');
  cJsonCloseArray = Ord(']');
  cJsonCloseObject = Ord('}');

function IsMediaClientPermitted(const AClientIp: string; const AAllowed: TArray<string>): Boolean;
begin
  if Length(AAllowed) = 0 then
    Result := TUrl.IsPrivateAddress(AClientIp)
  else
    Result := IsClientInList(AClientIp, AAllowed);
end;

function HostHeaderName(const AHostHeader: string): string;
var
  lPos: Integer;
begin
  Result := AHostHeader.Trim.ToLower;
  if Result.StartsWith('[') then
  begin
    lPos := Result.IndexOf(']');
    if lPos > 0 then
      Result := Result.Substring(1, lPos - 1);
  end
  else if Result.CountChar(cHostPortSeparator) = 1 then
    Result := Result.Substring(0, Result.IndexOf(cHostPortSeparator));
  while Result.EndsWith('.') do
    Result := Result.Substring(0, Length(Result) - 1);
end;

function IsAllowedAdminHost(const AHostHeader, APublicBaseUrl: string;
  const AAllowedHosts: TArray<string>): Boolean;
var
  lHost, lSuffix, lEntry: string;
begin
  lHost := HostHeaderName(AHostHeader);
  if (lHost = '') or TUrl.IsIpLiteral(lHost) then
    Exit(True);
  if (lHost = cLocalhost) or lHost.EndsWith(cLocalhostSuffix) then
    Exit(True);
  if not lHost.Contains('.') then
    Exit(True); // single-label name: resolved on the LAN, not a rebinding domain
  for lSuffix in cLocalSuffixes do
    if lHost.EndsWith(lSuffix) then
      Exit(True);
  if (APublicBaseUrl.Trim <> '') and (lHost = HostHeaderName(SafeUrlHost(APublicBaseUrl, ''))) then
    Exit(True);
  for lEntry in AAllowedHosts do
    if (lEntry.Trim <> '') and (lHost = HostHeaderName(lEntry)) then
      Exit(True);
  Result := False;
end;

function HostsKeepingCurrent(const AHostHeader, APublicBaseUrl: string;
  const AAllowedHosts: TArray<string>): TArray<string>;
var
  lHost: string;
begin
  Result := Copy(AAllowedHosts);
  lHost := HostHeaderName(AHostHeader);
  if (lHost = '') or IsAllowedAdminHost(AHostHeader, APublicBaseUrl, AAllowedHosts) then
    Exit;
  Result := Result + [lHost];
end;

function HostIsInternal(const AHost: string; const AResolve: TFunc<string, string>): Boolean;
var
  lHost, lIp: string;
begin
  lHost := HostHeaderName(TUrl.StripBrackets(AHost));
  if lHost = '' then
    Exit(False);
  if (lHost = cLocalhost) or lHost.EndsWith(cLocalhostSuffix) then
    Exit(True);
  if TUrl.IsIpLiteral(lHost) then
    Exit(TUrl.IsPrivateAddress(lHost));
  Result := False;
  if not Assigned(AResolve) then
    Exit;
  try
    lIp := AResolve(lHost);
    Result := (lIp <> '') and TUrl.IsPrivateAddress(lIp);
  except
    Result := False; // no address: the request itself will fail
  end;
end;

function IsRedirectAllowed(const AOriginalHost, ATargetHost: string;
  const AResolve: TFunc<string, string>): Boolean;
begin
  if ATargetHost.Trim = '' then
    Exit(True);
  Result := HostIsInternal(AOriginalHost, AResolve) or not HostIsInternal(ATargetHost, AResolve);
end;

function ContentLengthExceeds(const AValue: string; AMax: Int64): Boolean;
var
  lLength: Int64;
begin
  Result := TryStrToInt64(AValue.Trim, lLength) and (lLength > AMax);
end;

function PathWithoutQuery(const APath: string): string;
var
  lPos: Integer;
begin
  Result := APath;
  lPos := Result.IndexOfAny([cQueryMark, cFragmentMark]);
  if lPos >= 0 then
    Result := Result.Substring(0, lPos);
end;

function RestoreMaskedUrlList(const ANewUrls, AStoredUrls: TArray<string>): TArray<string>;
var
  lBase, lStored: string;
  i, j: Integer;
begin
  SetLength(Result, Length(ANewUrls));
  for i := 0 to High(ANewUrls) do
  begin
    lBase := PathWithoutQuery(ANewUrls[i].Trim);
    lStored := '';
    if (i <= High(AStoredUrls)) and SameText(PathWithoutQuery(AStoredUrls[i].Trim), lBase) then
      lStored := AStoredUrls[i].Trim
    else
      for j := 0 to High(AStoredUrls) do
        if SameText(PathWithoutQuery(AStoredUrls[j].Trim), lBase) then
        begin
          lStored := AStoredUrls[j].Trim;
          Break;
        end;
    Result[i] := RestoreMaskedUrlSecrets(ANewUrls[i].Trim, lStored);
  end;
end;

function MaxBodyBytesFor(const AUri: string): Int64;
var
  lPath: string;
  lPos: Integer;
begin
  lPath := PathWithoutQuery(AUri.Trim);
  // absolute-form request target: http://host:port/api/import
  lPos := lPath.IndexOf(cSchemeSeparator);
  if lPos >= 0 then
  begin
    lPath := lPath.Substring(lPos + Length(cSchemeSeparator));
    lPos := lPath.IndexOf(cPathRoot);
    if lPos >= 0 then
      lPath := lPath.Substring(lPos)
    else
      lPath := cPathRoot;
  end;
  while lPath.EndsWith(cPathRoot) and (Length(lPath) > 1) do
    lPath := lPath.Substring(0, Length(lPath) - 1);
  if SameText(lPath, cImportPath) then
    Result := cMaxImportBodyBytes
  else
    Result := cMaxRequestBodyBytes;
end;

function JsonNestingExceeds(const ABody: TBytes; AMaxDepth: Integer): Boolean;
var
  lDepth: Integer;
  lInString, lEscaped: Boolean;
  lByte: Byte;
  i: Integer;
begin
  lDepth := 0;
  lInString := False;
  lEscaped := False;
  for i := 0 to High(ABody) do
  begin
    lByte := ABody[i];
    if lInString then
    begin
      if lEscaped then
        lEscaped := False
      else if lByte = cJsonEscape then
        lEscaped := True
      else if lByte = cJsonQuote then
        lInString := False;
      Continue;
    end;
    if lByte = cJsonQuote then
      lInString := True
    else if (lByte = cJsonOpenArray) or (lByte = cJsonOpenObject) then
    begin
      Inc(lDepth);
      if lDepth > AMaxDepth then
        Exit(True);
    end
    else if ((lByte = cJsonCloseArray) or (lByte = cJsonCloseObject)) and (lDepth > 0) then
      Dec(lDepth);
  end;
  Result := False;
end;

function IsRealLoginName(const AUser: string): Boolean;
begin
  Result := (AUser.Trim <> '') and (AUser.Trim <> cLoginPlaceholder);
end;

function BearerToken(const AAuthorization: string): string;
var
  lValue: string;
begin
  Result := '';
  lValue := AAuthorization.Trim;
  if (Length(lValue) > Length(cBearerScheme)) and
     SameText(lValue.Substring(0, Length(cBearerScheme)), cBearerScheme) then
    Result := lValue.Substring(Length(cBearerScheme)).Trim;
end;

function IsMcpAuthorized(const AAuthorization, AToken: string): Boolean;
var
  lSent: string;
begin
  lSent := BearerToken(AAuthorization);
  Result := (AToken <> '') and (lSent <> '') and TCrypto.IsSameText(lSent, AToken);
end;

function OriginHostHeader(const AOrigin: string): string;
var
  lPos: Integer;
begin
  Result := '';
  lPos := AOrigin.IndexOf(cSchemeSeparator);
  if lPos <= 0 then
    Exit;
  Result := AOrigin.Substring(lPos + Length(cSchemeSeparator));
  lPos := Result.IndexOfAny(['/', '?', '#']);
  if lPos >= 0 then
    Result := Result.Substring(0, lPos);
  Result := Result.Trim;
end;

function IsDownloadTokenPath(const APath: string): Boolean;
begin
  Result := TRegEx.IsMatch(APath, cDownloadPathPattern);
end;

procedure NewWarmupToken;
begin
  GWarmToken := TCrypto.SecureRandomHex(cTokenRandomBytes);
end;

function IsWarmupRequest(const AHeaderValue: string): Boolean;
var
  lToken: string;
begin
  lToken := GWarmToken;
  Result := (lToken <> '') and (AHeaderValue <> '') and TCrypto.IsSameText(AHeaderValue, lToken);
end;

{ TDownloadTokens }

constructor TDownloadTokens.Create(ALifetimeMs: Integer);
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FTokens := TDictionary<string, TTokenEntry>.Create;
  if ALifetimeMs > 0 then
    FLifetimeMs := UInt64(ALifetimeMs)
  else
    FLifetimeMs := 0;
end;

destructor TDownloadTokens.Destroy;
begin
  FreeAndNil(FTokens);
  FreeAndNil(FLock);
  inherited;
end;

procedure TDownloadTokens.PruneLocked(ANowMs: UInt64);
var
  lPair: TPair<string, TTokenEntry>;
  lExpired: TList<string>;
  lKey: string;
begin
  lExpired := TList<string>.Create;
  try
    for lPair in FTokens do
      if lPair.Value.ExpiryMs <= ANowMs then
        lExpired.Add(lPair.Key);
    for lKey in lExpired do
      FTokens.Remove(lKey);
  finally
    FreeAndNil(lExpired);
  end;
end;

function TDownloadTokens.Issue(const APath: string): string;
var
  lNowMs: UInt64;
  lEntry: TTokenEntry;
begin
  // CSPRNG, not GUIDs (on Linux TGUID.NewGuid is time-based, i.e. guessable)
  Result := TCrypto.SecureRandomHex(cTokenRandomBytes);
  lNowMs := TThread.GetTickCount64;
  lEntry.Path := PathWithoutQuery(APath);
  lEntry.ExpiryMs := lNowMs + FLifetimeMs;
  FLock.Acquire;
  try
    PruneLocked(lNowMs);
    if FTokens.Count >= cMaxTokens then
      FTokens.Clear; // only live tokens are lost - a new click issues another
    FTokens.AddOrSetValue(Result, lEntry);
  finally
    FLock.Release;
  end;
end;

function TDownloadTokens.IsValid(const AToken, APath: string): Boolean;
var
  lEntry: TTokenEntry;
begin
  Result := False;
  if AToken = '' then
    Exit;
  FLock.Acquire;
  try
    if not FTokens.TryGetValue(AToken, lEntry) then
      Exit;
    if lEntry.ExpiryMs <= TThread.GetTickCount64 then
    begin
      FTokens.Remove(AToken);
      Exit;
    end;
    Result := lEntry.Path = PathWithoutQuery(APath);
  finally
    FLock.Release;
  end;
end;

initialization
  GDownloadTokens := TDownloadTokens.Create;

finalization
  FreeAndNil(GDownloadTokens);

end.
