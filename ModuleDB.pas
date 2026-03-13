unit ModuleDB;

interface

uses
  System.SysUtils, System.Classes, Data.DB, DBAccess, Uni, UniProvider,
  MySQLUniProvider, SuperObject, System.NetEncoding, Config,//, ServerConst, WebMod;


  //jwt
  JOSE.Builder,
  JOSE.Core.JWT,
  JOSE.Core.JWS,
  JOSE.Core.JWA,
  JOSE.Core.JWK;


type
  ESqlInsertException = class(Exception);
  ESqlDisconnectException = class(Exception);
  TDM = class(TDataModule)
    UniConnection1: TUniConnection;
//    MySQLUniProvider1: TMySQLUniProvider;

  private
    { Private declarations }

  public
    { Public declarations }

    //jwt
    function GenerateToken(const AUNAME: string): string;

    //android
    function OpenDatabase: Boolean;
    function HandleLogin(AJson: string): string;
    function HandleTopUp(AJson: string): string;
    function respTransaksi(AJson, APath: string): string;
    function HandleBlockingBayarPaket(AJson: string): string;

    //web
    function HandleLoginWeb(AJson: string): string;
    function HandleTransaksiWeb(AJson: string): string;
    function HandleBlockingMonitoring(AJson: string): string;
    function HandleBlockingTopUpWeb(AJson: string): string;
    function HandleBlockingPetugas(AJson: string): string;
    function HandleBlockingDropdownLokasiWeb(AJson: string): string;
    function HandleBlockingShowSelectedJukirWeb(AJson: string): string;
    function HandleBlockingOldTarifWeb(AJson: string): string;
    function HandleBlockingRegisterJukirWeb(AJson: string): string;
    function respParlokWeb(AJson: string): string;



  end;

var
  DM: TDM;

implementation
uses
  WorkerThread;

{%CLASSGROUP 'System.Classes.TPersistent'}

{$R *.dfm}

function TDM.OpenDatabase: Boolean;
begin
  Result := False;
  try
    with UniConnection1 do
    begin
      ProviderName := 'MySQL';
      Username := Cfg.dbUser;
      Password := Cfg.dbPass;
      Database := Cfg.dbName;
      Server := Cfg.dbServer;
      Port := Cfg.dbPort;
      Connect;
      Result := Connected;
    end;
  except
    Result := False;
  end;
end;

//jwt
function TDM.GenerateToken(const AUNAME: string): string;
var
  LJWT: TJWT;
  LJWS: TJWS;
  LKey: TJWK;
begin
  LJWT := TJWT.Create;
  try
    LJWT.Claims.Issuer := 'example.com';
    LJWT.Claims.Subject := AUNAME;
    LJWT.Claims.Expiration := Now + 365;
    LKey := TJWK.Create('saya-janji-ngoding-pakai-doa-dan-kesabaran-ekstra');
    try
      LJWS := TJWS.Create(LJWT);
      try
        LJWS.Sign(LKey, TJOSEAlgorithmId.HS256);
        Result := LJWS.CompactToken;
      finally
        LJWS.Free;
      end;
    finally
      LKey.Free;
    end;
  finally
    LJWT.Free;
  end;
end;

//android
function TDM.HandleLogin(AJson: string): string;
var
  Obj, Response, Data, Item: ISuperObject;
  Query: TUniQuery;
  role_id, UserID, IDRole : Integer;
  FotoBase64, vToken, QR, Logopemb: string;
  // Variabel penampung data dari query utama
  vNama, vNamaShift, vNamaParlok, vJalanParlok, vNamaZona, vNamaArea,
    vGopay, vOVO, vBCA, vMandiri, vBRI, vBJB: string;
  vSaldo, vSaldoMin, vIDZona, vIDLok: Integer;
  vLatMin, vLatMax, vLngMin, vLngMax, vAlt, vCX, vCY: Double;
  vStatsAktif: Boolean;
  LocalConn: TUniConnection;
begin
  Result := '{"status":0,"msg":"Login gagal"}';
  try
    Obj := SO(AJson);
    if Obj = nil then Exit;

//    role_id := Obj.I['role_id'];
    LocalConn := TUniConnection.Create(nil);
    Query := TUniQuery.Create(nil);;
    try
      LocalConn.Assign(UniConnection1); // Salin setting (Server, Port, User, Password, Pooling)
      LocalConn.Connected := True;      // Mengambil 1 koneksi dari Pool

      Query.Connection := LocalConn;
      Query.SpecificOptions.Values['FetchAll'] := 'True';

      // 1. QUERY UTAMA: CEK USER
      Query.SQL.Text :=
      'SELECT ' +
      'um.ID as IDUser, um.nama, um.foto, um.saldo, um.saldomin, um.IDRole, ' +
      'um.IDStatus, um.LinkGopay, um.LinkOVO, um.LinkBCA, um.LinkMandiri, ' +
      'um.SudahPutusKontrak, um.LinkBRI, um.LinkBJB, ' +
      'ps.NamaShift, us.IDZona, pa.Nama as NamaArea, pl.NamaParlok, ' +
      'pl.ID as IDLok, pl.JalanParlok, pl.LatMinArea, pl.LatMaxArea, ' +
      'pl.LngMinArea, pl.LngMaxArea, pl.AltitudeArea, ' +
      'pl.CenterAreaX, pl.CenterAreaY, pl.StatusAktif ' +
      'FROM user_master um ' +
      'LEFT JOIN user_schedule us ON um.id = us.IDUser ' +
      'LEFT JOIN parkir_lokasi pl ON us.IDLokasi = pl.ID ' +
      'LEFT JOIN parkir_shift ps  ON us.IDShift = ps.ID ' +
      'LEFT JOIN parkir_area pa   ON us.IDArea = pa.ID ' +
      'WHERE um.Username = :uname ' +
      'AND um.Password = :pass ';
