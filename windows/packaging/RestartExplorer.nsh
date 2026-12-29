!include "Win\RestartManager.nsh"

; Only called from the unchecked, interactive finish-page option.
Function RestartExplorer
    IfSilent done
    ; Identify the current desktop shell. Never target processes by image name.
    System::Call 'user32::GetShellWindow() p.r0'
    StrCmp $0 0 unavailable
    System::Call 'user32::GetWindowThreadProcessId(p r0, *i .r1) i.r0'
    StrCmp $0 0 unavailable
    ; SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION. Keep this handle until
    ; the desktop returns so the original process can be identified reliably.
    System::Call 'kernel32::OpenProcess(i 0x101000, i 0, i r1) p.r2'
    StrCmp $2 0 unavailable
    System::Call 'kernel32::GetProcessTimes(p r2, *l .r3, *l, *l, *l) i.r0'
    StrCmp $0 0 close

    ; RM_UNIQUE_PROCESS is the PID plus its creation FILETIME. Register only
    ; this process, never the extension DLL (which other applications may use).
    System::Call 'rstrtmgr::RmStartSession(*i .r4, i 0, w) i.r0'
    StrCmp $0 0 0 close
    System::Call '*(i r1, l r3) p.r5'
    StrCmp $5 0 endSession
    System::Call 'rstrtmgr::RmRegisterResources(i r4, i 0, p 0, i 1, p r5, i 0, p 0) i.r0'
    System::Free $5
    StrCmp $0 0 0 endSession

    ; Require exactly one restartable Explorer, matching the original PID
    ; and creation time. RM_PROCESS_INFO has two WCHAR arrays (256 + 64).
    System::Alloc 668
    Pop $5
    StrCmp $5 0 endSession
    System::Call 'rstrtmgr::RmGetList(i r4, *i .r6, *i 1 .r7, p r5, *i .r8) i.r0'
    ${If} $0 != 0
    ${OrIf} $7 != 1
    ${OrIf} $8 != ${RmRebootReasonNone}
        System::Free $5
        Goto endSession
    ${EndIf}
    System::Call '*$5(i .r6, l .r7, &v640, i .r8, i, i, i .r9)'
    System::Free $5
    StrCmp $6 $1 0 endSession
    StrCmp $7 $3 0 endSession
    StrCmp $8 ${RmExplorer} 0 endSession
    StrCmp $9 0 endSession

    ; No forced termination. Always request recovery after a shutdown attempt,
    ; including partial failures, and check the actual desktop afterwards.
    System::Call 'rstrtmgr::RmShutdown(i r4, i ${RmShutdownOnlyRegistered}, p 0) i.r6'
    System::Call 'rstrtmgr::RmRestart(i r4, i 0, p 0) i.r7'
    System::Call 'rstrtmgr::RmEndSession(i r4)'
    System::Call 'kernel32::WaitForSingleObject(p r2, i 1500) i.r0'
    StrCmp $0 0 0 close
    System::Call 'kernel32::CloseHandle(p r2)'
    ; Give Windows time to recreate the shell. Only start Explorer ourselves
    ; when the previous process exited and there is still no desktop window.
    StrCpy $0 0
    ${Do}
        System::Call 'user32::GetShellWindow() p.r1'
        StrCmp $1 0 0 done
        IntOp $0 $0 + 1
        ${If} $0 = 16
            Exec '"$WINDIR\explorer.exe"'
        ${EndIf}
        Sleep 200
    ${LoopUntil} $0 = 41
    MessageBox MB_OK|MB_ICONINFORMATION "$(RestoreDesktop)"
    Goto done

endSession:
    System::Call 'rstrtmgr::RmEndSession(i r4)'
close:
    System::Call 'kernel32::CloseHandle(p r2)'
unavailable:
    MessageBox MB_OK|MB_ICONINFORMATION "$(RestartUnavailable)"
done:
    ClearErrors
FunctionEnd
