unit WorkerServer;

interface

uses
  System.Classes, System.SysUtils, System.SyncObjs, System.Generics.Collections,
  System.IOUtils, mormot.core.base, mormot.net.async, mormot.net.http, mormot.orm.core,
  mormot.rest.sqlite3, mormot.rest.http.client, mormot.rest.server, WorkerThread,
  WorkerSync,

  JOSE.Builder, JOSE.Core.JWT, JOSE.Core.JWS, JOSE.Core.JWA, JOSE.Core.JWK,
  JOSE.Core.Builder, JOSE.Consumer, JOSE.Context, JOSE.Consumer.Validators;

const
  MaxWorkerThread = 4;

type
  TMyService = class(TInterfacedObject)
  public
    procedure HandleApi(Ctxt: TRestServerUriContext);
  end;
  // Main HTTP Server
  TQueueHttpServer = class
  private
    fHttpServer: THttpAsyncServer;
    fQueueModel: TOrmModel;
    fQueueDb: TRestServerDb;
    fWorkerThreads: array[1..MaxWorkerThread] of TWorkerThread;
    fWorkerSync: TWorkerSync;
    fCriticalSection: TCriticalSection;

    //utils
    function ValidateToken(const AToken: string; out AUname: string): Boolean;
    procedure OnMinute(Sender: TObject);
    function HandleRequest(Ctxt: THttpServerRequestAbstract): cardinal;
    procedure AddToQueue(const Path, JsonData: RawUtf8);
    //web
    function HandleBlockingLoginWeb(Ctxt: THttpServerRequestAbstract):Cardinal;
    function HandleBlockingMonitoringWeb(Ctxt: THttpServerRequestAbstract):Cardinal;
    function HandleBlockingPetugasWeb(Ctxt: THttpServerRequestAbstract):Cardinal;
    function HandleBlockingTopUpWeb(Ctxt: THttpServerRequestAbstract):Cardinal;
    function HandleBlockingDropdownLokasiWeb(Ctxt: THttpServerRequestAbstract):Cardinal;
    function HandleBlockingShowSelectedJukirWeb(Ctxt: THttpServerRequestAbstract):Cardinal;
    function HandleBlockingOldTarifWeb(Ctxt: THttpServerRequestAbstract):Cardinal;
    function HandleBlockingRegisterJukirWeb(Ctxt: THttpServerRequestAbstract):Cardinal;
    function HandleSaveTarifWeb(Ctxt: THttpServerRequestAbstract):Cardinal;
    function HandleSaveScheduleJukirWeb(Ctxt: THttpServerRequestAbstract):Cardinal;
    function HandleUpdateProfileWeb(Ctxt: THttpServerRequestAbstract):Cardinal;
    function HandleSaveParlokWeb(Ctxt: THttpServerRequestAbstract):Cardinal;
    //android
    function HandleBlockingLogin(Ctxt: THttpServerRequestAbstract):Cardinal;
    function HandleBlockingTopUp(Ctxt: THttpServerRequestAbstract):Cardinal;
    function HandleBlockingBayarPaket(Ctxt: THttpServerRequestAbstract):Cardinal;
    function HandleRegisterMember(Ctxt: THttpServerRequestAbstract):Cardinal;
    function HandleTransaksi(Ctxt: THttpServerRequestAbstract):Cardinal;
    function HandleKeluhan(Ctxt: THttpServerRequestAbstract):Cardinal;
    function HandleFCMToken(Ctxt: THttpServerRequestAbstract):Cardinal;
    function HandleTopUpRequest(Ctxt: THttpServerRequestAbstract):Cardinal;
    function HandleTopUpApprove(Ctxt: THttpServerRequestAbstract):Cardinal;
    function HandleTopUpDecline(Ctxt: THttpServerRequestAbstract):Cardinal;
    function HandleNorek(Ctxt: THttpServerRequestAbstract):Cardinal;
    function HandleTurnOff(Ctxt: THttpServerRequestAbstract):Cardinal;

    //gakkepake
    function HandleOtherRequest(Ctxt: THttpServerRequestAbstract):Cardinal; overload;

  public
    constructor Create(const Port: string);
    destructor Destroy; override;
    procedure Start;
    procedure Stop;
  end;

implementation

uses mormot.db.raw.sqlite3, mormot.core.os, mormot.core.datetime, mormot.core.text, mormot.core.log,
  mormot.core.rtti, mormot.db.raw.sqlite3.static, mormot.net.server, mormot.net.sock, mormot.crypt.openssl,
  mormot.lib.openssl11,mormot.rest.http.server, mormot.core.unicode, global, config, ModuleDB, SuperObject,
  System.JSON, System.NetEncoding, System.StrUtils;

function FindRawSequence(const AData, ASeq: RawByteString; AStartPos: Integer = 1): Integer;
var
  I: Integer;
begin
  Result := 0;
  if (AData = '') or (ASeq = '') then
    Exit;

  if AStartPos < 1 then
    AStartPos := 1;

  for I := AStartPos to Length(AData) - Length(ASeq) + 1 do
    if CompareMem(@AData[I], @ASeq[1], Length(ASeq)) then
      Exit(I);
end;

function ExtractMultipartFieldValue(const AHeader, AFieldName: string): string;
var
  LPos: Integer;
  LLookup: string;
begin
  Result := '';
  LLookup := LowerCase(AFieldName) + '="';
  LPos := Pos(LLookup, LowerCase(AHeader));
  if LPos > 0 then
  begin
    Inc(LPos, Length(LLookup));
    Result := Copy(AHeader, LPos, MaxInt);
    LPos := Pos('"', Result);
    if LPos > 0 then
      SetLength(Result, LPos - 1);
  end;
end;

function ParseTransaksiMultipartToJson(const AContentType: string; const ABody: RawUtf8;
  out AJson: RawUtf8): Boolean;
const
  PHOTO_BASE_PATH = 'D:\Photo\Uploads\';
var
  LBoundary, LBoundaryTag, LBody, LPart, LHeaders, LContent: RawByteString;
  LCursor, LPartStart, LPartEnd, LHeaderEnd: Integer;
  LHeaderText, LFieldName, LFieldValue, LFileName, LPlatNomor: string;
  LObj: ISuperObject;
  LFotoBytes: TBytes;
  LHasFoto: Boolean;
