; Build via build-installer.ps1 or build-installer.sh. The bootstrapper runs as
; the current user. Shell components run in native 64-bit Windows hosts.
Unicode true
ManifestSupportedOS all
RequestExecutionLevel user
AllowSkipFiles off
SetCompressor /SOLID lzma
!include "MUI2.nsh"
!include "x64.nsh"
!include "WinVer.nsh"
!define CLS "Software\Classes"
!define ARP "Software\Microsoft\Windows\CurrentVersion\Uninstall\ClickAPK"
!define CAPS "Software\ClickAPK\Capabilities"
!define PREVIEWS "Software\Microsoft\Windows\CurrentVersion\PreviewHandlers"
!define ICON_ID "{C6CD92F4-AC12-4F3F-A760-F400DAC23ED6}"
!define THUMB_ID "{856B9881-F122-4B75-9FA2-BC0E272C0CB2}"
!define PREVIEW_ID "{44D590DA-8690-4662-90F1-7233B09A3B92}"
!define THUMB_TYPE "{E357FCCD-A995-4576-B01F-234630154E96}"
!define PREVIEW_TYPE "{8895B1C6-B41F-4C1C-A562-0D564250836F}"
!define PREVHOST "{6D2B5079-2F0B-48DD-AB7F-97CEC514D30B}"
!define ROOTDIR "$LOCALAPPDATA\Programs\ClickAPK"
!define MUI_ICON "${STAGE}/ClickAPK.ico"
!define MUI_UNICON "${STAGE}/ClickAPK.ico"
Name "ClickAPK"
OutFile "${OUTPUT}"
InstallDir "${ROOTDIR}"
VIProductVersion "${VER}.0"
VIAddVersionKey "ProductName" "ClickAPK"
VIAddVersionKey "ProductVersion" "${VER}"
VIAddVersionKey "FileVersion" "${VER}"
VIAddVersionKey "FileDescription" "ClickAPK Windows x64"
VIAddVersionKey "LegalCopyright" "© 2026 Clearway"

Var AppDir
!define MUI_WELCOMEPAGE_TEXT "$(Welcome)"
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_RUN "$AppDir\ClickAPK.exe"
!define MUI_FINISHPAGE_RUN_NOTCHECKED
!define MUI_FINISHPAGE_TEXT "$(Finish)"
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_UNPAGE_FINISH
!insertmacro MUI_LANGUAGE "English"
!insertmacro MUI_LANGUAGE "SimpChinese"

LangString Welcome ${LANG_ENGLISH} "Install ClickAPK ${VER} (x64) for this user and enable app icons and previews in File Explorer.$\r$\n$\r$\nYour default apps will stay the same. After setup, choose ClickAPK for .apk, .apks and .xapk files in Windows Default apps."
LangString Welcome ${LANG_SIMPCHINESE} "安装 ClickAPK ${VER}（x64）到当前用户的应用目录，同时添加 APK 图标与预览功能。$\r$\n$\r$\n保留现有默认应用。安装后可在 Windows 的「默认应用」中选择由 ClickAPK 打开 .apk、.apks 和 .xapk。"
LangString Finish ${LANG_ENGLISH} "To install by double-clicking, choose ClickAPK for each file type in Windows Default apps.$\r$\n$\r$\nIf File Explorer still shows the old icons, check again after signing out and back in."
LangString Finish ${LANG_SIMPCHINESE} "要双击安装，请在 Windows 设置的「默认应用」中为所需文件类型选择 ClickAPK。$\r$\n$\r$\n资源管理器若仍使用旧图标，可在下次登录后查看。"
LangString NeedWindows ${LANG_ENGLISH} "ClickAPK requires Windows 10 or 11 (x64)."
LangString NeedWindows ${LANG_SIMPCHINESE} "此版本需要 Windows 10 或 Windows 11 x64。"
LangString BusySetup ${LANG_ENGLISH} "Another installation or uninstall is in progress."
LangString BusySetup ${LANG_SIMPCHINESE} "已有安装或卸载任务在运行。"
LangString CloseApp ${LANG_ENGLISH} "Quit ClickAPK from the taskbar or system tray and try again. Active installations will not be stopped."
LangString CloseApp ${LANG_SIMPCHINESE} "请在任务栏或系统托盘中退出 ClickAPK，再重试。未完成的安装任务不会被强制终止。"
LangString LegacyInstall ${LANG_ENGLISH} "Quit and uninstall ClickAndroid before installing ClickAPK. Your settings and history will be kept."
LangString LegacyInstall ${LANG_SIMPCHINESE} "请先退出并卸载旧版 ClickAndroid，再安装 ClickAPK。旧版的本机设置和安装历史将保留。"
LangString BusyShell ${LANG_ENGLISH} "File Explorer is still using $2. You can remove this folder after signing out."
LangString BusyShell ${LANG_SIMPCHINESE} "资源管理器仍在使用 $2，稍后可在退出登录后清理。"
LangString AndroidPackage ${LANG_ENGLISH} "Android app package"
LangString AndroidPackage ${LANG_SIMPCHINESE} "Android 应用安装包"
LangString AppDetails ${LANG_ENGLISH} "Install, preview and manage Android packages"
LangString AppDetails ${LANG_SIMPCHINESE} "安装、预览和管理 Android 安装包"
LangString InstallError ${LANG_ENGLISH} "Could not install ClickAPK. Check file permissions and available disk space, then try again."
LangString InstallError ${LANG_SIMPCHINESE} "无法完成安装，请检查文件权限和可用空间后重试。"

