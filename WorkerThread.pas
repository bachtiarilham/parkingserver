unit WorkerThread;

interface

uses System.Classes, System.NetEncoding, System.IOUtils, System.SysUtils, System.SyncObjs,
  System.DateUtils, System.Generics.Collections, Uni, MySqlUniProvider, SQLServerUniProvider,
  System.StrUtils,
  mormot.core.base,
  mormot.orm.core,
  mormot.core.log,
  mormot.net.http,
  mormot.rest.sqlite3,
  mormot.rest.http.client,
  global,

  mormot.core.text,
  mormot.core.json,
  mormot.net.client,
  mormot.core.variants,
  mormot.core.buffers,
  mormot.crypt.secure,
//
//  JOSE.Builder,
//  JOSE.Core.JWT,
//  JOSE.Core.JWS,
//  JOSE.Core.JWA,
//  JOSE.Core.JWK,
  mormot.crypt.rsa,
  mormot.crypt.core,
  mormot.crypt.jwt,

  System.Types, System.UITypes,
  //qr
  FMX.Graphics,
  FMX.Objects,
  FMX.Types,
  DelphiZXingQRCode;
type
  TRouteHandler = reference to function(Ctxt: THttpServerRequestAbstract): cardinal;

  ESqlInsertException = class(Exception);
  ESqlDisconnectException = class(Exception);

  // Worker thread untuk memproses queue
  TWorkerThread = class(TThread)
  private
    fQueueDb: TRestServerDB;
    fThreadId: Integer;
    fCriticalSection: TCriticalSection;
    fConn: TUniConnection;

    //utils
    procedure ProcessQueueItem(const Item: TRequestQueue);
    function  SaveToSqlServer(const APath, AJson: RawUtf8): Boolean;
    function  GenerateQRToStream(const APlatNomor: string): TMemoryStream;
    procedure SendTopUpRequestNotification(AIDJukir: Integer; ANamaJukir: String; AJumlah: Integer; AIDRequest: Integer);
    function  GetFCMTokenSCO(AIDJukir: Integer): string;

    //android
    function HandleTransaksi(AJson: String):Boolean;
    function HandleKeluhan(AJson: String):Boolean;
    function HandleRegisterMember(AJson: String):Boolean;
    function HandleFCMToken(AJson: String):Boolean;
    function HandleTopUpRequest(AJson: String):Boolean;
    function HandleTopUpApprove(AJson: String):Boolean;
    function HandleTopUpDecline(AJson: String):Boolean;
    function HandleNorek(AJson: String):Boolean;
    function HandleDataKendaraan(AJson: String): Boolean;
    function HandleTurnOff(AJson: String): Boolean;

    //web
    function HandleRegisterJukirWeb(AJson: String):Boolean;
    function HandleUpdateProfileWeb(AJson: String):Boolean;
    function HandleSaveScheduleJukirWeb(AJson: String):Boolean;
    function HandleSaveTarifWeb(AJson: String):Boolean;
    function HandleSaveParlokWeb(AJson: String):Boolean;

  protected
    procedure Execute; override;
  public
    constructor Create(QueueDb: TRestServerDB; ThreadId: Integer; CS: TCriticalSection);
    destructor Destroy; override;
  end;



  //public utils
  procedure SendToToken(const ADeviceToken, ATitle, ABody: string;
    const ANominal: Integer = 0; const ASaldoAkhir: Integer = 0;
    const AType: string = '';
    const ANamaJukir: string = '';
    const AIDRequest: string = '';
    const AIDJukir: string = '');
  function BuildJWT(const AEmail, APrivateKey: RawUtf8): RawUtf8;
  procedure RefreshFCMToken;

implementation
uses WinApi.ActiveX, mormot.db.raw.sqlite3, mormot.core.os, mormot.core.datetime, mormot.core.unicode, mormot.orm.base, mormot.core.rtti,
  config, SuperObject, Data.DB;

var
  GFCMProjectId: string = '';
  GFCMAccessToken: string = '';
  GFCMTokenExpiry: TDateTime = 0;

const
  connStr = 'Provider=SQLOLEDB.1;Password=%s;Persist Security Info=True;User ID=%s;Initial Catalog=%s;Data Source=%s';

// Worker Thread Implementation
constructor TWorkerThread.Create(QueueDb: TRestServerDB; ThreadId: Integer; CS: TCriticalSection);
begin
  fQueueDb := QueueDb;
  fThreadId := ThreadId;
  fCriticalSection := CS;

  inherited Create(False);
  FreeOnTerminate := false;
end;

destructor TWorkerThread.Destroy;
begin
  if Assigned(fConn) then begin
    fConn.Connected := false;
    fConn.Free;
  end;
  inherited Destroy;
end;

procedure TWorkerThread.Execute;
var
  items:TOrmTable;
  item: TRequestQueue;
  i: Integer;
begin
  CoInitialize(Nil);

//  // === TEST FCM TOKEN - HAPUS SETELAH TEST ===
//  RefreshFCMToken;
//  if GFCMAccessToken <> '' then
//    TSynLog.Add.Log(sllInfo, 'FCM TOKEN OK: %', [GFCMAccessToken])
//  else
//    TSynLog.Add.Log(sllError, 'FCM TOKEN GAGAL');
//  SendToToken('f4-_K4reRuSa52WVkfG2PB:APA91bEngvIZ87jXht4F9Q5PDM53Yq3Xv0da0GFgzedbDae19gNDb2wCNC3FcaMDZojG7Wndnoshj7t0C_aCIQsZEbYfDXTYixLCtpDr_177oocIVnAD0Ww', 'Test Notif', 'Halo dari Delphi!');
//  // === END TEST ===

  fConn := TUniConnection.Create(nil);
  fConn.Pooling := true;
  fconn.PoolingOptions.MaxPoolSize := 24;
  fConn.PoolingOptions.ConnectionLifetime := 60000; // 1 Menit
  fConn.Username := Cfg.dbUser;
  fConn.Password := Cfg.dbPass;
  fConn.Server := Cfg.dbServer;
  fConn.Database := Cfg.dbName;
  fConn.Port := 0;
  fConn.LoginPrompt := false;
  fConn.ProviderName := 'MySQL';

  items := Nil;
  while not Terminated do begin
    try
      if not fConn.Connected then begin
        fConn.Connected := true;
      end;
      if not fConn.Connected then begin
        Sleep(1000);
        Continue;
      end;

        fQueueDb.DB.Lock;
        try
          if fQueueDb.TransactionBegin(TRequestQueue, 0) then begin
            var sql :=
              'UPDATE RequestQueue SET Status=1, ProcessedAt=' + QuotedStr(DateTimeToIso8601Text(Now, ' ', true)) +
              ' WHERE ID IN (SELECT ID FROM RequestQueue WHERE Status=0 ORDER BY ID LIMIT 10) ' +
              'RETURNING ID, Path, Json';
            // Ambil items dengan status pending
            //items := fQueueDb.MultiFieldValues(TRequestQueue, 'RowID,Path,Json', 'Status=? ORDER BY RowID LIMIT 10', [0]);
            // atau
            try
              items := fQueueDb.ExecuteList([TRequestQueue], sql);//'SELECT * FROM RequestQueue WHERE Status=0 ORDER BY RowID LIMIT 10');
              fQueueDb.Commit(0);
            except
              fQueueDb.RollBack(0);
            end;
          end;
        finally
          fQueueDb.DB.UnLock;
        end;

        // Process items (tanpa lock)
        if Assigned(items) and (items.RowCount > 0) then begin

          for i := 1 to items.RowCount do begin
            if Terminated then Break;                   // Check siapa tau app di close

            item := TRequestQueue.Create;
            try
              item.IDValue := items.GetAsInteger(i, 0); // RowID
              item.Path := items.GetU(i, 1);            // Path
              item.Json := items.GetU(i, 2);            // Json
              item.Status := qsProcessing;              // processing
              ProcessQueueItem(item);
            finally
              item.Free;
            end;
          end;
        end;
        if Assigned(items) then
          items.Free;
      //else
      //  Sleep(1000); // Tidak ada item, tunggu sebentar
      //end;
      Sleep(1);
    except
      on E: Exception do begin
        TSynLog.Add.Log(sllError, 'Worker Thread % Error: %', [fThreadId, E.Message]);
        fConn.Connected := false; // siapa tau server mati
        Sleep(3000);
      end;
    end;
    Sleep(10);
  end;
