unit IPTV.Api.Mars.Mcp;

{ MCP server (Model Context Protocol) for AI agents, at POST /mcp on the HTTP port:
  MARS's TMCPResource (Streamable HTTP, JSON-RPC 2.0, stateless) with READ-ONLY tools
  over the core (sources, catalog, bouquets, EPG, log). Nothing here changes data.

  Access: off unless config.json mcpEnabled AND an mcpToken is set; the client sends
  "Authorization: Bearer <mcpToken>". IPTV.Api.Server checks that before MARS parses
  the body (404 while off, 401 + lockout on a wrong token, Origin rule); EnsureAuthenticated
  checks it again here.

  Never in a result: provider URLs (they carry the provider login), passwords, box
  logins, tokens. Tool results are JSON objects (MCP structuredContent). }

interface

uses
  // RTL
  System.JSON,
  // third-party
  MARS.Core.Attributes,
  MARS.MCP.Attributes,
  MARS.MCP.Resource;

const
  /// First URL segment of the MCP endpoint.
  cMcpRoot = 'mcp';

type
  /// <summary>The gateway's MCP endpoint (read-only tools).</summary>
  [Path(cMcpRoot)
  , MCPServerInfo('IPTV Gateway', '1.0.0',
      'IPTV Gateway merges several IPTV providers (sources: Xtream portals or M3U playlists) ' +
      'into curated bouquets (output lists with groups and channels) that IPTV boxes and Plex ' +
      'use. The catalog holds everything the providers offer; a bouquet holds the channels the ' +
      'owner picked, renamed, grouped and numbered. These tools only READ: use them to answer ' +
      'questions about the sources, the catalog, the bouquets, the TV guide (EPG) and the ' +
      'service log. Changes are made by the owner in the web app.')]
  TGatewayMcpResource = class(TMCPResource)
  protected
    /// 401 unless the MCP server is on and the request carries its token (the server's
    /// pre-check already refused it; this guards the resource on its own).
    function EnsureAuthenticated: Boolean; override;
  public
    [MCPTool('get_status', 'Version, update notice, counts of sources/bouquets and refresh state of the gateway.')]
    function GetStatus: TJSONObject;

    [MCPTool('list_sources', 'The configured providers (sources): id, name, kind, enabled content ' +
      'types, account status, last refresh and the result of the last refresh. No URLs or logins.')]
    function ListSources: TJSONObject;

    [MCPTool('search_catalog', 'Searches the catalog (everything the providers offer) by channel name. ' +
      'Returns matching streams with id, source, group, guide id (tvg-id) and catch-up days.')]
    function SearchCatalog(
      [MCPParam('query', 'Text the channel name contains (case-insensitive); empty = all')] const AQuery: string;
      [MCPParam('sourceId', 'Only this source (0 = all sources)'), MCPDefault('0')] ASourceId: Integer;
      [MCPParam('type', 'live, movie, series or radio (empty = all types)'), MCPDefault('"live"')] const AType: string;
      [MCPParam('onlyNew', 'Only items flagged new since the owner last looked'), MCPDefault('false')] AOnlyNew: Boolean;
      [MCPParam('limit', 'Maximum results (1-200)'), MCPDefault('25')] ALimit: Integer): TJSONObject;

    [MCPTool('get_new_counts', 'How many catalog groups and channels are new (not yet seen by the owner).')]
    function GetNewCounts(
      [MCPParam('sourceId', 'Only this source (0 = all sources)'), MCPDefault('0')] ASourceId: Integer;
      [MCPParam('type', 'live, movie, series or radio (empty = all types)'), MCPDefault('""')] const AType: string): TJSONObject;

    [MCPTool('list_bouquets', 'The bouquets (curated output lists): id, name, enabled, mirror and relay ' +
      'mode, number of groups and channels. No logins.')]
    function ListBouquets: TJSONObject;

    [MCPTool('get_bouquet', 'The channels of one bouquet as the boxes see them: groups in output order ' +
      '(favorites first), each with its channels (number, name, guide id, source).')]
    function GetBouquet(
      [MCPParam('bouquetId', 'Id from list_bouquets')] ABouquetId: Integer;
      [MCPParam('group', 'Only groups whose name contains this text (empty = all)'), MCPDefault('""')] const AGroup: string): TJSONObject;

    [MCPTool('get_epg', 'TV guide of one guide id (tvg-id): the programmes from now on.')]
    function GetEpg(
      [MCPParam('tvgId', 'Guide id of the channel (tvgId from search_catalog or get_bouquet)')] const ATvgId: string;
      [MCPParam('hours', 'How many hours ahead (1-72)'), MCPDefault('12')] AHours: Integer): TJSONObject;

    [MCPTool('whats_on', 'What is on now (and next) on the live channels of a bouquet, from the gateway''s own guide.')]
    function WhatsOn(
      [MCPParam('bouquetId', 'Id from list_bouquets')] ABouquetId: Integer;
      [MCPParam('group', 'Only groups whose name contains this text (empty = all)'), MCPDefault('""')] const AGroup: string): TJSONObject;

    [MCPTool('get_log', 'The newest lines of the service log (kept in memory), optionally only the problems.')]
    function GetLog(
      [MCPParam('onlyProblems', 'Only lines that look like an error or warning'), MCPDefault('true')] AOnlyProblems: Boolean;
      [MCPParam('lines', 'Maximum lines (1-500)'), MCPDefault('100')] ALines: Integer): TJSONObject;
  end;

