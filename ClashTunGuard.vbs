Option Explicit
Dim sh, fs, folder, guard, ps, q, rc
Set sh = CreateObject("WScript.Shell")
Set fs = CreateObject("Scripting.FileSystemObject")
folder = fs.GetParentFolderName(WScript.ScriptFullName)
guard = fs.BuildPath(folder, "Run-Quiet.ps1")
ps = sh.ExpandEnvironmentStrings("%SystemRoot%") & "\System32\WindowsPowerShell\v1.0\powershell.exe"
q = Chr(34)
rc = sh.Run(q & ps & q & " -NoProfile -NonInteractive -WindowStyle Hidden -File " & q & guard & q, 0, True)
WScript.Quit rc
