@echo off
rem Build funcmd-ide2.exe, the debugger-enabled Fun interpreter for win64.
rem
rem This is the default funcmd plus -dIDE2 and -dFunThreads, writing a separate
rem binary. Use funcmd.exe for normal scripts and funcmd-ide2.exe for the
rem cross-platform IDE. Extra arguments are passed through.
setlocal
set FUN_IDE2=1
call "%~dp0make-win64.bat" %*
exit /b %ERRORLEVEL%