//      'AND um.IDStatus = 1 ';

      Query.ParamByName('uname').Value := Obj.S['uname'];
      Query.ParamByName('pass').Value := Obj.S['pass'];
      Query.Open;

      if Query.Eof then
        begin
          Result := '{"status":0,"msg":"Username atau password salah"}';
          Exit;
        end;

      IDRole      := Query.FieldByName('IDRole').AsInteger;
      if idRole <> 6 then
      begin
        if Query.FieldByName('SudahPutusKontrak').AsBoolean then
        begin
          Result := '{"status":3,"msg":"Kontrak dengan pihak pengembang telah berakhir"}';
          Exit;
        end;

        if not Query.FieldByName('IDStatus').AsBoolean then
        begin
          Result := '{"status":2,"msg":"Daftar Ulang Terlebih Dahulu"}';
          Exit;
        end;

      end;

      // PINDAHKAN DATA KE VARIABEL LOKAL
      vToken      := GenerateToken(Obj.S['uname']);
      UserID      := Query.FieldByName('IDUser').AsInteger;
      vNama       := Query.FieldByName('nama').AsString;
      vSaldo      := Query.FieldByName('saldo').AsInteger;
      vSaldoMin   := Query.FieldByName('saldomin').AsInteger;
      vNamaShift  := Query.FieldByName('NamaShift').AsString;
      vIDZona     := Query.FieldByName('IDZona').AsInteger;
      vNamaArea   := Query.FieldByName('NamaArea').AsString;
      vIDLok      := Query.FieldByName('IDLok').AsInteger;
      vNamaParlok := Query.FieldByName('NamaParlok').AsString;
      vJalanParlok:= Query.FieldByName('JalanParlok').AsString;
      vLatMin     := Query.FieldByName('LatMinArea').AsFloat;
      vLatMax     := Query.FieldByName('LatMaxArea').AsFloat;
      vLngMin     := Query.FieldByName('LngMinArea').AsFloat;
      vLngMax     := Query.FieldByName('LngMaxArea').AsFloat;
      vAlt        := Query.FieldByName('AltitudeArea').AsFloat;
      vCX         := Query.FieldByName('CenterAreaX').AsFloat;
      vCY         := Query.FieldByName('CenterAreaY').AsFloat;
      vGopay      := Query.FieldByName('LinkGopay').AsString;
      vOVO        := Query.FieldByName('LinkOVO').AsString;
      vBCA        := Query.FieldByName('LinkBCA').AsString;
      vMandiri    := Query.FieldByName('LinkMandiri').AsString;
      vBRI        := Query.FieldByName('LinkBRI').AsString;
      vBJB        := Query.FieldByName('LinkBJB').AsString;
      vStatsAktif := Query.FieldByName('StatusAktif').AsBoolean;


      FotoBase64 := '';
      if not Query.FieldByName('foto').IsNull then
      begin
        var FotoStream := TMemoryStream.Create;
        try
          TBlobField(Query.FieldByName('foto')).SaveToStream(FotoStream);
          FotoStream.Position := 0;
          FotoBase64 := TNetEncoding.Base64.EncodeBytesToString(FotoStream.Memory, FotoStream.Size);
        finally
          FotoStream.Free;
        end;
      end;

      // Siapkan Objek Response
      Response := SO;
      Response.I['status'] := 1;
      Response.S['message'] := 'Login Berhasil';
      Data := SO;
      Data.S['token'] := vToken;

      // 2. PROSES BERDASARKAN ROLE
      if IDRole = 1 then // JUKIR
      begin
        Data.I['id'] := UserID;
        Data.S['nama'] := vNama;
        Data.S['foto'] := FotoBase64;
        Data.I['saldo'] := vSaldo;
        Data.I['saldomin'] := vSaldoMin;
        Data.I['id_role'] := IDRole;
        Data.S['nama_shift'] := vNamaShift;
        Data.S['link_gopay'] := vGopay;
        Data.S['link_ovo'] := vOVO;
        Data.S['link_bca'] := vBCA;
        Data.S['link_mandiri'] := vMandiri;
        Data.S['link_bri'] := vBRI;
        Data.S['link_bjb'] := vBJB;
        Data.B['status_aktif_lokasi'] := vStatsAktif;

        // Zona
        Data.O['zona'] := SO;
        Data.O['zona'].I['id_lokasi'] := vIDLok;
        Data.O['zona'].I['id_zona'] := vIDZona;
        Data.O['zona'].S['nama_area'] := vNamaArea;
        Data.O['zona'].S['nama_parlok'] := vNamaParlok;
        Data.O['zona'].S['jalan_parlok'] := vJalanParlok;
        Data.O['zona'].D['lat_min'] := vLatMin;
        Data.O['zona'].D['lat_max'] := vLatMax;
        Data.O['zona'].D['lng_min'] := vLngMin;
        Data.O['zona'].D['lng_max'] := vLngMax;
        Data.O['zona'].D['altitude'] := vAlt;
        Data.O['zona'].D['center_x'] := vCX;
        Data.O['zona'].D['center_y'] := vCY;

        // Ambil ID SCO
        Query.Close;
        Query.SQL.Text :=
          'SELECT IDSCO FROM user_hirarki uh WHERE IDJukir = :id ';
        Query.ParamByName('id').Value := UserID;
        Query.Open;

        Data.I['idsco'] := Query.FieldByName('IDSCO').AsInteger;

        // Stats Jukir
        Query.Close;
        Query.SQL.Text :=
          'SELECT SUM(CASE WHEN IDJenBayar = 1 THEN PendapatanJukir ELSE 0 END) as jkrqr, ' +
          'SUM(CASE WHEN IDJenBayar = 2 THEN PendapatanJukir ELSE 0 END) as jkrcash, ' +
          'COUNT(*) as jkrjmltransaksi FROM parkir_transaksi ' +
          'WHERE IDJukir = :id AND DATE(WaktuBayar) = CURDATE()';
        Query.ParamByName('id').Value := UserID;
        Query.Open;

        Data.O['statsjukir'] := SO;
        Data.O['statsjukir'].I['jkr_pendapatanqr'] := Query.FieldByName('jkrqr').AsInteger;
        Data.O['statsjukir'].I['jkr_pendapatancash'] := Query.FieldByName('jkrcash').AsInteger;
        Data.O['statsjukir'].I['jkr_jmltransaksi'] := Query.FieldByName('jkrjmltransaksi').AsInteger;

        // Tarif
        Query.Close;
        Query.SQL.Text :=
        ' SELECT t.ID, t.KeteranganTarif, t.Tarif ' +
        ' FROM user_schedule s ' +
        ' JOIN parkir_tarif t ON s.IDLokasi = t.IDLokasi '+
        ' WHERE s.IDUser = :id';
        Query.ParamByName('id').Value := UserID;
        Query.Open;
        Data.O['tarif'] := SA([]);
        while not Query.Eof do
        begin
          Item := SO;
          Item.I['id_tarif'] := Query.FieldByName('ID').AsInteger;
          Item.I['tarif'] := Query.FieldByName('Tarif').AsInteger;
          Item.S['keterangan'] := Query.FieldByName('KeteranganTarif').AsString;
          Data.A['tarif'].Add(Item);
          Query.Next;
        end;

        Data.O['reportsco'] := nil;
        Data.O['transaksiterbaru'] := SO;
        Data.O['transaksiterbaru'].B['sudahupdate'] := False;
      end
      else if IDRole = 2 then // SCO
      begin
        Data.I['id'] := UserID;
        Data.S['nama'] := vNama;
        Data.S['foto'] := FotoBase64;
        Data.I['saldo'] := vSaldo;
        Data.I['saldomin'] := vSaldoMin;
        Data.I['id_role'] := IDRole;
        Data.S['nama_shift'] := '';

        Data.O['zona'] := SO;
        Data.O['zona'].S['nama_parlok'] := vNamaParlok;

        // Stats SCO
        Query.Close;
        Query.SQL.Text :=
          'SELECT COUNT(DISTINCT uh.IDJukir) AS jml_jukir, ' +
          'COUNT(pt.ID) AS total_transaksi, SUM(IFNULL(pt.Tarif, 0)) AS total_pendapatan ' +
          'FROM user_hirarki uh ' +
          'LEFT JOIN parkir_transaksi pt ON uh.IDJukir = pt.IDJukir ' +
          'WHERE uh.IDSCO = :id GROUP BY uh.IDSCO';
        Query.ParamByName('id').Value := UserID;
        Query.Open;

        Data.O['statssco'] := SO;
        if not Query.Eof then
        begin
          Data.O['statssco'].I['sco_pendapatan'] := Query.FieldByName('total_pendapatan').AsInteger;
          Data.O['statssco'].I['sco_jmltransaksi'] := Query.FieldByName('total_transaksi').AsInteger;
          Data.O['statssco'].I['sco_jmljukir'] := Query.FieldByName('jml_jukir').AsInteger;
        end;

        // Report SCO
        Query.Close;
        Query.SQL.Text :=
          'SELECT um.id, um.Nama, COUNT(pt.ID) AS jml_transaksi, ' +
          'SUM(IFNULL(pt.Tarif, 0)) AS total_pendapatan ' +
          'FROM user_hirarki uh JOIN user_master um ON uh.IDJukir = um.id ' +
          'LEFT JOIN parkir_transaksi pt ON um.id = pt.IDJukir ' +
          'WHERE uh.IDSCO = :pIDSCO GROUP BY um.id, um.Nama';
        Query.ParamByName('pIDSCO').Value := UserID;
        Query.Open;

        Data.O['reportsco'] := SA([]);
        while not Query.Eof do
        begin
          Item := SO;
          Item.I['id_jukir'] := Query.FieldByName('id').AsInteger;
          Item.S['nama_jukir'] := Query.FieldByName('Nama').AsString;
          Item.I['pendapatan_jukir'] := Query.FieldByName('total_pendapatan').AsInteger;
          Item.I['jml_transaksi_jukir'] := Query.FieldByName('jml_transaksi').AsInteger;
          Data.A['reportsco'].Add(Item);
          Query.Next;
        end;

        //ambil data notif
        Query.Close;
        Query.SQL.Text :=
          ' SELECT pt.ID AS IDRequest, pt.IDJukir, pt.Jumlah, pt.CreatedAt, um.Nama ' +
          ' FROM parkir_topup pt ' +
          ' LEFT JOIN user_master um ON pt.IDJukir = um.ID ' +
          ' WHERE pt.Status = ''pending'' ' +
          ' AND pt.IDSCO = :pIDSCO ';
        Query.ParamByName('pIDSCO').Value := UserID;
        Query.Open;

        Data.O['notifsco'] := SA([]);
        while not Query.Eof do
        begin
          Item := SO;
          Item.I['id_request']  := Query.FieldByName('IDRequest').AsInteger;
          Item.I['id_jukir']    := Query.FieldByName('IDJukir').AsInteger;
          Item.S['nama_jukir']  := Query.FieldByName('Nama').AsString;
          Item.I['jumlah']      := Query.FieldByName('Jumlah').AsInteger;
          Item.S['waktu_req']   := Query.FieldByName('CreatedAt').AsString;
          Data.A['notifsco'].Add(Item);
          Query.Next;
        end;
      end
      else if IDRole = 3 then // PELANGGAN
        begin
          Data.I['id'] := UserID;
          Data.S['nama'] := vNama;
          Data.S['foto'] := FotoBase64;
          Data.I['saldo'] := 0;
          Data.I['saldomin'] := 0;
          Data.I['id_role'] := IDRole;
          Data.S['nama_shift'] := '';


        Query.Close;
          Query.SQL.Text :=
            ' SELECT ub.PlatNomor, ub.MerkKendaraan, ub.WarnaKendaraan, ' +
            ' ut.IDStatus, ub.TglMati, jk.NamaJenKend, ub.QR ' +
            ' FROM user_member ub ' +
            ' LEFT JOIN user_master ut ON ub.IDPelanggan = ut.ID ' +
            ' LEFT JOIN jenis_kendaraan jk ON ub.IDJenKend = jk.ID ' +
            ' WHERE ub.IDPelanggan = :id ';
          Query.ParamByName('id').Value := UserID;
          Query.Open;

          QR := '';
          if not Query.FieldByName('QR').IsNull then
          begin
            var QRStream := TMemoryStream.Create;
            try
              TBlobField(Query.FieldByName('QR')).SaveToStream(QRStream);
              QRStream.Position := 0;
              QR := TNetEncoding.Base64.EncodeBytesToString(QRStream.Memory, QRStream.Size);

            finally
              QRStream.Free;
            end;
          end;

          Data.O['statspelanggan'] := SO;
          if not Query.Eof then
          begin
            Data.O['statspelanggan'].S['plat_nomor'] := Query.FieldByName('PlatNomor').AsString	;
            Data.O['statspelanggan'].S['merk_kend'] := Query.FieldByName('MerkKendaraan').AsString;
            Data.O['statspelanggan'].S['warna_kend'] := Query.FieldByName('WarnaKendaraan').AsString;
            Data.O['statspelanggan'].B['id_status'] := Query.FieldByName('IDStatus').AsBoolean;
            Data.O['statspelanggan'].S['nama_jenkend'] := Query.FieldByName('NamaJenKend').AsString;
            Data.O['statspelanggan'].S['tgl_mati'] := Query.FieldByName('TglMati').AsString;
            Data.O['statspelanggan'].S['qr'] := QR;
          end;

        Query.Close;
        Query.SQL.Text := ' SELECT * FROM parkir_paket_langganan ';
        Query.Open;
        Data.O['statspaketlangganan'] := SA([]);
        while not Query.Eof do
        begin
          Item := SO;
          Item.I['id_paket'] := Query.FieldByName('ID').AsInteger	;
          Item.S['nama_paket'] := Query.FieldByName('Nama').AsString;
          Item.I['durasi_paket'] := Query.FieldByName('Durasi').AsInteger;
          Item.I['harga_paket'] := Query.FieldByName('Harga').AsInteger;
          Data.A['statspaketlangganan'].Add(Item);
          Query.Next;
        end;
        Query.Close;

        Query.Close;
        Query.SQL.Text := 'SELECT ID, NamaJenBayar,Foto FROM jenis_pembayaran WHERE ID NOT IN (1, 2, 3)';
        Query.Open;
        Data.O['listpembayaran'] := SA([]);
        while not Query.Eof do
        begin
          Item := SO;
          Item.I['id_pemb'] := Query.FieldByName('ID').AsInteger	;
          Item.S['namapemb'] := Query.FieldByName('NamaJenBayar').AsString;
          Logopemb := '';
            if not Query.FieldByName('Foto').IsNull then
              begin
                var FotoStreamLogoPemb := TMemoryStream.Create;
                try
                  TBlobField(Query.FieldByName('Foto')).SaveToStream(FotoStreamLogoPemb);
                  FotoStreamLogoPemb.Position := 0;
                  Logopemb := TNetEncoding.Base64.EncodeBytesToString(FotoStreamLogoPemb.Memory, FotoStreamLogoPemb.Size);
                finally
                  FotoStreamLogoPemb.Free;
              end;
            end;
          Item.S['foto_logo'] := Logopemb;
          Data.A['listpembayaran'].Add(Item);
          Query.Next;
        end;
      end
      else if IDRole = 6 then // Dev
      begin
        Data.I['id'] := UserID;
        Data.S['nama'] := vNama;
        Data.S['foto'] := '0';
        Data.I['saldo'] := 0;
        Data.I['saldomin'] := 0;
        Data.I['id_role'] := IDRole;
        Data.S['nama_shift'] := '';

        // PINDAHKAN QUERY KE DALAM BLOK ROLE 6
        Query.Close;
        Query.SQL.Text :=
          ' SELECT pl.ID, pl.NamaParlok, COUNT(pt.ID) AS JumlahKlik ' +
          ' FROM parkir_lokasi pl ' +
          ' LEFT JOIN parkir_transaksi pt ON pl.ID = pt.IDLokasi ' +
          ' GROUP BY pl.ID, pl.NamaParlok ' +
          ' ORDER BY pl.NamaParlok ASC ';
        Query.Open;

        Data.O['lokasi_list'] := SA([]); // Inisialisasi array kosong

        while not Query.Eof do
        begin
          Item := SO;
          Item.I['id_lokasi'] := Query.FieldByName('ID').AsInteger;
          Item.S['nama_lokasi'] := Query.FieldByName('NamaParlok').AsString;
          Item.I['jumlah_klik'] := Query.FieldByName('JumlahKlik').AsInteger;

          Data.A['lokasi_list'].Add(Item);
          Query.Next;
        end;
      end; // Akhir dari else if IDRole = 6

      // Pastikan pengembalian response ada di paling bawah setelah semua if selesai
      Response.O['data'] := Data;
      Result := Response.AsJSon();
    finally
      Query.Free;
      LocalConn.Free;
    end;
  except
    on E: Exception do
      Result := '{"status":0,"msg":"Error server: ' + E.Message.Replace('"', '\"') + '"}';
  end;
