unit IPTV.App.Runner;

{ The application's dedicated worker thread.

  Best practice for a service: never run the real work on the host's control
  thread. The host (Windows service, systemd daemon, or the VCL dev form) only
  *controls* this runner — create it to start, SignalStop/StopAndWait to stop.
  The runner owns the TAppContext for its whole lifetime and runs it on its own
  thread, so the host stays free to answer control requests immediately.

  The life cycle (Startup / wait for stop / Shutdown, state, start-done event) is
  the shared mvr.Core.Worker.TWorkerRunner. This class adds the app: the context is
  created up-front in the constructor (so Context is reachable right away), the
  heavy Start (open DB, bind HTTP, launch scheduler) runs in Startup on the worker
  thread, and Shutdown stops and frees it. Creating the runner starts the thread. }

interface

uses
  // RTL
  System.SysUtils,
  // mvrCommon
  mvr.Core.Worker,
  // Own units
  IPTV.App.Config,
  IPTV.App.Context,
  IPTV.Ingest.Service;

type
  /// Dedicated worker thread that owns and runs the TAppContext.
  TAppRunner = class(TWorkerRunner)
  private
    FConfig: TAppConfig;
    FLog: TLogProc;
    FContext: TAppContext;
    FStartError: string;
    procedure DoLog(const AText: string);
    procedure ReleaseContext;
    function GetStarted: Boolean;
  protected
    /// Starts the context (worker thread); a failure stops it again and fails the start.
    procedure Startup; override;
    /// Stops and frees the context (worker thread).
    procedure Shutdown; override;
  public
    /// AConfigPath is forwarded to TAppContext: where settings are loaded/saved
    /// (empty => config.json next to the exe). The Windows Service passes a
    /// writable ProgramData path. The worker thread starts at once.
    constructor Create(const AConfig: TAppConfig; const ALog: TLogProc = nil;
      const AConfigPath: string = '');
    /// Stops the worker (if needed) and frees a context that was never started.
    destructor Destroy; override;
    /// Valid once created; check Started before use.
    property Context: TAppContext read FContext;
    /// True while the context is started and running.
    property Started: Boolean read GetStarted;
    /// The start failure ('' = none / not finished). Hosts report it: the Windows
    /// Service stops itself, the daemon exits non-zero (so systemd restarts it).
    property StartError: string read FStartError;
  end;

implementation

const
  cStackHeader = 'Stack:';

constructor TAppRunner.Create(const AConfig: TAppConfig; const ALog: TLogProc;
  const AConfigPath: string);
begin
  inherited Create; // suspended
  FConfig := AConfig;
  FLog := ALog;
  FContext := TAppContext.Create(FConfig, FLog, AConfigPath); // exists immediately; Start runs on the thread
  Start;
end;

destructor TAppRunner.Destroy;
begin
  inherited; // StopAndWait: Shutdown has run on the worker
  // the thread ended before Startup (stopped right after creation): nothing else frees it
  ReleaseContext;
end;

procedure TAppRunner.DoLog(const AText: string);
begin
  if Assigned(FLog) then
    FLog(AText);
end;

procedure TAppRunner.ReleaseContext;
begin
  if not Assigned(FContext) then
    Exit;
  FContext.Stop;
  if FContext.Abandoned then
    // a refresh still runs on another thread and uses the context: freeing it
    // would be a use-after-free once that refresh ends - leave it to the exit
    FContext := nil
  else
    FreeAndNil(FContext);
end;

function TAppRunner.GetStarted: Boolean;
begin
  Result := State = TWorkerState.Running;
end;

procedure TAppRunner.Startup;
begin
  try
    FContext.Start;
  except
    on E: Exception do
    begin
      // surface bind failures etc. instead of hanging silently on "Starting..."
      FStartError := Format('%s: %s', [E.ClassName, E.Message]);
      DoLog(Format('START FAILED: %s (is port %d already in use?)', [FStartError, FConfig.HttpPort]));
      // only when the host installed a stack hook (the Windows Service: mvr.Win.StackTrace)
      if E.StackTrace <> '' then
        DoLog(cStackHeader + sLineBreak + E.StackTrace.TrimRight);
      ReleaseContext; // Shutdown does not run after a failed Startup
      raise;
    end;
  end;
  DoLog(Format('Listening on port %d (HTTPS=%s) - ready.',
    [FConfig.HttpPort, BoolToStr(FConfig.UseHttps, True)]));
end;

procedure TAppRunner.Shutdown;
begin
  ReleaseContext;
end;

end.
