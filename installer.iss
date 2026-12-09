[Setup]
AppName=برنامج طلابي
AppVersion=1.0.0
DefaultDirName={autopf}\RemainingMatrix
DefaultGroupName=برنامج طلابي
OutputDir=installer_out
OutputBaseFilename=RemainingMatrix-Setup
Compression=lzma
SolidCompression=yes
ArchitecturesInstallIn64BitMode=x64
PrivilegesRequired=lowest
UninstallDisplayName=برنامج طلابي
UninstallDisplayIcon={app}\remaining_matrix.exe

[Tasks]
Name: "desktopicon"; Description: "إنشاء اختصار على سطح المكتب"

[Files]
Source: "build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{group}\برنامج طلابي"; Filename: "{app}\remaining_matrix.exe"
Name: "{autodesktop}\برنامج طلابي"; Filename: "{app}\remaining_matrix.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\remaining_matrix.exe"; Description: "تشغيل برنامج طلابي"; Flags: nowait postinstall skipifsilent