end;
function TDM.HandleTopUp(AJson: string): string;
var
  Obj, ResObj: ISuperObject;
  Query, QueryFCM: TUniQuery;  // <-- pisah jadi 2 query
  topup, iduser: Integer;
  LFCMToken: string;
  LSaldoAkhir: Integer;
begin
  Result := '{"status":0,"msg":"Transaksi gagal"}';
  try
    Obj := SO(AJson);
    if Obj = nil then Exit;

    topup  := Obj.I['nominal_topup'];
    iduser := Obj.I['id_user'];

    // Query 1: UPDATE saldo
    Query := TUniQuery.Create(nil);
    try
      Query.Connection := UniConnection1;
      Query.SQL.Text := 'UPDATE user_master SET saldo = saldo + :topup WHERE id = :iduser';
      Query.ParamByName('topup').AsInteger  := topup;
      Query.ParamByName('iduser').AsInteger := iduser;
      Query.ExecSQL;

      Query.Close;
      Query.SQL.Text :=
        'INSERT INTO parkir_topup (IDSCO, IDJUkir, MetodeBayar, Status, Jumlah, CreatedAt) ' +
        'VALUES (:idsco, :idjukir, :metode, :status, :jumlah, :waktu)';
      Query.ParamByName('idsco').AsInteger := Obj.I['id_sco'];
      Query.ParamByName('idjukir').AsInteger := iduser;
      Query.ParamByName('metode').AsString := Obj.S['metode'];
      Query.ParamByName('status').AsString := 'berhasil';
      Query.ParamByName('waktu').AsString := Obj.S['waktubayar'];
      Query.ParamByName('jumlah').AsInteger := topup;
      Query.ExecSQL;

      Query.SQL.Text := 'SELECT FCMToken, Saldo FROM user_master WHERE ID = :id';
      Query.ParamByName('id').AsInteger := iduser;
      Query.Open;
      LFCMToken  := Query.FieldByName('FCMToken').AsString;
      LSaldoAkhir := Query.FieldByName('Saldo').AsInteger;

      // Kirim FCM
      if LFCMToken <> '' then
        SendToToken(LFCMToken, 'Top Up Berhasil',
          'Saldo kamu bertambah Rp ' + FormatFloat('#,##0', topup),
          topup, LSaldoAkhir,'topup_result');

      ResObj := SO;
      ResObj.I['status'] := 1;
      ResObj.S['message'] := 'TopUp Berhasil';
      Result := ResObj.AsJSON;

    finally
      Query.Free;  // <-- free dulu sebelum query berikutnya
    end;

  except
    on E: Exception do
      Result := '{"status":0,"msg":"Transaksi gagal: ' + E.Message.Replace('"', '\"') + '"}';
  end;
end;
function TDM.HandleBlockingBayarPaket(AJson: string): string;
var
  Obj, Data, Resp, ResObj: ISuperObject;
  Query: TUniQuery;  // <-- pisah jadi 2 query
  id_user, LastID: Integer;
begin
  Result := '{"status":0,"msg":"Bayar Paket gagal"}';
  try
    Obj := SO(AJson);
    if Obj = nil then Exit;
    // Query 1: UPDATE Bayar Paket
    Query := TUniQuery.Create(nil);
    try
    Query.Connection := UniConnection1;

    // Mulai Transaksi (Sangat disarankan untuk urusan duit/pembayaran)
    UniConnection1.StartTransaction;
    try
      // 1. UPDATE MASA AKTIF USER
      Query.SQL.Text :=
        'UPDATE user_member SET ' +
        '  IDPaketLangganan = :idpaket, ' +
        '  IDStatus = 1, ' +
        '  TglAktif = :tglaktif, ' +
        '  TglMati = DATE_ADD(:tglaktif, INTERVAL ' +
        '    (SELECT Durasi FROM parkir_paket_langganan WHERE ID = :idpaket2) DAY) ' +
        'WHERE IDPelanggan= :id_user';

      Query.ParamByName('idpaket').AsInteger := Obj.I['id_paket'];
      Query.ParamByName('idpaket2').AsInteger := Obj.I['id_paket'];
      Query.ParamByName('tglaktif').AsString := Obj.S['tgl_aktif'];
      Query.ParamByName('id_user').AsInteger := Obj.I['id_user'];
      Query.ExecSQL;

      // 2. INSERT LOG TRANSAKSI
      Query.SQL.Text :=
        'INSERT INTO parkir_log_membership ' +
        '(IDPelanggan, IDPaket, JenBayar, HargaPaket, Waktu) ' +
        'VALUES (:iduser, :idpaket, :jenbayar, :hargapaket, :waktu)';

      Query.ParamByName('iduser').AsInteger := Obj.I['id_user'];
      Query.ParamByName('idpaket').AsInteger := Obj.I['id_paket'];
      Query.ParamByName('jenbayar').AsString := Obj.S['jen_bayar']; // Sesuaikan key JSON Android
      Query.ParamByName('hargapaket').AsFloat := Obj.D['harga_paket'];
      Query.ParamByName('waktu').AsString := Obj.S['tgl_aktif'];
      Query.ExecSQL;

      // 3. AMBIL ID LOG TERAKHIR (Jika dibutuhkan)
      Query.SQL.Text := 'SELECT LAST_INSERT_ID()';
      Query.Open;
      LastID := Query.Fields[0].AsInteger;
      Query.Close;

      // Jika sampai sini tidak ada error, simpan permanen
      UniConnection1.Commit;
    except
      on E: Exception do
      begin
        UniConnection1.Rollback;
        raise Exception.Create('Gagal memproses pembayaran: ' + E.Message);
      end;
    end;


    // 4. QUERY DATA UNTUK STRUK (Kirim balik ke Android)
    Query.SQL.Text :=
      'SELECT p.nama, u.PlatNomor, u.TglMati AS expired_date, ' +
      'plm.JenBayar, p.Harga   ' +
      'FROM user_member u ' +
      'JOIN parkir_paket_langganan p ON u.IDPaketLangganan = p.ID ' +
      'JOIN parkir_log_membership plm ON u.IDPelanggan = plm.IDPelanggan ' +
      'WHERE u.IDPelanggan = :id_user ' +
      'ORDER BY plm.ID DESC LIMIT 1';
    Query.ParamByName('id_user').AsInteger := Obj.I['id_user'];
    Query.Open;
    Data := SO;

    if not Query.Eof then
    begin
      // Masukkan ke JSON Response (Data yang akan dibaca responsePaketLangganan)
      Resp := SO;
      Resp.S['nama_paket'] := Query.FieldByName('nama').AsString;
      Resp.S['plat_nomor'] := Query.FieldByName('PlatNomor').AsString;
      Resp.S['expired_date'] := Query.FieldByName('expired_date').AsString;
      Resp.S['jenis_bayar'] := Query.FieldByName('JenBayar').AsString;
      Resp.I['harga_paket'] := Query.FieldByName('Harga').AsInteger;
      Data.O['responsepaketlangganan'] := Resp;
    end;

    ResObj := SO;
    ResObj.I['status'] := 1;
    ResObj.S['message'] := 'Bayar Paket Berhasil';
    ResObj.O['data'] := Data; // Memasukkan semua ke dalam node "data"

    Result := ResObj.AsJSON;
  finally
    Query.Free; // Cukup free satu kali di paling akhir
  end;
  except
    on E: Exception do
      Result := '{"status":0,"msg":"Bayar Paket gagal: ' + E.Message.Replace('"', '\"') + '"}';
  end;
end;
function TDM.respTransaksi(AJson, APath: string): string;
var
  Obj, ResObj, Data, TransBaru, StatsJukir: ISuperObject;
  Query: TUniQuery;
  pendapatanPad, pendapatanLub: Double;
  tarif, LastID: Integer;
