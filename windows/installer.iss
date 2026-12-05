; EyeRest Windows 安装包（Inno Setup）
; 由 GitHub Actions 用 iscc 编译：产出 installer_out/EyeRest-Setup-1.1.1.exe

[Setup]
AppId={{8E1F2C3A-7B4D-4E19-9C2E-2D6B5A8F1C7E}
AppName=EyeRest
AppVersion=1.1.1
AppPublisher=EyeRest
AppPublisherURL=https://github.com/muamylady-pixel/eyerest
AppSupportURL=https://github.com/muamylady-pixel/eyerest
DefaultDirName={autopf}\EyeRest
DefaultGroupName=EyeRest
DisableProgramGroupPage=yes
OutputDir=installer_out
OutputBaseFilename=EyeRest-Setup-1.1.1
SetupIconFile=eyerest.ico
UninstallDisplayIcon={app}\EyeRest.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest
CloseApplications=yes

[Languages]
Name: "chinesesimplified"; MessagesFile: "compiler:Default.isl"

[Files]
Source: "..\dist\EyeRest.exe"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{group}\EyeRest 护眼提醒"; Filename: "{app}\EyeRest.exe"
Name: "{autodesktop}\EyeRest 护眼提醒"; Filename: "{app}\EyeRest.exe"; Tasks: desktopicon

[Tasks]
Name: "desktopicon"; Description: "创建桌面快捷方式"; GroupDescription: "附加任务:"

[Run]
Filename: "{app}\EyeRest.exe"; Description: "启动 EyeRest"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "{app}\EyeRest.exe"; Parameters: "--uninstall-clean"; Flags: runhidden

[UninstallDelete]
Type: filesandordirs; Name: "{app}"
