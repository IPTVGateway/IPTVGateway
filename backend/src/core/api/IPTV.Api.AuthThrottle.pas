unit IPTV.Api.AuthThrottle;

{ The failed-login lockout of this service: the shared engine (mvr.Core.AuthThrottle.TAuthThrottle, extracted from
  this unit) with IPTVGateway's limits, its lockout surfaces and the process-wide instance. Guessing an admin
  password, a bouquet login or the MCP token is cut down to a few tries: after cAuthMaxFailures failures within
  cAuthFailureWindowSec, every request with that key is answered 429 for cAuthLockoutSec. Used by the MARS request
  hooks (admin API, Xtream/M3U/XMLTV endpoints, MCP) and by the stream relay. }

interface

uses
  // mvrCommon
  mvr.Core.AuthThrottle;

const
  /// <summary>Failed logins allowed per window before the lockout.</summary>
  cAuthMaxFailures = 10;
  /// <summary>Length of the counting window, seconds.</summary>
  cAuthFailureWindowSec = 300;
  /// <summary>Lockout after too many failures, seconds.</summary>
  cAuthLockoutSec = 300;
  /// <summary>HTTP status of a locked-out request.</summary>
  cHttpTooManyRequests = TAuthThrottle.cHttpTooManyRequests;
  /// <summary>Lockout surface of the admin API (/api).</summary>
  cSurfaceAdmin = 'admin';
  /// <summary>Lockout surface of the box endpoints (Xtream/M3U/XMLTV/relay).</summary>
  cSurfaceBox = 'box';
  /// <summary>Lockout surface of the MCP endpoint (a wrong token can't lock the web app).</summary>
  cSurfaceMcp = 'mcp';
  /// <summary>Header a reverse proxy puts the original client address in.</summary>
  cHeaderForwardedFor = TAuthThrottle.scHeaderForwardedFor;
  /// <summary>Header of the server's own startup warm-up requests (their failures
  /// don't count).</summary>
  cWarmupHeader = 'X-IPTV-Warmup';

var
  /// <summary>The process-wide throttle (created in initialization).</summary>
  GAuthThrottle: TAuthThrottle;

implementation

uses
  // RTL
  System.SysUtils;

initialization
  GAuthThrottle := TAuthThrottle.Create(cAuthMaxFailures, cAuthFailureWindowSec, cAuthLockoutSec);

finalization
  FreeAndNil(GAuthThrottle);

end.