begin
  // Default result jika terjadi kegagalan di tengah jalan
  Result := '{"status":0,"msg":"Transaksi gagal"}';

  try
    Obj := SO(AJson);
    if Obj = nil then Exit;

    tarif := Obj.I['tarif'];
    pendapatanPad := tarif * 0.7;
    pendapatanLub := tarif * 0.3;

    Query := TUniQuery.Create(nil);
    try
      Query.Connection := UniConnection1;

      // 1. INSERT DATA TRANSAKSI
      Query.SQL.Text :=
        'INSERT INTO parkir_transaksi ' +
        '(PlatNomor, Tarif, PendapatanPAD, PendapatanLUB, ' +
        'WaktuBayar, IDJukir, IDZona,  IDJenBayar, IDJenKend, FotoFileLok) ' +
        'VALUES (:plat, :tarif, :pad, :lub, ' +
        ':waktu, :idjukir, :idzona, :jenbayar, :jenkend, :imgpath)';

      Query.ParamByName('plat').AsString := Obj.S['plat_nomor'];
      Query.ParamByName('tarif').AsFloat := tarif;
      Query.ParamByName('pad').AsFloat := pendapatanPad;
      Query.ParamByName('lub').AsFloat := pendapatanLub;
      Query.ParamByName('waktu').AsString := Obj.S['waktu_bayar'];
      Query.ParamByName('idjukir').AsInteger := Obj.I['id_jukir'];
      Query.ParamByName('idzona').AsInteger  := Obj.I['id_zona'];
      Query.ParamByName('jenbayar').AsInteger := Obj.I['id_jen_bayar'];
      Query.ParamByName('jenkend').AsInteger := Obj.I['id_jen_kend'];
      Query.ParamByName('imgpath').AsString := APath;
      Query.ExecSQL;

      // 2. AMBIL ID TRANSAKSI TERAKHIR
      Query.SQL.Text := 'SELECT LAST_INSERT_ID()';
      Query.Open;
      LastID := Query.Fields[0].AsInteger;
      Query.Close;

      // 3. UPDATE SALDO USER
      Query.SQL.Text := 'UPDATE user_master SET Saldo = Saldo - :tarif WHERE ID = :id';
      Query.ParamByName('tarif').AsFloat := tarif;
      Query.ParamByName('id').AsInteger := Obj.I['id_jukir'];
      Query.ExecSQL;

      // 4. AMBIL DATA SALDO TERBARU
      Query.SQL.Text := 'SELECT Saldo, SaldoMin FROM user_master WHERE ID = :id';
      Query.ParamByName('id').AsInteger := Obj.I['id_jukir'];
      Query.Open;

      // --- MULAI MENYUSUN JSON ---
      Data := SO; // Objek utama "data"

      if not Query.IsEmpty then
      begin
        Data.I['saldo'] := Query.FieldByName('Saldo').AsInteger;
        Data.I['saldomin'] := Query.FieldByName('SaldoMin').AsInteger;
      end;
      Query.Close;

      // Masukkan Transaksi Terbaru ke dalam "data"
      TransBaru := SO;
      TransBaru.I['id_transaksi'] := LastID;
      TransBaru.S['plat_nomor'] := Obj.S['plat_nomor'];
      TransBaru.I['tarif_transaksi'] := tarif;
      TransBaru.S['waktu_bayar'] := Obj.S['waktu_bayar'];
      TransBaru.B['sudahupdate'] := True; // Sesuai kebutuhan Android kamu
      Data.O['transaksiterbaru'] := TransBaru;

      // 5. AMBIL STATS JUKIR HARI INI
      Query.SQL.Text :=
        'SELECT ' +
        '  SUM(CASE WHEN IDJenBayar = 1 THEN Tarif ELSE 0 END) as qr, ' +
        '  SUM(CASE WHEN IDJenBayar = 2 THEN Tarif ELSE 0 END) as cash, ' +
        '  COUNT(*) as jml ' +
        'FROM parkir_transaksi ' +
        'WHERE IDJukir = :id AND DATE(WaktuBayar) = CURDATE()';
      Query.ParamByName('id').AsInteger := Obj.I['id_jukir'];
      Query.Open;

      // Masukkan Stats ke dalam "data"
      StatsJukir := SO;
      StatsJukir.I['jkr_pendapatanqr'] := Query.FieldByName('qr').AsInteger;
      StatsJukir.I['jkr_pendapatancash'] := Query.FieldByName('cash').AsInteger;
      StatsJukir.I['jkr_jmltransaksi'] := Query.FieldByName('jml').AsInteger;
      Data.O['statsjukir'] := StatsJukir;

      // 6. WRAPPING KE RESPONSE UTAMA
      ResObj := SO;
      ResObj.I['status'] := 1;
      ResObj.S['message'] := 'Transaksi Berhasil';
      ResObj.O['data'] := Data; // Memasukkan semua ke dalam node "data"

      Result := ResObj.AsJSON;

    finally
      Query.Free;
    end;

  except
    on E: Exception do
      Result := '{"status":0,"msg":"Transaksi gagal: ' + E.Message.Replace('"', '\"') + '"}';
  end;
end;

//web
function TDM.HandleLoginWeb(AJson: string): string;
var
  Obj, Response, Data, Item: ISuperObject;
  Query, QStats, QGrafikperday, QGrafikperminggu, Qtransaksiakhir, Qpetugaslapangan,
    Qlistzona, Qlistrole, Qlistshift, Qlistdesa, QlistKecamatan, Qlistkabupaten,
    QlistProvinsi : TUniQuery;
  FotoStream, FotoStreamdishub: TMemoryStream;
  NamaParlok, vToken : String;
  IDProv, IDKab : Integer;
