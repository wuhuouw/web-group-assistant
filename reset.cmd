@echo off
setlocal
cd /d "%~dp0"

if not exist "Records\state.json" if not exist "Records\workflow-progress.json" (
    echo No runtime records were found.
    pause
    exit /b 0
)

echo This clears saved items, comments, created topics, and unfinished workflow progress.
echo It does not delete Config\task.json, comments.txt, or titles.txt.
set /p CONFIRM=Type RESET to continue:

if /I not "%CONFIRM%"=="RESET" (
    echo Cancelled.
    pause
    exit /b 0
)

> "Records\state.json" echo {"likes":[],"comments":[],"createdTopics":[],"completedCourses":[]}
if exist "Records\workflow-progress.json" del /q "Records\workflow-progress.json"
echo Runtime records have been reset.
pause