!macro Init
    SetShellVarContext current
    ; Default to English outside Chinese Windows installations. Respect an
    ; installed user's explicit choice during upgrades and uninstall.
    System::Call 'kernel32::GetUserDefaultUILanguage() i.r1'
    IntOp $1 $1 & 0x3ff
    ReadRegStr $0 HKCU "Software\ClickAPK" "Language"
    StrCpy $LANGUAGE ${LANG_ENGLISH}
    ${If} $0 == "zh-Hans"
        StrCpy $LANGUAGE ${LANG_SIMPCHINESE}
    ${ElseIf} $0 != "en"
    ${AndIf} $1 == 4
        StrCpy $LANGUAGE ${LANG_SIMPCHINESE}
    ${EndIf}
    ClearErrors
    StrCpy $INSTDIR "${ROOTDIR}"
    ${IfNot} ${IsNativeAMD64}
    ${OrIfNot} ${AtLeastWin10}
        MessageBox MB_ICONSTOP|MB_OK "$(NeedWindows)" /SD IDOK
        SetErrorLevel 2
        Abort
    ${EndIf}
    SetRegView 64
    System::Call 'kernel32::CreateMutexW(p 0, i 0, w "Local\ClickAPK.Setup.v1") p.r0 ?e'
    Pop $1
    ${If} $0 == 0
    ${OrIf} $1 == 183
        MessageBox MB_ICONSTOP|MB_OK "$(BusySetup)" /SD IDOK
        SetErrorLevel 3
        Abort
    ${EndIf}
!macroend

!macro CheckRunning
    again:
    System::Call 'kernel32::OpenMutexW(i 0x00100000, i 0, w "Local\ClickAPK.Desktop.v1") p.r0 ?e'
    Pop $1
    ${If} $0 != 0
    ${OrIf} $1 == 5
        System::Call 'kernel32::CloseHandle(p r0)'
        MessageBox MB_RETRYCANCEL|MB_ICONINFORMATION "$(CloseApp)" /SD IDCANCEL IDRETRY again
        SetErrorLevel 4
        Abort
    ${EndIf}
!macroend

Function .onInit
    !insertmacro Init
    ; Both installers use the same Explorer CLSIDs. The old uninstaller
    ; would unregister the new handlers if it ran after a side-by-side install.
    ReadRegStr $0 HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\ClickAndroid" "UninstallString"
    ${If} $0 != ""
        MessageBox MB_ICONSTOP|MB_OK "$(LegacyInstall)" /SD IDOK
        SetErrorLevel 6
        Abort
    ${EndIf}
FunctionEnd
Function un.onInit
    !insertmacro Init
FunctionEnd

; Only retire a version directory created and marked by this installer. Never
; recurse through a parent supplied by a registry entry or the command line.
!macro RetireOldBuilds
    FindFirst $0 $1 "$INSTDIR\app-*"
    ${DoWhile} $1 != ""
        StrCpy $2 "$INSTDIR\$1"
        ${If} $2 != $AppDir
            System::Call 'kernel32::GetFileAttributesW(w r2) i.r3'
            IntOp $3 $3 & 0x410
            ${If} $3 = 16
                ClearErrors
                FileOpen $4 "$2\ClickAPK.installed" r
                ${IfNot} ${Errors}
                    FileRead $4 $5
                    FileClose $4
                    ${If} $5 == "ClickAPK.Installer.v1"
                        ; Explorer may keep the DLL mapped. Preserve its marker
                        ; for cleanup on the next install instead of killing Explorer.
                        ClearErrors
                        Delete "$2\ClickAPK.Shell.dll"
                        ${IfNot} ${Errors}
                            RMDir /r "$2"
                        ${Else}
                            DetailPrint "$(BusyShell)"
                        ${EndIf}
                    ${EndIf}
                ${EndIf}
            ${EndIf}
        ${EndIf}
        FindNext $0 $1
    ${Loop}
    FindClose $0
    ClearErrors
