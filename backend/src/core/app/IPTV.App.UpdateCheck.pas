unit IPTV.App.UpdateCheck;

{ Daily "is there a newer version?" check.

  Once a day the service downloads a tiny version.json asset of the LATEST GitHub
  release (a JSON object with one field, version: "1.2.42") and compares it with APP_VERSION; the web app shows
  a notice when a newer version exists. Nothing about this install is sent: it is a
  plain anonymous GET (GitHub only sees the IP address, as with a docker pull).

  The time of the last successful check is kept in the store's app state, so a
  restart (or a restart loop) does not check again within the interval. Can be
  switched off (config.json "updateCheck": false, or Settings).

  Version compare, manifest parsing and the due rule come from mvrCommon (TAppVersion,
  TUpdateCheck, TGitHubRepo); the download stays here on the caller's HTTP client (Indy /
  System.Net, so it also runs in the Linux64 daemon). }

interface

uses
  // RTL
  System.Classes,
  System.SysUtils,
  System.SyncObjs,
  // mvrCommon
  mvr.Core.UpdateCheck;

const
  /// <summary>Owner of the GitHub repository whose releases are checked.</summary>
  cUpdateRepoOwner = 'IPTVGateway';
  /// <summary>Name of the GitHub repository whose releases are checked.</summary>
  cUpdateRepoName = 'IPTVGateway';
  /// <summary>Hours between two successful checks.</summary>
  cUpdateCheckIntervalHours = 24;
  /// <summary>Hours until a failed check is retried.</summary>
  cUpdateRetryHours = 1;
  /// <summary>App state: UTC time (ISO 8601) of the last successful check.</summary>
  cStateUpdateCheckedUtc = 'update.checked_utc';
  /// <summary>App state: the latest version that check found.</summary>
  cStateUpdateLatest = 'update.latest_version';

type
  /// <summary>GETs a URL as text; raises on a transport or HTTP error.</summary>
  TUpdateFetch = reference to function(const AUrl: string): string;
  /// <summary>Reads an app-state value ('' = none).</summary>
  TUpdateStateLoad = reference to function(const AKey: string): string;
  /// <summary>Writes an app-state value.</summary>
  TUpdateStateSave = reference to procedure(const AKey, AValue: string);
  /// <summary>A log line.</summary>
  TUpdateLog = reference to procedure(const AText: string);

  /// <summary>What the last check found (a snapshot).</summary>
  TUpdateInfo = record
    Enabled: Boolean;
    Current: string;
    Latest: string;        // '' = not known (yet)
    CheckedUtc: TDateTime; // 0 = never
    LastError: string;     // '' = the last attempt worked
    /// <summary>True when Latest is a newer version than Current.</summary>
    function Available: Boolean;
    /// <summary>The release page of Latest ('' when not known).</summary>
    function ReleaseUrl: string;
  end;

  /// <summary>Background thread that runs the check (see the unit comment).</summary>
  TUpdateChecker = class(TThread)
  private
    FLock: TObject;
    FWake: TEvent;
    FInfo: TUpdateInfo;
    FNextTryUtc: TDateTime; // after a failure: not before this time
    FFailureLogged: Boolean;
    FFetch: TUpdateFetch;
    FLoad: TUpdateStateLoad;
    FSave: TUpdateStateSave;
    FLog: TUpdateLog;
    FStartDelayMs: Cardinal;
    procedure LoadState;
    procedure CheckNow;
    function IsDue: Boolean;
    procedure DoLog(const AText: string);
  protected
    procedure Execute; override;
    procedure TerminatedSet; override;
  public
    /// <summary>Starts the thread. AFetch / ALoad / ASave / ALog run on it; ALoad and
    /// ASave may be nil (no persistence). The first check waits AStartDelayMs.</summary>
    constructor Create(AEnabled: Boolean; const ACurrentVersion: string; const AFetch: TUpdateFetch;
      const ALoad: TUpdateStateLoad; const ASave: TUpdateStateSave; const ALog: TUpdateLog;
      AStartDelayMs: Cardinal);
    destructor Destroy; override;
    /// <summary>Switch the check on/off (on: checks soon when it is due).</summary>
    procedure SetEnabled(AEnabled: Boolean);
    /// <summary>A thread-safe copy of the current state.</summary>
    function Info: TUpdateInfo;
  end;

/// <summary>The GitHub repository whose releases are checked.</summary>
function UpdateRepo: TGitHubRepo;
/// <summary>The version.json asset of the latest release (written by deploy\docker\build.ps1 as
/// {"version": "x.y.z"}; every release carries it).</summary>
function UpdateManifestUrl: string;

implementation

uses
  // RTL
  System.DateUtils,
  // mvrCommon
  mvr.Core.Version,
  // own units
  IPTV.Core.Utils;

const
  cHttpsScheme = 'https://';
  // the thread re-checks at least this often (and wakes at once on Terminate/SetEnabled)
  cWakeSliceMs = 60000;
  cAutoReset = False;
  cInitiallyNonSignaled = False;
  cCreateSuspended = False;

function UpdateRepo: TGitHubRepo;
begin
  Result := TGitHubRepo.Create(cUpdateRepoOwner, cUpdateRepoName);
end;

function UpdateManifestUrl: string;
begin
  Result := cHttpsScheme + TUpdateCheck.scGitHubHost + UpdateRepo.VersionAssetPath;
end;

{ TUpdateInfo }