//  FotoBase64: string;
begin
  Result := '{"status":0,"msg":"Login gagal"}';
  try
    Obj := SO(AJson);
    if Obj = nil then Exit;

    Query := TUniQuery.Create(nil);
    try
      Query.Connection := UniConnection1;
      Query.SQL.Text :=
      ' SELECT um.id AS IDUSER, um.nama, um.NIK, um.foto, pl.NamaParlok, um.Email, ' +
      ' um.Password, um.NoTelp, um.Alamat, ow.IDProv, ow.IDKab ' +
      ' FROM user_master um ' +
      ' LEFT JOIN user_schedule us ON um.ID = us.IDUser ' +
      ' LEFT JOIN parkir_lokasi pl ON us.IDLokasi = pl.ID ' +
      ' LEFT JOIN user_otoritaswilayah ow ON um.ID = ow.IDUser ' +
      ' WHERE Username = :uname AND Password = :pass AND IDStatus = 1 ';
      Query.ParamByName('uname').Value := Obj.S['uname'];
      Query.ParamByName('pass').Value := Obj.S['pass'];
      Query.Open;

      if Query.Eof then
      begin
        Result := '{"status":0,"msg":"NIK atau password salah"}';
        Exit;
      end;

      vToken := GenerateToken(Obj.S['uname']);
      NamaParlok := Query.FieldByName('NamaParlok').AsString;
      IDProv := Query.FieldByName('IDProv').AsInteger;
      IDKab := Query.FieldByName('IDKab').AsInteger;

      Response := SO;
      Response.I['status'] := 1;
      Response.S['message'] := 'Login Berhasil';
      Data := SO;
      Data.S['token'] := vToken;
      Data.I['id'] := Query.FieldByName('IDUSER').AsInteger;
      Data.S['nama'] := Query.FieldByName('nama').AsString;
      Data.S['nik'] := Query.FieldByName('NIK').AsString;
      Data.S['no_telp'] := Query.FieldByName('NoTelp').AsString;
      Data.S['alamat'] := Query.FieldByName('Alamat').AsString;
      Data.S['email'] := Query.FieldByName('Email').AsString;
      Data.S['password'] := Query.FieldByName('Password').AsString;
      Data.I['id_kab'] := IDKab;
      Data.I['id_prov'] := IDProv;

      if not Query.FieldByName('Foto').IsNull then
          begin
            FotoStreamdishub := TMemoryStream.Create;
            try
              TBlobField(Query.FieldByName('Foto')).SaveToStream(FotoStreamdishub);
              FotoStreamdishub.Position := 0;
              Data.S['foto'] := TNetEncoding.Base64.EncodeBytesToString(FotoStreamdishub.Memory, FotoStreamdishub.Size);
            finally
              FotoStreamdishub.Free;
            end;
          end;

      // --- STATS GLOBAL ---
      QStats := TUniQuery.Create(nil);
      try
        QStats.Connection := UniConnection1;
        QStats.SpecificOptions.Values['MySQL.FetchAll'] := 'True';
        QStats.SQL.Text := 'SELECT SUM(IFNULL(um.Saldo, 0)) AS TotalSaldo, COUNT(pt.ID) AS JmlTransaksi, ' +
                           '(SELECT COUNT(*) FROM user_master) AS JmlPetugas, ' +
                           'SUM(IFNULL(pt.PendapatanPAD, 0)) AS TotalPAD FROM user_master um ' +
                           'LEFT JOIN parkir_transaksi pt ON um.ID = pt.IDJukir';
        QStats.Open;
        Data.O['statsglobal'] := SO;
        Data.O['statsglobal'].I['saldo'] := QStats.FieldByName('TotalSaldo').AsInteger;
        Data.O['statsglobal'].I['jml_transaksi'] := QStats.FieldByName('JmlTransaksi').AsInteger;
        Data.O['statsglobal'].I['jml_petugas'] := QStats.FieldByName('JmlPetugas').AsInteger;
        Data.O['statsglobal'].I['total_pad'] := QStats.FieldByName('TotalPAD').AsInteger;
        QStats.Close;
      finally
        QStats.Free;
      end;
      // --- GRAFIK PER DAY (7 HARI) ---
      QGrafikperday := TUniQuery.Create(nil);
      try
        QGrafikperday.Connection := UniConnection1;
        QGrafikperday.SpecificOptions.Values['MySQL.FetchAll'] := 'True';
        QGrafikperday.SQL.Text := 'SELECT DATE(WaktuBayar) AS tanggal, COUNT(*) AS totalkendaraan, ' +
                                  'SUM(CASE WHEN IDJenKend = 1 THEN 1 ELSE 0 END) AS jmlmotor, ' +
                                  'SUM(CASE WHEN IDJenKend = 2 THEN 1 ELSE 0 END) AS jmlmobil ' +
                                  'FROM parkir_transaksi WHERE WaktuBayar >= DATE_SUB(NOW(), INTERVAL 7 DAY) ' +
                                  'GROUP BY DATE(WaktuBayar) ORDER BY tanggal ASC';
        QGrafikperday.Open;
        Data.O['grafikperday'] := SA([]);
        while not QGrafikperday.Eof do
        begin
          Item := SO;
          Item.S['tanggal'] := QGrafikperday.FieldByName('tanggal').AsString;
          Item.I['jml_motor'] := QGrafikperday.FieldByName('jmlmotor').AsInteger;
          Item.I['jml_mobil'] := QGrafikperday.FieldByName('jmlmobil').AsInteger;
          Item.I['total'] := QGrafikperday.FieldByName('totalkendaraan').AsInteger;
          Data.A['grafikperday'].Add(Item);
          QGrafikperday.Next;
        end;
        QGrafikperday.Close;
      finally
        QGrafikperday.Free;
      end;
      // --- GRAFIK PER MINGGU (SUMMARY) ---
      QGrafikperminggu := TUniQuery.Create(nil);
      try
        QGrafikperminggu.Connection := UniConnection1;
        QGrafikperminggu.SpecificOptions.Values['MySQL.FetchAll'] := 'True';
        QGrafikperminggu.SQL.Text := 'SELECT SUM(CASE WHEN IDJenKend = 1 THEN 1 ELSE 0 END) AS TotalMotorMingguan, ' +
                                     'SUM(CASE WHEN IDJenKend = 2 THEN 1 ELSE 0 END) AS TotalMobilMingguan, ' +
                                     'COUNT(*) AS GrandTotalKendaraan FROM parkir_transaksi ' +
                                     'WHERE WaktuBayar >= DATE_SUB(NOW(), INTERVAL 7 DAY)';
        QGrafikperminggu.Open;
        Data.O['grafikperminggu'] := SO;
        Data.O['grafikperminggu'].I['motor'] := QGrafikperminggu.FieldByName('TotalMotorMingguan').AsInteger;
        Data.O['grafikperminggu'].I['mobil'] := QGrafikperminggu.FieldByName('TotalMobilMingguan').AsInteger;
        Data.O['grafikperminggu'].I['total'] := QGrafikperminggu.FieldByName('GrandTotalKendaraan').AsInteger;
        QGrafikperminggu.Close;
      finally
        QGrafikperminggu.Free;
      end;
      // --- TRANSAKSI TERAKHIR (5 DATA) ---
      Qtransaksiakhir := TUniQuery.Create(nil);
      try
        Qtransaksiakhir.Connection := UniConnection1;
        Qtransaksiakhir.SpecificOptions.Values['MySQL.FetchAll'] := 'True';
        Qtransaksiakhir.SQL.Text := 'SELECT um.Nama, pl.NamaParlok, pt.PlatNomor, pt.WaktuBayar, pt.Tarif, ' +
                                    'jk.NamaJenKend, jp.NamaJenBayar FROM parkir_transaksi pt ' +
                                    'LEFT JOIN user_master um ON pt.IDJukir = um.ID ' +
                                    'LEFT JOIN parkir_lokasi pl ON pl.ID = pt.IDLokasi ' +
                                    'LEFT JOIN jenis_kendaraan jk ON pt.IDJenKend = jk.ID ' +
                                    'LEFT JOIN jenis_pembayaran jp ON pt.IDJenBayar = jp.ID ' +
                                    'ORDER BY pt.WaktuBayar DESC LIMIT 5';
        Qtransaksiakhir.Open;
        Data.O['transaksiakhir'] := SA([]);
        while not Qtransaksiakhir.Eof do
        begin
          Item := SO;
          Item.S['nama_jukir'] := Qtransaksiakhir.FieldByName('Nama').AsString;
          Item.S['plat_nomor'] := Qtransaksiakhir.FieldByName('PlatNomor').AsString;
          Item.S['waktu'] := Qtransaksiakhir.FieldByName('WaktuBayar').AsString;
          Item.I['tarif'] := Qtransaksiakhir.FieldByName('Tarif').AsInteger;
          Item.S['kendaraan'] := Qtransaksiakhir.FieldByName('NamaJenKend').AsString;
          Data.A['transaksiakhir'].Add(Item);
          Qtransaksiakhir.Next;
        end;
        Qtransaksiakhir.Close;
      finally
        Qtransaksiakhir.Free;
      end;
      // --- PETUGAS LAPANGAN ---
      Qpetugaslapangan := TUniQuery.Create(nil);
      try
        Qpetugaslapangan.Connection := UniConnection1;
        Qpetugaslapangan.SpecificOptions.Values['MySQL.FetchAll'] := 'True';
        Qpetugaslapangan.SQL.Text :=
          ' SELECT um.Nama, pl.NamaParlok, um.Foto FROM user_master um ' +
          ' LEFT JOIN user_schedule us ON um.ID = us.IDUser ' +
          ' LEFT JOIN parkir_lokasi pl ON pl.ID = us.IDLokasi ' +
          ' WHERE um.IDStatus = 1 AND pl.NamaParlok = :parlok ORDER BY um.ID DESC LIMIT 5';
        Qpetugaslapangan.ParamByName('parlok').Value := NamaParlok;
        Qpetugaslapangan.Open;
        Data.O['petugaslapangan'] := SA([]);
        while not Qpetugaslapangan.Eof do
        begin
          Item := SO;
          Item.S['nama'] := Qpetugaslapangan.FieldByName('Nama').AsString;
          Item.S['parlok'] := Qpetugaslapangan.FieldByName('NamaParlok').AsString;
          if not Qpetugaslapangan.FieldByName('Foto').IsNull then
          begin
            FotoStream := TMemoryStream.Create;
            try
              TBlobField(Qpetugaslapangan.FieldByName('Foto')).SaveToStream(FotoStream);
              FotoStream.Position := 0;
              Item.S['foto'] := TNetEncoding.Base64.EncodeBytesToString(FotoStream.Memory, FotoStream.Size);
            finally
              FotoStream.Free;
            end;
          end;
          Data.A['petugaslapangan'].Add(Item);
          Qpetugaslapangan.Next;
        end;
        Qpetugaslapangan.Close;
      finally
        Qpetugaslapangan.Free;
      end;

      //list list an
      // --- LIST ZONA ---
      Qlistzona := TUniQuery.Create(nil);
      try
        Qlistzona.Connection := UniConnection1;
        Qlistzona.SpecificOptions.Values['MySQL.FetchAll'] := 'True';
        Qlistzona.SQL.Text := 'SELECT ID, Keterangan FROM parkir_zona';
        Qlistzona.Open;
        Data.O['listzona'] := SA([]);
        while not Qlistzona.Eof do
        begin
          Item := SO;
          Item.I['id'] := Qlistzona.FieldByName('ID').AsInteger;
          Item.S['keterangan'] := Qlistzona.FieldByName('Keterangan').AsString;
          Data.A['listzona'].Add(Item);
          Qlistzona.Next;
        end;
        Qlistzona.Close;
      finally
        Qlistzona.Free;
      end;

      // --- LIST SHIFT ---
      Qlistshift := TUniQuery.Create(nil);
      try
        Qlistshift.Connection := UniConnection1;
        Qlistshift.SpecificOptions.Values['MySQL.FetchAll'] := 'True';
        Qlistshift.SQL.Text := 'SELECT ps.ID, pl.NamaParlok, ps.NamaShift, ps.JamMasuk, ps.JamPulang ' +
                              'FROM parkir_shift ps LEFT JOIN parkir_lokasi pl ON ps.IDLokasi = pl.ID';
        Qlistshift.Open;
        Data.O['listshift'] := SA([]);
        while not Qlistshift.Eof do
        begin
          Item := SO;
          Item.I['id'] := Qlistshift.FieldByName('ID').AsInteger;
          Item.S['nama_parlok'] := Qlistshift.FieldByName('NamaParlok').AsString;
          Item.S['nama_shift'] := Qlistshift.FieldByName('NamaShift').AsString;
          Item.S['jam_masuk'] := Qlistshift.FieldByName('JamMasuk').AsString;
          Item.S['jam_keluar'] := Qlistshift.FieldByName('JamPulang').AsString;
          Data.A['listshift'].Add(Item);
          Qlistshift.Next;
        end;
          Qlistshift.Close;
      finally
        Qlistshift.Free;
      end;

      // --- LIST ROLE ---
      Qlistrole := TUniQuery.Create(nil);
      try
        Qlistrole.Connection := UniConnection1;
        Qlistrole.SpecificOptions.Values['MySQL.FetchAll'] := 'True';
        Qlistrole.SQL.Text := 'SELECT ID, NamaRole FROM user_role WHERE ID BETWEEN 1 AND 5 ORDER BY ID ASC';
        Qlistrole.Open;
        Data.O['listrole'] := SA([]);
        while not Qlistrole.Eof do
        begin
          Item := SO;
          Item.I['id'] := Qlistrole.FieldByName('ID').AsInteger;
          Item.S['nama_role'] := Qlistrole.FieldByName('NamaRole').AsString;
          Data.A['listrole'].Add(Item);
          Qlistrole.Next;
        end;
        Qlistrole.Close;
      finally
        Qlistrole.Free;
      end;

      // --- LIST DESA ---
      Qlistdesa := TUniQuery.Create(nil);
      try
        Qlistdesa.Connection := UniConnection1;
        Qlistdesa.SpecificOptions.Values['MySQL.FetchAll'] := 'True';
        Qlistdesa.SQL.Text := 'SELECT * FROM lok_desa ' +
          ' Where IDKab = :idkab AND IDProv = :idprov';
        Qlistdesa.ParamByName('idkab').AsInteger := IDKab;
        Qlistdesa.ParamByName('idprov').AsInteger := IDProv;
        Qlistdesa.Open;
        Data.O['listdesa'] := SA([]);
        while not Qlistdesa.Eof do
        begin
          Item := SO;
          Item.I['id'] := Qlistdesa.FieldByName('ID').AsInteger;
          Item.S['nama_desa'] := Qlistdesa.FieldByName('NamaDes').AsString;
          Item.I['id_kec'] := Qlistdesa.FieldByName('IDKec').AsInteger;
          Item.I['id_kab'] := Qlistdesa.FieldByName('IDKab').AsInteger;
          Item.I['id_prov'] := Qlistdesa.FieldByName('IDProv').AsInteger;
          Data.A['listdesa'].Add(Item);
          Qlistdesa.Next;
        end;
        Qlistdesa.Close;
      finally
        Qlistdesa.Free;
      end;

      // --- LIST KECAMATAN ---
      Qlistkecamatan := TUniQuery.Create(nil);
      try
        Qlistkecamatan.Connection := UniConnection1;
        Qlistkecamatan.SpecificOptions.Values['MySQL.FetchAll'] := 'True';
        Qlistkecamatan.SQL.Text := 'SELECT * FROM lok_kecamatan WHERE ' +
          'IDKab = :idkab AND IDProv = :idprov';
        Qlistkecamatan.ParamByName('idkab').AsInteger := IDKab;
        Qlistkecamatan.ParamByName('idprov').AsInteger := IDProv;
        Qlistkecamatan.Open;
        Data.O['listkecamatan'] := SA([]);
        while not Qlistkecamatan.Eof do
        begin
          Item := SO;
          Item.I['id'] := Qlistkecamatan.FieldByName('ID').AsInteger;
          Item.S['nama_kec'] := Qlistkecamatan.FieldByName('NamaKec').AsString;
          Item.I['id_kab'] := Qlistkecamatan.FieldByName('IDKab').AsInteger;
          Item.I['id_prov'] := Qlistkecamatan.FieldByName('IDProv').AsInteger;
          Data.A['listkecamatan'].Add(Item);
          Qlistkecamatan.Next;
        end;
        Qlistkecamatan.Close;
      finally
        Qlistkecamatan.Free;
      end;

      // --- LIST KABUPATEN ---
      Qlistkabupaten := TUniQuery.Create(nil);
      try
        Qlistkabupaten.Connection := UniConnection1;
        Qlistkabupaten.SpecificOptions.Values['MySQL.FetchAll'] := 'True';
        Qlistkabupaten.SQL.Text := 'SELECT * FROM lok_kabupaten ' +
          ' WHERE IDProv = :idprov';
        Qlistkabupaten.ParamByName('idprov').AsInteger := IDProv;
        Qlistkabupaten.Open;
        Data.O['listkabupaten'] := SA([]);
        while not Qlistkabupaten.Eof do
        begin
          Item := SO;
          Item.I['id'] := Qlistkabupaten.FieldByName('ID').AsInteger;
          Item.S['nama_kab'] := Qlistkabupaten.FieldByName('NamaKab').AsString;
          Item.I['id_prov'] := Qlistkabupaten.FieldByName('IDProv').AsInteger;
          Data.A['listkabupaten'].Add(Item);
          Qlistkabupaten.Next;
        end;
        Qlistkabupaten.Close;
      finally
        Qlistkabupaten.Free;
      end;

      // --- LIST PROVINSI ---
      Qlistprovinsi := TUniQuery.Create(nil);
      try
        Qlistprovinsi.Connection := UniConnection1;
        Qlistprovinsi.SpecificOptions.Values['MySQL.FetchAll'] := 'True';
        Qlistprovinsi.SQL.Text := 'SELECT * FROM lok_provinsi';
        Qlistprovinsi.Open;
        Data.O['listprovinsi'] := SA([]);
        while not Qlistprovinsi.Eof do
        begin
          Item := SO;
          Item.I['id'] := Qlistprovinsi.FieldByName('ID').AsInteger;
          Item.S['nama_prov'] := Qlistprovinsi.FieldByName('NamaProv').AsString;
          Data.A['listprovinsi'].Add(Item);
          Qlistprovinsi.Next;
        end;
        Qlistprovinsi.Close;
      finally
        Qlistprovinsi.Free;
      end;

      // --- AKHIR DARI PROSES DATA ---
      Response.O['data'] := Data;
      Result := Response.AsJSon();

    finally
      // Pastikan Query Utama (HandleLogin) juga ditutup & dibebaskan
      if Assigned(Query) then
      begin
        Query.Close;
        Query.Free;
      end;
    end;
  except
    on E: Exception do
      Result := '{"status":0,"msg":"Error server: ' + E.Message.Replace('"', '\"') + '"}';
  end;
