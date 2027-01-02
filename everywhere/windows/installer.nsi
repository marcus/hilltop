; The installer for Windows. build.sh gives it VERSION, NUMBER, FROM and OUT.
;
;   Hilltop-Setup-X.exe           installs or updates, then opens Hilltop
;   Hilltop-Setup-X.exe /S        the same without a window, and opens nothing
;   Hilltop-Setup-X.exe /S /TRAY  starts Hilltop again in the tray
;   Hilltop-Setup-X.exe /S /OPEN  and opens it: what Hilltop does to update itself
;
; Everything is one person's own. Nobody is asked for an administrator.
Unicode true
!include LogicLib.nsh
!include WinVer.nsh
!include x64.nsh
!include FileFunc.nsh

!define ID "com.marcusvorwaller.hilltop"
!define REMOVE "Software\Microsoft\Windows\CurrentVersion\Uninstall\Hilltop"

Name "Hilltop"
OutFile "${OUT}"
InstallDir "$LOCALAPPDATA\Programs\Hilltop"
RequestExecutionLevel user
SetCompressor /SOLID lzma
ManifestDPIAware true
ManifestSupportedOS Win10
Icon "${FROM}/hilltop.ico"
UninstallIcon "${FROM}/hilltop.ico"
BrandingText " "
ChangeUI all "${NSISDIR}/Contrib/UIs/sdbarker_tiny.exe" ; just the bar
Caption "Hilltop"
UninstallCaption "Hilltop"
UninstallText "This takes Hilltop off this computer. Your chats stay, for when you install it again." " "
ShowInstDetails nevershow
ShowUninstDetails nevershow
AutoCloseWindow true
XPStyle on
VIProductVersion "${NUMBER}"
VIAddVersionKey ProductName "Hilltop"
VIAddVersionKey FileDescription "Hilltop Setup"
VIAddVersionKey FileVersion "${VERSION}"
VIAddVersionKey ProductVersion "${VERSION}"
VIAddVersionKey LegalCopyright "MIT License"

Page instfiles
UninstPage uninstConfirm
UninstPage instfiles

Var Tries

!macro Leave
  ; The copy that is running saves what is being written and quits.
  ${If} ${FileExists} "$INSTDIR\Hilltop.exe"
    DetailPrint "Closing Hilltop"
    StrCpy $Tries 0
    ${Do}
      System::Call 'kernel32::OpenMutexW(i 0x100000, i 0, w "wails-app-${ID}-sim") p .r0'
      ${If} $0 P= 0
        ${Break}
      ${EndIf}
      System::Call 'kernel32::CloseHandle(p r0)'
      ${If} $Tries = 0
        Exec '"$INSTDIR\Hilltop.exe" --quit' ; not waited for: one that hangs never answers
      ${EndIf}
      IntOp $Tries $Tries + 1
      ${If} $Tries > 100 ; ten seconds
        nsExec::Exec 'taskkill /F /IM Hilltop.exe'
        Pop $0
        Sleep 500
        ${Break}
      ${EndIf}
      Sleep 100
    ${Loop}
  ${EndIf}
!macroend

; An agent may be listening with the command. Windows lets a program that runs
; be renamed, and not replaced. What is left goes the next time.
!macro MakeRoom FILE
  Delete "${FILE}.old*"
  ${If} ${FileExists} "${FILE}"
    Delete "${FILE}"
    ${If} ${FileExists} "${FILE}"
      GetTempFileName $0 "$INSTDIR"
      Delete $0
      ${GetFileName} $0 $0
      Rename "${FILE}" "${FILE}.old$0"
    ${EndIf}
  ${EndIf}
  ClearErrors ; a file that is in use says so, and that is all right
!macroend

!macro StopIfWrong
  ${If} ${Errors}
    MessageBox MB_OK|MB_ICONEXCLAMATION "Hilltop couldn’t be installed. Restart your computer and try again." /SD IDOK
    Abort
  ${EndIf}
!macroend

Function .onInit
  ${IfNot} ${AtLeastWin10}
  ${OrIf} ${IsNativeIA32}
    MessageBox MB_OK|MB_ICONINFORMATION "Hilltop needs Windows 10 or 11, in the 64-bit edition." /SD IDOK
    Abort
  ${EndIf}
FunctionEnd