end;

//utils
function TWorkerThread.GenerateQRToStream(const APlatNomor: string): TMemoryStream;
var
  QRCode: TDelphiZXingQRCode;
  Row, Col, LScale: Integer;
  LBitmap: TBitmap;
  LData: TBitmapData;
  LLogo: TBitmap;
  LRect: TRectF;
  LQrJson: ISuperObject;
  const LOGO_PATH = 'D:/Workdir/Delphi/ParkServer4/linespot.png';
begin
  Result := TMemoryStream.Create;
  QRCode := TDelphiZXingQRCode.Create;
  try
    LQrJson := SO;
    LQrJson.S['plat_nomor'] := APlatNomor;

    QRCode.Data := LQrJson.AsString;
    QRCode.Encoding := TQRCodeEncoding.qrUTF8BOM;
    QRCode.QuietZone := 4;

    LScale := 10;
    LBitmap := TBitmap.Create(QRCode.Columns * LScale, QRCode.Rows * LScale);
    try
      // Pastikan syntax perulangan benar (menggunakan TO)
      if LBitmap.Map(TMapAccess.Write, LData) then
      try
        for Row := 0 to LBitmap.Height - 1 do
          for Col := 0 to LBitmap.Width - 1 do
          begin
            if QRCode.IsBlack[Row div LScale, Col div LScale] then
              LData.SetPixel(Col, Row, TAlphaColors.Black)
            else
              LData.SetPixel(Col, Row, TAlphaColors.White);
          end;
      finally
        LBitmap.Unmap(LData);
      end;

      // Sisipkan Logo
      if FileExists(LOGO_PATH) then
      begin
        LLogo := TBitmap.Create;
        try
          LLogo.LoadFromFile(LOGO_PATH);
          LRect := TRectF.Create(0, 0, LBitmap.Width * 0.22, LBitmap.Height * 0.22);
          LRect.Offset((LBitmap.Width - LRect.Width) / 2, (LBitmap.Height - LRect.Height) / 2);
          if LBitmap.Canvas.BeginScene then
          try
            LBitmap.Canvas.DrawBitmap(LLogo, TRectF.Create(0, 0, LLogo.Width, LLogo.Height), LRect, 1);
          finally
            LBitmap.Canvas.EndScene;
          end;
        finally
          LLogo.Free;
        end;
      end;

      LBitmap.SaveToStream(Result);
      Result.Position := 0;
    finally
      LBitmap.Free;
    end;
  finally
    QRCode.Free;
  end;
end;
procedure TWorkerThread.ProcessQueueItem(const Item: TRequestQueue);
var
  success: Boolean;
begin
  try
    // Simpan ke SQL Server
    success := SaveToSqlServer(Item.Path, Item.Json);

    // Update status di SQLite
    fQueueDb.DB.Lock;
    try
      if fQueueDb.TransactionBegin(TRequestQueue, 0) then
      begin
        try
          if fQueueDb.Retrieve(Item.IDValue, Item) then begin
            if success then
              Item.Status := qsCompleted  // completed
            else
              Item.Status := qsFailed; // failed

            fQueueDb.Update(Item);
          end;
          fQueueDb.Commit(0);
        except
          fQueueDb.RollBack(0);
          raise;
        end;
      end;
    finally
      fQueueDb.DB.UnLock;
    end;
  except
    on E: Exception do
      TSynLog.Add.Log(sllError, 'ProcessQueueItem Error: %', [E.Message]);
  end;
end;
function TWorkerThread.SaveToSqlServer(const APath, AJson: RawUtf8): Boolean;
begin
  var Path := Utf8tostring(APath);
  var Json := Utf8tostring(AJson);

  try
    //android
    if CompareText(Path, '/api/transaksi') = 0 then
      Result := HandleTransaksi(Json)
    else if CompareText(Path, '/api/keluhan') = 0 then
      Result := HandleKeluhan(Json)
    else if CompareText(Path, '/api/register/member') = 0 then
      Result := HandleRegisterMember(Json)
    else if CompareText(Path, '/api/fcmtoken') = 0 then
      Result := HandleFCMToken(Json)
    else if CompareText(Path, '/api/topup/request') = 0 then
      Result := HandleTopUpRequest(Json)
    else if CompareText(Path, '/api/topup/approve') = 0 then
      Result := HandleTopUpApprove(Json)
    else if CompareText(Path, '/api/topup/decline') = 0 then
      Result := HandleTopUpDecline(Json)
    else if CompareText(Path, '/api/norek') = 0 then
      Result := HandleNorek(Json)
    else if CompareText(Path, '/api/turnoff') = 0 then
      Result := HandleTurnOff(Json)

    //web
    else if CompareText(Path, '/api/web/register/jukir') = 0 then
      Result := HandleRegisterJukirWeb(Json)
    else if CompareText(Path, '/api/web/updateprofil') = 0 then
      Result := HandleUpdateProfileWeb(Json)
    else if CompareText(Path, '/api/web/addparlok') = 0 then
      Result := HandleSaveParlokWeb(Json)
    else if CompareText(Path, '/api/web/savetarif') = 0 then
      Result := HandleSaveTarifWeb(Json)
    else if CompareText(Path, '/api/web/saveschedule') = 0 then
      Result := HandleSaveScheduleJukirWeb(Json)


    else Result := true;
  except
    on E:Exception do begin
      Result := False;
      ALog('E', 'ERROR SaveToSQLServer: '+E.Message);
    end;
  end;

end;
function EnsureConnected(Conn: TUniConnection): Boolean;
begin
  if not Conn.Connected then begin
    Conn.Close;
    try
      Conn.Open;
    except //on E: Exception do
      Sleep(2000); // backoff sebelum coba lagi
    end;
  end;
  Result := Conn.Connected;
end;
function TryParseWaktuBayar(const ARawValue: string; out AValue: TDateTime): Boolean;
var
  LValue, LDatePart, LTimePart: string;
  LParts, LDateParts, LTimeParts: TStringDynArray;
  LYear, LMonth, LDay, LHour, LMinute, LSecond: Integer;
begin
  Result := False;
  LValue := Trim(ARawValue);
  if LValue = '' then
    Exit;

  LParts := SplitString(LValue, ' ');
  if Length(LParts) <> 2 then
    Exit;

  LDatePart := Trim(LParts[0]);
  LTimePart := Trim(LParts[1]);

  LDateParts := SplitString(LDatePart, '-');
  LTimeParts := SplitString(LTimePart, ':');
  if (Length(LDateParts) <> 3) or (Length(LTimeParts) <> 3) then
    Exit;

  LYear := StrToIntDef(LDateParts[0], -1);
  LMonth := StrToIntDef(LDateParts[1], -1);
  LDay := StrToIntDef(LDateParts[2], -1);
  LHour := StrToIntDef(LTimeParts[0], -1);
  LMinute := StrToIntDef(LTimeParts[1], -1);
  LSecond := StrToIntDef(LTimeParts[2], -1);

  if not TryEncodeDateTime(LYear, LMonth, LDay, LHour, LMinute, LSecond, 0, AValue) then
    Exit;

  Result := True;
end;
function BuildJWT(const AEmail, APrivateKey: RawUtf8): RawUtf8;
var
  LHeader, LClaims, LSignInput, LSig: RawUtf8;
  LNow: Int64;
  LRsa: TRsa;
