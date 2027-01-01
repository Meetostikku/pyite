; PYITE-Setup.exe: the Windows installer (roadmap: one-step installers, step 4). NSIS 3 (zlib license), built by
; packaging/windows/build.sh, which stages the files below and passes /DVERSION=<version>. It needs no administrator
; rights: it puts up.ps1 (the VM installer), pyite.ps1 and pyite.cmd (the pyite command) and VERSION in
; %LOCALAPPDATA%\PYITE, adds that folder to the user's PATH, and adds Start menu entries. On its last page it offers
; to run `pyite up` (machine size, lab versions, areas, then the VM from the release this installer came with).
; Unsigned: Windows SmartScreen warns before it runs ("More info", "Run anyway") until it is code-signed.
; Silent install (winget): PYITE-Setup.exe /S, which leaves out the setup step.
Unicode true
!ifndef VERSION
  !error "build with /DVERSION=<version> (packaging/windows/build.sh)"
!endif
!ifndef STAGE
  !define STAGE "stage"
!endif
!ifndef OUTDIR
  !define OUTDIR "."
!endif
!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "WinMessages.nsh"
!include "StrFunc.nsh"
${StrStr}
${UnStrLoc}

Name "PYITE ${VERSION}"
OutFile "${OUTDIR}\PYITE-Setup-${VERSION}.exe"
RequestExecutionLevel user
InstallDir "$LOCALAPPDATA\PYITE"
SetCompressor /SOLID lzma
VIProductVersion "0.0.0.0"
VIAddVersionKey "ProductName" "PYITE"
VIAddVersionKey "ProductVersion" "${VERSION}"
VIAddVersionKey "FileVersion" "${VERSION}"
VIAddVersionKey "FileDescription" "PYITE installer"
VIAddVersionKey "LegalCopyright" "PYITE contributors, Apache-2.0"

!define UNINST "Software\Microsoft\Windows\CurrentVersion\Uninstall\PYITE"
!define MUI_FINISHPAGE_RUN
!define MUI_FINISHPAGE_RUN_TEXT "Set up PYITE now (asks a few questions, then downloads a few GB)"
!define MUI_FINISHPAGE_RUN_FUNCTION RunSetup
!define MUI_FINISHPAGE_SHOWREADME ""
!define MUI_FINISHPAGE_SHOWREADME_NOTCHECKED
!define MUI_FINISHPAGE_SHOWREADME_TEXT "Open the install guide"
!define MUI_FINISHPAGE_SHOWREADME_FUNCTION OpenGuide
!insertmacro MUI_PAGE_LICENSE "${STAGE}\LICENSE.txt"
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

Function RunSetup
  ; a console the learner can read and answer; -NoExit keeps it open at the end
  Exec '"$SYSDIR\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -NoExit -File "$INSTDIR\pyite.ps1" up'
FunctionEnd

Function OpenGuide
  ExecShell "open" "https://github.com/Meetostikku/pyite/blob/main/docs/INSTALL.md#windows-11"
FunctionEnd

