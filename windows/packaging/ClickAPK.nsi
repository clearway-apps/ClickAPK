; Build via build-installer.ps1 or build-installer.sh. The bootstrapper runs as
; the current user. Shell components run in native 64-bit Windows hosts.
Unicode true
ManifestSupportedOS all
RequestExecutionLevel user
AllowSkipFiles off
SetCompressor /SOLID lzma
!include "MUI2.nsh"
!include "FileFunc.nsh"
!include "x64.nsh"
!include "WinVer.nsh"
!define CLS "Software\Classes"
!define ARP "Software\Microsoft\Windows\CurrentVersion\Uninstall\ClickAPK"
!define CAPS "Software\ClickAPK\Capabilities"
!define PREVIEWS "Software\Microsoft\Windows\CurrentVersion\PreviewHandlers"
!define ICON_ID "{C6CD92F4-AC12-4F3F-A760-F400DAC23ED6}"
!define THUMB_ID "{856B9881-F122-4B75-9FA2-BC0E272C0CB2}"
!define PREVIEW_ID "{44D590DA-8690-4662-90F1-7233B09A3B92}"
!define TIP_ID "{9E9B163B-93AC-4A81-8CF2-77ABA0BBA581}"
!define TIP_TYPE "{00021500-0000-0000-C000-000000000046}"
!define THUMB_TYPE "{E357FCCD-A995-4576-B01F-234630154E96}"
!define PREVIEW_TYPE "{8895B1C6-B41F-4C1C-A562-0D564250836F}"
!define PREVHOST "{6D2B5079-2F0B-48DD-AB7F-97CEC514D30B}"
!define ROOTDIR "$LOCALAPPDATA\Programs\ClickAPK"
!define MUI_ICON "${STAGE}\ClickAPK.ico"
!define MUI_UNICON "${STAGE}\ClickAPK.ico"
Name "ClickAPK"
OutFile "${OUTPUT}"
InstallDir "${ROOTDIR}"
InstallDirRegKey HKCU "${ARP}" "InstallRoot"
VIProductVersion "${VER}.0"
VIAddVersionKey "ProductName" "ClickAPK"
VIAddVersionKey "ProductVersion" "${VER}"
VIAddVersionKey "FileVersion" "${VER}"
VIAddVersionKey "FileDescription" "ClickAPK Windows x64"
VIAddVersionKey "LegalCopyright" "© 2026 Clearway"

Var AppDir
Var PreviousRoot
Var Updating
!define MUI_WELCOMEPAGE_TEXT "$(Welcome)"
!insertmacro MUI_PAGE_WELCOME
!define MUI_DIRECTORYPAGE_TEXT_TOP "$(ChooseFolder)"
!define MUI_PAGE_CUSTOMFUNCTION_LEAVE CheckInstallDirectory
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_NOREBOOTSUPPORT
!define MUI_FINISHPAGE_RUN "$AppDir\ClickAPK.exe"
!define MUI_FINISHPAGE_RUN_NOTCHECKED
; MUI2's second checkbox has its own action independent of launching ClickAPK.
!define MUI_FINISHPAGE_SHOWREADME ""
!define MUI_FINISHPAGE_SHOWREADME_TEXT "$(RestartExplorerLabel)"
!define MUI_FINISHPAGE_SHOWREADME_NOTCHECKED
!define MUI_FINISHPAGE_SHOWREADME_FUNCTION RestartExplorer
!define MUI_FINISHPAGE_TEXT_LARGE
!define MUI_FINISHPAGE_TEXT "$(Finish)"
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_UNPAGE_FINISH
!insertmacro MUI_LANGUAGE "English"
!insertmacro MUI_LANGUAGE "SimpChinese"