implementation

uses
  // RTL
  System.SysUtils,
  System.DateUtils,
  System.Math,
  System.RegularExpressions,
  System.Generics.Collections,
  // third-party
  MARS.Core.Registry,
  // mvrCommon
  mvr.Core.LogRing,
  // own units
  IPTV.Model.Types,
  IPTV.Model.Source,
  IPTV.Model.Catalog,
  IPTV.Model.Epg,
  IPTV.Model.CustomList,
  IPTV.Storage.Intf,
  IPTV.App.Config,
  IPTV.App.Context,
  IPTV.App.UpdateCheck,
  IPTV.Ingest.Service,
  IPTV.Core.Utils,
  IPTV.Api.Security;

const
  cHeaderAuthorization = 'Authorization';
  cHttpUnauthorized = 401;
  cHttpUnavailable = 503;
  // tool argument ranges
  cSearchLimitMin = 1;
  cSearchLimitMax = 200;
  cEpgHoursMin = 1;
  cEpgHoursMax = 72;
  cLogLinesMin = 1;
  cLogLinesMax = 500;
  // get_bouquet / whats_on: at most this many channels in one answer
  cMaxBouquetChannels = 2000;
  // whats_on: programmes of the next N days are enough for now/next
  cWhatsOnEpgDays = 1;
  // get_epg: description cut to this many characters (the guide can be wordy)
  cMaxDescriptionChars = 400;
  // same rule as the web app's Log tab "only problems" (LogView.tsx logLevel)
  cProblemPattern =
    '\b(fail(ed|ure)?|error|exception|unreachable|refused|denied|timeout|' +
    'warn(ing)?|retry|skipped|not found|401|403|404|461)\b';
  cMsgNotRunning = 'The gateway is not running yet';
  cMsgUnknownType = 'Unknown type "%s" (use live, movie, series or radio)';
  cMsgUnknownBouquet = 'No bouquet with id %d';

function ClampInt(AValue, AMin, AMax: Integer): Integer;
begin
  Result := Max(AMin, Min(AMax, AValue));
end;

procedure RequireRunning;
begin
  if App = nil then
    raise Exception.Create(cMsgNotRunning);
end;

// a catalog filter on source + type ('' = any type); an unknown type is an error
function CatalogFilter(ASourceId: Integer; const AType: string): TCatalogFilter;
begin
  Result := Default(TCatalogFilter);
  Result.SourceId := Max(0, ASourceId);
  if AType.Trim <> '' then
  begin
    Result.HasContentType := True;
    if not TryContentTypeFromString(AType.Trim, Result.ContentType) then
      raise Exception.CreateFmt(cMsgUnknownType, [AType]);
  end;
  // the owner's include/exclude filters hide streams from the catalog: so here too
  Result.UseHiddenFlag := True;
end;

function ContentTypesToJson(ATypes: TContentTypes): TJSONArray;
var
  lType: TContentType;
begin
  Result := TJSONArray.Create;
  for lType := Low(TContentType) to High(TContentType) do
    if lType in ATypes then
      Result.Add(ContentTypeNames[lType]);
end;

