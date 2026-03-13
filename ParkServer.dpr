program ParkServer;

{$APPTYPE CONSOLE}

{$R *.res}

uses
  System.SysUtils,
  System.DateUtils,
  System.Contnrs,
  System.Classes,
  Winapi.Windows,
  System.Win.ComObj,
  WinApi.ActiveX,
  Config in 'Config.pas',
  WorkerThread in 'WorkerThread.pas',
  WorkerServer in 'WorkerServer.pas',
  Global in 'Global.pas',
  ModuleDB in 'ModuleDB.pas' {DM: TDataModule},
  WorkerSync in 'WorkerSync.pas';

type
  // Status constants
  TRequestStatus = (
    rsPending = 0,     // Belum diproses
    rsProcessed = 1,   // Berhasil diproses
    rsFailed = 2       // Gagal diproses
  );

procedure DisableQuickEditRuntime;
var
  hStdin: THandle;
  mode: DWORD;
begin
  hStdin := GetStdHandle(STD_INPUT_HANDLE);
  if GetConsoleMode(hStdin, mode) then
  begin
    //
    // Pastikan ENABLE_EXTENDED_FLAGS disertakan saat mematikan QuickEdit
    mode := mode and not (ENABLE_QUICK_EDIT_MODE or ENABLE_INSERT_MODE);
    mode := mode or ENABLE_EXTENDED_FLAGS;
    SetConsoleMode(hStdin, mode);
  end;
end;

procedure SetConsoleWindowPosition(X, Y: Integer);
var
  ConsoleHwnd: HWND;
  R: TRect;
begin
  ConsoleHwnd := GetConsoleWindow; // Get the console window handle
  if ConsoleHwnd <> 0 then
  begin
    GetWindowRect(ConsoleHwnd, R); // Get current position and size
    // Set the window's new position (X, Y) and maintain its current size (0, 0 with SWP_NOSIZE flag)
    SetWindowPos(ConsoleHwnd, 0, X, Y, 0, 0, SWP_NOSIZE);
  end;
end;

function GetDriveSerialNumber: string;
var
  WMIService, WMIObjects, WMIObject: OleVariant;
  Enum: IEnumVariant;
  Value: LongWord;
begin
  Result := '';
  try
    CoInitialize(nil);
    try
      WMIService := CreateOleObject('WbemScripting.SWbemLocator');
      // Ganti dari:
      // WMIService.ConnectServer('.', 'root\cimv2')
      // Jadi:
      WMIObjects := WMIService
        .ConnectServer('localhost', 'root\cimv2')  // <-- ini yang error
        .ExecQuery('SELECT SerialNumber FROM Win32_PhysicalMedia');

      // Fix: pisah jadi 2 baris
      var LLocator: OleVariant;
      LLocator := CreateOleObject('WbemScripting.SWbemLocator');
      WMIService := LLocator.ConnectServer('localhost', 'root\cimv2');
      WMIObjects := WMIService.ExecQuery('SELECT SerialNumber FROM Win32_PhysicalMedia');

      Enum := IEnumVariant(IUnknown(WMIObjects._NewEnum));
      if Enum.Next(1, WMIObject, Value) = S_OK then
        Result := Trim(String(WMIObject.SerialNumber));
    finally
      CoUninitialize;
    end;
  except
    on E: Exception do Result := '';
  end;
end;

function IsHardwareMatch: Boolean;
var
  AllowedID, CurrentID: string;
begin
  AllowedID := 'ZN164WXJ'; // Ganti dengan hasil wmic diskdrive...
//  AllowedID := 'ZN164WXA';
  // Fungsi GetDriveSerialNumber yang kita bahas sebelumnya harus ada di unit atau di atas ini
  CurrentID := Trim(GetDriveSerialNumber);

  Result := (CurrentID = AllowedID);
end;

var
  Server: TQueueHttpServer;
  ConsoleWindowHandle: HWND;
begin
  if not FileExists(ExtractFilePath(ParamStr(0)) + 'ParkServer.ini') then begin
    WinApi.Windows.MessageBox(0, 'File ParkServer.ini tidak ditemukan', 'Error', 0);
    System.Exit;
  end;
//  if not FileExists(ExtractFilePath(ParamStr(0)) + 'splitbm.dll') then begin
//    WinApi.Windows.MessageBox(0, 'File splitbm.dll tidak ditemukan', 'Error', 0);
//    System.Exit;
//  end;
  // Ctrl+Shift+G
  // Buat uniqe id dengan menggunakan GUID
  if CreateMutex(nil, True, '{13FBCFBA-00AD-4AE3-89BF-D5E2CB25AD0E}') = 0 then
    RaiseLastOSError;

  // Check apakah aplikasi sedang jalan
  if GetLastError = ERROR_ALREADY_EXISTS then
    System.Exit;

  if not IsHardwareMatch then begin
     WinApi.Windows.MessageBox(0, 'Hardware tidak terdaftar. Server tidak dapat dijalankan di komputer ini.', 'Security Error', MB_ICONERROR);
     System.Exit;
  end;

  ReportMemoryLeaksOnShutdown := true;
  DisableQuickEditRuntime;
  ConsoleWindowHandle := GetConsoleWindow;
  if ConsoleWindowHandle <> 0 then begin
    SetConsoleTitle('LUB Parking Server');

//    SetWindowPos(ConsoleWindowHandle, 0, 0, 0, 900, Screen.Height-50, SWP_SHOWWINDOW);
//    SetConsoleWindowPosition(0, 0);
    var R: TRect;
    var X:= 0;
    var Y:= 0;
    GetWindowRect(ConsoleWindowHandle, R); // Get current position and size
    // Set the window's new position (X, Y) and maintain its current size (0, 0 with SWP_NOSIZE flag)
    SetWindowPos(ConsoleWindowHandle, 0, X, Y, 0, 0, SWP_NOSIZE);
  end;

  try
    CoInitialize(Nil);
    // Create and start server
    DM := TDM.Create(Nil);
    //DM.ParkConnection.Connect;
    Server := TQueueHttpServer.Create('80');
    Server.Start;
    readln;
    Server.Free;
    DM.Free;
  except
    on E: Exception do
      Writeln(E.ClassName, ': ', E.Message);
  end;
end.
