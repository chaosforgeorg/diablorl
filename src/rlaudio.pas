{$INCLUDE rl.inc}
unit rlaudio;
interface

uses Classes, vsound, vstorm, vutil, vrltools;

// Owns the audio backend and the original Diablo MPQ. Both exist only while a
// readable MPQ is set, otherwise the game is silent. The backend copies the
// registered data, so source streams are freed right after registration.
type TGameAudio = class
  private
    FSound      : TSound;
    FMPQ        : TStormArchive;
    FMPQPath    : AnsiString;
    FSoundPath  : AnsiString;
    FSoundVolume : Byte;
    FMusicVolume : Byte;
    FLastMusic  : AnsiString;
    procedure Close;
    function ReadFromMPQ( const aFileName : AnsiString ) : TStream;
    function LoadSample( const aID : AnsiString ) : Boolean;
  public
    constructor Create( const aSoundPath : AnsiString );
    destructor Destroy; override;
    // Returns why the file can't be used as the MPQ, or an empty string if it can.
    class function CheckMPQ( const aPath : AnsiString ) : AnsiString;
    // Searches the game directories, then the GOG and Battle.net installations
    // on Windows, or the DevilutionX data directories elsewhere.
    // Returns the path of a usable DIABDAT.MPQ, or an empty string.
    class function DetectMPQ : AnsiString;
    // Switches to the given MPQ, and resumes the current music. Empty disables audio.
    procedure SetMPQ( const aPath : AnsiString );
    procedure Update;
    procedure PlayMusic( const aID : AnsiString );
    procedure PlaySound( const aID : AnsiString; aSource, aListener : TCoord2D );
    procedure PlaySound( const aID : AnsiString );
    procedure HaltSound;
    procedure SetMusicVolume( aVolume : Byte );
    procedure SetSoundVolume( aVolume : Byte );
end;

implementation

uses SysUtils, {$IFDEF WINDOWS}Registry,{$ENDIF} vfmodsound, vmath, vdebug;

