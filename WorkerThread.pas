unit WorkerThread;

interface

uses System.Classes, System.NetEncoding, System.IOUtils, System.SysUtils, System.SyncObjs,
  System.Generics.Collections, Uni, MySqlUniProvider, SQLServerUniProvider,
  mormot.core.base,
  mormot.orm.core,
  mormot.net.http,
  mormot.rest.sqlite3,
  global,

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
    function SaveToSqlServer(const APath, AJson: RawUtf8): Boolean;
    function GenerateQRToStream(const APlatNomor: string): TMemoryStream;

    //android
    function HandleTransaksi(AJson: String):Boolean;
    function HandleKeluhan(AJson: String):Boolean;
    function HandleRegisterMember(AJson: String):Boolean;

    //web
    function HandleRegisterJukirWeb(AJson: String):Boolean;
    function HandleUpdateProfileWeb(AJson: String):Boolean;
    function HandleSaveScheduleJukirWeb(AJson: String):Boolean;
    function HandleSaveTarifWeb(AJson: String):Boolean;

  protected
    procedure Execute; override;
  public
    constructor Create(QueueDb: TRestServerDB; ThreadId: Integer; CS: TCriticalSection);
    destructor Destroy; override;
  end;

implementation

uses WinApi.ActiveX, mormot.db.raw.sqlite3, mormot.core.os, mormot.core.datetime,
  mormot.core.log, mormot.core.unicode, mormot.orm.base, mormot.core.rtti,
  System.DateUtils, config, SuperObject, Data.DB;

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

    //web
    else if CompareText(Path, '/api/web/register/jukir') = 0 then
      Result := HandleRegisterJukirWeb(Json)
    else if CompareText(Path, '/api/web/updateprofil') = 0 then
      Result := HandleUpdateProfileWeb(Json)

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
    Query.SQL.Text := 'SELECT ID FROM tabel_tarif WHERE IDLokasi = :lok AND KeteranganTarif = :ket LIMIT 1';
    Query.ParamByName('lok').AsInteger := Obj.I['IDLokasi'];
    Query.ParamByName('ket').AsString  := Obj.S['KeteranganTarif'];
    Query.Open;

    LExistingID := Query.FieldByName('ID').AsInteger;
    Query.Close;

    if LExistingID > 0 then
    begin
      // Jika ditemukan, lakukan UPDATE
      Query.SQL.Text := 'UPDATE tabel_tarif SET Tarif = :tarif WHERE ID = :id';
      Query.ParamByName('id').AsInteger := LExistingID;
    end
    else
    begin
      // Jika tidak ditemukan, lakukan INSERT
      Query.SQL.Text := 'INSERT INTO tabel_tarif (Tarif, KeteranganTarif, IDLokasi) ' +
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
    // Kita cek berdasarkan IDUser, IDLokasi, dan IDShift
    Query.SQL.Text := 'SELECT ID FROM tabel_schedule WHERE IDUser = :u AND IDLokasi = :l AND IDShift = :s LIMIT 1';
    Query.ParamByName('u').AsInteger := Obj.I['IDUser'];
    Query.ParamByName('l').AsInteger := Obj.I['IDLokasi'];
    Query.ParamByName('s').AsInteger := Obj.I['IDShift'];
    Query.Open;

    LExistingID := Query.FieldByName('ID').AsInteger;
    Query.Close;

    if LExistingID > 0 then
    begin
      // 2. JIKA ADA, UPDATE TANGGAL ATAU AREA NYA
      Query.SQL.Text := 'UPDATE tabel_schedule SET IDLokasi= :l, IDZona = :z, IDArea = :a, ' +
                        'DateAwal = :d1, DateAkhir = :d2 WHERE ID = :id';
      Query.ParamByName('id').AsInteger := LExistingID;
    end
    else
    begin
      // 3. JIKA TIDAK ADA, INSERT BARU
      Query.SQL.Text := 'INSERT INTO tabel_schedule (IDUser, IDLokasi, IDZona, IDArea, IDShift, DateAwal, DateAkhir) ' +
                        'VALUES (:u, :l, :z, :a, :s, :d1, :d2)';
      Query.ParamByName('u').AsInteger := Obj.I['IDUser'];
      Query.ParamByName('l').AsInteger := Obj.I['IDLokasi'];
      Query.ParamByName('s').AsInteger := Obj.I['IDShift'];
    end;

    // Parameter tambahan (selalu diupdate/insert)
    Query.ParamByName('l').AsLargeInt := Obj.I['IDLokasi'];
    Query.ParamByName('z').AsLargeInt := Obj.I['IDZona'];
    Query.ParamByName('a').AsInteger  := Obj.I['IDArea'];
    Query.ParamByName('d1').AsString  := Obj.S['DateAwal'];
    Query.ParamByName('d2').AsString  := Obj.S['DateAkhir'];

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

        // --- 2. AMBIL ID BARU ---
        Query.SQL.Text := 'SELECT LAST_INSERT_ID() AS LastID';
        Query.Open;
        IDBaru := Query.FieldByName('LastID').AsInteger;
        Query.Close;

        // --- 3. GENERATE QR (ISI JSON) ---
        // Panggil fungsi generator yang sudah kita modifikasi di bawah
        LStream := GenerateQRToStream(LPlat);
        try
          // --- 4. INSERT KE USER_MEMBER ---
          Query.SQL.Text :=
            ' INSERT INTO user_member (IDPelanggan, PlatNomor, IDJenKend, ' +
            ' MerkKendaraan, WarnaKendaraan, TglAktif, TglMati, QR) ' +
            ' VALUES (:idpel, :plat_nomor, :idjk, :merk, :warna, NOW(), :tgl_mati, :qr); ';

          Query.ParamByName('idpel').AsInteger  := IDBaru;
          Query.ParamByName('plat_nomor').AsString    := LPlat;
          Query.ParamByName('idjk').AsInteger   := Obj.I['idjk'];
          Query.ParamByName('merk').AsString    := Obj.S['merk'];
          Query.ParamByName('warna').AsString   := Obj.S['warna'];
          Query.ParamByName('tgl_mati').AsString:= Obj.S['tgl_mati'];
          Query.ParamByName('qr').LoadFromStream(LStream, ftBlob);
          Query.ExecSQL;
        finally
          LStream.Free;
        end;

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
function TWorkerThread.HandleTransaksi(AJson: String): Boolean;
var
  Obj, ResObj: ISuperObject;
  Query: TUniQuery;
  tarif: Integer;