Section "PYITE"
  SetOutPath "$INSTDIR"
  File "${STAGE}\up.ps1"
  File "${STAGE}\pyite.ps1"
  File "${STAGE}\pyite.cmd"
  File "${STAGE}\VERSION"
  File "${STAGE}\LICENSE.txt"
  WriteUninstaller "$INSTDIR\uninstall.exe"

  ; the user's PATH, so `pyite` works in a new console
  ReadRegStr $0 HKCU "Environment" "Path"
  ${StrStr} $1 ";$0;" ";$INSTDIR;"
  ${If} $1 == ""
    ${If} $0 == ""
      StrCpy $0 "$INSTDIR"
    ${Else}
      StrCpy $0 "$0;$INSTDIR"
    ${EndIf}
    WriteRegExpandStr HKCU "Environment" "Path" "$0"
    SendMessage ${HWND_BROADCAST} ${WM_WININICHANGE} 0 "STR:Environment" /TIMEOUT=5000
  ${EndIf}

  CreateDirectory "$SMPROGRAMS\PYITE"
  WriteINIStr "$SMPROGRAMS\PYITE\PYITE.url" "InternetShortcut" "URL" "http://localhost:8080"
  CreateShortcut "$SMPROGRAMS\PYITE\Set up or update PYITE.lnk" "$SYSDIR\WindowsPowerShell\v1.0\powershell.exe" \
    '-NoProfile -ExecutionPolicy Bypass -NoExit -File "$INSTDIR\pyite.ps1" up'
  CreateShortcut "$SMPROGRAMS\PYITE\Stop PYITE.lnk" "$SYSDIR\WindowsPowerShell\v1.0\powershell.exe" \
    '-NoProfile -ExecutionPolicy Bypass -File "$INSTDIR\pyite.ps1" stop'

  WriteRegStr HKCU "${UNINST}" "DisplayName" "PYITE"
  WriteRegStr HKCU "${UNINST}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "${UNINST}" "Publisher" "PYITE contributors"
  WriteRegStr HKCU "${UNINST}" "URLInfoAbout" "https://github.com/Meetostikku/pyite"
  WriteRegStr HKCU "${UNINST}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${UNINST}" "UninstallString" '"$INSTDIR\uninstall.exe"'
  WriteRegStr HKCU "${UNINST}" "QuietUninstallString" '"$INSTDIR\uninstall.exe" /S'
  WriteRegDWORD HKCU "${UNINST}" "NoModify" 1
  WriteRegDWORD HKCU "${UNINST}" "NoRepair" 1
SectionEnd

Section "Uninstall"
  Delete "$INSTDIR\up.ps1"
  Delete "$INSTDIR\pyite.ps1"
  Delete "$INSTDIR\pyite.cmd"
  Delete "$INSTDIR\VERSION"
  Delete "$INSTDIR\LICENSE.txt"
  Delete "$INSTDIR\uninstall.exe"
  ; left by an older pyite update's refresh (#2939)
  Delete "$INSTDIR\up.ps1.new"
  Delete "$INSTDIR\pyite.ps1.new"
  Delete "$INSTDIR\VERSION.new"
  RMDir "$INSTDIR"
  RMDir /r "$SMPROGRAMS\PYITE"
  ; drop only the PATH entries that are $INSTDIR itself: an entry below it (e.g. $INSTDIR\tools) stays (#2931).
  ; StrCmp ignores case, as Windows paths do.
  ReadRegStr $0 HKCU "Environment" "Path"
  StrCpy $1 ""
  StrCpy $2 "$0;"
  un_path_next:
    ${UnStrLoc} $3 "$2" ";" ">"
    StrCmp $3 "" un_path_done
    StrCpy $4 "$2" $3
    IntOp $3 $3 + 1
    StrCpy $2 "$2" "" $3
    StrCmp $4 "" un_path_next
    StrCmp $4 "$INSTDIR" un_path_next
    StrCmp $4 "$INSTDIR\" un_path_next
    StrCmp $1 "" 0 un_path_join
    StrCpy $1 "$4"
    Goto un_path_next
  un_path_join:
    StrCpy $1 "$1;$4"
    Goto un_path_next
  un_path_done:
  WriteRegExpandStr HKCU "Environment" "Path" "$1"
  SendMessage ${HWND_BROADCAST} ${WM_WININICHANGE} 0 "STR:Environment" /TIMEOUT=5000
  DeleteRegKey HKCU "${UNINST}"
  ; the VM, its labs and progress stay: Multipass removes it (multipass delete --purge pyite)
  IfSilent +2
    MessageBox MB_OK "PYITE's commands are removed. The PYITE VM, with your labs and progress, is still there; to remove it too: multipass delete --purge pyite"
SectionEnd