begin
  Result := '';
  LNow := DateTimeToUnixTime(NowUtc);

  // Ganti BinToBase64Uri -> BinToBase64uri (huruf kecil) atau pakai ini:
  LHeader := BinToBase64uri('{"alg":"RS256","typ":"JWT"}');

  LClaims := BinToBase64uri(FormatUtf8(
    '{"iss":"%",' +
    '"sub":"%",' +
    '"aud":"https://oauth2.googleapis.com/token",' +
    '"scope":"https://www.googleapis.com/auth/firebase.messaging",' +
    '"iat":%,' +
    '"exp":%}',
    [AEmail, AEmail, LNow, LNow + 3600]));

  LSignInput := LHeader + '.' + LClaims;

  LRsa := TRsa.Create;
  try
    if not LRsa.LoadFromPrivateKeyPem(Utf8ToString(APrivateKey)) then begin
      TSynLog.Add.Log(sllError, 'FCM: Gagal load private key');
      Exit;
    end;

    // Fix: Sign pakai SHA256 digest dulu, baru sign
    var LDigest: THash512Rec;
    FillZero(LDigest.b);
    SHA256Weak(LSignInput, LDigest.Lo); // isi 32 byte pertama dengan SHA256
    LSig := BinToBase64uri(LRsa.Sign(@LDigest, hfSHA256));

    Result := LSignInput + '.' + LSig;
  finally
    LRsa.Free;
  end;
end;
procedure RefreshFCMToken;
var
  LJson: RawUtf8;
  LObj: TDocVariantData;
  LEmail, LPrivKey: RawUtf8;
  LJWT: RawUtf8;
  HttpClient: TSimpleHttpClient;
  PostData, Response: RawUtf8;
  StatusCode: Integer;
  ServiceAccountPath: string;
begin
  // Cek apakah token masih valid (kurang 5 menit dari expiry)
  if (GFCMAccessToken <> '') and (Now < GFCMTokenExpiry - 5/1440) then
    Exit;
  GFCMProjectId := Cfg.FCMProjectId;  // 'parking-ae72e'
  ServiceAccountPath := Cfg.rootPath + 'parking-ae72e-firebase-adminsdk-fbsvc-2d083ccb02.json';
  if not FileExists(ServiceAccountPath) then begin
    TSynLog.Add.Log(sllError, 'FCM: Service account JSON not found: %', [ServiceAccountPath]);
    Exit;
  end;
  // Baca JSON file
  LJson := RawUtf8(TFile.ReadAllText(ServiceAccountPath));
  if not LObj.InitJson(LJson) then begin
    TSynLog.Add.Log(sllError, 'FCM: Failed to parse service account JSON');
    Exit;
  end;
  LEmail  := LObj.U['client_email'];
  LPrivKey := LObj.U['private_key'];
  GFCMProjectId := Utf8ToString(LObj.U['project_id']);
  // Build JWT
  LJWT := BuildJWT(LEmail, LPrivKey);
  if LJWT = '' then begin
    TSynLog.Add.Log(sllError, 'FCM: Failed to build JWT');
    Exit;
  end;
  // Exchange JWT -> Access Token
  PostData := 'grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Ajwt-bearer&assertion=' + LJWT;
  HttpClient := TSimpleHttpClient.Create(false);
  try
    StatusCode := HttpClient.Request(
      'https://oauth2.googleapis.com/token',
      'POST',
      '',
      PostData,
      'application/x-www-form-urlencoded',
      0
    );
    Response := HttpClient.Body;
    if StatusCode = 200 then begin
      LObj.InitJson(Response);
      GFCMAccessToken := Utf8ToString(LObj.U['access_token']);
      GFCMTokenExpiry := NowUtc + 55/1440; // ~55 menit
      TSynLog.Add.Log(sllInfo, 'FCM: Access token refreshed OK');
    end else
      TSynLog.Add.Log(sllError, 'FCM: Token exchange failed [%]: %', [StatusCode, Response]);
  finally
    HttpClient.Free;
  end;
end;
procedure SendToToken(const ADeviceToken, ATitle, ABody: string;
  const ANominal: Integer = 0;
  const ASaldoAkhir: Integer = 0;
  const AType: string = '';
  const ANamaJukir: string = '';
  const AIDRequest: string = '';
  const AIDJukir: string = '');
var
  HttpClient: TSimpleHttpClient;
  Url, RequestBody, Header: RawUtf8;
  StatusCode: integer;
begin
  RefreshFCMToken;
  if GFCMAccessToken = '' then Exit;

  if (ANominal > 0) or (ASaldoAkhir > 0) then
    RequestBody := FormatUtf8(
      '{"message":{"token":"%",' +
      '"notification":{"title":"%","body":"%"},' +
      '"data":{"nominal":"%","saldo_akhir":"%","type":"%",' +
      '"nama_jukir":"%","id_request":"%","id_jukir":"%"}}}',
      [ADeviceToken, ATitle, ABody, ANominal, ASaldoAkhir, AType,
       ANamaJukir, AIDRequest, AIDJukir])
  else
    RequestBody := FormatUtf8(
      '{"message":{"token":"%",' +
      '"notification":{"title":"%","body":"%"},' +
      '"data":{"type":"%","nama_jukir":"%","id_request":"%","id_jukir":"%"}}}',
      [ADeviceToken, ATitle, ABody, AType, ANamaJukir, AIDRequest, AIDJukir]);

  Url := FormatUtf8(
    'https://fcm.googleapis.com/v1/projects/%/messages:send',
    [GFCMProjectId]);
  Header := 'Authorization: Bearer ' + RawUtf8(GFCMAccessToken);
  HttpClient := TSimpleHttpClient.Create(false);
  try
    StatusCode := HttpClient.Request(Url, 'POST', Header, RequestBody,
      'application/json', 0);

    TSynLog.Add.Log(sllInfo, 'FCM SendToToken StatusCode=% Body=%', [StatusCode, HttpClient.Body]);

    if StatusCode <> 200 then
      TSynLog.Add.Log(sllError, 'FCM Error [%]: %', [StatusCode, HttpClient.Body]);
  finally
    HttpClient.Free;
  end;
end;
function TWorkerThread.GetFCMTokenSCO(AIDJukir: Integer): string;
var
  Query: TUniQuery;
begin
  Result := '';
  Query := TUniQuery.Create(nil);
  try
    Query.Connection := fConn;
    Query.SQL.Text :=
      'SELECT um.FCMToken ' +
      'FROM user_hirarki uh ' +
      'JOIN user_master um ON um.ID = uh.IDSCO ' +
      'WHERE uh.IDJukir = :idjukir ' +
      'LIMIT 1';
    Query.ParamByName('idjukir').AsInteger := AIDJukir;
    Query.Open;
    if not Query.IsEmpty then
      Result := Query.FieldByName('FCMToken').AsString;
    Query.Close;
  finally
    Query.Free;
  end;
end;
procedure TWorkerThread.SendTopUpRequestNotification(AIDJukir: Integer; ANamaJukir: String; AJumlah: Integer; AIDRequest: Integer);
var
  LFCMToken: string;
begin
  LFCMToken := GetFCMTokenSCO(AIDJukir);
  if LFCMToken = '' then
  begin
//    TSynLog.Add.Log(sllError, 'SendTopUpRequest: FCM Token SCO tidak ditemukan untuk IDJukir=%', [AIDJukir]);
    Exit;
  end;

//  TSynLog.Add.Log(sllInfo, 'SendTopUpRequest: Token=%, IDJukir=%, Jumlah=%, IDRequest=%',
//    [LFCMToken, AIDJukir, AJumlah, AIDRequest]);

  SendToToken(
    LFCMToken,
    'Permintaan Top Up',
    ANamaJukir + ' meminta top up sebesar Rp ' + IntToStr(AJumlah),
    AJumlah,
    0,
    'topup_request',
    ANamaJukir,
    IntToStr(AIDRequest),
    IntToStr(AIDJukir)
  );
