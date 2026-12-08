; Inno Setup Script para XMEye Local Pro
; Gera o instalador executável oficial para Windows x64

#ifndef MyAppVersion
  #define MyAppVersion "1.0.0"
#endif

#define MyAppName "XMEye Local Pro"
#define MyAppPublisher "Master Sistemas"
#define MyAppURL "https://github.com/maxupunk/Xmeye-pro"
#define MyAppExeName "xmeye_local_pro.exe"
#define SourceDir "..\app\build\windows\x64\runner\Release"

[Setup]
; Identificador único da aplicação (não alterar em versões futuras)
AppId={{8B26D4D9-7BF1-4239-B6F1-3A2EFD6C1123}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
; Permite instalação tanto para o usuário atual quanto para todos os usuários (administrador)
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
OutputDir=..\dist\windows
OutputBaseFilename=XMEye-Local-Pro-v{#MyAppVersion}-Setup
SetupIconFile=..\app\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
WizardImageFile=assets\wizard_image.bmp
WizardSmallImageFile=assets\wizard_small.bmp
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "brazilianportuguese"; MessagesFile: "compiler:Languages\BrazilianPortuguese.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\{#MyAppExeName}"
Name: "{group}\{cm:UninstallProgram,{#MyAppName}}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon; IconFilename: "{app}\{#MyAppExeName}"

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#MyAppName}}"; Flags: nowait postinstall skipifsilent
; Atualização automática (/SILENT disparado pelo app): reabre o programa ao terminar
Filename: "{app}\{#MyAppExeName}"; Flags: nowait skipifnotsilent

