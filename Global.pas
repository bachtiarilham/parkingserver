unit Global;

interface

uses mormot.core.base, mormot.orm.core;

type
  TQueueStatus = (qsPending, qsProcessing, qsCompleted, qsFailed);
  // Queue record
  TRequestQueue = class(TOrm)
  private
    fPath: RawUtf8;
    fJson: RawUtf8;
    fStatus: TQueueStatus;
    fCreatedAt: TDateTime;
    fProcessedAt: TDateTime;
  published
    property Path: RawUtf8 read fPath write fPath;
    property Json: RawUtf8 read fJson write fJson;
    property Status: TQueueStatus read fStatus write fStatus;
    property CreatedAt: TDateTime read fCreatedAt write fCreatedAt;
    property ProcessedAt: TDateTime read fProcessedAt write fProcessedAt;
  end;

procedure ALog(AType: Char; AMessage: String; ATag: String = '');

implementation

uses System.SysUtils, mormot.core.log, mormot.core.zip, mormot.core.rtti;

procedure ALog(AType: Char; AMessage: String; ATag: String);
begin
  case UpCase(AType) of
  'D': TSynLog.Add.Log(sllDebug, AMessage);
  'E': TSynLog.Add.Log(sllError, AMessage);
  'W': TSynLog.Add.Log(sllWarning, AMessage);
  'I': TSynLog.Add.Log(sllInfo, AMessage);
  'X': TSynLog.Add.Log(sllException, AMessage);
  end;
end;

initialization
  var logPath := ExtractFilePath(ParamStr(0)) + 'Log';
  ForceDirectories(logPath);
  with TSynLog.Family do begin
    //TSynLog.Family.Level := LOG_VERBOSE;
    PerThreadLog := ptIdentifiedInOneFile;
    //HighResolutionTimestamp := false;
    LocalTimestamp := true;
    Level := [sllInfo, sllWarning, sllError, sllException, sllDebug, sllTrace];
    DestinationPath := logPath;// Executable.ProgramFilePath + 'Logor';
    RotateFileSizeKB := 1024 * 1024 * 10;
    RotateFileCount := 5;
    PerThreadLog := ptOneFilePerThread; // Opsi jika ingin memisahkan log per thread
    AutoFlushTimeOut := 5;          // Simpan ke file setiap 5 detik
    ArchiveAfterDays := 7;          // Hapus/arsip otomatis setelah 7 hari
    FileExistsAction := acAppend;
    EchoToConsole := LOG_ALL;
// --- Fitur Arsip & Kompresi ---
//    MaxFileSize := 10 * 1024 * 1024; // Buat file baru setiap mencapai 10 MB
    ArchiveAfterDays := 30;          // Simpan log selama 30 hari
//    ArchivingAction := aaCompress;   // Kompres file log lama menjadi format .zip
    // ------------------------------

    //LogCompressAlgo := AlgoGZFast;
    //OnArchive := EventArchiveGZ;

  end;
end.