end;

//web
function TWorkerThread.HandleRegisterJukirWeb(AJson: String): Boolean;
var
  Obj: ISuperObject;
  Query: TUniQuery;
  LPlat: string; // Jika nanti digunakan untuk tabel kendaraan
begin
  Result := False;
  if not EnsureConnected(fConn) then Exit;

  Obj := SO(AJson);
  if (Obj = nil) then Exit;

  Query := TUniQuery.Create(nil);
  try
    Query.Connection := fConn;
    Query.SQL.Text :=
      'INSERT INTO user_master ' +
      '(NIK, Nama, NoTelp, Email, Username, Password, IDStatus, IDRole, ' +
      ' SudahDaftar, TglDaftar, Saldo, SaldoMin, Alamat, Foto) ' +
      'VALUES ' +
      '(:nik, :nama, :notelp, :email, :username, :password, 1, :idrole, ' +
      ' 1, NOW(), 0, 0, :alamat, :foto)';
    Query.ParamByName('nik').AsString      := Obj.S['nik'];
    Query.ParamByName('nama').AsString     := Obj.S['nama'];
    Query.ParamByName('notelp').AsString   := Obj.S['notelp'];
    Query.ParamByName('email').AsString    := Obj.S['email'];
    Query.ParamByName('username').AsString := Obj.S['username'];
    Query.ParamByName('password').AsString := Obj.S['password'];
    Query.ParamByName('idrole').AsInteger  := Obj.I['idrole'];
    Query.ParamByName('alamat').AsString   := Obj.S['alamat'];
    Query.ParamByName('foto').AsString     := Obj.S['foto'];

    Query.ExecSQL;
    Result := True; // Berhasil jika sampai tahap ini

  except
    on E: Exception do
    begin
      Result := False;
    end;
  end;
  Query.Free;
end;
function TWorkerThread.HandleUpdateProfileWeb(AJson: String): Boolean;
var
  Obj: ISuperObject;
  Query: TUniQuery;
  SqlSet, LBase64Foto: string;
  LStream: TMemoryStream;
  LBytes: TBytes;
begin
  Result := False;
  Obj := SO(AJson);
  if (Obj = nil) then Exit;

  Query := TUniQuery.Create(nil);
  LStream := TMemoryStream.Create;
  try
    Query.Connection := fConn;
    SqlSet := '';

    // PROSES FOTO (Base64 ke Stream/Blob)
    if Obj.A['foto'] <> nil then
    begin
      LBase64Foto := Obj.S['foto'];
      if LBase64Foto <> '' then
      begin
        try
          LBytes := TNetEncoding.Base64.DecodeStringToBytes(LBase64Foto);
          if Length(LBytes) > 0 then
          begin
            LStream.WriteBuffer(LBytes[0], Length(LBytes));
            LStream.Position := 0; // Reset posisi stream ke awal
            SqlSet := SqlSet + 'Foto = :foto, ';
          end;
        except
          on E: Exception do LStream.Clear;
        end;
      end;
    end;

    // Cek satu per satu: Jika ada di JSON, maka tambahkan ke SQL
    if Obj.A['nama'] <> nil then
      SqlSet := SqlSet + 'Nama = :nama, ';
    if Obj.A['username'] <> nil then
      SqlSet := SqlSet + 'Username = :username, ';
    if Obj.A['alamat'] <> nil then
      SqlSet := SqlSet + 'Alamat = :alamat, ';
    if Obj.A['notelp'] <> nil then
      SqlSet := SqlSet + 'NoTelp = :notelp, ';
    if Obj.A['password'] <> nil then
      SqlSet := SqlSet + 'Password = :password, ';
    if Obj.A['id_status'] <> nil then
      SqlSet := SqlSet + 'IDStatus = :id_status, ';

    // Jika tidak ada data yang dikirim untuk diupdate, keluar
    if SqlSet = '' then Exit;

    // Hapus koma terakhir
    Delete(SqlSet, Length(SqlSet) - 1, 2);
    Query.SQL.Text := 'UPDATE user_master SET ' + SqlSet + ' WHERE IDUser = :id';

    // Isi parameter hanya jika field tersebut ada di SQL
    if Obj.A['nama'] <> nil     then Query.ParamByName('nama').AsString     := Obj.S['nama'];
    if Obj.A['username'] <> nil then Query.ParamByName('username').AsString := Obj.S['username'];
    if Obj.A['alamat'] <> nil   then Query.ParamByName('alamat').AsString   := Obj.S['alamat'];
    if Obj.A['notelp'] <> nil   then Query.ParamByName('notelp').AsString   := Obj.S['notelp'];
    if Obj.A['password'] <> nil then Query.ParamByName('password').AsString := Obj.S['password'];
    if Obj.A['id_status'] <> nil then Query.ParamByName('id_status').AsString := Obj.S['id_status'];
    if LStream.Size > 0 then
      Query.ParamByName('foto').LoadFromStream(LStream, ftBlob);
    Query.ParamByName('id').AsInteger := Obj.I['id_jukir'];

    Query.ExecSQL;
    Result := True;
  finally
    Query.Free;
    LStream.Free;
  end;
end;
function TWorkerThread.HandleSaveTarifWeb(AJson: String): Boolean;
var
  Obj: ISuperObject;
  Query: TUniQuery;
  LExistingID: Integer;
begin
  Result := False;
  Obj := SO(AJson);
  if Obj = nil then Exit;

  Query := TUniQuery.Create(nil);
  try
    Query.Connection := fConn;

    // CARI ID berdasarkan parameter unik (Lokasi & Keterangan)
    // Jadi client tidak perlu kirim ID
    Query.SQL.Text := 'SELECT ID FROM parkir_tarif WHERE IDLokasi = :lok AND KeteranganTarif = :ket LIMIT 1';
    Query.ParamByName('lok').AsInteger := Obj.I['IDLokasi'];
    Query.ParamByName('ket').AsString  := Obj.S['KeteranganTarif'];
    Query.Open;

    LExistingID := Query.FieldByName('ID').AsInteger;
    Query.Close;

    if LExistingID > 0 then
    begin
      // Jika ditemukan, lakukan UPDATE
      Query.SQL.Text := 'UPDATE parkir_tarif SET Tarif = :tarif WHERE ID = :id';
      Query.ParamByName('id').AsInteger := LExistingID;
    end
    else
    begin
      // Jika tidak ditemukan, lakukan INSERT
      Query.SQL.Text := 'INSERT INTO parkir_tarif (Tarif, KeteranganTarif, IDLokasi) ' +
                        'VALUES (:tarif, :ket, :lok)';
      Query.ParamByName('lok').AsInteger := Obj.I['IDLokasi'];
      Query.ParamByName('ket').AsString  := Obj.S['KeteranganTarif'];
    end;

    Query.ParamByName('tarif').AsLargeInt := Obj.I['Tarif'];
    Query.ExecSQL;
    Result := True;
  finally
    Query.Free;
  end;
end;
function TWorkerThread.HandleSaveScheduleJukirWeb(AJson: String): Boolean;
var
  Obj: ISuperObject;
  Query: TUniQuery;
  LExistingID: Integer;