LangString Welcome ${LANG_ENGLISH} "Install ClickAPK ${VER} (x64) for this user and enable app icons and previews in File Explorer.$\r$\n$\r$\nYour default apps will stay the same. After setup, choose ClickAPK for .apk, .apks and .xapk files in Windows Default apps."
LangString Welcome ${LANG_SIMPCHINESE} "为当前用户安装 ClickAPK ${VER}（x64），同时添加 APK 图标与预览功能。$\r$\n$\r$\n保留现有默认应用。安装后可在 Windows 的「默认应用」中选择由 ClickAPK 打开 .apk、.apks 和 .xapk。"
LangString ChooseFolder ${LANG_ENGLISH} "ClickAPK will be installed for your Windows account. Use the folder below or click Browse to choose another folder you can write to. Your settings and history stay in your user profile."
LangString ChooseFolder ${LANG_SIMPCHINESE} "ClickAPK 只为当前用户安装。可直接使用下方目录，或点击「浏览」选择其他有写入权限的文件夹。设置和安装历史仍保存在当前用户的配置目录中。"
LangString FolderConflict ${LANG_ENGLISH} "Choose a separate folder for ClickAPK. This location contains another uninstaller or is inside an existing ClickAPK build."
LangString FolderConflict ${LANG_SIMPCHINESE} "此位置已有其他卸载程序，或位于 ClickAPK 的版本目录内。请为 ClickAPK 选择单独的文件夹。"
LangString FolderDenied ${LANG_ENGLISH} "ClickAPK could not write to this folder. Choose a folder you can write to, such as a folder in your user profile."
LangString FolderDenied ${LANG_SIMPCHINESE} "无法写入此目录。请改选当前用户有写入权限的文件夹，例如用户目录下的文件夹。"
LangString StaleUninstaller ${LANG_ENGLISH} "This uninstaller does not belong to the current ClickAPK installation. Use Installed apps in Windows Settings."
LangString StaleUninstaller ${LANG_SIMPCHINESE} "此卸载程序与当前安装位置不符。请从 Windows 设置的「已安装的应用」中卸载 ClickAPK。"
LangString Finish ${LANG_ENGLISH} "Choose ClickAPK in Windows Default apps to open APK files.$\r$\n$\r$\nRestarting File Explorer briefly hides the desktop and taskbar. Finish file transfers first."
LangString Finish ${LANG_SIMPCHINESE} "请在 Windows「默认应用」中选择由 ClickAPK 打开 APK 文件。$\r$\n$\r$\n重启资源管理器时，桌面和任务栏会短暂消失。请先完成文件复制或移动。"
LangString RestartExplorerLabel ${LANG_ENGLISH} "Restart File Explorer to refresh APK icons"
LangString RestartExplorerLabel ${LANG_SIMPCHINESE} "重启资源管理器以刷新 APK 图标"
LangString RestartUnavailable ${LANG_ENGLISH} "ClickAPK is installed. Windows could not restart File Explorer. You can restart it from Task Manager or sign out and back in later."
LangString RestartUnavailable ${LANG_SIMPCHINESE} "ClickAPK 已安装。Windows 未能重启资源管理器。可稍后在任务管理器中重启「Windows 资源管理器」，或注销后重新登录。"
LangString RestoreDesktop ${LANG_ENGLISH} "ClickAPK is installed. If the desktop has not returned, press Ctrl+Shift+Esc and use Run new task in Task Manager to start explorer.exe."
LangString RestoreDesktop ${LANG_SIMPCHINESE} "ClickAPK 已安装。若桌面尚未恢复，请按 Ctrl+Shift+Esc 打开任务管理器，选择「运行新任务」并输入 explorer.exe。"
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

!include "RestartExplorer.nsh"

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
    ${IfNot} ${IsNativeAMD64}
    ${OrIfNot} ${AtLeastWin10}
        MessageBox MB_ICONSTOP|MB_OK "$(NeedWindows)" /SD IDOK
        SetErrorLevel 2
        Abort
    ${EndIf}
    SetRegView 64
    ; The updater keeps this gate from the old process's exit through the new
    ; window's readiness signal. Block competing maintenance in that interval.
    System::Call 'kernel32::OpenMutexW(i 0x00100000, i 0, w "Local\ClickAPK.Updating.Desktop.v1") p.r0'
    ${If} $0 != 0
        System::Call 'kernel32::CloseHandle(p r0)'
        ${If} $Updating != 1
            MessageBox MB_ICONSTOP|MB_OK "$(BusySetup)" /SD IDOK
            SetErrorLevel 3
            Abort
        ${EndIf}
    ${EndIf}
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

; Inspect the version directory in $2 without following directory junctions.
!macro ReadBuildMarker
    StrCpy $5 ""
    System::Call 'kernel32::GetFileAttributesW(w r2) i.r3'
    IntOp $3 $3 & 0x410
    ${If} $3 = 16
        ClearErrors
        FileOpen $4 "$2\ClickAPK.installed" r
        ${IfNot} ${Errors}
            FileRead $4 $5
            FileClose $4
        ${EndIf}
    ${EndIf}
    ClearErrors