end;
function TDM.HandleBlockingMonitoring(AJson: string): string;
var
  Obj, Response, Data, Item: ISuperObject;
  Qry: TUniQuery;
  SQLTransaksi: string;
begin
  Result := '{"status":0,"msg":"Gagal mengambil data dashboard"}';
  try
    Obj := SO(AJson);
    if Obj = nil then Exit;

    Response := SO;
    Response.I['status'] := 1;
    Response.S['message'] := 'Data dashboard berhasil dimuat';

    Data := SO;
    Data.O['parlok'] := SA([]);
    Data.O['transaksi'] := SA([]);

    Qry := TUniQuery.Create(nil);
    try
      Qry.Connection := UniConnection1;

      // --- BAGIAN 1: DATA REKAP & AREA PARLOK ---
      Qry.SQL.Text :=
        'SELECT pl.NamaParlok, pl.IDZona, ' +
        'pl.LatMinArea, pl.LatMaxArea, pl.LngMaxArea, pl.LngMinArea, ' +
        'pl.CenterAreaX, pl.CenterAreaY, pl.AltitudeArea, ' +
        'SUM(CASE WHEN pt.IDJenKend = 1 THEN IFNULL(pt.Tarif, 0) ELSE 0 END) AS pendapatan_motor, ' +
        'SUM(CASE WHEN pt.IDJenKend = 2 THEN IFNULL(pt.Tarif, 0) ELSE 0 END) AS pendapatan_mobil, ' +
        'SUM(IFNULL(pt.Tarif, 0)) AS total_pendapatan ' +
        'FROM parkir_lokasi pl ' +
        'LEFT JOIN parkir_zona pz ON pl.IDZona = pz.ID ' + // Join ke zona untuk ambil NamaZona
        'LEFT JOIN parkir_transaksi pt ON pt.IDLokasi = pl.ID ' +
        'GROUP BY pl.NamaParlok, pl.ID';
      Qry.Open;

      while not Qry.Eof do
      begin
        Item := SO;
        Item.S['nama_parlok'] := Qry.FieldByName('NamaParlok').AsString;
        Item.I['id_zona'] := Qry.FieldByName('IDZona').AsInteger;

        // Data Koordinat/Area
        Item.S['lat_min'] := Qry.FieldByName('LatMinArea').AsString;
        Item.S['lat_max'] := Qry.FieldByName('LatMaxArea').AsString;
        Item.S['lng_min'] := Qry.FieldByName('LngMinArea').AsString;
        Item.S['lng_max'] := Qry.FieldByName('LngMaxArea').AsString;
        Item.S['center_x'] := Qry.FieldByName('CenterAreaX').AsString;
        Item.S['center_y'] := Qry.FieldByName('CenterAreaY').AsString;
        Item.S['altitude'] := Qry.FieldByName('AltitudeArea').AsString;

        // Data Pendapatan
        Item.I['pendapatan_motor'] := Qry.FieldByName('pendapatan_motor').AsInteger;
        Item.I['pendapatan_mobil'] := Qry.FieldByName('pendapatan_mobil').AsInteger;
        Item.I['total_pendapatan'] := Qry.FieldByName('total_pendapatan').AsInteger;

        Data.A['parlok'].Add(Item);
        Qry.Next;
      end;

      // --- BAGIAN 2: DATA DETAIL TRANSAKSI ---
      Qry.Close;
      SQLTransaksi :=
        'SELECT um.Nama AS NamaJukir, pl.NamaParlok, pl.IDZona, pt.PlatNomor, ' +
        'pt.WaktuBayar, jk.NamaJenKend AS Kendaraan, jp.NamaJenBayar AS Pembayaran, pt.Tarif ' +
        'FROM parkir_transaksi pt ' +
        'LEFT JOIN user_master um ON pt.IDJukir = um.ID ' +
        'LEFT JOIN jenis_kendaraan jk ON pt.IDJenKend = jk.ID ' +
        'LEFT JOIN jenis_pembayaran jp ON pt.IDJenBayar = jp.ID ' +
        'LEFT JOIN parkir_lokasi pl ON pl.ID = pt.IDLokasi ' +
        'WHERE pt.WaktuBayar BETWEEN :tgl_awal AND :tgl_akhir ';

      if Obj.I['idlokasi'] <> 0 then
        SQLTransaksi := SQLTransaksi + ' AND pl.ID = :id ';

      if (Obj.S['nama_petugas'] <> '') then
        SQLTransaksi := SQLTransaksi + ' AND um.Nama LIKE :nama ';

      SQLTransaksi := SQLTransaksi + ' ORDER BY pt.WaktuBayar DESC';

      Qry.SQL.Text := SQLTransaksi;
      Qry.ParamByName('tgl_awal').Value := Obj.S['tgl_awal'] + ' 00:00:00';
      Qry.ParamByName('tgl_akhir').Value := Obj.S['tgl_akhir'] + ' 23:59:59';

      if Obj.I['idlokasi'] <> 0 then
        Qry.ParamByName('id').Value := Obj.I['idlokasi'];
      if Obj.S['nama_petugas'] <> '' then
        Qry.ParamByName('nama').Value := '%' + Obj.S['nama_petugas'] + '%';

      Qry.Open;

      while not Qry.Eof do
      begin
        Item := SO;
        Item.S['nama_jukir'] := Qry.FieldByName('NamaJukir').AsString;
        Item.S['parlok'] := Qry.FieldByName('NamaParlok').AsString;
        Item.S['zona'] := Qry.FieldByName('IDZona').AsString;
        Item.S['plat'] := Qry.FieldByName('PlatNomor').AsString;
        Item.S['waktu'] := Qry.FieldByName('WaktuBayar').AsString;
        Item.S['kendaraan'] := Qry.FieldByName('Kendaraan').AsString;
        Item.S['pembayaran'] := Qry.FieldByName('Pembayaran').AsString;
        Item.I['tarif'] := Qry.FieldByName('Tarif').AsInteger;

        Data.A['transaksi'].Add(Item);
        Qry.Next;
      end;
      Qry.Close;
