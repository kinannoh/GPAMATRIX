[Setup]
AppName=Remaining Matrix
AppVersion=1.0.0
DefaultDirName={autopf}\RemainingMatrix
DefaultGroupName=Remaining Matrix
OutputDir=installer_out
OutputBaseFilename=RemainingMatrix-Setup
Compression=lzma
SolidCompression=yes
ArchitecturesInstallIn64BitMode=x64
PrivilegesRequired=lowest
UninstallDisplayIcon={app}\remaining_matrix.exe

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"

[Files]
Source: "build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{group}\Remaining Matrix"; Filename: "{app}\remaining_matrix.exe"
Name: "{autodesktop}\Remaining Matrix"; Filename: "{app}\remaining_matrix.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\remaining_matrix.exe"; Description: "Launch Remaining Matrix"; Flags: nowait postinstall skipifsilent