!macroend

!macro Class id name model
    WriteRegStr HKCU "${CLS}\CLSID\${id}" "" "ClickAPK ${name}"
    WriteRegStr HKCU "${CLS}\CLSID\${id}\InprocServer32" "" "$AppDir\ClickAPK.Shell.dll"
    WriteRegStr HKCU "${CLS}\CLSID\${id}\InprocServer32" "ThreadingModel" "${model}"
!macroend

; Register a capability and Open With candidate. UserChoice and the default
; values of extension keys belong to Windows/the user, even on upgrades.
!macro Associate ext
    WriteRegStr HKCU "${CAPS}\FileAssociations" ".${ext}" "ClickAPK.${ext}"
    WriteRegStr HKCU "${CLS}\.${ext}\OpenWithProgids" "ClickAPK.${ext}" ""
    WriteRegStr HKCU "${CLS}\Applications\ClickAPK.exe\SupportedTypes" ".${ext}" ""
    WriteRegStr HKCU "${CLS}\ClickAPK.${ext}" "" "$(AndroidPackage) (.${ext})"
    WriteRegStr HKCU "${CLS}\ClickAPK.${ext}\shell\open\command" "" '"$AppDir\ClickAPK.exe" "%1"'
    WriteRegStr HKCU "${CLS}\ClickAPK.${ext}\DefaultIcon" "" "%1"
    WriteRegStr HKCU "${CLS}\ClickAPK.${ext}\shellex\IconHandler" "" "${ICON_ID}"
    WriteRegStr HKCU "${CLS}\ClickAPK.${ext}\shellex\${THUMB_TYPE}" "" "${THUMB_ID}"
    WriteRegStr HKCU "${CLS}\ClickAPK.${ext}\shellex\${PREVIEW_TYPE}" "" "${PREVIEW_ID}"
    !insertmacro AttachIfFree "${ext}" "${THUMB_TYPE}" "${THUMB_ID}"
    !insertmacro AttachIfFree "${ext}" "${PREVIEW_TYPE}" "${PREVIEW_ID}"
!macroend

!macro AttachIfFree ext handler id
    IfErrors fail
    ReadRegStr $0 HKCR "SystemFileAssociations\.${ext}\shellex\${handler}" ""
    ClearErrors
    ${If} $0 == ""
    ${OrIf} $0 == "${id}"
        WriteRegStr HKCU "${CLS}\SystemFileAssociations\.${ext}\shellex\${handler}" "" "${id}"
    ${EndIf}
!macroend
!macro DetachIfOwned ext handler id
    ReadRegStr $0 HKCU "${CLS}\SystemFileAssociations\.${ext}\shellex\${handler}" ""
    ${If} $0 == "${id}"
        DeleteRegValue HKCU "${CLS}\SystemFileAssociations\.${ext}\shellex\${handler}" ""
        DeleteRegKey /ifempty HKCU "${CLS}\SystemFileAssociations\.${ext}\shellex\${handler}"
    ${EndIf}
!macroend

!macro Disassociate ext
    DeleteRegValue HKCU "${CLS}\.${ext}\OpenWithProgids" "ClickAPK.${ext}"
    DeleteRegKey /ifempty HKCU "${CLS}\.${ext}\OpenWithProgids"
    DeleteRegKey /ifempty HKCU "${CLS}\.${ext}"
    DeleteRegKey HKCU "${CLS}\ClickAPK.${ext}"
    !insertmacro DetachIfOwned "${ext}" "${THUMB_TYPE}" "${THUMB_ID}"
    !insertmacro DetachIfOwned "${ext}" "${PREVIEW_TYPE}" "${PREVIEW_ID}"
    DeleteRegKey /ifempty HKCU "${CLS}\SystemFileAssociations\.${ext}\shellex"
    DeleteRegKey /ifempty HKCU "${CLS}\SystemFileAssociations\.${ext}"
!macroend