function TUpdateInfo.Available: Boolean;
begin
  Result := Enabled and TAppVersion.IsNewer(Latest, Current);
end;

function TUpdateInfo.ReleaseUrl: string;
begin
  if Latest = '' then
    Result := ''
  else
    Result := UpdateRepo.ReleaseTagUrl(Latest);
end;

{ TUpdateChecker }

constructor TUpdateChecker.Create(AEnabled: Boolean; const ACurrentVersion: string;
  const AFetch: TUpdateFetch; const ALoad: TUpdateStateLoad; const ASave: TUpdateStateSave;
  const ALog: TUpdateLog; AStartDelayMs: Cardinal);
begin
  FLock := TObject.Create;
  FWake := TEvent.Create(nil, cAutoReset, cInitiallyNonSignaled, '');
  FInfo := Default(TUpdateInfo);
  FInfo.Enabled := AEnabled;
  FInfo.Current := ACurrentVersion;
  FFetch := AFetch;
  FLoad := ALoad;
  FSave := ASave;
  FLog := ALog;
  FStartDelayMs := AStartDelayMs;
  inherited Create(cCreateSuspended);
  FreeOnTerminate := False;
end;

destructor TUpdateChecker.Destroy;
begin
  inherited; // joins the thread before the event and lock it uses are freed
  FreeAndNil(FWake);
  FreeAndNil(FLock);
end;

procedure TUpdateChecker.TerminatedSet;
begin
  FWake.SetEvent;
  inherited;
end;

procedure TUpdateChecker.DoLog(const AText: string);
begin
  if Assigned(FLog) then
    try
      FLog(AText);
    except
      // a log failure must not stop the checker
    end;
end;

procedure TUpdateChecker.SetEnabled(AEnabled: Boolean);
begin
  TMonitor.Enter(FLock);
  try
    FInfo.Enabled := AEnabled;
  finally
    TMonitor.Exit(FLock);
  end;
  FWake.SetEvent;
end;

function TUpdateChecker.Info: TUpdateInfo;
begin
  TMonitor.Enter(FLock);
  try
    Result := FInfo;
  finally
    TMonitor.Exit(FLock);
  end;
end;

// the previous check (a restart within the interval does not check again)
procedure TUpdateChecker.LoadState;
var
  lChecked: TDateTime;
  lLatest: string;
begin
  if not Assigned(FLoad) then
    Exit;
  try
    lChecked := IsoUtcToDateTime(FLoad(cStateUpdateCheckedUtc));
    lLatest := FLoad(cStateUpdateLatest);
  except
    Exit; // a failing store: run from memory
  end;
  if not TAppVersion.IsVersion(lLatest) then
    lLatest := '';
  TMonitor.Enter(FLock);
  try
    FInfo.CheckedUtc := lChecked;
    FInfo.Latest := lLatest;
  finally
    TMonitor.Exit(FLock);
  end;
end;

function TUpdateChecker.IsDue: Boolean;
var
  lInfo: TUpdateInfo;
  lNow: TDateTime;
begin
  lInfo := Info;
  lNow := NowUtc;
  Result := lInfo.Enabled and TUpdateCheck.IsDue(lInfo.CheckedUtc, lNow, cUpdateCheckIntervalHours) and
    (lNow >= FNextTryUtc);
end;

procedure TUpdateChecker.CheckNow;
var
  lText, lVersion, lPrevious: string;
  lRelease: TReleaseInfo;
  lNow: TDateTime;
begin
  lNow := NowUtc;
  try
    lText := FFetch(UpdateManifestUrl);
    if not TUpdateCheck.ParseRelease(lText, UpdateRepo, lRelease) then
      raise Exception.Create('version.json has an unexpected format');
    lVersion := lRelease.Version;
  except
    on E: Exception do
    begin
      FNextTryUtc := IncHour(lNow, cUpdateRetryHours);
      TMonitor.Enter(FLock);
      try
        FInfo.LastError := E.Message;
      finally
        TMonitor.Exit(FLock);
      end;
      // once per run of failures: an install without internet must not fill the log
      if not FFailureLogged then
        DoLog('Update check failed (retried hourly): ' + E.Message);
      FFailureLogged := True;
      Exit;
    end;
  end;
  FFailureLogged := False;
  FNextTryUtc := 0;
  TMonitor.Enter(FLock);
  try
    lPrevious := FInfo.Latest;
    FInfo.Latest := lVersion;
    FInfo.CheckedUtc := lNow;
    FInfo.LastError := '';
  finally
    TMonitor.Exit(FLock);
  end;
  if Assigned(FSave) then
    try
      FSave(cStateUpdateCheckedUtc, DateTimeToIsoUtc(lNow));
      FSave(cStateUpdateLatest, lVersion);
    except
      // not persisted: the next start simply checks again
    end;
  if (lVersion <> lPrevious) and TAppVersion.IsNewer(lVersion, FInfo.Current) then
    DoLog(Format('Update available: version %s (running %s) - %s',
      [lVersion, FInfo.Current, UpdateRepo.ReleaseTagUrl(lVersion)]));
end;

procedure TUpdateChecker.Execute;
begin
  LoadState;
  // not during startup (warm-up, first box requests); Terminate wakes this at once
  FWake.WaitFor(FStartDelayMs);
  while not Terminated do
  begin
    if IsDue then
      CheckNow;
    FWake.WaitFor(cWakeSliceMs);
  end;
end;

end.