// '' for an unset date (0), else ISO 8601 UTC
function IsoOrEmpty(ADt: TDateTime): string;
begin
  if ADt <= 0 then
    Result := ''
  else
    Result := DateTimeToIsoUtc(ADt);
end;

function SourceNames: TDictionary<Integer, string>;
var
  lSources: TObjectList<TSourceConfig>;
  lSource: TSourceConfig;
begin
  Result := TDictionary<Integer, string>.Create;
  lSources := App.Store.LoadSources;
  try
    for lSource in lSources do
      Result.AddOrSetValue(lSource.Id, lSource.Name);
  finally
    FreeAndNil(lSources);
  end;
end;

function FindBouquet(AId: Integer): TCustomList;
var
  lLists: TObjectList<TCustomList>;
  i: Integer;
begin
  lLists := App.Store.LoadLists;
  try
    for i := 0 to lLists.Count - 1 do
      if lLists[i].Id = AId then
      begin
        Result := lLists.Extract(lLists[i]);
        Exit;
      end;
  finally
    FreeAndNil(lLists);
  end;
  raise Exception.CreateFmt(cMsgUnknownBouquet, [AId]);
end;

function GroupMatches(const AGroupName, AFilter: string): Boolean;
begin
  Result := (AFilter.Trim = '') or AGroupName.ToLower.Contains(AFilter.Trim.ToLower);
end;

function ProgrammeToJson(AProgramme: TEpgProgramme; AWithDescription: Boolean): TJSONObject;
var
  lDescription: string;
begin
  Result := TJSONObject.Create;
  Result.AddPair('title', AProgramme.Title);
  Result.AddPair('startUtc', DateTimeToIsoUtc(AProgramme.StartUtc));
  Result.AddPair('stopUtc', DateTimeToIsoUtc(AProgramme.StopUtc));
  if AProgramme.Category <> '' then
    Result.AddPair('category', AProgramme.Category);
  if AWithDescription and (AProgramme.Description <> '') then
  begin
    lDescription := AProgramme.Description;
    if Length(lDescription) > cMaxDescriptionChars then
      lDescription := lDescription.Substring(0, cMaxDescriptionChars) + '...';
    Result.AddPair('description', lDescription);
  end;
end;

{ TGatewayMcpResource }

function TGatewayMcpResource.EnsureAuthenticated: Boolean;
begin
  Result := (App <> nil) and App.Config.McpEnabled and
    IsMcpAuthorized(Request.GetHeaderParamValue(cHeaderAuthorization), App.Config.McpToken);
  if not Result then
  begin
    if App = nil then
      Response.StatusCode := cHttpUnavailable
    else
      Response.StatusCode := cHttpUnauthorized;
    Response.Content := '';
  end;
end;

function TGatewayMcpResource.GetStatus: TJSONObject;
var
  lInfo: TUpdateInfo;
  lUpdate, lRefresh: TJSONObject;
  lStatuses: TArray<TIngestStatus>;
  lStatus: TIngestStatus;
  lSources: TObjectList<TSourceConfig>;
  lLists: TObjectList<TCustomList>;
  lRunning, lFailed, lEnabled: Integer;
  lSource: TSourceConfig;
begin
  RequireRunning;
  Result := TJSONObject.Create;
  try
    Result.AddPair('product', 'IPTV Gateway');
    Result.AddPair('version', APP_VERSION);
    lInfo := App.UpdateInfo;
    lUpdate := TJSONObject.Create;
    Result.AddPair('update', lUpdate);
    lUpdate.AddPair('checkEnabled', TJSONBool.Create(lInfo.Enabled));
    lUpdate.AddPair('latest', lInfo.Latest);
    lUpdate.AddPair('available', TJSONBool.Create(lInfo.Available));
    lSources := App.Store.LoadSources;
    try
      lEnabled := 0;
      for lSource in lSources do
        if lSource.Enabled then
          Inc(lEnabled);
      Result.AddPair('sources', TJSONNumber.Create(lSources.Count));
      Result.AddPair('enabledSources', TJSONNumber.Create(lEnabled));
    finally
      FreeAndNil(lSources);
    end;
    lLists := App.Store.LoadLists;
    try
      Result.AddPair('bouquets', TJSONNumber.Create(lLists.Count));
    finally
      FreeAndNil(lLists);
    end;
    lStatuses := App.Ingest.GetStatus;
    lRunning := 0;
    lFailed := 0;
    for lStatus in lStatuses do
    begin
      if lStatus.Running then
        Inc(lRunning);
      if lStatus.Error <> '' then
        Inc(lFailed);
    end;
    lRefresh := TJSONObject.Create;
    Result.AddPair('refresh', lRefresh);
    lRefresh.AddPair('dailyAt', Format('%.2d:%.2d', [App.Config.RefreshHour, App.Config.RefreshMinute]));
    lRefresh.AddPair('running', TJSONNumber.Create(lRunning));
    lRefresh.AddPair('sourcesWithError', TJSONNumber.Create(lFailed));
    Result.AddPair('streamRelay', TJSONBool.Create(App.Config.ProxyStreams));
  except
    FreeAndNil(Result);
    raise;
  end;
