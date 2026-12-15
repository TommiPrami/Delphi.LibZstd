@echo off
rem Updates every git submodule in this folder to the newest commit of the branch set in .gitmodules.
rem Submodules added here later are included automatically. Other submodules, like the pinned zstd sources, are not touched.
rem Nothing is committed: check the changes, run the unit tests, and commit the new versions yourself.
setlocal
cd /d "%~dp0"

where git >nul 2>nul
if errorlevel 1 (
  echo git was not found in PATH.
  set RESULT=1
  goto :End
)

echo Updating the submodules in %CD%
echo.

git submodule update --init --remote -- .
set RESULT=%ERRORLEVEL%
if not "%RESULT%"=="0" goto :Failed

rem Submodules that have submodules of their own: use the versions they ask for
for /d %%D in (*) do if exist "%%D\.git" (
  git -C "%%D" submodule update --init --recursive
  if errorlevel 1 set RESULT=1
)
if not "%RESULT%"=="0" goto :Failed

echo Versions now:
git submodule status -- .
echo.
git diff --quiet -- .
if errorlevel 1 (
  echo Changes that are not committed yet:
  git --no-pager diff --submodule=log -- .
) else (
  echo Everything was already up to date.
)
goto :End

:Failed
echo.
echo Updating failed. See the messages above.

:End
echo.
pause
exit /b %RESULT%