//      Qry.SQL.Text :=
//        'SELECT pl.NamaParlok, pl.IDZona, ' +
//        'pl.LatMinArea, pl.LatMaxArea, pl.LngMaxArea, pl.LngMinArea, ' +
//        'pl.CenterAreaX, pl.CenterAreaY, pl.AltitudeArea, ' +
//        'SUM(CASE WHEN pt.IDJenKend = 1 THEN IFNULL(pt.Tarif, 0) ELSE 0 END) AS pendapatan_motor, ' +
//        'SUM(CASE WHEN pt.IDJenKend = 2 THEN IFNULL(pt.Tarif, 0) ELSE 0 END) AS pendapatan_mobil, ' +
//        'SUM(IFNULL(pt.Tarif, 0)) AS total_pendapatan ' +
//        'FROM parkir_lokasi pl ' +
//        'LEFT JOIN parkir_zona pz ON pl.IDZona = pz.ID ' +
//        'LEFT JOIN parkir_transaksi pt ON pt.IDLokasi = pl.ID ' +
//        'GROUP BY pl.NamaParlok, pl.ID';
//      Qry.Open;

      Response.O['data'] := Data;
      Result := Response.AsJSon();

    finally
      Qry.Free;
    end;
  except
    on E: Exception do
      Result := '{"status":0,"msg":"Error server: ' + E.Message.Replace('"', '\"') + '"}';
  end;
end;
function TDM.HandleBlockingTopUpWeb(AJson: string): string;
var
  Obj,ResObj : ISuperObject;
  Query: TUniQuery;
begin
  Result := '{"status":0,"msg":"Transaksi gagal"}';
  try
    Obj := SO(AJson);
    if Obj = nil then Exit;
    Query := TUniQuery.Create(nil);
      try
      Query.Connection := UniConnection1;
      Query.SQL.Text :=
        ' UPDATE user_master SET saldo = saldo + :topup WHERE id = :iduser ';

      Query.ParamByName('topup').AsInteger := Obj.I['nominal_topup'];
      Query.ParamByName('iduser').AsInteger := Obj.I['id_user'];
      Query.ExecSQL;

      ResObj := SO(AJson);
      ResObj.I['status'] := 1;
      ResObj.S['message'] := 'TopUp Berhasil';
      Result := ResObj.AsJSON;
    finally
      Query.Free;
    end;

  except
    on E: Exception do
      Result := '{"status":0,"msg":"Transaksi gagal: ' + E.Message.Replace('"', '\"') + '"}';
  end;
end;
function TDM.HandleTransaksiWeb(AJson: string): string;
//var
//  Obj, Response, Data, Item: ISuperObject;
//  QTransaksi: TUniQuery;
//  SQLTransaksi: string;
begin
//  Result := '{"status":0,"msg":"Gagal mengambil data"}'; // Pesan default yang lebih relevan
//  try
//    Obj := SO(AJson);
//    if Obj = nil then Exit;
//
//    Response := SO;
//    Response.I['status'] := 1;
//    Response.S['message'] := 'Data transaksi berhasil dimuat';
//
//    // Inisialisasi Data sebagai SuperObject agar bisa menampung Array di dalamnya
//    Data := SO;
//    Data.O['transaksi'] := SA([]); // Membuat key "transaksi" berbentuk array [ ]
//
//    QTransaksi := TUniQuery.Create(nil);
//    try
//      QTransaksi.Connection := UniConnection1;
//      SQLTransaksi :=
//        'SELECT um.Nama AS NamaJukir, pl.NamaParlok, pl.IDZona, pt.PlatNomor, ' +
//        'pt.WaktuBayar, jk.NamaJenKend AS Kendaraan, jp.NamaJenBayar AS Pembayaran, pt.Tarif ' +
//        'FROM parkir_transaksi pt ' +
//        'LEFT JOIN user_master um ON pt.IDJukir = um.ID ' +
//        'LEFT JOIN jenis_kendaraan jk ON pt.IDJenKend = jk.ID ' +
//        'LEFT JOIN jenis_pembayaran jp ON pt.IDJenBayar = jp.ID ' +
//        'LEFT JOIN parkir_lokasi pl ON pl.ID = pt.IDLokasi ' +
//        'WHERE pl.ID = :id ' +
//        'AND pt.WaktuBayar BETWEEN :tgl_awal AND :tgl_akhir ';
//
//      if Obj.S['nama_petugas'] <> '' then
//        SQLTransaksi := SQLTransaksi + ' AND um.Nama LIKE :nama ';
//
//      SQLTransaksi := SQLTransaksi + ' ORDER BY pt.WaktuBayar DESC';
//
//      QTransaksi.SQL.Text := SQLTransaksi;
//      QTransaksi.ParamByName('id').Value := Obj.I['idlokasi'];
//      QTransaksi.ParamByName('tgl_awal').Value := Obj.S['tgl_awal'] + ' 00:00:00';
//      QTransaksi.ParamByName('tgl_akhir').Value := Obj.S['tgl_akhir'] + ' 23:59:59';
//
//      if Obj.S['nama_petugas'] <> '' then
//        QTransaksi.ParamByName('nama').Value := '%' + Obj.S['nama_petugas'] + '%';
//
//      QTransaksi.Open; // Menjalankan Query
//
//      // Gunakan QTransaksi, bukan QPetugas
//      while not QTransaksi.Eof do
//      begin
//        Item := SO;
//        Item.S['nama_jukir'] := QTransaksi.FieldByName('NamaJukir').AsString;
//        Item.S['parlok'] := QTransaksi.FieldByName('NamaParlok').AsString;
//        Item.S['zona'] := QTransaksi.FieldByName('NamaZona').AsString;
//        Item.S['plat'] := QTransaksi.FieldByName('PlatNomor').AsString;
//        Item.S['waktu'] := QTransaksi.FieldByName('WaktuBayar').AsString;
//        Item.S['kendaraan'] := QTransaksi.FieldByName('Kendaraan').AsString;
//        Item.S['pembayaran'] := QTransaksi.FieldByName('Pembayaran').AsString;
//        Item.I['tarif'] := QTransaksi.FieldByName('Tarif').AsInteger;
//
//        // Masukkan item ke dalam array transaksi
//        Data.A['transaksi'].Add(Item);
//        QTransaksi.Next;
//      end;
//
//      Response.O['data'] := Data;
//      Result := Response.AsJSon();
//    finally
//      QTransaksi.Free;
//    end;
//  except
//    on E: Exception do
//      Result := '{"status":0,"msg":"Error server: ' + E.Message.Replace('"', '\"') + '"}';
//  end;
end;
function TDM.HandleBlockingPetugas(AJson: string): string;
var
  Obj, Response, Data, Item: ISuperObject;
  QPetugas: TUniQuery;
begin
  Result := '{"status":0,"msg":"Fetch petugas gagal"}';
  try
    Obj := SO(AJson);
    if (Obj = nil) then Exit; // Tambah validasi input

    Response := SO;
    Response.I['status'] := 1;
    Response.S['message'] := 'data petugas terkirim';

    Data := SO;
    Data.O['petugas'] := SA([]); // Gunakan .A untuk Array

    QPetugas := TUniQuery.Create(nil);
    try
      QPetugas.Connection := UniConnection1;

      // Bagian SQL Utama
      QPetugas.SQL.Add('SELECT ');
      QPetugas.SQL.Add('  um.id, ');
      QPetugas.SQL.Add('  um.Nama, ');
      QPetugas.SQL.Add('  COUNT(DISTINCT pt.ID) AS jml_transaksi, ');
      QPetugas.SQL.Add('  SUM(IFNULL(pt.Tarif, 0)) AS total_pendapatan, ');
      QPetugas.SQL.Add('  CASE WHEN um.IDStatus = 1 THEN 1 ELSE 0 END AS is_aktif, ');
      QPetugas.SQL.Add('  pl.NamaParlok ');
      QPetugas.SQL.Add('FROM user_master um ');
      QPetugas.SQL.Add('INNER JOIN user_schedule us ON um.id = us.IDUser ');
      QPetugas.SQL.Add('INNER JOIN parkir_lokasi pl ON us.IDLokasi = pl.ID ');
      QPetugas.SQL.Add('LEFT JOIN parkir_transaksi pt ON um.id = pt.IDJukir ');

      // 1. Kumpulkan semua WHERE dulu sebelum GROUP BY
      if Obj.S['id_lokasi'] = 'all' then
      begin
        QPetugas.SQL.Add('WHERE pl.IDKab = :idkab ');
      end
      else
      begin
        QPetugas.SQL.Add('WHERE pl.ID = :idlokasi ');
      end;

      // 2. Baru tambahkan GROUP BY setelah semua filter selesai
      QPetugas.SQL.Add('GROUP BY um.id, um.Nama, um.IDStatus, pl.NamaParlok ');

      // 3. Berikan nilai parameter setelah SQL selesai disusun (lebih rapi)
      if Obj.S['id_lokasi'] = 'all' then
        QPetugas.ParamByName('idkab').AsInteger := Obj.I['id_kab']
      else
        QPetugas.ParamByName('idlokasi').AsInteger := Obj.I['id_lokasi'];

      QPetugas.Open;

      while not QPetugas.Eof do
      begin
        Item := SO;
        Item.I['id'] := QPetugas.FieldByName('id').AsInteger;
        Item.S['nama'] := QPetugas.FieldByName('Nama').AsString;
        Item.I['jml_transaksi'] := QPetugas.FieldByName('jml_transaksi').AsInteger;
        Item.I['total_pendapatan'] := QPetugas.FieldByName('total_pendapatan').AsInteger;
        Item.I['is_aktif'] := QPetugas.FieldByName('is_aktif').AsInteger;
        Item.S['parlok'] := QPetugas.FieldByName('NamaParlok').AsString;

        Data.A['petugas'].Add(Item);
        QPetugas.Next;
      end;

      Response.O['data'] := Data;
      Result := Response.AsJSon();
    finally
      QPetugas.Free;
    end;
  except
    on E: Exception do
      Result := '{"status":0,"msg":"Error server: ' + E.Message.Replace('"', '\"') + '"}';
  end;