end;

function TGatewayMcpResource.ListSources: TJSONObject;
var
  lSources: TObjectList<TSourceConfig>;
  lSource: TSourceConfig;
  lStatuses: TArray<TIngestStatus>;
  lStatus: TIngestStatus;
  lArray: TJSONArray;
  lEntry, lLast: TJSONObject;
begin
  RequireRunning;
  lStatuses := App.Ingest.GetStatus;
  Result := TJSONObject.Create;
  try
    lArray := TJSONArray.Create;
    Result.AddPair('sources', lArray);
    lSources := App.Store.LoadSources;
    try
      for lSource in lSources do
      begin
        lEntry := TJSONObject.Create;
        lArray.Add(lEntry);
        lEntry.AddPair('id', TJSONNumber.Create(lSource.Id));
        lEntry.AddPair('name', lSource.Name);
        lEntry.AddPair('kind', SourceKindNames[lSource.Kind]);
        lEntry.AddPair('enabled', TJSONBool.Create(lSource.Enabled));
        lEntry.AddPair('contentTypes', ContentTypesToJson(lSource.ContentTypes));
        lEntry.AddPair('lastRefreshUtc', IsoOrEmpty(lSource.LastRefreshUtc));
        if lSource.AccountStatus <> '' then
          lEntry.AddPair('accountStatus', lSource.AccountStatus);
        if lSource.ExpiresUtc > 0 then
          lEntry.AddPair('accountExpiresUtc', DateTimeToIsoUtc(lSource.ExpiresUtc));
        if lSource.MaxConnections > 0 then
          lEntry.AddPair('maxConnections', TJSONNumber.Create(lSource.MaxConnections));
        for lStatus in lStatuses do
          if lStatus.SourceId = lSource.Id then
          begin
            lLast := TJSONObject.Create;
            lEntry.AddPair('lastRefresh', lLast);
            lLast.AddPair('running', TJSONBool.Create(lStatus.Running));
            lLast.AddPair('finishedUtc', IsoOrEmpty(lStatus.FinishedUtc));
            lLast.AddPair('streams', TJSONNumber.Create(lStatus.Streams));
            lLast.AddPair('categories', TJSONNumber.Create(lStatus.Categories));
            lLast.AddPair('programmes', TJSONNumber.Create(lStatus.Programmes));
            lLast.AddPair('error', lStatus.Error);
            Break;
          end;
      end;
    finally
      FreeAndNil(lSources);
    end;
  except
    FreeAndNil(Result);
    raise;
  end;
end;

function TGatewayMcpResource.SearchCatalog(const AQuery: string; ASourceId: Integer; const AType: string;
  AOnlyNew: Boolean; ALimit: Integer): TJSONObject;
var
  lFilter: TCatalogFilter;
  lStreams: TStreamItemList;
  lStream: TStreamItem;
  lNames: TDictionary<Integer, string>;
  lArray: TJSONArray;
  lEntry: TJSONObject;
  lName: string;