Section "ClickAPK"
    !insertmacro CheckRunning
    ; Stage into a fresh path even for a same-version repair. An Explorer
    ; process holding the previous extension cannot lock the new binaries.
    System::Call 'kernel32::GetSystemTimeAsFileTime(*l .r0)'
    StrCpy $AppDir "$INSTDIR\app-$0"
    IfFileExists "$AppDir\*.*" fail
    SetOutPath "$AppDir"
    File /r "${STAGE}/*"
    File /oname=ClickAPK.Shell.dll "${SHELL_DLL}"
    IfFileExists "$AppDir\ClickAPK.exe" 0 fail
    IfFileExists "$AppDir\ClickAPK.Inspect.exe" 0 fail
    IfFileExists "$AppDir\ClickAPK.Shell.dll" 0 fail
    ClearErrors
    FileOpen $0 "$AppDir\ClickAPK.installed" w
    IfErrors fail
    FileWrite $0 "ClickAPK.Installer.v1"
    FileClose $0
    WriteUninstaller "$INSTDIR\Uninstall.exe"
    IfErrors fail

    !insertmacro Class "${ICON_ID}" "Icon" "Both"
    !insertmacro Class "${THUMB_ID}" "Thumbnail" "Apartment"
    !insertmacro Class "${PREVIEW_ID}" "Preview" "Apartment"
    WriteRegStr HKCU "${CLS}\CLSID\${PREVIEW_ID}" "AppID" "${PREVHOST}"
    WriteRegStr HKCU "${PREVIEWS}" "${PREVIEW_ID}" "ClickAPK APK Preview"
    WriteRegStr HKCU "Software\RegisteredApplications" "ClickAPK" "${CAPS}"
    WriteRegStr HKCU "${CAPS}" "ApplicationName" "ClickAPK"
    WriteRegStr HKCU "${CAPS}" "ApplicationDescription" "$(AppDetails)"
    WriteRegStr HKCU "${CAPS}" "ApplicationIcon" "$AppDir\ClickAPK.ico,0"
    WriteRegStr HKCU "${CLS}\Applications\ClickAPK.exe" "FriendlyAppName" "ClickAPK"
    WriteRegStr HKCU "${CLS}\Applications\ClickAPK.exe\shell\open\command" "" '"$AppDir\ClickAPK.exe" "%1"'
    !insertmacro Associate apk
    !insertmacro Associate apks
    !insertmacro Associate xapk
    IfErrors fail

    ClearErrors
    WriteRegStr HKCU "${ARP}" "DisplayName" "ClickAPK"
    WriteRegStr HKCU "${ARP}" "DisplayVersion" "${VER}"
    WriteRegStr HKCU "${ARP}" "InstallLocation" "$AppDir"
    WriteRegStr HKCU "${ARP}" "DisplayIcon" "$AppDir\ClickAPK.ico"
    WriteRegStr HKCU "${ARP}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
    WriteRegStr HKCU "${ARP}" "QuietUninstallString" '"$INSTDIR\Uninstall.exe" /S'
    WriteRegDWORD HKCU "${ARP}" "NoModify" 1
    WriteRegDWORD HKCU "${ARP}" "NoRepair" 1
    CreateShortcut "$SMPROGRAMS\ClickAPK.lnk" "$AppDir\ClickAPK.exe" "" "$AppDir\ClickAPK.ico"
    IfErrors fail
    System::Call 'shell32::SHChangeNotify(i 0x08000000, i 0, p 0, p 0)'
    !insertmacro RetireOldBuilds
    Goto done
fail:
    SetErrorLevel 5
    Abort "$(InstallError)"
done:
SectionEnd

Section "Uninstall"
    !insertmacro CheckRunning
    !insertmacro Disassociate apk
    !insertmacro Disassociate apks
    !insertmacro Disassociate xapk
    DeleteRegKey HKCU "${CLS}\Applications\ClickAPK.exe"
    DeleteRegKey HKCU "${CLS}\CLSID\${ICON_ID}"
    DeleteRegKey HKCU "${CLS}\CLSID\${THUMB_ID}"
    DeleteRegKey HKCU "${CLS}\CLSID\${PREVIEW_ID}"
    DeleteRegValue HKCU "${PREVIEWS}" "${PREVIEW_ID}"
    DeleteRegValue HKCU "Software\RegisteredApplications" "ClickAPK"
    DeleteRegKey HKCU "${CAPS}"
    DeleteRegValue HKCU "Software\ClickAPK" "Language"
    DeleteRegKey /ifempty HKCU "Software\ClickAPK"
    DeleteRegKey HKCU "${ARP}"
    Delete "$SMPROGRAMS\ClickAPK.lnk"
    System::Call 'shell32::SHChangeNotify(i 0x08000000, i 0, p 0, p 0)'
    SetOutPath "$LOCALAPPDATA"
    StrCpy $AppDir ""
    !insertmacro RetireOldBuilds
    Delete "$INSTDIR\Uninstall.exe"
    RMDir "$INSTDIR"
SectionEnd