!macroend

Function .onInit
    ${GetParameters} $0
    ClearErrors
    ${GetOptions} $0 "/CLICKAPKUPDATE" $1
    ${IfNot} ${Errors}
    ${AndIf} ${Silent}
        StrCpy $Updating 1
    ${EndIf}
    !insertmacro Init
    ; Both installers use the same Explorer CLSIDs. The old uninstaller
    ; would unregister the new handlers if it ran after a side-by-side install.
    ReadRegStr $0 HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\ClickAndroid" "UninstallString"
    ${If} $0 != ""
        MessageBox MB_ICONSTOP|MB_OK "$(LegacyInstall)" /SD IDOK
        SetErrorLevel 6
        Abort
    ${EndIf}

    ; Older releases recorded the version folder and uninstall command only.
    ; Require both to agree and check the marker before retiring an old install.
    ReadRegStr $2 HKCU "${ARP}" "InstallLocation"
    ReadRegStr $0 HKCU "${ARP}" "UninstallString"
    ${GetParent} "$2" $1
    ReadRegStr $3 HKCU "${ARP}" "InstallRoot"
    ${If} $3 == ""
        StrCpy $3 "${ROOTDIR}"
    ${EndIf}
    ${If} $1 == $3
    ${AndIf} $0 == '"$1\Uninstall.exe"'
        !insertmacro ReadBuildMarker
        ${If} $5 == "ClickAPK.Installer.v1"
            StrCpy $PreviousRoot "$1"
        ${EndIf}
    ${EndIf}
    ${If} $Updating == 1
    ${AndIf} $PreviousRoot != $INSTDIR
        SetErrorLevel 7
        Abort
    ${EndIf}
    ClearErrors
FunctionEnd

; A page callback lets the user correct the path before extraction. Silent
; setups skip page callbacks, so the installation section checks it too.
Function CheckInstallDirectory
    ${GetRoot} "$INSTDIR" $0
    StrCmp $0 "" denied
    StrCmp $INSTDIR "$0" denied
    StrCmp $INSTDIR "$0\" denied
    ${If} $INSTDIR != $PreviousRoot
        IfFileExists "$INSTDIR\Uninstall.exe" conflict
    ${EndIf}
    ; Never move the new install into a build that will be retired below.
    StrCpy $1 "$INSTDIR"
    ${DoWhile} $1 != $0
        StrCmp $1 "" denied
        IfFileExists "$1\ClickAPK.installed" conflict
        ${GetParent} "$1" $1
    ${Loop}
    ClearErrors
    CreateDirectory "$INSTDIR"
    IfErrors denied
    GetTempFileName $0 "$INSTDIR"
    IfErrors denied
    Delete "$0"
    IfErrors denied
    Return
conflict:
    MessageBox MB_ICONSTOP|MB_OK "$(FolderConflict)" /SD IDOK
    Goto reject
denied:
    MessageBox MB_ICONSTOP|MB_OK "$(FolderDenied)" /SD IDOK
reject:
    ${If} ${Silent}
        SetErrorLevel 7
    ${EndIf}
    Abort
FunctionEnd

Function un.onInit
    !insertmacro Init
    ; NSIS sets $INSTDIR to the original location even when running from TEMP.
    ReadRegStr $0 HKCU "${ARP}" "UninstallString"
    ${If} $0 != '"$INSTDIR\Uninstall.exe"'
        MessageBox MB_ICONSTOP|MB_OK "$(StaleUninstaller)" /SD IDOK
        SetErrorLevel 8
        Abort
    ${EndIf}
FunctionEnd

; Only retire a version directory created and marked by this installer. Never
; recurse through a parent supplied by a registry entry or the command line.
!macro RetireOldBuilds root
    FindFirst $0 $1 "${root}\app-*"
    ${DoWhile} $1 != ""
        StrCpy $2 "${root}\$1"
        ${If} $2 != $AppDir
            !insertmacro ReadBuildMarker
            ${If} $5 == "ClickAPK.Installer.v1"
                ; Explorer may keep the DLL mapped. Preserve its marker
                ; for cleanup on the next install instead of killing Explorer.
                Delete "$2\ClickAPK.Shell.dll"
                ${IfNot} ${Errors}
                    RMDir /r "$2"
                ${Else}
                    DetailPrint "$(BusyShell)"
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
!macro DetachIfOwned base handler id
    ReadRegStr $0 HKCU "${CLS}\${base}\shellex\${handler}" ""
    ${If} $0 == "${id}"
        DeleteRegValue HKCU "${CLS}\${base}\shellex\${handler}" ""
        DeleteRegKey /ifempty HKCU "${CLS}\${base}\shellex\${handler}"
    ${EndIf}