begin
  if not EnsureConnected(fConn) then Exit(false);

  Result := false; // Default false jika terjadi kegagalan
  try
    Obj := SO(AJson);
    if Obj = nil then Exit;

    tarif := Obj.I['tarif'];
    Query := TUniQuery.Create(nil);
    try
      Query.Connection := fConn;

      // 1. INSERT DATA TRANSAKSI DENGAN PERHITUNGAN DI SQL
      // Kita langsung hitung tarif * 0.3 dsb di kolom VALUES
      Query.SQL.Text :=
        'INSERT INTO parkir_transaksi ' +
        '(PlatNomor, Tarif, PendapatanPAD, PendapatanLUB, PendapatanJukir, ' + // Tambahkan kolom Jukir jika ada
        'WaktuBayar, IDJukir, IDZona, IDJenBayar, IDJenKend, FotoFileLok) ' +
        'VALUES (:plat, :tarif, (:tarif * 0.3), (:tarif * 0.25), (:tarif * 0.45), ' +
        ':waktu, :idjukir, :idzona, :jenbayar, :jenkend, :imgpath)';

      Query.ParamByName('plat').AsString := Obj.S['plat_nomor'];
      Query.ParamByName('tarif').AsInteger := tarif;
      Query.ParamByName('waktu').AsString := Obj.S['waktu_bayar'];
      Query.ParamByName('idjukir').AsInteger := Obj.I['id_jukir'];
      Query.ParamByName('idzona').AsInteger  := Obj.I['id_zona'];
      Query.ParamByName('jenbayar').AsInteger := Obj.I['id_jen_bayar'];
      Query.ParamByName('jenkend').AsInteger := Obj.I['id_jen_kend'];
      Query.ParamByName('imgpath').AsString := Obj.S['path_foto_db'];
      Query.ExecSQL;

      // 2. UPDATE SALDO USER (Sudah otomatis memotong berdasarkan tarif)
      Query.SQL.Text := 'UPDATE user_master SET Saldo = Saldo - :tarif ' +
                        'WHERE ID = :id AND Saldo >= :tarif';
      Query.ParamByName('tarif').AsInteger := tarif;
      Query.ParamByName('id').AsInteger := Obj.I['id_jukir'];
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

end.