begin
  Result := False;
  AJson := '';

  var LBoundaryPos := Pos('boundary=', LowerCase(AContentType));
  if LBoundaryPos = 0 then
    Exit;

  LBoundary := RawByteString(Trim(Copy(AContentType, LBoundaryPos + Length('boundary='), MaxInt)));
  var LSemicolonPos := Pos(';', string(LBoundary));
  if LSemicolonPos > 0 then
    LBoundary := Copy(LBoundary, 1, LSemicolonPos - 1);

  if (Length(LBoundary) > 1) and (LBoundary[1] = '"') and (LBoundary[Length(LBoundary)] = '"') then
    LBoundary := Copy(LBoundary, 2, Length(LBoundary) - 2);

  LBody := RawByteString(ABody);
  LBoundaryTag := '--' + LBoundary;
  LCursor := 1;
  LObj := SO();
  LHasFoto := False;

  while True do
  begin
    LPartStart := FindRawSequence(LBody, LBoundaryTag, LCursor);
    if LPartStart = 0 then
      Break;

    Inc(LPartStart, Length(LBoundaryTag));
    if Copy(LBody, LPartStart, 2) = '--' then
      Break;
    if Copy(LBody, LPartStart, 2) = #13#10 then
      Inc(LPartStart, 2);

    LPartEnd := FindRawSequence(LBody, #13#10 + LBoundaryTag, LPartStart);
    if LPartEnd = 0 then
      Break;

    LPart := Copy(LBody, LPartStart, LPartEnd - LPartStart);
    LCursor := LPartEnd + 2;

    LHeaderEnd := FindRawSequence(LPart, #13#10#13#10, 1);
    if LHeaderEnd = 0 then
      Continue;

    LHeaders := Copy(LPart, 1, LHeaderEnd - 1);
    LContent := Copy(LPart, LHeaderEnd + 4, MaxInt);

    LHeaderText := string(LHeaders);
    LFieldName := ExtractMultipartFieldValue(LHeaderText, 'name');
    if LFieldName = '' then
      Continue;

    LFileName := ExtractMultipartFieldValue(LHeaderText, 'filename');
    if LFileName <> '' then
    begin
      if SameText(LFieldName, 'foto_bukti') and (Length(LContent) > 0) then
      begin
        SetLength(LFotoBytes, Length(LContent));
        Move(LContent[1], LFotoBytes[0], Length(LContent));
        LHasFoto := True;
      end;
      Continue;
    end;

    LFieldValue := string(LContent);
    if SameText(LFieldName, 'waktu_bayar') then
    begin
      LObj.S['waktu_bayar'] := LFieldValue;
      LObj.S['waktu'] := LFieldValue;
    end
    else if SameText(LFieldName, 'plat_nomor') then
//    else if SameText(LFieldName, 'plat_nomor') or SameText(LFieldName, 'waktu_bayar') then
//      LObj.S[LFieldName] := LFieldValue
    LObj.S['plat_nomor'] := LFieldValue
    else if SameText(LFieldName, 'tarif') or SameText(LFieldName, 'id_jukir') or
      SameText(LFieldName, 'id_lokasi') or SameText(LFieldName, 'id_zona') or
      SameText(LFieldName, 'id_jen_bayar') or SameText(LFieldName, 'id_jen_kend') then
      LObj.I[LFieldName] := StrToIntDef(Trim(LFieldValue), 0)
    else
      LObj.S[LFieldName] := LFieldValue;
  end;

  if LHasFoto then
  begin
    LPlatNomor := LObj.S['plat_nomor'];
    if LPlatNomor = '' then
      LPlatNomor := 'unknown';

    LFileName := IncludeTrailingPathDelimiter(PHOTO_BASE_PATH) +
      'bukti_' + LPlatNomor + '_' + FormatDateTime('yyyymmdd_hhnnss', Now) + '.jpg';
    ForceDirectories(ExtractFilePath(LFileName));
    TFile.WriteAllBytes(LFileName, LFotoBytes);
    LObj.S['path_foto_db'] := LFileName;
  end;

  AJson := StringToUtf8(LObj.AsJSON);
  Result := AJson <> '';
end;

function BuildMultipartJsonResponse(const AJsonPayload: RawUtf8; out AContentType: RawUtf8): RawUtf8;
var
  LBoundary: string;
begin
  LBoundary := '----ParkServerBoundary' + FormatDateTime('yyyymmddhhnnsszzz', Now);
  AContentType := StringToUtf8('multipart/form-data; boundary=' + LBoundary);
  Result := StringToUtf8('--' + LBoundary + #13#10 +
    'Content-Disposition: form-data; name="payload"' + #13#10 +
    'Content-Type: application/json; charset=utf-8' + #13#10#13#10) +
    AJsonPayload +
    StringToUtf8(#13#10 + '--' + LBoundary + '--' + #13#10);
end;

procedure TMyService.HandleApi(Ctxt: TRestServerUriContext);
begin

end;
constructor TQueueHttpServer.Create(const Port: string);
var
  i: Integer;
begin
  fCriticalSection := TCriticalSection.Create;

  // Setup SQLite queue database
  fQueueModel := TOrmModel.Create([TRequestQueue]);
  fQueueDb := TRestServerDb.Create(fQueueModel, 'mqueue.db'); // or file path
  fQueueDb.CreateMissingTables;
  fQueueDb.Execute('VACUUM;');
  // Buat indeks untuk performa
  fQueueDb.Server.CreateSqlMultiIndex(TRequestQueue, ['Status', 'ID'], False);
  fQueueDb.Execute('PRAGMA journal_mode=WAL;');
  fQueueDb.Execute('PRAGMA synchronous=NORMAL;');
  fQueueDb.Execute('PRAGMA busy_timeout=10000');
  fQueueDb.Execute('PRAGMA temp_store=MEMORY;');
  fQueueDb.Execute('PRAGMA auto_vacuum = FULL;');
  fQueueDb.Execute('UPDATE RequestQueue SET status=0 WHERE status IN(1,3) OR status>3');

  // Setup HTTP server
  fHttpServer := THttpAsyncServer.Create(StringToUtf8(Port), nil,nil,'BlueMarlin',32,30000,[]);
  fHttpServer.OnRequest := HandleRequest;
  fHttpServer.ServerKeepAliveTimeOut := 30000;
  fHttpServer.HttpQueueLength := 10000;

  // Start worker threads
  for i := 1 to MaxWorkerThread do
  begin
    fWorkerThreads[i] := TWorkerThread.Create(fQueueDb, i, fCriticalSection);
  end;
  fWorkerSync := TWorkerSync.Create(fQueueDb, fCriticalSection);
  fWorkerSync.OnMinute := OnMinute;
end;

destructor TQueueHttpServer.Destroy;
var
  i: Integer;
begin
  Stop;

  // Terminate worker threads
  for i := 1 to MaxWorkerThread do
  begin
    if Assigned(fWorkerThreads[i]) then
    begin
      fWorkerThreads[i].Terminate;
      fWorkerThreads[i].WaitFor;
      fWorkerThreads[i].Free;
    end;
  end;
  fWorkerSync.Terminate;
  fWorkerSync.WaitFor;
  fWorkerSync.Free;
  fQueueDb.Free;
  fQueueModel.Free;
  fHttpServer.Free;
  fCriticalSection.Free;

  inherited Destroy;
end;

procedure TQueueHttpServer.Start;
begin
  TSynLog.Add.Log(sllInfo, 'Queue HTTP Server started');
end;

procedure TQueueHttpServer.Stop;
begin
  if Assigned(fHttpServer) then
    fHttpServer.Shutdown;
  TSynLog.Add.Log(sllInfo, 'Queue HTTP Server stopped');
end;

//utils
function TQueueHttpServer.ValidateToken(const AToken: string; out AUname: string): Boolean;
var
  LConsumer: IJOSEConsumer;
  LContext: TJOSEContext;
begin
  Result := False;
  AUname := '';

  LConsumer := TJOSEConsumerBuilder.NewConsumer
    .SetExpectedAlgorithms([TJOSEAlgorithmId.HS256])
    .SetVerificationKey('saya-janji-ngoding-pakai-doa-dan-kesabaran-ekstra')
    .SetRequireExpirationTime
    .Build;

  try
    // Buat context dari token
    LContext := TJOSEContext.Create(AToken, TJWTClaims);
    try
      // Proses dan validasi token
      LConsumer.ProcessContext(LContext);

      // Ambil klaim Subject (Uname)
      AUname := LContext.GetClaims.Subject;

      Result := True;
    finally
      LContext.Free;
    end;
  except
    Result := False;
  end;
end;
function TQueueHttpServer.HandleRequest(Ctxt: THttpServerRequestAbstract): cardinal;
const
  PHOTO_BASE_PATH = 'D:\Photo\Uploads\';
var
  Obj: Variant;
  base64Foto: RawByteString;
  bytes: RawByteString;
  fileName, AJson, LBase64Foto, LFileName, LPlatNomor: string;
  LBytes: TBytes;
  LJsonObject: TJSONObject;
  LJSONValue: TJSONValue;
  LPair: TJSONPair;

begin
  Result := HTTP_SUCCESS;
  try
    Ctxt.OutContentType := JSON_CONTENT_TYPE_HEADER_VAR;
    if Ctxt.Method = 'POST' then begin
      var path := Utf8ToString(Ctxt.Url);
      //web
      if CompareText('/api/web/login', path) = 0 then
        Result := HandleBlockingLoginWeb(Ctxt)
      else if CompareText('/api/web/register/jukir', path) = 0 then
        Result := HandleBlockingRegisterJukirWeb(Ctxt)
      else if CompareText('/api/web/monitoring', path) = 0 then
        Result := HandleBlockingMonitoringWeb(Ctxt)
      else if CompareText('/api/web/petugas', path) = 0 then
        Result := HandleBlockingPetugasWeb(Ctxt)
      else if CompareText('/api/web/topup', path) = 0 then
        Result := HandleBlockingTopUpWeb(Ctxt)
      else if CompareText('/api/web/getlokasilist', path) = 0 then
        Result := HandleBlockingDropdownLokasiWeb(Ctxt)
      else if CompareText('/api/web/showselectedjukir', path) = 0 then
        Result := HandleBlockingShowSelectedJukirWeb(Ctxt)
      else if CompareText('/api/web/oldtarif', path) = 0 then
        Result := HandleBlockingOldTarifWeb(Ctxt)

      else if CompareText('/api/web/updateprofil', path) = 0 then
        Result := HandleUpdateProfileWeb(Ctxt)
      else if CompareText('/api/web/savetarif', path) = 0 then
        Result := HandleSaveTarifWeb(Ctxt)
      else if CompareText('/api/web/saveschedule', path) = 0 then
        Result := HandleSaveScheduleJukirWeb(Ctxt)
      else if CompareText('/api/web/addparlok', path) = 0 then
        Result := HandleSaveParlokWeb(Ctxt)


      //android
      else if CompareText('/api/register/member', path) = 0 then
        Result := HandleRegisterMember(Ctxt)
      else if CompareText('/api/login', path) = 0 then
        Result := HandleBlockingLogin(Ctxt)
      else if CompareText('/api/bayarpaket', path) = 0 then
        Result := HandleBlockingBayarPaket(Ctxt)
      else if CompareText('/api/topup', path) = 0 then
        Result := HandleBlockingTopUp(Ctxt)
      else if CompareText('/api/topup/request', path) = 0 then
        Result := HandleTopUpRequest(Ctxt)
      else if CompareText('/api/topup/approve', path) = 0 then
        Result := HandleTopUpApprove(Ctxt)
      else if CompareText('/api/topup/decline', path) = 0 then
        Result := HandleTopUpDecline(Ctxt)
      else if CompareText('/api/keluhan', path) = 0 then
        Result := HandleKeluhan(Ctxt)
      else if CompareText('/api/fcmtoken', path) = 0 then
        Result := HandleFCMToken(Ctxt)
      else if CompareText('/api/norek', path) = 0 then
        Result := HandleNorek(Ctxt)
      else if path.StartsWith('/api/turnoff') then
        Result := HandleTurnOff(Ctxt)
      else if path.StartsWith('/api/transaksi') then
        Result := HandleTransaksi(Ctxt)
//      begin
//        LFileName := '';
//        // 1. Parse menggunakan TJSONValue dulu untuk keamanan
//        LJSONValue := TJSONObject.ParseJSONValue(Ctxt.InContent);
//
//        if Assigned(LJSONValue) then
//        begin
//          try
//            // Pastikan ini benar-benar Object
//            if LJSONValue is TJSONObject then
//            begin
//              LJsonObject := TJSONObject(LJSONValue);
//
//              // 2. Ambil data foto
//              if LJsonObject.TryGetValue('foto_bukti', LBase64Foto) and (LBase64Foto <> '') then
//              begin
//                try
//                  LBytes := TNetEncoding.Base64.DecodeStringToBytes(LBase64Foto);
//                  if Length(LBytes) > 0 then
//                  begin
//                    LJsonObject.TryGetValue('plat_nomor', LPlatNomor);
//                    LFileName := IncludeTrailingPathDelimiter(PHOTO_BASE_PATH) +
//                                 'bukti_' + LPlatNomor + '_' +
//                                 FormatDateTime('yyyymmdd_hhnnss', Now) + '.jpg';
//
//                    ForceDirectories(ExtractFilePath(LFileName));
//                    TFile.WriteAllBytes(LFileName, LBytes);
//
//                    LJsonObject.AddPair('path_foto_db', LFileName);
//
//                    // PERBAIKAN LEAK DISINI:
//                    // RemovePair hanya melepas hubungan, tidak menghapus memori pair-nya.
//                    LPair := LJsonObject.RemovePair('foto_bukti');
//                    if Assigned(LPair) then LPair.Free;
//                  end;
//                except
//                  on E: Exception do LFileName := 'ERROR_DECODE_OR_SAVE';
//                end;
//              end;
//
//              // Update InContent sebelum Object di-free
//              Ctxt.InContent := RawByteString(LJsonObject.ToJSON);
//            end;
//          finally
//            // Ini akan membebaskan LJsonObject juga karena LJsonObject := LJSONValue
//            LJSONValue.Free;
//          end;
//
//          // Panggil Handle diluar blok try-finally JSON untuk menghindari nested issues
//          Result := HandleTransaksi(Ctxt);
//        end
//        else
//        begin
//          // Handle jika InContent bukan JSON valid
//          Result := 400; // Bad Request
//        end;
//      end
      else if path.StartsWith('/api') then
        Result := HandleOtherRequest(Ctxt);
    end
    else begin
      Ctxt.OutContent := 'Method not supported';
      Result := HTTP_BADREQUEST;
    end;
  except
    on E: Exception do begin
      Ctxt.OutContent := FormatUtf8('{"error":"%"}', [E.Message]);
      Result := HTTP_SERVERERROR;
    end;
  end;
end;
procedure TQueueHttpServer.AddToQueue(const Path, JsonData: RawUtf8);
var
  queueItem: TRequestQueue;
begin
  queueItem := TRequestQueue.Create;
  try
    queueItem.Path := Path;
    queueItem.Json := JsonData;
    queueItem.Status := qsPending; // pending
    queueItem.CreatedAt := Now;

    fQueueDb.DB.Lock;
    try
      fQueueDb.Orm.Add(queueItem, true);
    finally
      fQueueDb.DB.UnLock;
    end;
  finally
    queueItem.Free;
  end;

end;
procedure TQueueHttpServer.OnMinute(Sender: TObject);
begin
  fQueueDb.DB.Lock;
  try
    TSynLog.Add.Log(sllDebug, fQueueDb.DB.ExecuteNoExceptionInt64('SELECT COUNT(*) FROM RequestQueue WHERE status=0').ToString);
  finally
    fQueueDb.DB.UnLock;
  end;
end;

//web
//blocking
function TQueueHttpServer.HandleBlockingLoginWeb(Ctxt: THttpServerRequestAbstract): Cardinal;
begin
  Ctxt.OutContentType := JSON_CONTENT_TYPE;

  try
//    Ctxt.OutContent := '{"status":"login processed","timestamp":"' +
//                    DateTimeToIso8601Text(Now, 'T', true) + '"}';

    Ctxt.OutContent := DM.HandleLoginWeb(Utf8ToString(Ctxt.InContent));
    Ctxt.RespStatus := HTTP_SUCCESS;
    Result := HTTP_SUCCESS;
  except on E:Exception do
    Result := HTTP_NOTFOUND;
  end;
end;
function TQueueHttpServer.HandleBlockingTopUpWeb(Ctxt: THttpServerRequestAbstract): Cardinal;
var
  vToken, vNIK: string;
  LFullHeaders, LAuthValue: RawUtf8;

begin
  Ctxt.OutContentType := JSON_CONTENT_TYPE;

  LFullHeaders := Ctxt.InHeaders;
  if GetHeader(LFullHeaders, 'Authorization', LAuthValue) then
  begin
    vToken := Utf8ToString(LAuthValue);
    // 3. Buang tulisan 'Bearer ' jika ada
    if Pos('Bearer ', vToken) = 1 then
      Delete(vToken, 1, 7);
    vToken := Trim(vToken);
  end;

  // 2. Validasi Token
  if (vToken = '') or (not ValidateToken(vToken, vNIK)) then
  begin
    Ctxt.OutContent := '{"status":"error", "message":"Sesi habis atau akses ditolak. Silakan login kembali."}';
    Ctxt.RespStatus := HTTP_UNAUTHORIZED; // 401
    Exit(HTTP_UNAUTHORIZED);
  end;

  try
    Ctxt.OutContent := DM.HandleBlockingTopUpWeb(Utf8ToString(Ctxt.InContent));
    Ctxt.RespStatus := HTTP_SUCCESS;
    Result := HTTP_SUCCESS;
  except
    on E: Exception do
    begin
      Ctxt.OutContent := '{"status":"error", "message":"' + E.Message + '"}';
      Ctxt.RespStatus := HTTP_NOTFOUND;
      Result := HTTP_NOTFOUND;
    end;
  end;
end;
function TQueueHttpServer.HandleBlockingDropdownLokasiWeb(Ctxt: THttpServerRequestAbstract): Cardinal;
var
  vToken, vNIK: string;
  LFullHeaders, LAuthValue: RawUtf8;

begin
  Ctxt.OutContentType := JSON_CONTENT_TYPE;

  LFullHeaders := Ctxt.InHeaders;
  if GetHeader(LFullHeaders, 'Authorization', LAuthValue) then
  begin
    vToken := Utf8ToString(LAuthValue);
    // 3. Buang tulisan 'Bearer ' jika ada
    if Pos('Bearer ', vToken) = 1 then
      Delete(vToken, 1, 7);
    vToken := Trim(vToken);
  end;

  // 2. Validasi Token
  if (vToken = '') or (not ValidateToken(vToken, vNIK)) then
  begin
    Ctxt.OutContent := '{"status":"error", "message":"Sesi habis atau akses ditolak. Silakan login kembali."}';
    Ctxt.RespStatus := HTTP_UNAUTHORIZED; // 401
    Exit(HTTP_UNAUTHORIZED);
  end;

  try
    Ctxt.OutContent := DM.HandleBlockingDropdownLokasiWeb(Utf8ToString(Ctxt.InContent));
    Ctxt.RespStatus := HTTP_SUCCESS;
    Result := HTTP_SUCCESS;
  except
    on E: Exception do
    begin
      Ctxt.OutContent := '{"status":"error", "message":"' + E.Message + '"}';
      Ctxt.RespStatus := HTTP_NOTFOUND;
      Result := HTTP_NOTFOUND;
    end;
  end;
end;
function TQueueHttpServer.HandleBlockingShowSelectedJukirWeb(Ctxt: THttpServerRequestAbstract): Cardinal;
var
  vToken, vNIK: string;
  LFullHeaders, LAuthValue: RawUtf8;

begin
  Ctxt.OutContentType := JSON_CONTENT_TYPE;

  LFullHeaders := Ctxt.InHeaders;
  if GetHeader(LFullHeaders, 'Authorization', LAuthValue) then
  begin
    vToken := Utf8ToString(LAuthValue);
    // 3. Buang tulisan 'Bearer ' jika ada
    if Pos('Bearer ', vToken) = 1 then
      Delete(vToken, 1, 7);
    vToken := Trim(vToken);
  end;

  // 2. Validasi Token
  if (vToken = '') or (not ValidateToken(vToken, vNIK)) then
  begin
    Ctxt.OutContent := '{"status":"error", "message":"Sesi habis atau akses ditolak. Silakan login kembali."}';
    Ctxt.RespStatus := HTTP_UNAUTHORIZED; // 401
    Exit(HTTP_UNAUTHORIZED);
  end;

  try
    Ctxt.OutContent := DM.HandleBlockingShowSelectedJukirWeb(Utf8ToString(Ctxt.InContent));
    Ctxt.RespStatus := HTTP_SUCCESS;
    Result := HTTP_SUCCESS;
  except
    on E: Exception do
    begin
      Ctxt.OutContent := '{"status":"error", "message":"' + E.Message + '"}';
      Ctxt.RespStatus := HTTP_NOTFOUND;
      Result := HTTP_NOTFOUND;
    end;
  end;
end;
function TQueueHttpServer.HandleBlockingOldTarifWeb(Ctxt: THttpServerRequestAbstract): Cardinal;
var
  vToken, vNIK: string;
  LFullHeaders, LAuthValue: RawUtf8;

begin
  Ctxt.OutContentType := JSON_CONTENT_TYPE;

  LFullHeaders := Ctxt.InHeaders;
  if GetHeader(LFullHeaders, 'Authorization', LAuthValue) then
  begin
    vToken := Utf8ToString(LAuthValue);
    // 3. Buang tulisan 'Bearer ' jika ada
    if Pos('Bearer ', vToken) = 1 then
      Delete(vToken, 1, 7);
    vToken := Trim(vToken);
  end;

  // 2. Validasi Token
  if (vToken = '') or (not ValidateToken(vToken, vNIK)) then
  begin
    Ctxt.OutContent := '{"status":"error", "message":"Sesi habis atau akses ditolak. Silakan login kembali."}';
    Ctxt.RespStatus := HTTP_UNAUTHORIZED; // 401
    Exit(HTTP_UNAUTHORIZED);
  end;

  try
    Ctxt.OutContent := DM.HandleBlockingOldTarifWeb(Utf8ToString(Ctxt.InContent));
    Ctxt.RespStatus := HTTP_SUCCESS;
    Result := HTTP_SUCCESS;
  except
    on E: Exception do
    begin
      Ctxt.OutContent := '{"status":"error", "message":"' + E.Message + '"}';
      Ctxt.RespStatus := HTTP_NOTFOUND;
      Result := HTTP_NOTFOUND;
    end;
  end;
end;
function TQueueHttpServer.HandleBlockingMonitoringWeb(Ctxt: THttpServerRequestAbstract): Cardinal;
var
  vToken, vNIK: string;
  LFullHeaders, LAuthValue: RawUtf8;
begin
  Ctxt.OutContentType := JSON_CONTENT_TYPE;

  // 1. Ambil mentahan semua header
  LFullHeaders := Ctxt.InHeaders;
  // 2. Gunakan fungsi GetHeader (dari unit mormot.net.http)
  // untuk mencari isi "Authorization" secara otomatis
  if GetHeader(LFullHeaders, 'Authorization', LAuthValue) then
  begin
    vToken := Utf8ToString(LAuthValue);
    // 3. Buang tulisan 'Bearer ' jika ada
    if Pos('Bearer ', vToken) = 1 then
      Delete(vToken, 1, 7);
    vToken := Trim(vToken);
  end;

  // 2. Validasi Token
  if (vToken = '') or (not ValidateToken(vToken, vNIK)) then
  begin
    Ctxt.OutContent := '{"status":"error", "message":"Sesi habis atau akses ditolak. Silakan login kembali."}';
    Ctxt.RespStatus := HTTP_UNAUTHORIZED; // 401
    Exit(HTTP_UNAUTHORIZED);
  end;

  try
    // Kamu bisa mengirimkan vNIK ke DM jika diperlukan untuk filter data
    Ctxt.OutContent := DM.HandleBlockingMonitoring(Utf8ToString(Ctxt.InContent));
    Ctxt.RespStatus := HTTP_SUCCESS;
    Result := HTTP_SUCCESS;
  except
    on E: Exception do
    begin
      Ctxt.OutContent := '{"status":"error", "message":"' + E.Message + '"}';
      Ctxt.RespStatus := HTTP_NOTFOUND;
      Result := HTTP_NOTFOUND;
    end;
  end;
end;
function TQueueHttpServer.HandleBlockingPetugasWeb(Ctxt: THttpServerRequestAbstract): Cardinal;
var
  vToken, vNIK: string;
  LFullHeaders, LAuthValue: RawUtf8;
begin
  Ctxt.OutContentType := JSON_CONTENT_TYPE;

  // 1. Ambil mentahan semua header
  LFullHeaders := Ctxt.InHeaders;
  // 2. Gunakan fungsi GetHeader (dari unit mormot.net.http)
  // untuk mencari isi "Authorization" secara otomatis
  if GetHeader(LFullHeaders, 'Authorization', LAuthValue) then
  begin
    vToken := Utf8ToString(LAuthValue);
    // 3. Buang tulisan 'Bearer ' jika ada
    if Pos('Bearer ', vToken) = 1 then
      Delete(vToken, 1, 7);
    vToken := Trim(vToken);
  end;

  // 2. Validasi Token
  if (vToken = '') or (not ValidateToken(vToken, vNIK)) then
  begin
    Ctxt.OutContent := '{"status":"error", "message":"Sesi habis atau akses ditolak. Silakan login kembali."}';
    Ctxt.RespStatus := HTTP_UNAUTHORIZED; // 401
    Exit(HTTP_UNAUTHORIZED);
  end;

  try
    // Kamu bisa mengirimkan vNIK ke DM jika diperlukan untuk filter data
    Ctxt.OutContent := DM.HandleBlockingPetugas(Utf8ToString(Ctxt.InContent));
    Ctxt.RespStatus := HTTP_SUCCESS;
    Result := HTTP_SUCCESS;
  except
    on E: Exception do
    begin
      Ctxt.OutContent := '{"status":"error", "message":"' + E.Message + '"}';
      Ctxt.RespStatus := HTTP_NOTFOUND;
      Result := HTTP_NOTFOUND;
    end;
  end;
end;
//nonblocking
function TQueueHttpServer.HandleBlockingRegisterJukirWeb(Ctxt: THttpServerRequestAbstract): Cardinal;
var
  vToken, vNIK: string;
  LFullHeaders, LAuthValue: RawUtf8;
begin
  Ctxt.OutContentType := JSON_CONTENT_TYPE;

  // 1. Ambil mentahan semua header
  LFullHeaders := Ctxt.InHeaders;
  // 2. Gunakan fungsi GetHeader (dari unit mormot.net.http)
  // untuk mencari isi "Authorization" secara otomatis
  if GetHeader(LFullHeaders, 'Authorization', LAuthValue) then
  begin
    vToken := Utf8ToString(LAuthValue);
    // 3. Buang tulisan 'Bearer ' jika ada
    if Pos('Bearer ', vToken) = 1 then
      Delete(vToken, 1, 7);
    vToken := Trim(vToken);
  end;

  // 2. Validasi Token
  if (vToken = '') or (not ValidateToken(vToken, vNIK)) then
  begin
    Ctxt.OutContent := '{"status":"error", "message":"Sesi habis atau akses ditolak. Silakan login kembali."}';
    Ctxt.RespStatus := HTTP_UNAUTHORIZED; // 401
    Exit(HTTP_UNAUTHORIZED);
  end;

  try
    // Kamu bisa mengirimkan vNIK ke DM jika diperlukan untuk filter data
//    AddToQueue(Ctxt.Url, Ctxt.InContent);
    Ctxt.OutContent := DM.HandleBlockingRegisterJukirWeb(Utf8ToString(Ctxt.InContent));
    Ctxt.RespStatus := HTTP_SUCCESS;
    Result := HTTP_SUCCESS;
  except
    on E: Exception do
    begin
      Ctxt.OutContent := '{"status":"error", "message":"' + E.Message + '"}';
      Ctxt.RespStatus := HTTP_NOTFOUND;
      Result := HTTP_NOTFOUND;
    end;
  end;
end;
function TQueueHttpServer.HandleUpdateProfileWeb(Ctxt: THttpServerRequestAbstract): Cardinal;
var
  vToken, vNIK: string;
  LFullHeaders, LAuthValue: RawUtf8;
begin
  Ctxt.OutContentType := JSON_CONTENT_TYPE;

  // 1. Ambil mentahan semua header
  LFullHeaders := Ctxt.InHeaders;
  // 2. Gunakan fungsi GetHeader (dari unit mormot.net.http)
  // untuk mencari isi "Authorization" secara otomatis
  if GetHeader(LFullHeaders, 'Authorization', LAuthValue) then
  begin
    vToken := Utf8ToString(LAuthValue);
    // 3. Buang tulisan 'Bearer ' jika ada
    if Pos('Bearer ', vToken) = 1 then
      Delete(vToken, 1, 7);
    vToken := Trim(vToken);
  end;

  // 2. Validasi Token
  if (vToken = '') or (not ValidateToken(vToken, vNIK)) then
  begin
    Ctxt.OutContent := '{"status":"error", "message":"Sesi habis atau akses ditolak. Silakan login kembali."}';
    Ctxt.RespStatus := HTTP_UNAUTHORIZED; // 401
    Exit(HTTP_UNAUTHORIZED);
  end;

  try
    // Kamu bisa mengirimkan vNIK ke DM jika diperlukan untuk filter data
    AddToQueue(Ctxt.Url, Ctxt.InContent);
    Ctxt.OutContent := '{"status":"queued","message":"Request added to processing queue"}';
    Ctxt.RespStatus := HTTP_SUCCESS;
    Result := HTTP_SUCCESS;
  except
    on E: Exception do
    begin
      Ctxt.OutContent := '{"status":"error", "message":"' + E.Message + '"}';
      Ctxt.RespStatus := HTTP_NOTFOUND;
      Result := HTTP_NOTFOUND;
    end;
  end;
end;
function TQueueHttpServer.HandleSaveTarifWeb(Ctxt: THttpServerRequestAbstract): Cardinal;
var
  vToken, vNIK: string;
  LFullHeaders, LAuthValue: RawUtf8;
begin
  Ctxt.OutContentType := JSON_CONTENT_TYPE;

  // 1. Ambil mentahan semua header
  LFullHeaders := Ctxt.InHeaders;
  // 2. Gunakan fungsi GetHeader (dari unit mormot.net.http)
  // untuk mencari isi "Authorization" secara otomatis
  if GetHeader(LFullHeaders, 'Authorization', LAuthValue) then
  begin
    vToken := Utf8ToString(LAuthValue);
    // 3. Buang tulisan 'Bearer ' jika ada
    if Pos('Bearer ', vToken) = 1 then
      Delete(vToken, 1, 7);
    vToken := Trim(vToken);
  end;

  // 2. Validasi Token
  if (vToken = '') or (not ValidateToken(vToken, vNIK)) then
  begin
    Ctxt.OutContent := '{"status":"error", "message":"Sesi habis atau akses ditolak. Silakan login kembali."}';
    Ctxt.RespStatus := HTTP_UNAUTHORIZED; // 401
    Exit(HTTP_UNAUTHORIZED);
  end;

  try
    // Kamu bisa mengirimkan vNIK ke DM jika diperlukan untuk filter data
    AddToQueue(Ctxt.Url, Ctxt.InContent);
    Ctxt.OutContent := '{"status":"queued","message":"Request added to processing queue"}';
    Ctxt.RespStatus := HTTP_SUCCESS;
    Result := HTTP_SUCCESS;
  except
    on E: Exception do
    begin
      Ctxt.OutContent := '{"status":"error", "message":"' + E.Message + '"}';
      Ctxt.RespStatus := HTTP_NOTFOUND;
      Result := HTTP_NOTFOUND;
    end;
  end;
end;
function TQueueHttpServer.HandleSaveScheduleJukirWeb(Ctxt: THttpServerRequestAbstract): Cardinal;
var
  vToken, vNIK: string;
  LFullHeaders, LAuthValue: RawUtf8;
begin
  Ctxt.OutContentType := JSON_CONTENT_TYPE;

  // 1. Ambil mentahan semua header
  LFullHeaders := Ctxt.InHeaders;
  // 2. Gunakan fungsi GetHeader (dari unit mormot.net.http)
  // untuk mencari isi "Authorization" secara otomatis
  if GetHeader(LFullHeaders, 'Authorization', LAuthValue) then
  begin
    vToken := Utf8ToString(LAuthValue);
    // 3. Buang tulisan 'Bearer ' jika ada
    if Pos('Bearer ', vToken) = 1 then
      Delete(vToken, 1, 7);
    vToken := Trim(vToken);
  end;

  // 2. Validasi Token
  if (vToken = '') or (not ValidateToken(vToken, vNIK)) then
  begin
    Ctxt.OutContent := '{"status":"error", "message":"Sesi habis atau akses ditolak. Silakan login kembali."}';
    Ctxt.RespStatus := HTTP_UNAUTHORIZED; // 401
    Exit(HTTP_UNAUTHORIZED);
  end;

  try
    // Kamu bisa mengirimkan vNIK ke DM jika diperlukan untuk filter data
    AddToQueue(Ctxt.Url, Ctxt.InContent);
    Ctxt.OutContent := '{"status":"queued","message":"Request added to processing queue"}';
    Ctxt.RespStatus := HTTP_SUCCESS;
    Result := HTTP_SUCCESS;
  except
    on E: Exception do
    begin
      Ctxt.OutContent := '{"status":"error", "message":"' + E.Message + '"}';
      Ctxt.RespStatus := HTTP_NOTFOUND;
      Result := HTTP_NOTFOUND;
    end;
  end;
end;
function TQueueHttpServer.HandleSaveParlokWeb(Ctxt: THttpServerRequestAbstract): Cardinal;
var
  vToken, vNIK: string;
  LFullHeaders, LAuthValue: RawUtf8;
begin
  Ctxt.OutContentType := JSON_CONTENT_TYPE;

  // 1. Ambil mentahan semua header
  LFullHeaders := Ctxt.InHeaders;
  // 2. Gunakan fungsi GetHeader (dari unit mormot.net.http)
  // untuk mencari isi "Authorization" secara otomatis
  if GetHeader(LFullHeaders, 'Authorization', LAuthValue) then
  begin
    vToken := Utf8ToString(LAuthValue);
    // 3. Buang tulisan 'Bearer ' jika ada
    if Pos('Bearer ', vToken) = 1 then
      Delete(vToken, 1, 7);
    vToken := Trim(vToken);
  end;

  // 2. Validasi Token
  if (vToken = '') or (not ValidateToken(vToken, vNIK)) then
  begin
    Ctxt.OutContent := '{"status":"error", "message":"Sesi habis atau akses ditolak. Silakan login kembali."}';
    Ctxt.RespStatus := HTTP_UNAUTHORIZED; // 401
    Exit(HTTP_UNAUTHORIZED);
  end;

  try
    // Kamu bisa mengirimkan vNIK ke DM jika diperlukan untuk filter data
    AddToQueue(Ctxt.Url, Ctxt.InContent);
    Ctxt.OutContent := '{"status":"queued","message":"Request added to processing queue"}';
    Ctxt.RespStatus := HTTP_SUCCESS;
    Result := HTTP_SUCCESS;
  except
    on E: Exception do
    begin
      Ctxt.OutContent := '{"status":"error", "message":"' + E.Message + '"}';
      Ctxt.RespStatus := HTTP_NOTFOUND;
      Result := HTTP_NOTFOUND;
    end;
  end;
end;

//android
//blocking
function TQueueHttpServer.HandleBlockingLogin(Ctxt: THttpServerRequestAbstract): Cardinal;
var
  LJsonResponse: RawUtf8;
  LOutContentType: RawUtf8;
begin
  Ctxt.OutContentType := JSON_CONTENT_TYPE;

  try
//    Ctxt.OutContent := '{"status":"login processed","timestamp":"' +
//                    DateTimeToIso8601Text(Now, 'T', true) + '"}';

    Ctxt.OutContent := DM.HandleLogin(Utf8ToString(Ctxt.InContent));
//    // Request login tetap JSON biasa (uname/pass)
//    LJsonResponse := StringToUtf8(DM.HandleLogin(Utf8ToString(Ctxt.InContent)));
//
//    // Response dikirim sebagai multipart/form-data berisi part JSON
//    Ctxt.OutContent := BuildMultipartJsonResponse(LJsonResponse, LOutContentType);
//    Ctxt.OutContentType := LOutContentType;
    Ctxt.RespStatus := HTTP_SUCCESS;
    Result := HTTP_SUCCESS;
  except on E:Exception do
    Result := HTTP_NOTFOUND;
  end;
end;
function TQueueHttpServer.HandleBlockingTopUp(Ctxt: THttpServerRequestAbstract): Cardinal;
var
  vToken, vNIK: string;
  LFullHeaders, LAuthValue: RawUtf8;
begin
  Ctxt.OutContentType := JSON_CONTENT_TYPE;

  // 1. Ambil mentahan semua header
  LFullHeaders := Ctxt.InHeaders;
  // 2. Gunakan fungsi GetHeader (dari unit mormot.net.http)
  // untuk mencari isi "Authorization" secara otomatis
  if GetHeader(LFullHeaders, 'Authorization', LAuthValue) then
  begin
    vToken := Utf8ToString(LAuthValue);
    // 3. Buang tulisan 'Bearer ' jika ada
    if Pos('Bearer ', vToken) = 1 then
      Delete(vToken, 1, 7);
    vToken := Trim(vToken);
  end;

  // 2. Validasi Token
  if (vToken = '') or (not ValidateToken(vToken, vNIK)) then
  begin
    Ctxt.OutContent := '{"status":"error", "message":"Sesi habis atau akses ditolak. Silakan login kembali."}';
    Ctxt.RespStatus := HTTP_UNAUTHORIZED; // 401
    Exit(HTTP_UNAUTHORIZED);
  end;

  try
    // Kamu bisa mengirimkan vNIK ke DM jika diperlukan untuk filter data
    Ctxt.OutContent := DM.HandleTopUp(Utf8ToString(Ctxt.InContent));
    Ctxt.RespStatus := HTTP_SUCCESS;
    Result := HTTP_SUCCESS;
  except
    on E: Exception do
    begin
      Ctxt.OutContent := '{"status":"error", "message":"' + E.Message + '"}';
      Ctxt.RespStatus := HTTP_NOTFOUND;
      Result := HTTP_NOTFOUND;
    end;
  end;
end;
function TQueueHttpServer.HandleBlockingBayarPaket(Ctxt: THttpServerRequestAbstract): Cardinal;
var
  vToken, vNIK: string;
  LFullHeaders, LAuthValue: RawUtf8;
begin
  Ctxt.OutContentType := JSON_CONTENT_TYPE;

  // 1. Ambil mentahan semua header
  LFullHeaders := Ctxt.InHeaders;
  // 2. Gunakan fungsi GetHeader (dari unit mormot.net.http)
  // untuk mencari isi "Authorization" secara otomatis
  if GetHeader(LFullHeaders, 'Authorization', LAuthValue) then
  begin
    vToken := Utf8ToString(LAuthValue);
    // 3. Buang tulisan 'Bearer ' jika ada
    if Pos('Bearer ', vToken) = 1 then
      Delete(vToken, 1, 7);
    vToken := Trim(vToken);
  end;

  // 2. Validasi Token
  if (vToken = '') or (not ValidateToken(vToken, vNIK)) then
  begin
    Ctxt.OutContent := '{"status":"error", "message":"Sesi habis atau akses ditolak. Silakan login kembali."}';
    Ctxt.RespStatus := HTTP_UNAUTHORIZED; // 401
    Exit(HTTP_UNAUTHORIZED);
  end;

  try
    // Kamu bisa mengirimkan vNIK ke DM jika diperlukan untuk filter data
    Ctxt.OutContent := DM.HandleBlockingBayarPaket(Utf8ToString(Ctxt.InContent));
    Ctxt.RespStatus := HTTP_SUCCESS;
    Result := HTTP_SUCCESS;
  except
    on E: Exception do
    begin
      Ctxt.OutContent := '{"status":"error", "message":"' + E.Message + '"}';
      Ctxt.RespStatus := HTTP_NOTFOUND;
      Result := HTTP_NOTFOUND;
    end;
  end;
end;
//nonblocking
function TQueueHttpServer.HandleRegisterMember(Ctxt: THttpServerRequestAbstract): Cardinal;
begin
  Ctxt.OutContentType := JSON_CONTENT_TYPE;
  try
    AddToQueue(Ctxt.Url, Ctxt.InContent);
    Ctxt.OutContent := '{"status":"queued","message":"Request added to processing queue"}';
    Ctxt.RespStatus := HTTP_SUCCESS;
    Result := HTTP_SUCCESS;
  except on E:Exception do
    Result := HTTP_NOTFOUND;
  end;
end;
function TQueueHttpServer.HandleTransaksi(Ctxt: THttpServerRequestAbstract): Cardinal;
var
  vToken, vUname: string;
  LFullHeaders, LAuthValue: RawUtf8;
  LQueuePayload: RawUtf8;
begin
  Ctxt.OutContentType := JSON_CONTENT_TYPE;

  // 1. Ambil mentahan semua header
  LFullHeaders := Ctxt.InHeaders;
  // 2. Gunakan fungsi GetHeader (dari unit mormot.net.http)
  // untuk mencari isi "Authorization" secara otomatis
  if GetHeader(LFullHeaders, 'Authorization', LAuthValue) then
  begin
    vToken := Utf8ToString(LAuthValue);
    // 3. Buang tulisan 'Bearer ' jika ada
    if Pos('Bearer ', vToken) = 1 then
      Delete(vToken, 1, 7);
    vToken := Trim(vToken);
  end;

  // 2. Validasi Token
  if (vToken = '') or (not ValidateToken(vToken, vUname)) then
  begin
    Ctxt.OutContent := '{"status":"error", "message":"Sesi habis atau akses ditolak. Silakan login kembali."}';
    Ctxt.RespStatus := HTTP_UNAUTHORIZED; // 401
    Exit(HTTP_UNAUTHORIZED);
  end;
//
//    try
//      // Kamu bisa mengirimkan vNIK ke DM jika diperlukan untuk filter data
//      AddToQueue(Ctxt.Url, Ctxt.InContent);
//      Ctxt.OutContent := '{"status":"queued","message":"Request added to processing queue"}';
//      Ctxt.RespStatus := HTTP_SUCCESS;
//      Result := HTTP_SUCCESS;
  try
    // Kamu bisa mengirimkan vNIK ke DM jika diperlukan untuk filter data
//    AddToQueue(Ctxt.Url, Ctxt.InContent);
    if ContainsText(Utf8ToString(Ctxt.InContentType), 'multipart/form-data') then
    begin
      if not ParseTransaksiMultipartToJson(Utf8ToString(Ctxt.InContentType), Ctxt.InContent, LQueuePayload) then
      begin
        Ctxt.OutContent := '{"status":"error", "message":"Invalid multipart payload"}';
        Ctxt.RespStatus := HTTP_BADREQUEST;
        Exit(HTTP_BADREQUEST);
      end;
    end
    else
      LQueuePayload := Ctxt.InContent;

//    TSynLog.Add.Log(sllInfo, 'CEK JSON: ' + LQueuePayload);
    AddToQueue(Ctxt.Url, LQueuePayload);
    Ctxt.OutContent := '{"status":"queued","message":"Request added to processing queue"}';
    Ctxt.RespStatus := HTTP_SUCCESS;
    Result := HTTP_SUCCESS;

  except
    on E: Exception do
    begin
      Ctxt.OutContent := '{"status":"error", "message":"' + E.Message + '"}';
      Ctxt.RespStatus := HTTP_NOTFOUND;
      Result := HTTP_NOTFOUND;
    end;
  end;
end;

function TQueueHttpServer.HandleTurnOff(Ctxt: THttpServerRequestAbstract): Cardinal;
var
  vToken, vUname: string;
  LFullHeaders, LAuthValue: RawUtf8;
  LQueuePayload: RawUtf8;
begin
  Ctxt.OutContentType := JSON_CONTENT_TYPE;

  // 1. Ambil mentahan semua header
  LFullHeaders := Ctxt.InHeaders;
  // 2. Gunakan fungsi GetHeader (dari unit mormot.net.http)
  // untuk mencari isi "Authorization" secara otomatis
  if GetHeader(LFullHeaders, 'Authorization', LAuthValue) then
  begin
    vToken := Utf8ToString(LAuthValue);
    // 3. Buang tulisan 'Bearer ' jika ada
    if Pos('Bearer ', vToken) = 1 then
      Delete(vToken, 1, 7);
    vToken := Trim(vToken);
  end;

  // 2. Validasi Token
  if (vToken = '') or (not ValidateToken(vToken, vUname)) then
  begin
    Ctxt.OutContent := '{"status":"error", "message":"Sesi habis atau akses ditolak. Silakan login kembali."}';
    Ctxt.RespStatus := HTTP_UNAUTHORIZED; // 401
    Exit(HTTP_UNAUTHORIZED);
  end;
//
    try
      // Kamu bisa mengirimkan vNIK ke DM jika diperlukan untuk filter data
      AddToQueue(Ctxt.Url, Ctxt.InContent);
      Ctxt.OutContent := '{"status":"queued","message":"Request added to processing queue"}';
      Ctxt.RespStatus := HTTP_SUCCESS;
      Result := HTTP_SUCCESS;

  except
    on E: Exception do
    begin
      Ctxt.OutContent := '{"status":"error", "message":"' + E.Message + '"}';
      Ctxt.RespStatus := HTTP_NOTFOUND;
      Result := HTTP_NOTFOUND;
    end;
  end;
end;

function TQueueHttpServer.HandleKeluhan(Ctxt: THttpServerRequestAbstract): Cardinal;
var
  vToken, vUname: string;
  LFullHeaders, LAuthValue: RawUtf8;
begin
  Ctxt.OutContentType := JSON_CONTENT_TYPE;

  // 1. Ambil mentahan semua header
  LFullHeaders := Ctxt.InHeaders;
  // 2. Gunakan fungsi GetHeader (dari unit mormot.net.http)
  // untuk mencari isi "Authorization" secara otomatis
  if GetHeader(LFullHeaders, 'Authorization', LAuthValue) then
  begin
    vToken := Utf8ToString(LAuthValue);
    // 3. Buang tulisan 'Bearer ' jika ada
    if Pos('Bearer ', vToken) = 1 then
      Delete(vToken, 1, 7);
    vToken := Trim(vToken);
  end;

  // 2. Validasi Token
  if (vToken = '') or (not ValidateToken(vToken, vUname)) then
  begin
    Ctxt.OutContent := '{"status":"error", "message":"Sesi habis atau akses ditolak. Silakan login kembali."}';
    Ctxt.RespStatus := HTTP_UNAUTHORIZED; // 401
    Exit(HTTP_UNAUTHORIZED);
  end;

  try
    // Kamu bisa mengirimkan vNIK ke DM jika diperlukan untuk filter data
    AddToQueue(Ctxt.Url, Ctxt.InContent);
    Ctxt.OutContent := '{"status":"queued","message":"Request added to processing queue"}';
    Ctxt.RespStatus := HTTP_SUCCESS;
    Result := HTTP_SUCCESS;
  except
    on E: Exception do
    begin
      Ctxt.OutContent := '{"status":"error", "message":"' + E.Message + '"}';
      Ctxt.RespStatus := HTTP_NOTFOUND;
      Result := HTTP_NOTFOUND;
    end;
  end;
end;
function TQueueHttpServer.HandleTopupRequest(Ctxt: THttpServerRequestAbstract): Cardinal;
var
  vToken, vUname: string;
  LFullHeaders, LAuthValue: RawUtf8;
begin
  Ctxt.OutContentType := JSON_CONTENT_TYPE;

  // 1. Ambil mentahan semua header
  LFullHeaders := Ctxt.InHeaders;
  // 2. Gunakan fungsi GetHeader (dari unit mormot.net.http)
  // untuk mencari isi "Authorization" secara otomatis
  if GetHeader(LFullHeaders, 'Authorization', LAuthValue) then
  begin
    vToken := Utf8ToString(LAuthValue);
    // 3. Buang tulisan 'Bearer ' jika ada
    if Pos('Bearer ', vToken) = 1 then
      Delete(vToken, 1, 7);
    vToken := Trim(vToken);
  end;

  // 2. Validasi Token
  if (vToken = '') or (not ValidateToken(vToken, vUname)) then
  begin
    Ctxt.OutContent := '{"status":"error", "message":"Sesi habis atau akses ditolak. Silakan login kembali."}';
    Ctxt.RespStatus := HTTP_UNAUTHORIZED; // 401
    Exit(HTTP_UNAUTHORIZED);
  end;

  try
    // Kamu bisa mengirimkan vNIK ke DM jika diperlukan untuk filter data
    AddToQueue(Ctxt.Url, Ctxt.InContent);
    Ctxt.OutContent := '{"status":"queued","message":"Request added to processing queue"}';
    Ctxt.RespStatus := HTTP_SUCCESS;
    Result := HTTP_SUCCESS;
  except
    on E: Exception do
    begin
      Ctxt.OutContent := '{"status":"error", "message":"' + E.Message + '"}';
      Ctxt.RespStatus := HTTP_NOTFOUND;
      Result := HTTP_NOTFOUND;
    end;
  end;
end;
function TQueueHttpServer.HandleTopUpApprove(Ctxt: THttpServerRequestAbstract): Cardinal;
var
  vToken, vUname: string;
  LFullHeaders, LAuthValue: RawUtf8;
begin
  Ctxt.OutContentType := JSON_CONTENT_TYPE;

  // 1. Ambil mentahan semua header
  LFullHeaders := Ctxt.InHeaders;
  // 2. Gunakan fungsi GetHeader (dari unit mormot.net.http)
  // untuk mencari isi "Authorization" secara otomatis
  if GetHeader(LFullHeaders, 'Authorization', LAuthValue) then
  begin
    vToken := Utf8ToString(LAuthValue);
    // 3. Buang tulisan 'Bearer ' jika ada
    if Pos('Bearer ', vToken) = 1 then
      Delete(vToken, 1, 7);
    vToken := Trim(vToken);
  end;

  // 2. Validasi Token
  if (vToken = '') or (not ValidateToken(vToken, vUname)) then
  begin
    Ctxt.OutContent := '{"status":"error", "message":"Sesi habis atau akses ditolak. Silakan login kembali."}';
    Ctxt.RespStatus := HTTP_UNAUTHORIZED; // 401
    Exit(HTTP_UNAUTHORIZED);
  end;

  try
    // Kamu bisa mengirimkan vNIK ke DM jika diperlukan untuk filter data
    AddToQueue(Ctxt.Url, Ctxt.InContent);
    Ctxt.OutContent := '{"status":"queued","message":"Request added to processing queue"}';
    Ctxt.RespStatus := HTTP_SUCCESS;
    Result := HTTP_SUCCESS;
  except
    on E: Exception do
    begin
      Ctxt.OutContent := '{"status":"error", "message":"' + E.Message + '"}';
      Ctxt.RespStatus := HTTP_NOTFOUND;
      Result := HTTP_NOTFOUND;
    end;
  end;
end;
function TQueueHttpServer.HandleTopUpDecline(Ctxt: THttpServerRequestAbstract): Cardinal;
var
  vToken, vUname: string;
  LFullHeaders, LAuthValue: RawUtf8;
begin
  Ctxt.OutContentType := JSON_CONTENT_TYPE;

  // 1. Ambil mentahan semua header
  LFullHeaders := Ctxt.InHeaders;
  // 2. Gunakan fungsi GetHeader (dari unit mormot.net.http)
  // untuk mencari isi "Authorization" secara otomatis
  if GetHeader(LFullHeaders, 'Authorization', LAuthValue) then
  begin
    vToken := Utf8ToString(LAuthValue);
    // 3. Buang tulisan 'Bearer ' jika ada
    if Pos('Bearer ', vToken) = 1 then
      Delete(vToken, 1, 7);
    vToken := Trim(vToken);
  end;

  // 2. Validasi Token
  if (vToken = '') or (not ValidateToken(vToken, vUname)) then
  begin
    Ctxt.OutContent := '{"status":"error", "message":"Sesi habis atau akses ditolak. Silakan login kembali."}';
    Ctxt.RespStatus := HTTP_UNAUTHORIZED; // 401
    Exit(HTTP_UNAUTHORIZED);
  end;

  try
    // Kamu bisa mengirimkan vNIK ke DM jika diperlukan untuk filter data
    AddToQueue(Ctxt.Url, Ctxt.InContent);
    Ctxt.OutContent := '{"status":"queued","message":"Request added to processing queue"}';
    Ctxt.RespStatus := HTTP_SUCCESS;
    Result := HTTP_SUCCESS;
  except
    on E: Exception do
    begin
      Ctxt.OutContent := '{"status":"error", "message":"' + E.Message + '"}';
      Ctxt.RespStatus := HTTP_NOTFOUND;
      Result := HTTP_NOTFOUND;
    end;
  end;
end;
function TQueueHttpServer.HandleNorek(Ctxt: THttpServerRequestAbstract): Cardinal;
var
  vToken, vUname: string;
  LFullHeaders, LAuthValue: RawUtf8;
begin
  Ctxt.OutContentType := JSON_CONTENT_TYPE;

  // 1. Ambil mentahan semua header
  LFullHeaders := Ctxt.InHeaders;
  // 2. Gunakan fungsi GetHeader (dari unit mormot.net.http)
  // untuk mencari isi "Authorization" secara otomatis
  if GetHeader(LFullHeaders, 'Authorization', LAuthValue) then
  begin
    vToken := Utf8ToString(LAuthValue);
    // 3. Buang tulisan 'Bearer ' jika ada
    if Pos('Bearer ', vToken) = 1 then
      Delete(vToken, 1, 7);
    vToken := Trim(vToken);
  end;

  // 2. Validasi Token
  if (vToken = '') or (not ValidateToken(vToken, vUname)) then
  begin
    Ctxt.OutContent := '{"status":"error", "message":"Sesi habis atau akses ditolak. Silakan login kembali."}';
    Ctxt.RespStatus := HTTP_UNAUTHORIZED; // 401
    Exit(HTTP_UNAUTHORIZED);
  end;

  try
    // Kamu bisa mengirimkan vNIK ke DM jika diperlukan untuk filter data
    AddToQueue(Ctxt.Url, Ctxt.InContent);
    Ctxt.OutContent := '{"status":"queued","message":"Request added to processing queue"}';
    Ctxt.RespStatus := HTTP_SUCCESS;
    Result := HTTP_SUCCESS;
  except
    on E: Exception do
    begin
      Ctxt.OutContent := '{"status":"error", "message":"' + E.Message + '"}';
      Ctxt.RespStatus := HTTP_NOTFOUND;
      Result := HTTP_NOTFOUND;
    end;
  end;
end;
function TQueueHttpServer.HandleFCMToken(Ctxt: THttpServerRequestAbstract): Cardinal;
var
  vToken, vUname: string;
  LFullHeaders, LAuthValue: RawUtf8;
begin
  Ctxt.OutContentType := JSON_CONTENT_TYPE;

  // 1. Ambil mentahan semua header
  LFullHeaders := Ctxt.InHeaders;
  // 2. Gunakan fungsi GetHeader (dari unit mormot.net.http)
  // untuk mencari isi "Authorization" secara otomatis
  if GetHeader(LFullHeaders, 'Authorization', LAuthValue) then
  begin
    vToken := Utf8ToString(LAuthValue);
    // 3. Buang tulisan 'Bearer ' jika ada
    if Pos('Bearer ', vToken) = 1 then
      Delete(vToken, 1, 7);
    vToken := Trim(vToken);
  end;

  // 2. Validasi Token
  if (vToken = '') or (not ValidateToken(vToken, vUname)) then
  begin
    Ctxt.OutContent := '{"status":"error", "message":"Sesi habis atau akses ditolak. Silakan login kembali."}';
    Ctxt.RespStatus := HTTP_UNAUTHORIZED; // 401
    Exit(HTTP_UNAUTHORIZED);
  end;

  try
    // Kamu bisa mengirimkan vNIK ke DM jika diperlukan untuk filter data
    AddToQueue(Ctxt.Url, Ctxt.InContent);
    Ctxt.OutContent := '{"status":"queued","message":"Request added to processing queue"}';
    Ctxt.RespStatus := HTTP_SUCCESS;
    Result := HTTP_SUCCESS;
  except
    on E: Exception do
    begin
      Ctxt.OutContent := '{"status":"error", "message":"' + E.Message + '"}';
      Ctxt.RespStatus := HTTP_NOTFOUND;
      Result := HTTP_NOTFOUND;
    end;
  end;
end;

//gakepake
function TQueueHttpServer.HandleOtherRequest(Ctxt: THttpServerRequestAbstract):Cardinal;
begin
  // Add to queue for processing
  AddToQueue(Ctxt.Url, Ctxt.InContent);

  Ctxt.OutContentType := JSON_CONTENT_TYPE;
  Ctxt.OutContent := '{"status":"queued","message":"Request added to processing queue"}';
  Ctxt.RespStatus := HTTP_ACCEPTED; // Accepted
  Result := HTTP_ACCEPTED;
end;

end.