begin
  RequireRunning;
  lFilter := CatalogFilter(ASourceId, AType);
  lFilter.Search := AQuery.Trim;
  lFilter.OnlyNew := AOnlyNew;
  lFilter.Limit := ClampInt(ALimit, cSearchLimitMin, cSearchLimitMax);
  Result := TJSONObject.Create;
  try
    Result.AddPair('total', TJSONNumber.Create(App.Store.CountStreams(lFilter)));
    lArray := TJSONArray.Create;
    Result.AddPair('streams', lArray);
    lNames := SourceNames;
    try
      lStreams := App.Store.LoadStreams(lFilter);
      try
        for lStream in lStreams do
        begin
          lEntry := TJSONObject.Create;
          lArray.Add(lEntry);
          lEntry.AddPair('streamId', TJSONNumber.Create(lStream.Id));
          lEntry.AddPair('name', lStream.Name);
          lEntry.AddPair('type', ContentTypeNames[lStream.ContentType]);
          lEntry.AddPair('group', lStream.GroupTitle);
          lEntry.AddPair('sourceId', TJSONNumber.Create(lStream.SourceId));
          if lNames.TryGetValue(lStream.SourceId, lName) then
            lEntry.AddPair('source', lName);
          if lStream.TvgId <> '' then
            lEntry.AddPair('tvgId', lStream.TvgId);
          if lStream.ArchiveDays > 0 then
            lEntry.AddPair('catchupDays', TJSONNumber.Create(lStream.ArchiveDays));
          lEntry.AddPair('isNew', TJSONBool.Create(lStream.IsNew));
        end;
      finally
        FreeAndNil(lStreams);
      end;
    finally
      FreeAndNil(lNames);
    end;
  except
    FreeAndNil(Result);
    raise;
  end;
end;

function TGatewayMcpResource.GetNewCounts(ASourceId: Integer; const AType: string): TJSONObject;
var
  lCounts: TNewCounts;
begin
  RequireRunning;
  lCounts := App.Store.CountNew(CatalogFilter(ASourceId, AType));
  Result := TJSONObject.Create;
  Result.AddPair('newGroups', TJSONNumber.Create(lCounts.Categories));
  Result.AddPair('newChannels', TJSONNumber.Create(lCounts.Streams));
end;

function TGatewayMcpResource.ListBouquets: TJSONObject;
var
  lLists: TObjectList<TCustomList>;
  lList: TCustomList;
  lGroups: TCustomGroupList;
  lChannels: TOutputChannelList;
  lArray: TJSONArray;
  lEntry: TJSONObject;
begin
  RequireRunning;
  Result := TJSONObject.Create;
  try
    lArray := TJSONArray.Create;
    Result.AddPair('bouquets', lArray);
    lLists := App.Store.LoadLists;
    try
      for lList in lLists do
      begin
        lEntry := TJSONObject.Create;
        lArray.Add(lEntry);
        lEntry.AddPair('id', TJSONNumber.Create(lList.Id));
        lEntry.AddPair('name', lList.Name);
        lEntry.AddPair('enabled', TJSONBool.Create(lList.Enabled));
        // a box without a login gets the default bouquet
        lEntry.AddPair('needsLogin', TJSONBool.Create(lList.OutputUsername <> ''));
        if lList.MirrorOfListId > 0 then
          lEntry.AddPair('mirrorOfBouquetId', TJSONNumber.Create(lList.MirrorOfListId));
        lEntry.AddPair('relayMode', ListProxyModeToString(lList.ProxyMode));
        lGroups := App.Store.LoadGroups(lList.Id);
        try
          lEntry.AddPair('groups', TJSONNumber.Create(lGroups.Count));
        finally
          FreeAndNil(lGroups);
        end;
        // the channels the boxes get (a mirror: its master's)
        lChannels := App.Store.LoadOutputChannels(lList.Id);
        try
          lEntry.AddPair('channels', TJSONNumber.Create(lChannels.Count));
        finally
          FreeAndNil(lChannels);
        end;
      end;
    finally
      FreeAndNil(lLists);
    end;
  except
    FreeAndNil(Result);
    raise;
  end;
end;

function TGatewayMcpResource.GetBouquet(ABouquetId: Integer; const AGroup: string): TJSONObject;
var
  lList: TCustomList;
  lChannels: TOutputChannelList;
  lChannel: TOutputChannel;
  lNames: TDictionary<Integer, string>;
  lGroups, lGroupChannels: TJSONArray;
  lGroup, lEntry: TJSONObject;
  lCurrent, lName: string;
  lCount: Integer;