begin
  Result := False;
  Obj := SO(AJson);
  if Obj = nil then Exit;
  Query := TUniQuery.Create(nil);
  try
    Query.Connection := fConn;
    // 1. CARI APAKAH JADWAL SUDAH ADA
    Query.SQL.Text := 'SELECT ID FROM user_schedule WHERE IDUser = :u AND IDLokasi = :l AND IDShift = :s LIMIT 1';
    Query.ParamByName('u').AsInteger := Obj.I['IDUser'];
    Query.ParamByName('l').AsInteger := Obj.I['IDLokasi'];
    Query.ParamByName('s').AsInteger := Obj.I['IDShift'];
    Query.Open;
    LExistingID := Query.FieldByName('ID').AsInteger;
    Query.Close;

    if LExistingID > 0 then
    begin
      // 2. JIKA ADA, UPDATE JADWAL
      Query.SQL.Text := 'UPDATE user_schedule SET IDLokasi = :l, IDZona = :z, IDArea = :a, ' +
                        'DateAwal = :d1, DateAkhir = :d2 WHERE ID = :id';
      Query.ParamByName('id').AsInteger := LExistingID;
      Query.ParamByName('l').AsInteger := Obj.I['IDLokasi'];
      Query.ParamByName('z').AsInteger := Obj.I['IDZona'];
      Query.ParamByName('a').AsInteger  := Obj.I['IDArea'];
      Query.ParamByName('d1').AsString  := Obj.S['DateAwal'];
      Query.ParamByName('d2').AsString  := Obj.S['DateAkhir'];
      Query.ExecSQL;

      // 3. UPDATE STATUS USER DI user_master
//      Query.SQL.Text := 'UPDATE user_master SET IDStatus = :idstatus WHERE ID = :u';
//      Query.ParamByName('idstatus').AsInteger := Obj.I['IDStatus'];
//      Query.ParamByName('u').AsInteger        := Obj.I['IDUser'];
//      Query.ExecSQL;
    end
    else
    begin
      // 4. JIKA TIDAK ADA, INSERT BARU
      Query.SQL.Text := 'INSERT INTO user_schedule (IDUser, IDLokasi, IDZona, IDArea, IDShift, DateAwal, DateAkhir) ' +
                        'VALUES (:u, :l, :z, :a, :s, :d1, :d2)';
      Query.ParamByName('u').AsInteger  := Obj.I['IDUser'];
      Query.ParamByName('l').AsInteger  := Obj.I['IDLokasi'];
      Query.ParamByName('s').AsInteger  := Obj.I['IDShift'];
      Query.ParamByName('z').AsInteger := Obj.I['IDZona'];
      Query.ParamByName('a').AsInteger  := Obj.I['IDArea'];
      Query.ParamByName('d1').AsString	  := Obj.S['DateAwal'];
      Query.ParamByName('d2').AsString    := Obj.S['DateAkhir'];
      Query.ExecSQL;
    end;

    Result := True;
  finally
    Query.Free;
  end;
end;
function TWorkerThread.HandleSaveParlokWeb(AJson: String): Boolean;
var
  Obj: ISuperObject;
  Query: TUniQuery;
  LExistingID: Integer;
begin
  Result := False;
  Obj := SO(AJson);
  if Obj = nil then Exit;
  Query := TUniQuery.Create(nil);
  try
    Query.Connection := fConn;
    // 1. CEK EXISTING
    Query.SQL.Text := 'SELECT ID FROM parkir_lokasi WHERE NamaParlok = :nama LIMIT 1';
    Query.ParamByName('nama').AsString := Obj.S['NamaParlok'];
    Query.Open;
    LExistingID := Query.FieldByName('ID').AsInteger;
    Query.Close;

    if LExistingID > 0 then
    begin
      // 2. UPDATE - tidak ada :nama di SQL, jadi tidak di-assign
      Query.SQL.Text :=
        'UPDATE parkir_lokasi SET ' +
        '  NamaParlok   = :nama, ' +   // << tambahkan NamaParlok di SET juga
        '  JalanParlok  = :jalan, ' +
        '  IDZona       = :zona, ' +
        '  IDArea       = :area, ' +
        '  IDDes        = :des, ' +
        '  IDKec        = :kec, ' +
        '  IDKab        = :kab, ' +
        '  IDProv       = :prov, ' +
        '  LatMinArea   = :latmin, ' +
        '  LatMaxArea   = :latmax, ' +
        '  LngMinArea   = :lngmin, ' +
        '  LngMaxArea   = :lngmax, ' +
        '  AltitudeArea = :alt, ' +
        '  CenterAreaX  = :cx, ' +
        '  CenterAreaY  = :cy ' +
        'WHERE ID = :id';
      Query.ParamByName('id').AsInteger := LExistingID;
    end
    else
    begin
      // 3. INSERT
      Query.SQL.Text :=
        'INSERT INTO parkir_lokasi ' +
        '  (NamaParlok, JalanParlok, IDZona, IDArea, IDDes, IDKec, IDKab, IDProv, ' +
        '   LatMinArea, LatMaxArea, LngMinArea, LngMaxArea, AltitudeArea, CenterAreaX, CenterAreaY) ' +
        'VALUES ' +
        '  (:nama, :jalan, :zona, :area, :des, :kec, :kab, :prov, ' +
        '   :latmin, :latmax, :lngmin, :lngmax, :alt, :cx, :cy)';
    end;

    // PARAMETER BERSAMA (sekarang :nama ada di kedua SQL)
    Query.ParamByName('nama').AsString  := Obj.S['NamaParlok'];
    Query.ParamByName('jalan').AsString := Obj.S['JalanParlok'];
    Query.ParamByName('zona').AsInteger := Obj.I['IDZona'];
    Query.ParamByName('area').AsInteger := Obj.I['IDArea'];
    Query.ParamByName('des').AsInteger  := Obj.I['IDDes'];
    Query.ParamByName('kec').AsInteger  := Obj.I['IDKec'];
    Query.ParamByName('kab').AsInteger  := Obj.I['IDKab'];
    Query.ParamByName('prov').AsInteger := Obj.I['IDProv'];
    Query.ParamByName('latmin').AsFloat := Obj.D['LatMinArea'];
    Query.ParamByName('latmax').AsFloat := Obj.D['LatMaxArea'];
    Query.ParamByName('lngmin').AsFloat := Obj.D['LngMinArea'];
    Query.ParamByName('lngmax').AsFloat := Obj.D['LngMaxArea'];
    Query.ParamByName('alt').AsFloat    := Obj.D['AltitudeArea'];
    Query.ParamByName('cx').AsFloat     := Obj.D['CenterAreaX'];
    Query.ParamByName('cy').AsFloat     := Obj.D['CenterAreaY'];
    Query.ExecSQL;

    Result := True;
  finally
    Query.Free;
  end;
end;
//android
function TWorkerThread.HandleRegisterMember(AJson: String): Boolean;
var
  Obj: ISuperObject;
  Query: TUniQuery;
  IDBaru: Integer;
  LPlat: string;
  LStream: TMemoryStream;
begin
  if not EnsureConnected(fConn) then Exit(false);

  Result := false;
  try
    Obj := SO(AJson);
    if Obj = nil then Exit;

    // AMBIL DATA PLAT DENGAN AMAN
    // Gunakan key yang konsisten. Saya asumsikan inputnya adalah 'plat'
    LPlat := Obj.S['plat_nomor'];
    if LPlat = '' then LPlat := Obj.S['plat_nomor']; // Fallback jika key berbeda

    Query := TUniQuery.Create(nil);
    try
      Query.Connection := fConn;
      fConn.StartTransaction;
      try
        // --- 1. INSERT KE USER_MASTER ---
        Query.SQL.Text :=
          ' INSERT INTO user_master (NIK, Nama, NoTelp, Email, Username, Password, ' +
          ' IDStatus, IDRole, SudahDaftar, TglDaftar, Saldo, SaldoMin, Alamat, Foto) ' +
          ' VALUES (:nik, :nama, :notelp, :email, :username, :password, 1, :idrole, 1, ' +
          ' NOW(), 0, 0, :alamat, :foto); ';

//        Query.ParamByName('nik').AsString      := Obj.S['nik'];
        Query.ParamByName('nama').AsString     := Obj.S['nama'];
        Query.ParamByName('notelp').AsString   := Obj.S['no_telp'];
        Query.ParamByName('email').AsString    := Obj.S['email'];
        Query.ParamByName('username').AsString := Obj.S['username'];
        Query.ParamByName('password').AsString := Obj.S['password'];
        Query.ParamByName('idrole').AsInteger  := 3;
