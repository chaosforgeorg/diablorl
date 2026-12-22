{$INCLUDE rl.inc}
unit rlaudio;
interface

uses Classes, vsound, vstorm, vrandom, vutil, vrltools, rlconfig;

// Owns the audio backend and the original Diablo MPQ. The backend copies the
// registered data, so source streams are freed right after registration.
type TGameAudio = class
  private
    FSound      : TSound;
    FMPQ        : TStormArchive;
    FSoundPath  : AnsiString;
    FLastMVolume : Byte;
    FLastMusic  : AnsiString;
    function ReadFromMPQ( const aFileName : AnsiString ) : TStream;
    function LoadSample( const aID : AnsiString ) : Boolean;
  public
    constructor Create( aConfig : TGameConfig; aVisualRNG : TRNG;
      const aSoundPath : AnsiString );
    destructor Destroy; override;
    procedure Update;
    procedure PlayMusic( const aID : AnsiString );
    procedure PlaySound( const aID : AnsiString; aSource, aListener : TCoord2D );
    procedure PlaySound( const aID : AnsiString );
    procedure HaltSound;
    procedure SetMusicVolume( aVolume : Byte );
    procedure SetSoundVolume( aVolume : Byte );
end;

implementation

uses SysUtils, vfmodsound, vsdlsound, vmath, vdebug;

constructor TGameAudio.Create( aConfig : TGameConfig; aVisualRNG : TRNG;
  const aSoundPath : AnsiString );
var iSound : AnsiString;
    iMPQ : AnsiString;
begin
  inherited Create;
  FSoundPath := aSoundPath;
  iSound := aConfig.Configure( 'sound', 'NONE' );
  if iSound = 'NONE' then Exit;
  iMPQ := aConfig.Configure( 'mpq', 'DIABDAT.MPQ' );
  Log( LOGINFO, 'Sound mode requested, opening MPQ "%s"...', [ iMPQ ] );
  // Sound files in the sound path still work without the archive.
  try
    FMPQ := TStormArchive.Create( iMPQ );
  except
    on e : Exception do
      Log( LOGERROR, 'Failed to open MPQ "%s" : %s', [ iMPQ, e.Message ] );
  end;
  if iSound = 'DEFAULT' then iSound := 'FMOD';
  if iSound = 'FMOD' then
    FSound := TFMODSound.Create
  else
    FSound := TSDLSound.Create( aVisualRNG );
end;

destructor TGameAudio.Destroy;
begin
  if FSound <> nil then
  begin
    FSound.StopSound;
    FSound.Silence;
  end;
  FreeAndNil( FSound );
  FreeAndNil( FMPQ );
  inherited Destroy;
end;

procedure TGameAudio.Update;
begin
  if FSound = nil then Exit;
  FSound.Update;
end;

procedure TGameAudio.PlayMusic( const aID : AnsiString );
var iStream : TStream;
begin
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
  FLastMusic := aID;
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
var iResume : Boolean;
begin
  if FSound = nil then Exit;
  iResume := ( FLastMVolume = 0 );
  FLastMVolume := aVolume;
  FSound.SetMusicVolume(aVolume);
  if iResume and (aVolume > 0) and ( FLastMusic <> '' ) then FSound.PlayMusic( FLastMusic );
end;

procedure TGameAudio.SetSoundVolume( aVolume : Byte );
begin
  if FSound = nil then Exit;
  FSound.SetSoundVolume(aVolume);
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