end;
function TDM.HandleBlockingDropdownLokasiWeb(AJson: string): string;
var
  Query: TUniQuery;
  Obj: ISuperObject;
  Arr: ISuperObject;
  Item: ISuperObject;
  SqlWhere: string;
begin
  Result := '[]';
  Obj := SO(AJson);
  if Obj = nil then Exit;
  Query := TUniQuery.Create(nil);
  try
    Query.Connection := UniConnection1;
    SqlWhere := '';
    // Filter opsional
    if Obj.I['IDKab'] > 0 then
      SqlWhere := SqlWhere + ' AND IDKab = :kab';
    if Obj.I['IDKec'] > 0 then
      SqlWhere := SqlWhere + ' AND IDKec = :kec';
    Query.SQL.Text := 'SELECT ID, NamaParlok, JalanParlok FROM parkir_lokasi WHERE 1=1' +
                      SqlWhere + ' ORDER BY NamaParlok ASC';
    if Obj.I['IDKab'] > 0 then Query.ParamByName('kab').AsInteger := Obj.I['IDKab'];
    if Obj.I['IDKec'] > 0 then Query.ParamByName('kec').AsInteger := Obj.I['IDKec'];
    Query.Open;
    Arr := SA([]);
    while not Query.Eof do
    begin
      Item := SO;
      Item.I['ID']         := Query.FieldByName('ID').AsInteger;
      Item.S['NamaParlok'] := Query.FieldByName('NamaParlok').AsString;
      Item.S['JalanParlok']:= Query.FieldByName('JalanParlok').AsString;
      Arr.AsArray.Add(Item);
      Query.Next;
    end;
    Result := Arr.AsJSON;
    Query.Close;
  finally
    Query.Free;
  end;
end;
function TDM.HandleBlockingShowSelectedJukirWeb(AJson: string): string;
var
  Obj, Response, Data, Item: ISuperObject;
  QPetugas: TUniQuery;
  FotoStream: TMemoryStream;
begin
  Result := '{"status":0,"msg":"Fetch petugas gagal"}';
  try
    Obj := SO(AJson);
    if Obj = nil then Exit;

    Response := SO;
    Response.I['status'] := 1;
    Response.S['message'] := 'tarif lama terkirim';
    Data := SO;

    QPetugas := TUniQuery.Create(nil);
    try
      QPetugas.Connection := UniConnection1;
      QPetugas.SQL.Text :=
      ' SELECT ' +
      ' ID, NIK, Nama, NoTelp, Email, Username, Password, ' +
      ' IDStatus, IDRole, SudahDaftar, TglDaftar, Saldo, ' +
      ' SaldoMin, Alamat, Foto ' +
      ' FROM user_master ' +
      ' WHERE ID = :id ';

      QPetugas.ParamByName('id').Value := Obj.I['id'];
      QPetugas.Open;

      if not QPetugas.Eof then
        begin
          // Integer fields
          Data.I['id']          := QPetugas.FieldByName('ID').AsInteger;
          Data.B['idstatus']    := QPetugas.FieldByName('IDStatus').AsBoolean;
          Data.I['idrole']      := QPetugas.FieldByName('IDRole').AsInteger;
          Data.I['saldo']       := QPetugas.FieldByName('Saldo').AsInteger;
          Data.I['saldo_min']   := QPetugas.FieldByName('SaldoMin').AsInteger;
          Data.S['nik']         := QPetugas.FieldByName('NIK').AsString;
          Data.S['nama']        := QPetugas.FieldByName('Nama').AsString;
          Data.S['notelp']      := QPetugas.FieldByName('NoTelp').AsString;
          Data.S['email']       := QPetugas.FieldByName('Email').AsString;
          Data.S['username']    := QPetugas.FieldByName('Username').AsString;
          Data.S['password']    := QPetugas.FieldByName('Password').AsString;
          Data.S['alamat']      := QPetugas.FieldByName('Alamat').AsString;
          Data.S['foto']        := QPetugas.FieldByName('Foto').AsString;
          if not QPetugas.FieldByName('Foto').IsNull then
          begin
            FotoStream := TMemoryStream.Create;
            try
              TBlobField(QPetugas.FieldByName('Foto')).SaveToStream(FotoStream);
              FotoStream.Position := 0;
              Data.S['foto'] := TNetEncoding.Base64.EncodeBytesToString(FotoStream.Memory, FotoStream.Size);
            finally
              FotoStream.Free;
            end;
          end;
          Response.O['data'] := Data;
          Result := Response.AsJSon();
        end;
        QPetugas.Close;
    finally
      QPetugas.Free;
    end;
  except
    on E: Exception do
      Result := '{"status":0,"msg":"Error server: ' + E.Message.Replace('"', '\"') + '"}';
  end;
end;
function TDM.HandleBlockingOldTarifWeb(AJson: string): string;
var
  Obj, Response, Data, Item: ISuperObject;
  QOldTarif: TUniQuery;
begin
  Result := '{"status":0,"msg":"Fetch petugas gagal"}';
  try
    Obj := SO(AJson);
    if Obj = nil then Exit;

    Response := SO;
    Response.I['status'] := 1;
    Response.S['message'] := 'Old Tarif terkirim';

    Data := SO;
    Data.O['tarif'] := SA([]);

    QOldTarif := TUniQuery.Create(nil);
    try
      QOldTarif.Connection := UniConnection1;
      QOldTarif.SQL.Text :=
        ' SELECT ID, Tarif, KeteranganTarif ' +
        ' FROM parkir_tarif ' +
        ' WHERE IDLokasi = :id_lokasi ';
      QOldTarif.ParamByName('id_lokasi').Value := Obj.I['id_lokasi'];
      QOldTarif.Open;

      while not QOldTarif.Eof do
      begin
        Item := SO;
        Item.I['id']         := QOldTarif.FieldByName('ID').AsInteger;
        Item.I['tarif']      := QOldTarif.FieldByName('Tarif').AsInteger;
        Item.S['ket_tarif']  := QOldTarif.FieldByName('KeteranganTarif').AsString;

        Data.A['tarif'].Add(Item);

        QOldTarif.Next;
      end;

      Response.O['data'] := Data;
      Result := Response.AsJSon();
      QOldTarif.Close;
    finally
      QOldTarif.Free;
    end;
  except
    on E: Exception do
      Result := '{"status":0,"msg":"Error server: ' + E.Message.Replace('"', '\"') + '"}';
  end;
end;

function TDM.HandleBlockingRegisterJukirWeb(AJson: string): string;
var
  Obj, Response, Data, Item: ISuperObject;
  Query: TUniQuery;
  NewID : Integer;
begin
  Result := '{"status":0,"msg":"Fetch petugas gagal"}';
  try
    Obj := SO(AJson);
    if Obj = nil then Exit;

    Response := SO;
    Response.I['status'] := 1;
    Response.S['message'] := 'Old Tarif terkirim';

    Data := SO;
    Data.O['tarif'] := SA([]);

    Query := TUniQuery.Create(nil);
    try
      Query.Connection := UniConnection1;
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

      // 2. Ambil ID terakhir yang di-generate
      Query.SQL.Text := 'SELECT LAST_INSERT_ID() AS last_id';
      Query.Open;
      NewID := Query.FieldByName('last_id').AsInteger;

      Response := SO;
      Response.I['status'] := 1;
      Response.S['message'] := 'Registrasi Berhasil';
      Data := SO;
      Data.I['id_user'] := NewID;
       // Masukkan ID baru ke sini
      Response.O['data'] := Data;
      Result := Response.AsJSon();
      Query.Close;
    finally
      Query.Free;
    end;
  except
    on E: Exception do
      Result := '{"status":0,"msg":"Error server: ' + E.Message.Replace('"', '\"') + '"}';
  end;
end;

function TDM.respParlokWeb(AJson: string): string;
var
  Obj, Response, Data, Item: ISuperObject;
  QParlok: TUniQuery;
begin
//  Result := '{"status":0,"msg":"Fetch parlok gagal"}';
//  try
//    Obj := SO(AJson);
//    if Obj = nil then Exit;
//
//    Response := SO;
//    Response.I['status'] := 1;
//    Response.S['message'] := 'data parlok terkirim';
//    Data := SO;
//    Data.O['parlok'] := SA([]);
//
//    QParlok := TUniQuery.Create(nil);
//    try
//      QParlok.Connection := UniConnection1;
//      QParlok.SQL.Text :=
//      SELECT
//    pl.NamaParlok,
//    pl.IDZona,
//    pl.LatMinArea,
//    pl.LatMaxArea,
//    pl.LngMaxArea,
//    pl.LngMinArea,
//    pl.CenterAreaX,
//    pl.CenterAreaY,
//    pl.AltitudeArea,
//    SUM(CASE WHEN pt.IDJenKend = 1 THEN IFNULL(pt.Tarif, 0) ELSE 0 END) AS pendapatan_motor,
//    SUM(CASE WHEN pt.IDJenKend = 2 THEN IFNULL(pt.Tarif, 0) ELSE 0 END) AS pendapatan_mobil,
//    SUM(IFNULL(pt.Tarif, 0)) AS total_pendapatan
//FROM parkir_lokasi pl
//LEFT JOIN parkir_transaksi pt ON pt.IDLokasi = pl.ID
//GROUP BY pl.NamaParlok, pl.IDZona;
//
//      QParlok.Open;
//
//      while not QParlok.Eof do
//      begin
//        Item := SO;
//        Item.S['nama_parlok'] := QParlok.FieldByName('NamaParlok').AsString;
//        Item.S['nama_zona'] := QParlok.FieldByName('NamaZona').AsString;
//        Item.I['pendapatan_motor'] := QParlok.FieldByName('pendapatan_motor').AsInteger;
//        Item.I['pendapatan_mobil'] := QParlok.FieldByName('pendapatan_mobil').AsInteger;
//        Item.I['total_pendapatan'] := QParlok.FieldByName('total_pendapatan').AsInteger;
//        Data.A['parlok'].Add(Item);
//        QParlok.Next;
//      end;
//
//    finally
//
//    end;
//  except
//    on E: Exception do
//      Result := '{"status":0,"msg":"Error server: ' + E.Message.Replace('"', '\"') + '"}';
//  end;
end;

end.