//        Query.ParamByName('alamat').AsString   := Obj.S['alamat'];
//        Query.ParamByName('foto').AsString     := Obj.S['foto'];
        Query.ExecSQL;

//        // --- 2. AMBIL ID BARU ---
//        Query.SQL.Text := 'SELECT LAST_INSERT_ID() AS LastID';
//        Query.Open;
//        IDBaru := Query.FieldByName('LastID').AsInteger;
//        Query.Close;
//
//        // --- 3. GENERATE QR (ISI JSON) ---
//        // Panggil fungsi generator yang sudah kita modifikasi di bawah
//        LStream := GenerateQRToStream(LPlat);
//        try
//          // --- 4. INSERT KE USER_MEMBER ---
//          Query.SQL.Text :=
//            ' INSERT INTO user_member (IDPelanggan, PlatNomor, IDJenKend, ' +
//            ' MerkKendaraan, WarnaKendaraan, TglAktif, TglMati, QR) ' +
//            ' VALUES (:idpel, :plat_nomor, :idjk, :merk, :warna, NOW(), :tgl_mati, :qr); ';
//
//          Query.ParamByName('idpel').AsInteger  := IDBaru;
//          Query.ParamByName('plat_nomor').AsString    := LPlat;
//          Query.ParamByName('idjk').AsInteger   := Obj.I['idjk'];
//          Query.ParamByName('merk').AsString    := Obj.S['merk'];
//          Query.ParamByName('warna').AsString   := Obj.S['warna'];
//          Query.ParamByName('tgl_mati').AsString:= Obj.S['tgl_mati'];
//          Query.ParamByName('qr').LoadFromStream(LStream, ftBlob);
//          Query.ExecSQL;
//        finally
//          LStream.Free;
//        end;

        fConn.Commit;
        Result := True;
      except
        fConn.Rollback;
        raise;
      end;
    finally
      Query.Free;
    end;
  except
    on E: Exception do
    begin
       // Log error di sini jika perlu: E.Message
       Result := false;
    end;
  end;
end;
function TWorkerThread.HandleKeluhan(AJson: String): Boolean;
var
  Obj, ResObj: ISuperObject;
  Query: TUniQuery;
begin
  if not EnsureConnected(fConn) then Exit(false);

  Result := false; // Default false jika terjadi kegagalan
  try
    Obj := SO(AJson);
    if Obj = nil then Exit;
    Query := TUniQuery.Create(nil);
    try
      Query.Connection := fConn;

      // 1. INSERT DATA TRANSAKSI DENGAN PERHITUNGAN DI SQL
      // Kita langsung hitung tarif * 0.3 dsb di kolom VALUES
      Query.SQL.Text :=
        'INSERT INTO user_keluhan ' +
        '(IDUser, NamaUser, JenisKeluhan, LokasiKejadian, DetailLaporan) ' +
        'VALUES (:id, :nama, :jenis_keluhan, :lokasi_kejadian, :detail_laporan) ' ;

      Query.ParamByName('id').AsInteger := Obj.I['id_user'];
      Query.ParamByName('nama').AsString := Obj.S['nama'];
      Query.ParamByName('jenis_keluhan').AsString := Obj.S['jeniskeluhan'];
      Query.ParamByName('lokasi_kejadian').AsString := Obj.S['lokasi'];
      Query.ParamByName('detail_laporan').AsString  := Obj.S['detilkeluhan'];
      Query.ExecSQL;

      // Jika baris ini tercapai tanpa exception, berarti transaksi sukses
      Result := True;
    finally
      Query.Free;
    end;
  except
    on E: Exception do
      Result := false;
  end;
end;
function TWorkerThread.HandleFCMToken(AJson: String): Boolean;
var
  Obj: ISuperObject;
  Query: TUniQuery;
begin
  if not EnsureConnected(fConn) then Exit(false);

  Result := false;
  try
    Obj := SO(AJson);
    if Obj = nil then Exit;

    Query := TUniQuery.Create(nil);
    try
      Query.Connection := fConn;

      // Menggunakan ON DUPLICATE KEY UPDATE agar jika ID sudah ada,
      // dia otomatis melakukan UPDATE pada kolom FCMToken
      Query.SQL.Text :=
        'INSERT INTO user_master (ID, FCMToken) ' +
        'VALUES (:id, :fcmtoken) ' +
        'ON DUPLICATE KEY UPDATE FCMToken = VALUES(FCMToken)';
      Query.ParamByName('id').AsInteger := Obj.I['id'];
      Query.ParamByName('fcmtoken').AsString := Obj.S['fcm_token'];
      Query.ExecSQL;

      Result := True;
    finally
      Query.Free;
    end;
  except
    on E: Exception do
    begin
      // Tambahkan log error di sini jika perlu untuk debugging
      Result := false;
    end;
  end;
end;

function TWorkerThread.HandleTransaksi(AJson: string): Boolean;
const
  PHOTO_BASE_PATH = 'D:\Photo\Uploads\';
var
  Obj: ISuperObject;
  Query: TUniQuery;
  LBase64Foto, LPlatNomor, LFileName, LWaktuBayarRaw: string;
  LBytes: TBytes;
  tarif: Integer;
  LWaktuBayar: TDateTime;
  LFormatSettings: TFormatSettings;
begin
  Result := False;

  // 1. Parse string JSON yang masuk
  Obj := SO(AJson);
  if Obj = nil then Exit;



  // --- BAGIAN 1: PROSES FOTO ---
//  LBase64Foto := Obj.S['foto_bukti'];
//  if LBase64Foto <> '' then
//  begin
//    try
//      LBytes := TNetEncoding.Base64.DecodeStringToBytes(LBase64Foto);
//      if Length(LBytes) > 0 then
//      begin
//        LPlatNomor := Obj.S['plat_nomor'];
//        // Pastikan PHOTO_BASE_PATH sudah didefinisikan secara global/konstanta
//        LFileName := IncludeTrailingPathDelimiter(PHOTO_BASE_PATH) +
//                     'bukti_' + LPlatNomor + '_' +
//                     FormatDateTime('yyyymmdd_hhnnss', Now) + '.jpg';
//
//        ForceDirectories(ExtractFilePath(LFileName));
//        TFile.WriteAllBytes(LFileName, LBytes);
//
//        // Masukkan path file ke object untuk kebutuhan Query INSERT
//        Obj.S['path_foto_db'] := LFileName;
//
//        // Hapus data base64 agar RAM tidak bengkak
//        Obj.Delete('foto_bukti');
//      end;
//    except
//      on E: Exception do Obj.S['path_foto_db'] := 'ERR_SAVE';
//    end;
//  end;

  // --- BAGIAN 2: PROSES DATABASE ---
  // Pastikan fConn adalah koneksi UniDAC yang sudah didefinisikan di level Thread
  if not EnsureConnected(fConn) then Exit;



  Query := TUniQuery.Create(nil);
  try
    Query.Connection := fConn;
    if not fConn.InTransaction then fConn.StartTransaction;
    try
      tarif := Obj.I['tarif'];

      // Query INSERT Transaksi
      Query.SQL.Text :=
        'INSERT INTO parkir_transaksi ' +
        '(PlatNomor, Tarif, PendapatanPAD, PendapatanLUB, PendapatanJukir, ' +
        'WaktuBayar, IDJukir, IDLokasi, IDZona, IDJenBayar, IDJenKend, FotoFileLok) ' +
        'VALUES (:plat, :tarif, (:tarif * 0.3), (:tarif * 0.25), (:tarif * 0.45), ' +
        ':waktu, :idjukir, :idlokasi, :idzona, :jenbayar, :jenkend, :imgpath)';

      LWaktuBayarRaw := Trim(Obj.S['waktu_bayar']);