{$IFDEF WINDOWS}
const CInstallKeys : array[0..1] of record
        Key, Value : AnsiString;
      end = (
        ( Key: 'SOFTWARE\GOG.com\Games\1412601690'; Value: 'path' ),
        ( Key: 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Diablo'; Value: 'InstallLocation' )
      );
      // Installers of old games are 32-bit, and write to the 32-bit view.
      CInstallViews : array[0..1] of LongWord = ( KEY_WOW64_32KEY, KEY_WOW64_64KEY );

function ReadInstallPath( const aKey, aValue : AnsiString; aView : LongWord ) : AnsiString;
var iRegistry : TRegistry;
begin
  Result := '';
  iRegistry := TRegistry.Create( KEY_READ or aView );
  try
    iRegistry.RootKey := HKEY_LOCAL_MACHINE;
    try
      if iRegistry.OpenKeyReadOnly( aKey ) and iRegistry.ValueExists( aValue ) then
        Result := iRegistry.ReadString( aValue );
    except
      on e : ERegistryException do
        Log( LOGWARN, 'Can''t read registry key "%s" : %s', [ aKey, e.Message ] );
    end;
  finally
    iRegistry.Free;
  end;
end;
{$ENDIF}

constructor TGameAudio.Create( const aSoundPath : AnsiString );
begin
  inherited Create;
  FSoundPath := aSoundPath;
end;

destructor TGameAudio.Destroy;
begin
  Close;
  inherited Destroy;
end;

procedure TGameAudio.Close;
begin
  if FSound <> nil then
  begin
    FSound.StopSound;
    FSound.Silence;
  end;
  FreeAndNil( FSound );
  FreeAndNil( FMPQ );
end;

class function TGameAudio.CheckMPQ( const aPath : AnsiString ) : AnsiString;
begin
  Result := '';
  try
    TStormArchive.Create( aPath ).Free;
  except
    on e : Exception do Result := e.Message;
  end;
end;

class function TGameAudio.DetectMPQ : AnsiString;
var iFound : AnsiString;
    {$IFDEF WINDOWS}
    i, iView : Integer;
    {$ENDIF}
    {$IFDEF UNIX}
    iHome, iData, iDirectory : AnsiString;
    {$ENDIF}
    function Check( const aDirectory : AnsiString ) : Boolean;
    const CNames : array[0..1] of AnsiString = ( 'DIABDAT.MPQ', 'diabdat.mpq' );
    var iName, iPath : AnsiString;
    begin
      if aDirectory = '' then Exit( False );
      for iName in CNames do
      begin
        iPath := IncludeTrailingPathDelimiter( aDirectory ) + iName;
        if FileExists( iPath ) and ( CheckMPQ( iPath ) = '' ) then
        begin
          iFound := iPath;
          Exit( True );
        end;
      end;
      Exit( False );
    end;
begin
  iFound := '';
  if Check( ExtractFilePath( ExpandFileName( ParamStr( 0 ) ) ) ) then Exit( iFound );
  if Check( GetCurrentDir ) then Exit( iFound );
  {$IFDEF WINDOWS}
  for i := Low( CInstallKeys ) to High( CInstallKeys ) do
    for iView := Low( CInstallViews ) to High( CInstallViews ) do
      if Check( ReadInstallPath( CInstallKeys[i].Key, CInstallKeys[i].Value, CInstallViews[iView] ) ) then
        Exit( iFound );
  {$ENDIF}
  {$IFDEF UNIX}
  iHome := GetEnvironmentVariable( 'HOME' );
  if iHome <> '' then
  begin
    iHome := IncludeTrailingPathDelimiter( iHome );
    {$IFDEF DARWIN}
    iData := iHome + 'Library/Application Support';
    {$ELSE}
    iData := GetEnvironmentVariable( 'XDG_DATA_HOME' );
    if iData = '' then iData := iHome + '.local/share';
    {$ENDIF}
    if Check( IncludeTrailingPathDelimiter( iData ) + 'diasurgical/devilution' ) then Exit( iFound );
    {$IFNDEF DARWIN}
    if Check( iHome + '.var/app/org.diasurgical.DevilutionX/data/diasurgical/devilution' ) then Exit( iFound );
    {$ENDIF}
  end;
  iData := GetEnvironmentVariable( 'XDG_DATA_DIRS' );
  if iData = '' then iData := '/usr/local/share:/usr/share';
  for iDirectory in iData.Split( [':'] ) do
    if ( iDirectory <> '' ) and
      Check( IncludeTrailingPathDelimiter( iDirectory ) + 'diasurgical/devilutionx' ) then Exit( iFound );
  {$ENDIF}
  Exit( '' );
end;

procedure TGameAudio.SetMPQ( const aPath : AnsiString );
begin
  if aPath = FMPQPath then Exit;
  Close;
  FMPQPath := aPath;
  if aPath = '' then Exit;
  Log( LOGINFO, 'Opening MPQ "%s"...', [ aPath ] );
  try
    FMPQ   := TStormArchive.Create( aPath );
    FSound := TFMODSound.Create;
    FSound.SetSoundVolume( FSoundVolume );
    FSound.SetMusicVolume( FMusicVolume );
  except
    on e : Exception do
    begin
      Log( LOGERROR, 'Audio disabled : %s', [ e.Message ] );
      Close;
    end;
  end;
  if FLastMusic <> '' then PlayMusic( FLastMusic );
end;

procedure TGameAudio.Update;
begin
  if FSound = nil then Exit;
  FSound.Update;
end;

procedure TGameAudio.PlayMusic( const aID : AnsiString );
var iStream : TStream;
begin
  // Remembered even when silent, for SetMPQ to start.
  FLastMusic := aID;
  if FSound = nil then Exit;
  if not FSound.MusicExists(aID) then
  if FileExists( FSoundPath + aID ) then
    FSound.RegisterMusic( FSoundPath + aID, aID )
  else
  begin
    iStream := ReadFromMPQ( aID );
    if iStream = nil then Exit;
    try
      FSound.RegisterMusic( iStream, iStream.Size, aID, '.wav' );
    finally
      iStream.Free;
    end;
  end;
  FSound.PlayMusic(aID);
end;

function TGameAudio.LoadSample( const aID : AnsiString ) : Boolean;
var iStream : TStream;
begin
  if FSound.SampleExists( aID ) then Exit( True );
  if FileExists( FSoundPath + aID ) then
  begin
    FSound.RegisterSample( FSoundPath + aID, aID );
    Exit( True );
  end;
  iStream := ReadFromMPQ( aID );
  if iStream = nil then Exit( False );
  try
    FSound.RegisterSample( iStream, iStream.Size, aID );
  finally
    iStream.Free;
  end;
  Exit( True );
end;

procedure TGameAudio.PlaySound( const aID : AnsiString; aSource, aListener : TCoord2D );
const MAXDISTANCE = 15;
var iVolume   : Integer;
    iDistance : Integer;
    iDelta    : Integer;
    iPan      : Integer;
begin
  if FSound = nil then Exit;
  if not LoadSample( aID ) then Exit;
  iDistance := Clamp( Distance( aListener, aSource ) - 1, 0, MAXDISTANCE );
  iVolume := 32 + Round( ( ( MAXDISTANCE - iDistance ) * 96 ) / MAXDISTANCE );
  iDelta  := aSource.x - aListener.x;
  iPan    := Min( Abs( iDelta ) - 1, MAXDISTANCE) * Sgn( iDelta );
  iPan    := Round(((iPan + MAXDISTANCE) * 255) / ( 2 * MAXDISTANCE ) );
  FSound.PlaySample(aID,iVolume,Clamp(iPan,0,255));
end;

procedure TGameAudio.PlaySound( const aID : AnsiString );
begin
  if FSound = nil then Exit;
  if not LoadSample( aID ) then Exit;
  FSound.PlaySample(aID);
end;

procedure TGameAudio.HaltSound;
begin
  if FSound = nil then Exit;
  FSound.StopSound;
end;

procedure TGameAudio.SetMusicVolume( aVolume : Byte );
begin
  FMusicVolume := aVolume;
  if FSound <> nil then FSound.SetMusicVolume( aVolume );
end;

procedure TGameAudio.SetSoundVolume( aVolume : Byte );
begin
  FSoundVolume := aVolume;
  if FSound <> nil then FSound.SetSoundVolume( aVolume );
end;

function TGameAudio.ReadFromMPQ( const aFileName : AnsiString ) : TStream;
begin
  Result := nil;
  if FMPQ <> nil then
  try
    Result := FMPQ.OpenFile( aFileName );
  except
    on e : Exception do
    begin
      Log( LOGERROR, 'Failed to read sound file "%s" : %s', [ aFileName, e.Message ] );
      Exit( nil );
    end;
  end;
  if Result = nil then Log( 'Sound file "'+aFileName+'" not found!' );
end;

end.
