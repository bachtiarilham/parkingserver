unit config;

interface

uses Winapi.Windows, Winapi.Messages, Classes, SysUtils, IniFiles;

type
  {$SCOPEDENUMS ON}

  TConfig = class(TIniFile)
  private

  public
    dbUser: String;
    dbPass: String;
    dbServer: String;
    dbName: String;
    fServerPort: String;
    dbPort : Integer;
    CommandTimeout, ConnectionTimeout: Word;
    FCMProjectId : String;

    rootPath: String;
    constructor Create;
  end;

var
  Cfg: TConfig;

implementation

uses DateUtils;

constructor TConfig.Create;
begin
  rootPath := ExtractFilePath(ParamStr(0));
  inherited Create(rootPath + 'ParkServer.ini');

  // Section TPS
  dbUser := ReadString('Config', 'Username', 'root');
  dbPass := ReadString('Config', 'Password', 'root');
  dbServer := ReadString('Config', 'Server', 'localhost');
  dbName:= ReadString('Config', 'Database', 'parkir');
  dbPort := ReadInteger('Config', 'Port', 0);  // 0=default
  fServerPort := ReadString('Config', 'ServerPort', '80');
  FCMProjectId := 'parking-ae72e';


end;

initialization
  Cfg := TConfig.Create;

finalization
  Cfg.Free;
end.