//      TSynLog.Add.Log(sllInfo, 'CEK waktu bayar: ' + LWaktuBayarRaw);
      LFormatSettings := TFormatSettings.Create;
      LFormatSettings.ShortDateFormat := 'yyyy-MM-dd';
      LFormatSettings.DateSeparator := '-';
      LFormatSettings.LongTimeFormat := 'HH:nn:ss';
      LFormatSettings.TimeSeparator := ':';

      if not TryParseWaktuBayar(LWaktuBayarRaw, LWaktuBayar) then
      begin
        if (LWaktuBayarRaw <> '') and TryISO8601ToDate(LWaktuBayarRaw, LWaktuBayar, False) then
        begin
          // parsed as ISO-8601
        end
        else
          LWaktuBayar := Now;
      end;

      Query.ParamByName('plat').AsString      := Obj.S['plat_nomor'];
      Query.ParamByName('tarif').AsInteger    := tarif;
//      Query.ParamByName('waktu').AsString     := Obj.S['waktu_bayar'];
      Query.ParamByName('waktu').AsDateTime   := LWaktuBayar;
      Query.ParamByName('idjukir').AsInteger  := Obj.I['id_jukir'];
      Query.ParamByName('idzona').AsInteger   := Obj.I['id_zona'];
      Query.ParamByName('idlokasi').AsInteger := Obj.I['id_lokasi'];
      Query.ParamByName('jenbayar').AsInteger := Obj.I['id_jen_bayar'];
      Query.ParamByName('jenkend').AsInteger  := Obj.I['id_jen_kend'];
      Query.ParamByName('imgpath').AsString   := Obj.S['path_foto_db'];
      Query.ExecSQL;

      if Query.RowsAffected = 0 then
      begin
        fConn.Rollback;
        Exit(False);
      end;

      // Query UPDATE Saldo User
//      Query.SQL.Text := 'UPDATE user_master SET Saldo = Saldo - :tarif ' +
//                        'WHERE ID = :id AND Saldo >= :tarif';
      Query.SQL.Text :=
        'UPDATE user_master SET ' +
        'Saldo = CASE ' +
        '  WHEN :id_jen_bayar = 1 THEN Saldo + (:tarif * 0.45) ' +
        '  WHEN :id_jen_bayar = 2 THEN Saldo - (:tarif * 0.55) ' +
        '  ELSE Saldo ' +
        'END ' +
        'WHERE ID = :id ' +
        // Tambahkan AND dan kondisikan: Hanya cek saldo jika pembayaran tipe 2
        'AND ( (:id_jen_bayar <> 2) OR (Saldo >= :tarif * 0.45) )';

      Query.ParamByName('id_jen_bayar').AsInteger := Obj.I['id_jen_bayar'];
      Query.ParamByName('tarif').AsInteger := tarif;
      Query.ParamByName('id').AsInteger := Obj.I['id_jukir'];
      Query.ExecSQL;

      // Jika ada baris yang terupdate, berarti saldo cukup
      if Query.RowsAffected > 0 then
      begin
        fConn.Commit;
        Result := True;
      end
      else
      begin
        fConn.Rollback;
        Result := False;
      end;

    except
      on E: Exception do
      begin
        if fConn.InTransaction then fConn.Rollback;
        Writeln('DB Error: ' + E.Message);
        Result := False;
      end;
    end;
  finally
    Query.Free;
    // Obj (ISuperObject) akan otomatis dibebaskan oleh Delphi (ARC)
  end;
end;

function TWorkerThread.HandleTopUpRequest(AJson: String): Boolean;
var
  Obj: ISuperObject;
  Query: TUniQuery;
  LNamaJukir: string;
  LIDRequest: Integer;
begin
  Result := False;
  if not EnsureConnected(fConn) then Exit;
  Obj := SO(AJson);
  if Obj = nil then Exit;
  Query := TUniQuery.Create(nil);
  try
    Query.Connection := fConn;
    // 1. SIMPAN REQUEST TOP UP KE DB
    Query.SQL.Text :=
      'INSERT INTO parkir_topup (IDJukir, IDSCO, Jumlah, Status, CreatedAt) ' +
      'VALUES (:idjukir, :idsco, :jumlah, :status, NOW())';
    Query.ParamByName('idjukir').AsInteger  := Obj.I['id_user'];
    Query.ParamByName('idsco').AsInteger    := Obj.I['id_sco'];
    Query.ParamByName('jumlah').AsInteger   := Obj.I['jumlah'];
    Query.ParamByName('status').AsString    := 'pending';
    Query.ExecSQL;
    Query.SQL.Text := 'SELECT LAST_INSERT_ID() AS id';
    Query.Open;
    LIDRequest := Query.FieldByName('id').AsInteger;
    Query.Close;
    // 2. AMBIL NAMA JUKIR
    Query.SQL.Text := 'SELECT Nama FROM user_master WHERE ID = :id LIMIT 1';
    Query.ParamByName('id').AsInteger := Obj.I['id_user'];
    Query.Open;
    LNamaJukir := Query.FieldByName('Nama').AsString;
    Query.Close;
    // 3. KIRIM NOTIFIKASI KE PENGAWAS
    SendTopUpRequestNotification(
      Obj.I['id_user'],
      LNamaJukir,
      Obj.I['jumlah'],
      LIDRequest
    );
    Result := True;
  finally
    Query.Free;
  end;
end;
function TWorkerThread.HandleTopUpApprove(AJson: String): Boolean;
var
  Obj: ISuperObject;
  Query: TUniQuery;
  LIDRequest, LIDJukir, LJumlah, Saldo: Integer;
  LFCMTokenJukir, LNamaSCO: string;
begin
  Result := False;
  Obj := SO(AJson);
  TSynLog.Add.Log(sllInfo, 'HandleApproveTopUp JSON=% IDRequest=% IDJukir=% Jumlah=%',
    [AJson, Obj.I['IDRequest'], Obj.I['IDJukir'], Obj.I['Jumlah']]);
  if Obj = nil then Exit;
  Query := TUniQuery.Create(nil);
  try
    Query.Connection := fConn;
    LIDRequest := Obj.I['IDRequest'];
    LIDJukir   := Obj.I['IDJukir'];
    LJumlah    := Obj.I['Jumlah'];
    // 1. TAMBAH SALDO JUKIR
    Query.SQL.Text :=
      'UPDATE user_master SET Saldo = Saldo + :jumlah ' +
      'WHERE ID = :idjukir';
    Query.ParamByName('jumlah').AsInteger  := LJumlah;
    Query.ParamByName('idjukir').AsInteger := LIDJukir;
    Query.ExecSQL;
    // 2. UPDATE STATUS REQUEST → berhasil (dilakukan bersamaan)
    Query.SQL.Text :=
      'UPDATE parkir_topup SET Status = :status, ApprovedAt = NOW() ' +
      'WHERE ID = :idrequest';
    Query.ParamByName('status').AsString    := 'berhasil';
    Query.ParamByName('idrequest').AsInteger := LIDRequest;
    Query.ExecSQL;
    // 3. AMBIL FCM TOKEN JUKIR untuk notifikasi balik
    Query.SQL.Text := 'SELECT FCMToken,Saldo FROM user_master WHERE ID = :id LIMIT 1';
    Query.ParamByName('id').AsInteger := LIDJukir;
    Query.Open;
    LFCMTokenJukir := Query.FieldByName('FCMToken').AsString;
    Saldo := Query.FieldByName('Saldo').AsInteger;
    Query.Close;
    // 4. KIRIM NOTIFIKASI BALIK KE JUKIR
    if LFCMTokenJukir <> '' then
      SendToToken(
        LFCMTokenJukir,
        'Top Up Berhasil',
        'Top up sebesar Rp ' + IntToStr(LJumlah) + ' telah berhasil ditambahkan ke saldo kamu.',
        LJumlah, // ANominal
        Saldo,
        'topup_result'
      );
    Result := True;
  finally
    Query.Free;
  end;