Section
  SetShellVarContext current
  !insertmacro Leave

  DetailPrint "Installing Hilltop"
  SetDetailsPrint none
  SetOutPath "$INSTDIR\bin"
  !insertmacro MakeRoom "$INSTDIR\bin\hilltop.exe"
  File "/oname=hilltop.exe" "${FROM}/command.exe"
  !insertmacro StopIfWrong
  SetOutPath "$INSTDIR"
  !insertmacro MakeRoom "$INSTDIR\Hilltop.exe"
  File "${FROM}/Hilltop.exe"
  !insertmacro StopIfWrong
  File "${FROM}/LICENSE.txt"
  File "${FROM}/THIRD_PARTY_NOTICES.txt"

  ; Windows 11 has the part that draws pages. Some Windows 10 computers don't.
  ReadRegStr $0 HKLM "SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}" "pv"
  ReadRegStr $1 HKCU "Software\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}" "pv"
  ${If} "$0$1" == ""
  ${OrIf} "$0$1" == "0.0.0.0"
    SetDetailsPrint both
    DetailPrint "Getting Microsoft Edge WebView2"
    SetDetailsPrint none
    InitPluginsDir
    nsExec::Exec `powershell -NoProfile -ExecutionPolicy Bypass -Command "$$ProgressPreference='SilentlyContinue'; [Net.ServicePointManager]::SecurityProtocol='Tls12'; Invoke-WebRequest -UseBasicParsing 'https://go.microsoft.com/fwlink/p/?LinkId=2124703' -OutFile '$PLUGINSDIR\webview.exe'"`
    Pop $0
    ExecWait '"$PLUGINSDIR\webview.exe" /silent /install' $0
    ${If} $0 <> 0
      MessageBox MB_OK|MB_ICONEXCLAMATION "Hilltop needs Microsoft Edge WebView2, and it couldn’t be downloaded. Connect to the internet and run this again." /SD IDOK
      Abort
    ${EndIf}
  ${EndIf}

  CreateShortcut "$SMPROGRAMS\Hilltop.lnk" "$INSTDIR\Hilltop.exe"

  ; Links from friends open in the app.
  WriteRegStr HKCU "Software\Classes\hilltop" "" "URL:Hilltop"
  WriteRegStr HKCU "Software\Classes\hilltop" "URL Protocol" ""
  WriteRegStr HKCU "Software\Classes\hilltop\DefaultIcon" "" '"$INSTDIR\Hilltop.exe",0'
  WriteRegStr HKCU "Software\Classes\hilltop\shell\open\command" "" '"$INSTDIR\Hilltop.exe" "%1"'

  ; Open with, on any file, sends it.
  WriteRegStr HKCU "Software\Classes\Applications\Hilltop.exe" "FriendlyAppName" "Hilltop"
  WriteRegStr HKCU "Software\Classes\Applications\Hilltop.exe\shell\open\command" "" '"$INSTDIR\Hilltop.exe" -- "%1"'
  WriteRegStr HKCU "Software\Classes\*\OpenWithList\Hilltop.exe" "" ""

  WriteUninstaller "$INSTDIR\Uninstall.exe"
  WriteRegStr HKCU "${REMOVE}" "DisplayName" "Hilltop"
  WriteRegStr HKCU "${REMOVE}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "${REMOVE}" "DisplayIcon" "$INSTDIR\Hilltop.exe"
  WriteRegStr HKCU "${REMOVE}" "Publisher" "Hilltop"
  WriteRegStr HKCU "${REMOVE}" "URLInfoAbout" "https://hilltop.opentangle.com"
  WriteRegStr HKCU "${REMOVE}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${REMOVE}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegStr HKCU "${REMOVE}" "QuietUninstallString" '"$INSTDIR\Uninstall.exe" /S'
  WriteRegDWORD HKCU "${REMOVE}" "NoModify" 1
  WriteRegDWORD HKCU "${REMOVE}" "NoRepair" 1
  ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2
  WriteRegDWORD HKCU "${REMOVE}" "EstimatedSize" $0

  ExecWait '"$INSTDIR\Hilltop.exe" --installed'
  System::Call 'shell32::SHChangeNotify(i 0x08000000, i 0, p 0, p 0)'

  ${GetParameters} $0
  ${GetOptions} $0 "/TRAY" $1
  ${IfNot} ${Errors}
    Exec '"$INSTDIR\Hilltop.exe" --in-bar'
    Return
  ${EndIf}
  ClearErrors
  ${GetOptions} $0 "/OPEN" $1
  ${IfNot} ${Errors}
  ${OrIfNot} ${Silent}
    Exec '"$INSTDIR\Hilltop.exe"'
  ${EndIf}
SectionEnd

; Chats stay, as they do when you put the Mac app in the Trash.
Section un.Hilltop
  SetAutoClose true
  SetShellVarContext current
  !insertmacro Leave
  ExecWait '"$INSTDIR\Hilltop.exe" --removed'
  nsExec::Exec 'taskkill /F /IM hilltop.exe' ; an agent that is listening
  Pop $0
  Sleep 300
  Delete "$SMPROGRAMS\Hilltop.lnk"
  DeleteRegKey HKCU "Software\Classes\hilltop"
  DeleteRegKey HKCU "Software\Classes\Applications\Hilltop.exe"
  DeleteRegKey HKCU "Software\Classes\*\OpenWithList\Hilltop.exe"
  DeleteRegKey HKCU "${REMOVE}"
  StrCpy $Tries 0 ; what draws the pages lets go of its files a moment later
  ${Do}
    RMDir /r "$LOCALAPPDATA\hilltop"
    IntOp $Tries $Tries + 1
    ${IfNot} ${FileExists} "$LOCALAPPDATA\hilltop\*.*"
    ${OrIf} $Tries > 20
      ${Break}
    ${EndIf}
    Sleep 250
  ${Loop}
  Delete "$INSTDIR\bin\hilltop.exe*"
  RMDir "$INSTDIR\bin"
  Delete "$INSTDIR\Hilltop.exe*"
  Delete "$INSTDIR\LICENSE.txt"
  Delete "$INSTDIR\THIRD_PARTY_NOTICES.txt"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
SectionEnd