begin
  RequireRunning;
  lList := FindBouquet(ABouquetId);
  try
    Result := TJSONObject.Create;
    try
      Result.AddPair('id', TJSONNumber.Create(lList.Id));
      Result.AddPair('name', lList.Name);
      lGroups := TJSONArray.Create;
      Result.AddPair('groups', lGroups);
      lGroup := nil;
      lGroupChannels := nil;
      lCurrent := '';
      lCount := 0;
      lNames := SourceNames;
      try
        lChannels := App.Store.LoadOutputChannels(lList.Id);
        try
          for lChannel in lChannels do
          begin
            if not GroupMatches(lChannel.GroupName, AGroup) then
              Continue;
            if lCount >= cMaxBouquetChannels then
            begin
              Result.AddPair('truncated', TJSONBool.Create(True));
              Break;
            end;
            // the channels come in output order: a new group name starts a new group
            if (lGroup = nil) or (lChannel.GroupName <> lCurrent) then
            begin
              lCurrent := lChannel.GroupName;
              lGroup := TJSONObject.Create;
              lGroups.Add(lGroup);
              lGroup.AddPair('name', lCurrent);
              lGroup.AddPair('type', ContentTypeNames[lChannel.ContentType]);
              lGroup.AddPair('favorite', TJSONBool.Create(lChannel.IsFavoriteGroup));
              lGroupChannels := TJSONArray.Create;
              lGroup.AddPair('channels', lGroupChannels);
            end;
            lEntry := TJSONObject.Create;
            lGroupChannels.Add(lEntry);
            if lChannel.Number > 0 then
              lEntry.AddPair('number', TJSONNumber.Create(lChannel.Number));
            lEntry.AddPair('name', lChannel.Name);
            lEntry.AddPair('streamId', TJSONNumber.Create(lChannel.StreamItemId));
            if lChannel.TvgId <> '' then
              lEntry.AddPair('tvgId', lChannel.TvgId);
            if lNames.TryGetValue(lChannel.SourceId, lName) then
              lEntry.AddPair('source', lName);
            if lChannel.ArchiveDays > 0 then
              lEntry.AddPair('catchupDays', TJSONNumber.Create(lChannel.ArchiveDays));
            Inc(lCount);
          end;
        finally
          FreeAndNil(lChannels);
        end;
      finally
        FreeAndNil(lNames);
      end;
      Result.AddPair('channelCount', TJSONNumber.Create(lCount));
    except
      FreeAndNil(Result);
      raise;
    end;
  finally
    FreeAndNil(lList);
  end;
end;

function TGatewayMcpResource.GetEpg(const ATvgId: string; AHours: Integer): TJSONObject;
var
  lProgrammes: TEpgProgrammeList;
  lProgramme: TEpgProgramme;
  lNow, lUntil: TDateTime;
  lArray: TJSONArray;
begin
  RequireRunning;
  lNow := NowUtc;
  lUntil := IncHour(lNow, ClampInt(AHours, cEpgHoursMin, cEpgHoursMax));
  Result := TJSONObject.Create;
  try
    Result.AddPair('tvgId', ATvgId);
    lArray := TJSONArray.Create;
    Result.AddPair('programmes', lArray);
    lProgrammes := App.Store.LoadEpgForTvgIds([ATvgId.Trim], cEpgHoursMax div HoursPerDay + 1);
    try
      for lProgramme in lProgrammes do
        if (lProgramme.StopUtc > lNow) and (lProgramme.StartUtc < lUntil) then
          lArray.Add(ProgrammeToJson(lProgramme, True));
    finally
      FreeAndNil(lProgrammes);
    end;
  except
    FreeAndNil(Result);
    raise;
  end;
end;

function TGatewayMcpResource.WhatsOn(ABouquetId: Integer; const AGroup: string): TJSONObject;
var
  lList: TCustomList;
  lChannels: TOutputChannelList;
  lChannel: TOutputChannel;
  lPicked: TList<TOutputChannel>;
  lIds: TList<string>;
  lById: TObjectDictionary<string, TList<TEpgProgramme>>;
  lProgrammes: TEpgProgrammeList;
  lProgramme: TEpgProgramme;
  lId: string;
  lNow: TDateTime;
  lArray: TJSONArray;
  lEntry: TJSONObject;
  lFor: TList<TEpgProgramme>;
  lCurrent, lNext: TEpgProgramme;