end;
function TWorkerThread.HandleTopUpDecline(AJson: String): Boolean;
var
  Obj: ISuperObject;
  Query: TUniQuery;
  LIDRequest, LIDSCO, LIDJukir, LJumlah, Saldo: Integer;
  LFCMTokenJukir, LNamaSCO: string;
begin
  Result := False;
  Obj := SO(AJson);

  if Obj = nil then Exit;

  Query := TUniQuery.Create(nil);
  try
    Query.Connection := fConn;
    LIDRequest := Obj.I['IDRequest'];
    LIDSCO     := Obj.I['IDSCO'];
    LIDJukir   := Obj.I['IDJukir'];

    // 1. UPDATE STATUS REQUEST → ditolak
    Query.SQL.Text :=
      'UPDATE parkir_topup SET Status = :status, ApprovedAt = NOW() ' +
      'WHERE ID = :idrequest';
    Query.ParamByName('status').AsString    := 'ditolak';
    Query.ParamByName('idrequest').AsInteger := LIDRequest;
    Query.ExecSQL;
    // 2. AMBIL FCM TOKEN JUKIR untuk notifikasi balik
    Query.SQL.Text := 'SELECT FCMToken,Saldo FROM user_master WHERE ID = :id LIMIT 1';
    Query.ParamByName('id').AsInteger := LIDJukir;
    Query.Open;
    LFCMTokenJukir := Query.FieldByName('FCMToken').AsString;
    Saldo := Query.FieldByName('Saldo').AsInteger;
    Query.Close;
    // 4. KIRIM NOTIFIKASI BALIK KE JUKIR
    if LFCMTokenJukir <> '' then
      SendToToken(
        LFCMTokenJukir,
        'Top Up Ditolak',
        '',
        0, // ANominal
        Saldo,
        'topup_decline'
      );
    Result := True;
  finally
    Query.Free;
  end;
end;
function TWorkerThread.HandleNorek(AJson: String): Boolean;
var
  Obj, DataNode: ISuperObject;
  Query: TUniQuery;
  i: Integer;
  JenisBayar, Nomor, ColName: String;
begin
  if not EnsureConnected(fConn) then Exit(False);
  Result := False;
  try
    Obj := SO(AJson);
    if Obj = nil then Exit;

    // Guard: field id_user harus ada
    if Obj.I['id_user'] = 0 then Exit;

    // Guard: field pembayaran harus ada dan tidak kosong
    if (Obj.A['pembayaran'] = nil) or (Obj.A['pembayaran'].Length = 0) then
    begin
      // Tidak ada pembayaran, tapi field lain (plat, merk, warna) tetap diproses
      Result := HandleDataKendaraan(AJson); // << pisah ke fungsi lain
      Exit;
    end;

    // Proses setiap item pembayaran
    for i := 0 to Obj.A['pembayaran'].Length - 1 do
    begin
      DataNode := Obj.A['pembayaran'].O[i];
      if DataNode = nil then Continue;

      JenisBayar := Trim(DataNode.S['jen_bayar'].ToLower);
      Nomor      := Trim(DataNode.S['nomor']);

      // Skip jika jen_bayar atau nomor kosong
      if (JenisBayar = '') or (Nomor = '') then Continue;

      if JenisBayar = 'gopay'   then ColName := 'LinkGopay'
      else if JenisBayar = 'ovo'     then ColName := 'LinkOvo'
      else if JenisBayar = 'bca'     then ColName := 'LinkBCA'
      else if JenisBayar = 'bri'     then ColName := 'LinkBRI'
      else if JenisBayar = 'mandiri' then ColName := 'LinkMandiri'
      else if JenisBayar = 'bjb'     then ColName := 'LinkBJB'
      else Continue;

      Query := TUniQuery.Create(nil);
      try
        Query.Connection := fConn;
        Query.SQL.Text :=
          'INSERT INTO user_master (ID, ' + ColName + ') ' +
          'VALUES (:id, :nomor) ' +
          'ON DUPLICATE KEY UPDATE ' + ColName + ' = VALUES(' + ColName + ')';
        Query.ParamByName('id').AsInteger   := Obj.I['id_user'];
        Query.ParamByName('nomor').AsString := Nomor;
        Query.ExecSQL;
      finally
        Query.Free;
      end;
    end;

    // Proses data kendaraan jika ada
    HandleDataKendaraan(AJson);

    Result := True;
  except
    on E: Exception do
    begin
      TSynLog.Add.Log(sllError, 'HandleNorek Error: %', [E.Message]);
      Result := False;
    end;
  end;
end;

// Fungsi terpisah untuk handle data kendaraan
function TWorkerThread.HandleDataKendaraan(AJson: String): Boolean;
var
  Obj: ISuperObject;
  Query: TUniQuery;
  LPlatNomor, LMerk, LWarna: string;
  LIDJenKend, LIDUser: Integer;
begin
  Result := False;
  Obj := SO(AJson);
  if Obj = nil then Exit;

  LIDUser    := Obj.I['id_user'];
  LPlatNomor := Trim(Obj.S['plat_nomor']);
  LMerk      := Trim(Obj.S['merk']);
  LWarna     := Trim(Obj.S['warna']);
  LIDJenKend := Obj.I['id_jen_kend'];

  if (LPlatNomor = '') and (LMerk = '') and (LWarna = '') then
    Exit(True);

  Query := TUniQuery.Create(nil);
  try
    Query.Connection := fConn;
    Query.SQL.Text :=
      'INSERT INTO user_member (IDPelanggan, PlatNomor, MerkKendaraan, WarnaKendaraan, IDJenKend) ' +
      'VALUES (:id, :plat, :merk, :warna, :jenkend) ' +
      'ON DUPLICATE KEY UPDATE ' +
      'PlatNomor = VALUES(PlatNomor), ' +
      'MerkKendaraan = VALUES(MerkKendaraan), ' +
      'WarnaKendaraan = VALUES(WarnaKendaraan), ' +
      'IDJenKend = VALUES(IDJenKend)';
    Query.ParamByName('id').AsInteger      := LIDUser;
    Query.ParamByName('plat').AsString     := LPlatNomor;
    Query.ParamByName('merk').AsString     := LMerk;
    Query.ParamByName('warna').AsString    := LWarna;
    Query.ParamByName('jenkend').AsInteger := LIDJenKend;
    Query.ExecSQL;
    Result := True;
  finally
    Query.Free;
  end;
end;

function TWorkerThread.HandleTurnOff(AJson: String): Boolean;
var
  Obj: ISuperObject;
  Query: TUniQuery;
  vCommand: string;
begin
  Result := False;
  Obj := SO(AJson);
  if (Obj = nil) then Exit;

  vCommand := Obj.S['command'];
  Query := TUniQuery.Create(nil);
  try
    Query.Connection := fConn; // Hubungkan koneksi di awal

    // 1. Logika untuk Turn Off LOKASI TERTENTU
    if vCommand = 'turn_off_lokasi' then
    begin
      Query.SQL.Text := 'UPDATE parkir_lokasi SET StatusAktif = 0 WHERE ID = :id';
      Query.ParamByName('id').AsString := Obj.S['id_lokasi'];
      Query.ExecSQL;
      Result := True;
    end

    // 2. Logika untuk Turn Off SELURUH SISTEM
    else if vCommand = 'turn_off_system' then
    begin
      Query.SQL.Text := 'UPDATE user_master SET SudahPutusKontrak = 1';
      // Hati-hati: Query ini akan mengubah SEMUA data di user_master
      // karena tidak ada klausa WHERE.
      Query.ExecSQL;
      Result := True;
    end

    // 3. Logika untuk Turn on SELURUH SISTEM
    else if vCommand = 'turn_on_system' then
    begin
      Query.SQL.Text := 'UPDATE user_master SET SudahPutusKontrak = 0';
      // Hati-hati: Query ini akan mengubah SEMUA data di user_master
      // karena tidak ada klausa WHERE.
      Query.ExecSQL;
      Result := True;
    end;

  finally
    Query.Free;
  end;
end;

end.
