unit WorkerSync;

interface

uses System.Classes, System.SysUtils, System.SyncObjs, mormot.rest.sqlite3;

type
  TOnMinute = TNotifyEvent;
  TWorkerSync = class(TThread)
  protected
    procedure Execute; override;

  private
    dbLoc: TRestServerDB;
    fCriticalSection: TCriticalSection;
    fMinute: TOnMinute;

  public
    constructor Create(QueueDb: TRestServerDB; CS: TCriticalSection);
    destructor Destroy; override;

    property OnMinute: TOnMinute read fMinute write fMinute;
  end;

implementation

uses System.DateUtils, System.IOUtils, System.Masks, System.Types, System.StrUtils, System.Generics.Collections,
  IdFtp, superobject, mormot.core.unicode,
  mormot.core.os, mormot.db.sql, mormot.db.sql.sqlite3, mormot.db.raw.sqlite3, global, config, moduledb;

const
  connStr = 'Provider=SQLOLEDB.1;Password=%s;Persist Security Info=True;User ID=%s;Initial Catalog=%s;Data Source=%s';

constructor TWorkerSync.Create(QueueDb: TRestServerDB; CS: TCriticalSection);
begin
  dbLoc := QueueDb;
  fCriticalSection := CS;
  inherited Create(false);
end;

destructor TWorkerSync.Destroy;
begin

  inherited;
end;

procedure TWorkerSync.Execute;
var
  lastSec: TDateTime;
  lastDay: Word;
begin
  lastSec := Now;
  lastDay := DayOf(Now);

  while not Terminated do begin
    try
      if SecondsBetween(Now, lastSec) >= 60 then begin
        dbLoc.DB.Lock;
        try
          if dbLoc.TransactionBegin(TRequestQueue, 0) then begin
            try
              dbLoc.Execute('DELETE FROM RequestQueue WHERE status=2;');
              dbLoc.Commit(0);
            except
              dbLoc.Rollback(0);
            end;
          end;
        finally
          dbLoc.DB.UnLock;
        end;
        if Assigned(fMinute) then fMinute(self);
        lastSec := Now;
      end;

      if DayOf(Now) <> lastDay then begin
        dbLoc.DB.Lock;
        try
          if dbLoc.TransactionBegin(TRequestQueue, 0) then begin
            try
              dbLoc.Execute('VACUUM;');
              dbLoc.Commit(0);
            except
              dbLoc.Rollback(0);
            end;
          end;
        finally
          dbLoc.DB.UnLock;
        end;
        lastDay := DayOf(Now);
      end;

    except
      on E:Exception do begin
        ALog('E', 'ERROR Cleanup: '+E.Message, 'DBO');
      end;
    end;
    Sleep(10);
  end;
end;

end.
