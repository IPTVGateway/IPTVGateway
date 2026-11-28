unit IPTV.Source.Tls;

{ TLS for the Indy HTTP clients (quality probe, stream relay).

  Indy's own OpenSSL IOHandler (as shipped with Delphi 13) only loads OpenSSL 1.0.x,
  which no current Linux ships - in the Docker image (Debian, OpenSSL 3) every https
  probe/relay failed with "Could not load SSL library" (GitHub issue #2). TaurusTLS
  (backend/3thParty/TaurusTLS) is a drop-in Indy IOHandler for OpenSSL 3.x/4.x.

  OpenSSL is loaded once, on the first TLS handler, from the system (Linux:
  libssl.so.3 / libcrypto.so.3; Windows: libssl-3.dll / libcrypto-3.dll next to the
  exe or on the PATH). Ingest/EPG don't need this: they use System.Net.HttpClient. }

interface

uses
  // RTL
  System.SysUtils,
  System.Classes,
  // third-party
  IdSSL;

type
  /// OpenSSL 3 could not be loaded (libraries missing or too old).
  ETlsUnavailable = class(Exception);

/// A TLS client IOHandler for a TIdHTTP (owned by AOwner). Loads OpenSSL on first use;
/// raises ETlsUnavailable when that fails. Plain-http requests pass through untouched.
function NewTlsClientIOHandler(AOwner: TComponent): TIdSSLIOHandlerSocketBase;

implementation

uses
  // RTL
  System.SyncObjs,
  // third-party
  TaurusTLS,
  TaurusTLSLoader;

const
  cMsgOpenSslMissing = 'Could not load the OpenSSL 3 libraries (Linux: libssl.so.3 / libcrypto.so.3, ' +
    'Windows: libssl-3.dll / libcrypto-3.dll next to the program)';

var
  GTlsLock: TCriticalSection;
  GTlsLoaded: Boolean;

procedure EnsureOpenSsl;
begin
  GTlsLock.Acquire;
  try
    if GTlsLoaded then
      Exit;
    try
      GTlsLoaded := GetOpenSSLLoader.Load;
    except
      on E: Exception do
        raise ETlsUnavailable.Create(cMsgOpenSslMissing + ': ' + E.Message);
    end;
    if not GTlsLoaded then
      raise ETlsUnavailable.Create(cMsgOpenSslMissing);
  finally
    GTlsLock.Release;
  end;
end;

function NewTlsClientIOHandler(AOwner: TComponent): TIdSSLIOHandlerSocketBase;
var
  lHandler: TTaurusTLSIOHandlerSocket;
begin
  EnsureOpenSsl;
  lHandler := TTaurusTLSIOHandlerSocket.Create(AOwner);
  lHandler.SSLOptions.MinTLSVersion := TLSv1_2;
  // no certificate verification - the same as Indy's handler did before: provider
  // streaming nodes (load balancers, CDNs, bare IPs) often present a certificate for
  // another name, and a box playing the same URL directly doesn't verify either
  lHandler.SSLOptions.VerifyMode := [];
  lHandler.SSLOptions.VerifyHostname := False;
  Result := lHandler;
end;

initialization
  GTlsLock := TCriticalSection.Create;

finalization
  FreeAndNil(GTlsLock);

end.