!macroend

!macro Disassociate ext
    DeleteRegValue HKCU "${CLS}\.${ext}\OpenWithProgids" "ClickAPK.${ext}"
    DeleteRegKey /ifempty HKCU "${CLS}\.${ext}\OpenWithProgids"
    DeleteRegKey /ifempty HKCU "${CLS}\.${ext}"
    DeleteRegKey HKCU "${CLS}\ClickAPK.${ext}"
    !insertmacro DetachIfOwned "SystemFileAssociations\.${ext}" "${THUMB_TYPE}" "${THUMB_ID}"
    !insertmacro DetachIfOwned "SystemFileAssociations\.${ext}" "${PREVIEW_TYPE}" "${PREVIEW_ID}"
    DeleteRegKey /ifempty HKCU "${CLS}\SystemFileAssociations\.${ext}\shellex"
    DeleteRegKey /ifempty HKCU "${CLS}\SystemFileAssociations\.${ext}"
!macroend

Section "ClickAPK"
    !insertmacro CheckRunning
    Call CheckInstallDirectory
    ; Stage into a fresh path even for a same-version repair. An Explorer
    ; process holding the previous extension cannot lock the new binaries.
    System::Call 'kernel32::GetSystemTimeAsFileTime(*l .r0)'
    StrCpy $AppDir "$INSTDIR\app-$0"
    IfFileExists "$AppDir\*.*" fail
    SetOutPath "$AppDir"
    IfErrors fail
    File /r "${STAGE}\*"
    File /oname=ClickAPK.Shell.dll "${SHELL_DLL}"
    IfErrors fail
    IfFileExists "$AppDir\ClickAPK.exe" 0 fail
    IfFileExists "$AppDir\ClickAPK.Updater.exe" 0 fail
    IfFileExists "$AppDir\ClickAPK.files" 0 fail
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
    !insertmacro Class "${TIP_ID}" "APK InfoTip" "Apartment"
    WriteRegStr HKCU "${CLS}\CLSID\${PREVIEW_ID}" "AppID" "${PREVHOST}"
    WriteRegStr HKCU "${PREVIEWS}" "${PREVIEW_ID}" "ClickAPK APK Preview"
    WriteRegStr HKCU "Software\RegisteredApplications" "ClickAPK" "${CAPS}"
    WriteRegStr HKCU "${CAPS}" "ApplicationName" "ClickAPK"
    WriteRegStr HKCU "${CAPS}" "ApplicationDescription" "$(AppDetails)"
    WriteRegStr HKCU "${CAPS}" "ApplicationIcon" "$AppDir\ClickAPK.ico,0"
    WriteRegStr HKCU "${CLS}\Applications\ClickAPK.exe" "FriendlyAppName" "ClickAPK"
    WriteRegStr HKCU "${CLS}\Applications\ClickAPK.exe\shell\open\command" "" '"$AppDir\ClickAPK.exe" "%1"'
    IfErrors fail
    ; Remove only the extra registrations owned by the intervening test build.
    ReadRegStr $0 HKCU "${CLS}\Applications\ClickAPK.exe\shellex\IconHandler" ""
    ${If} $0 == "${ICON_ID}"
        ReadRegStr $0 HKCU "${CLS}\Applications\ClickAPK.exe\DefaultIcon" ""
        ${If} $0 == "%1"
            DeleteRegValue HKCU "${CLS}\Applications\ClickAPK.exe\DefaultIcon" ""
            DeleteRegKey /ifempty HKCU "${CLS}\Applications\ClickAPK.exe\DefaultIcon"
        ${EndIf}
    ${EndIf}
    !insertmacro DetachIfOwned "Applications\ClickAPK.exe" "IconHandler" "${ICON_ID}"
    !insertmacro DetachIfOwned "Applications\ClickAPK.exe" "${THUMB_TYPE}" "${THUMB_ID}"
    !insertmacro DetachIfOwned "Applications\ClickAPK.exe" "${PREVIEW_TYPE}" "${PREVIEW_ID}"
    DeleteRegKey /ifempty HKCU "${CLS}\Applications\ClickAPK.exe\shellex"
    ClearErrors
    !insertmacro Associate apk
    !insertmacro Associate apks
    !insertmacro Associate xapk
    WriteRegStr HKCU "${CLS}\ClickAPK.apk\shellex\${TIP_TYPE}" "" "${TIP_ID}"
    IfErrors fail
    ; A shared handler also covers Open With associations. Preserve other
    ; providers on both the extension and SystemFileAssociations.
    ReadRegStr $0 HKCR ".apk\shellex\${TIP_TYPE}" ""
    ReadRegStr $1 HKCR "SystemFileAssociations\.apk\shellex\${TIP_TYPE}" ""
    ClearErrors
    ${If} $0 == ""
    ${OrIf} $0 == "${TIP_ID}"
        ${If} $1 == ""
        ${OrIf} $1 == "${TIP_ID}"
            WriteRegStr HKCU "${CLS}\.apk\shellex\${TIP_TYPE}" "" "${TIP_ID}"
            WriteRegStr HKCU "${CLS}\SystemFileAssociations\.apk\shellex\${TIP_TYPE}" "" "${TIP_ID}"
        ${EndIf}
    ${EndIf}
    IfErrors fail

    ClearErrors
    WriteRegStr HKCU "${ARP}" "DisplayName" "ClickAPK"
    WriteRegStr HKCU "${ARP}" "DisplayVersion" "${VER}"
    WriteRegStr HKCU "${ARP}" "InstallRoot" "$INSTDIR"
    WriteRegStr HKCU "${ARP}" "InstallLocation" "$AppDir"
    WriteRegStr HKCU "${ARP}" "DisplayIcon" "$AppDir\ClickAPK.ico"
    WriteRegStr HKCU "${ARP}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
    WriteRegStr HKCU "${ARP}" "QuietUninstallString" '"$INSTDIR\Uninstall.exe" /S'
    WriteRegDWORD HKCU "${ARP}" "NoModify" 1
    WriteRegDWORD HKCU "${ARP}" "NoRepair" 1
    CreateShortcut "$SMPROGRAMS\ClickAPK.lnk" "$AppDir\ClickAPK.exe" "" "$AppDir\ClickAPK.ico"
    IfErrors fail
    System::Call 'shell32::SHChangeNotify(i 0x08000000, i 0, p 0, p 0)'
    ; Only the external updater knows whether the new window came up. Leave
    ; the old directory available for rollback until that happens.
    StrCmp $Updating 1 done
    !insertmacro RetireOldBuilds "$INSTDIR"
    ; Only retire the previous location once registration has succeeded.
    ; Running its uninstaller here would remove the new file associations.
    ${If} $PreviousRoot != ""
    ${AndIf} $PreviousRoot != $INSTDIR
        !insertmacro RetireOldBuilds "$PreviousRoot"
        Delete "$PreviousRoot\Uninstall.exe"
        RMDir "$PreviousRoot"
    ${EndIf}
    Goto done
fail:
    SetErrorLevel 5
    Abort "$(InstallError)"
done:
SectionEnd

Section "Uninstall"
    !insertmacro CheckRunning
    !insertmacro DetachIfOwned ".apk" "${TIP_TYPE}" "${TIP_ID}"
    !insertmacro DetachIfOwned "SystemFileAssociations\.apk" "${TIP_TYPE}" "${TIP_ID}"
    DeleteRegKey /ifempty HKCU "${CLS}\.apk\shellex"
    !insertmacro Disassociate apk
    !insertmacro Disassociate apks
    !insertmacro Disassociate xapk
    DeleteRegKey HKCU "${CLS}\Applications\ClickAPK.exe"
    DeleteRegKey HKCU "${CLS}\CLSID\${ICON_ID}"
    DeleteRegKey HKCU "${CLS}\CLSID\${THUMB_ID}"
    DeleteRegKey HKCU "${CLS}\CLSID\${PREVIEW_ID}"
    DeleteRegKey HKCU "${CLS}\CLSID\${TIP_ID}"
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
    !insertmacro RetireOldBuilds "$INSTDIR"
    Delete "$INSTDIR\Uninstall.exe"
    RMDir "$INSTDIR"
SectionEnd