begin
  RequireRunning;
  lNow := NowUtc;
  lList := FindBouquet(ABouquetId);
  lPicked := TList<TOutputChannel>.Create;
  lIds := TList<string>.Create;
  lById := TObjectDictionary<string, TList<TEpgProgramme>>.Create([doOwnsValues]);
  lChannels := nil;
  lProgrammes := nil;
  try
    lChannels := App.Store.LoadOutputChannels(lList.Id);
    for lChannel in lChannels do
      if (lChannel.ContentType = ctLive) and GroupMatches(lChannel.GroupName, AGroup) and
         (lPicked.Count < cMaxBouquetChannels) then
      begin
        lPicked.Add(lChannel);
        for lId in lChannel.EpgReadIds do
          if not lIds.Contains(lId) then
            lIds.Add(lId);
      end;
    lProgrammes := App.Store.LoadEpgForTvgIds(lIds.ToArray, cWhatsOnEpgDays);
    for lProgramme in lProgrammes do
      if lProgramme.StopUtc > lNow then
      begin
        if not lById.TryGetValue(lProgramme.ChannelTvgId, lFor) then
        begin
          lFor := TList<TEpgProgramme>.Create;
          lById.Add(lProgramme.ChannelTvgId, lFor);
        end;
        lFor.Add(lProgramme); // ordered by start (the store sorts)
      end;
    Result := TJSONObject.Create;
    try
      Result.AddPair('bouquet', lList.Name);
      Result.AddPair('nowUtc', DateTimeToIsoUtc(lNow));
      lArray := TJSONArray.Create;
      Result.AddPair('channels', lArray);
      for lChannel in lPicked do
      begin
        lCurrent := nil;
        lNext := nil;
        // the first id with guide data wins (EpgReadIds: extra guide, else upstream + override)
        for lId in lChannel.EpgReadIds do
          if lById.TryGetValue(lId, lFor) and (lFor.Count > 0) then
          begin
            for lProgramme in lFor do
              if (lCurrent = nil) and (lProgramme.StartUtc <= lNow) then
                lCurrent := lProgramme
              else if (lNext = nil) and (lProgramme.StartUtc > lNow) then
                lNext := lProgramme;
            Break;
          end;
        lEntry := TJSONObject.Create;
        lArray.Add(lEntry);
        if lChannel.Number > 0 then
          lEntry.AddPair('number', TJSONNumber.Create(lChannel.Number));
        lEntry.AddPair('name', lChannel.Name);
        lEntry.AddPair('group', lChannel.GroupName);
        if lCurrent <> nil then
          lEntry.AddPair('now', ProgrammeToJson(lCurrent, False));
        if lNext <> nil then
          lEntry.AddPair('next', ProgrammeToJson(lNext, False));
      end;
    except
      FreeAndNil(Result);
      raise;
    end;
  finally
    FreeAndNil(lProgrammes);
    FreeAndNil(lChannels);
    FreeAndNil(lById);
    FreeAndNil(lIds);
    FreeAndNil(lPicked);
    FreeAndNil(lList);
  end;
end;

function TGatewayMcpResource.GetLog(AOnlyProblems: Boolean; ALines: Integer): TJSONObject;
var
  lLines: TArray<TLogRingLine>;
  lMax, lFirst, i: Integer;
  lPicked: TList<TLogRingLine>;
  lArray: TJSONArray;
  lEntry: TJSONObject;
begin
  lMax := ClampInt(ALines, cLogLinesMin, cLogLinesMax);
  Result := TJSONObject.Create;
  try
    lArray := TJSONArray.Create;
    Result.AddPair('lines', lArray);
    if LogRing = nil then
      Exit;
    lLines := LogRing.Since(0);
    lPicked := TList<TLogRingLine>.Create;
    try
      // newest first while picking, then oldest first in the answer
      for i := High(lLines) downto 0 do
      begin
        if lPicked.Count >= lMax then
          Break;
        if not AOnlyProblems or TRegEx.IsMatch(lLines[i].Text, cProblemPattern, [roIgnoreCase]) then
          lPicked.Add(lLines[i]);
      end;
      lFirst := lPicked.Count - 1;
      for i := lFirst downto 0 do
      begin
        lEntry := TJSONObject.Create;
        lArray.Add(lEntry);
        lEntry.AddPair('timeUtc', DateTimeToIsoUtc(lPicked[i].TimeUtc));
        lEntry.AddPair('text', lPicked[i].Text);
      end;
    finally
      FreeAndNil(lPicked);
    end;
  except
    FreeAndNil(Result);
    raise;
  end;
end;

initialization
  MARSRegister(TGatewayMcpResource);

end.
