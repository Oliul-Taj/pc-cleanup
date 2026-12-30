<#
  build-exe.ps1 - build a single, dependency-free cleanup.exe on your own PC.

  Usage (from this folder, in PowerShell - no admin needed):
      powershell -ExecutionPolicy Bypass -File .\build-exe.ps1
      powershell -ExecutionPolicy Bypass -File .\build-exe.ps1 -Output C:\Tools\cleanup.exe -Version 2.0.0

  What it does:
    * Compiles a tiny native launcher with the C# compiler (csc.exe) that ships with
      Windows (.NET Framework 4.x) - nothing to download or install.
    * Embeds cleanup-core.ps1 inside the exe. At run time the launcher unpacks it to
      %LOCALAPPDATA%\cleanup\ and runs it with Windows PowerShell, passing ALL arguments
      through unchanged:   cleanup.exe -DryRun | -User | -All [-NoPrompt] [-NoChart] ...
    * If csc.exe is not found it falls back to the 'ps2exe' PowerShell module
      (installed for the current user only, from the PowerShell Gallery).

  Extra exe switch:  cleanup.exe --version   (prints the version, does not start the cleaner)
#>
param(
  [string]$Output  = (Join-Path $PSScriptRoot 'dist\cleanup.exe'),
  [string]$Version = '2.3.0',
  [string]$Icon    = ''
)
$ErrorActionPreference = 'Stop'
$Core = Join-Path $PSScriptRoot 'cleanup-core.ps1'
if (-not (Test-Path -LiteralPath $Core)) { throw "cleanup-core.ps1 not found next to build-exe.ps1 ($Core)" }
if ($Version -notmatch '^\d+(\.\d+){1,3}$') { throw "Version must look like 2.0.0 (got '$Version')" }
$ver4 = (($Version.Split('.') + '0','0','0','0')[0..3]) -join '.'

# 1) refuse to build a broken script
$errs = $null; $null = [System.Management.Automation.Language.Parser]::ParseFile($Core, [ref]$null, [ref]$errs)
if ($errs -and $errs.Count) { $errs | ForEach-Object { Write-Host $_.Message -ForegroundColor Red }; throw 'cleanup-core.ps1 has syntax errors - not building.' }

$outDir = Split-Path -Parent $Output
if ($outDir -and -not (Test-Path -LiteralPath $outDir)) { New-Item -ItemType Directory -Path $outDir -Force | Out-Null }
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('cleanup-build-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp | Out-Null
try {
  # embedded copy gets a UTF-8 BOM so Windows PowerShell 5.1 always reads it correctly
  $coreCopy = Join-Path $tmp 'cleanup-core.ps1'
  $text = [IO.File]::ReadAllText($Core)
  # v2.1: the tracking module is appended, so cleanup.exe also supports -Tracking
  $Trk = Join-Path $PSScriptRoot 'tracking-cleanup.ps1'
  if (Test-Path -LiteralPath $Trk) {
    $terr = $null; $null = [System.Management.Automation.Language.Parser]::ParseFile($Trk, [ref]$null, [ref]$terr)
    if ($terr -and $terr.Count) { $terr | ForEach-Object { Write-Host $_.Message -ForegroundColor Red }; throw 'tracking-cleanup.ps1 has syntax errors - not building.' }
    $text = $text + "`r`n" + [IO.File]::ReadAllText($Trk) }
  # v2.2: the protection module is appended, so cleanup.exe also supports -Protect
  $Prt = Join-Path $PSScriptRoot 'protect-cleanup.ps1'
  if (Test-Path -LiteralPath $Prt) {
    $perr = $null; $null = [System.Management.Automation.Language.Parser]::ParseFile($Prt, [ref]$null, [ref]$perr)
    if ($perr -and $perr.Count) { $perr | ForEach-Object { Write-Host $_.Message -ForegroundColor Red }; throw 'protect-cleanup.ps1 has syntax errors - not building.' }
    $text = $text + "`r`n" + [IO.File]::ReadAllText($Prt) }
  [IO.File]::WriteAllText($coreCopy, $text, (New-Object Text.UTF8Encoding($true)))

  # 2) launcher source (C# 5 compatible, so it builds with the csc.exe inside Windows)
  $src = @'
using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;

[assembly: AssemblyTitle("cleanup")]
[assembly: AssemblyProduct("cleanup - free, open-source cleaner")]
[assembly: AssemblyDescription("Safe disk cleanup for Windows (launcher for cleanup-core.ps1)")]
[assembly: AssemblyVersion("__VER4__")]
[assembly: AssemblyFileVersion("__VER4__")]

static class Program
{
    const string Version = "__VERSION__";

    [DllImport("kernel32.dll")]
    static extern uint GetConsoleProcessList(uint[] processList, uint processCount);

    // Quote one argument following the Windows command-line rules (CommandLineToArgvW)
    static string Quote(string a)
    {
        if (a.Length > 0 && a.IndexOfAny(new char[] { ' ', '\t', '\n', '\v', '"' }) < 0) return a;
        StringBuilder sb = new StringBuilder("\"");
        int bs = 0;
        foreach (char c in a)
        {
            if (c == '\\') { bs++; }
            else if (c == '"') { sb.Append('\\', bs * 2 + 1); sb.Append('"'); bs = 0; }
            else { sb.Append('\\', bs); bs = 0; sb.Append(c); }
        }
        sb.Append('\\', bs * 2);
        sb.Append('"');
        return sb.ToString();
    }

    static string Extract()
    {
        byte[] data;
        using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream("cleanup-core.ps1"))
        {
            if (s == null) throw new InvalidOperationException("embedded script missing");
            using (MemoryStream ms = new MemoryStream()) { s.CopyTo(ms); data = ms.ToArray(); }
        }
        string hash;
        using (SHA256 sha = SHA256.Create())
        {
            byte[] h = sha.ComputeHash(data);
            hash = BitConverter.ToString(h).Replace("-", "").Substring(0, 12).ToLowerInvariant();
        }
        string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "cleanup");
        Directory.CreateDirectory(dir);
        string path = Path.Combine(dir, "cleanup-core-" + hash + ".ps1");
        if (!File.Exists(path) || new FileInfo(path).Length != data.Length)
        {
            string tmp = path + "." + Process.GetCurrentProcess().Id + ".tmp";
            File.WriteAllBytes(tmp, data);
            if (File.Exists(path)) File.Delete(path);
            File.Move(tmp, path);
        }
        return path;
    }

    static bool StartedFromExplorer()
    {
        try { return GetConsoleProcessList(new uint[4], 4) <= 1; } catch { return false; }
    }

    static int Main(string[] args)
    {
        if (args.Length == 1 && (args[0] == "--version" || args[0] == "-version" || args[0] == "-Version"))
        {
            Console.WriteLine("cleanup " + Version);
            return 0;
        }
        string script;
        try { script = Extract(); }
        catch (Exception e) { Console.Error.WriteLine("cleanup: cannot unpack the script: " + e.Message); return 1; }

        ProcessStartInfo psi = new ProcessStartInfo();
        string winDir = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
        string sysNativePs = Path.Combine(winDir, @"sysnative\WindowsPowerShell\v1.0\powershell.exe");
        string sys32Ps = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
        if (Environment.Is64BitOperatingSystem && !Environment.Is64BitProcess && File.Exists(sysNativePs))
            psi.FileName = sysNativePs;
        else if (File.Exists(sys32Ps))
            psi.FileName = sys32Ps;
        else
            psi.FileName = "powershell.exe";
        StringBuilder a = new StringBuilder("-NoProfile -ExecutionPolicy Bypass -File " + Quote(script));
        foreach (string x in args) a.Append(' ').Append(Quote(x));
        psi.Arguments = a.ToString();
        psi.UseShellExecute = false;

        int code;
        try { using (Process p = Process.Start(psi)) { p.WaitForExit(); code = p.ExitCode; } }
        catch (Exception e) { Console.Error.WriteLine("cleanup: cannot start PowerShell: " + e.Message); return 1; }

        if (args.Length == 0 && StartedFromExplorer())   // double-clicked: keep the window open
        {
            Console.WriteLine();
            Console.Write("Press any key to close...");
            try { Console.ReadKey(true); } catch { }
        }
        return code;
    }
}
'@
  $src = $src.Replace('__VER4__', $ver4).Replace('__VERSION__', $Version)
  $csFile = Join-Path $tmp 'launcher.cs'
  [IO.File]::WriteAllText($csFile, $src, (New-Object Text.UTF8Encoding($false)))

  # 3) compile with the 64-bit csc.exe that ships with Windows (AnyCPU, not 32-bit preferred)
  $csc = @("$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe",
           (Join-Path ([Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()) 'csc.exe'),
           "$env:WINDIR\Microsoft.NET\Framework\v4.0.30319\csc.exe") |
         Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1
  if (Test-Path -LiteralPath $Output) { Remove-Item -LiteralPath $Output -Force }
  if ($csc) {
    Write-Host "Compiling with $csc ..." -ForegroundColor Cyan
    $cargs = @('/nologo', '/target:exe', '/platform:anycpu', '/optimize+', "/out:$Output", "/resource:$coreCopy,cleanup-core.ps1")
    if ($Icon) { $cargs += "/win32icon:$Icon" }
    $cargs += $csFile
    & $csc @cargs
    if ($LASTEXITCODE -ne 0) { throw "csc.exe failed (exit code $LASTEXITCODE)" }
  } else {
    Write-Host 'csc.exe not found - falling back to the ps2exe module ...' -ForegroundColor Yellow
    if (-not (Get-Module -ListAvailable -Name ps2exe)) { Install-Module ps2exe -Scope CurrentUser -Force -ErrorAction Stop }
    Import-Module ps2exe
    $p = @{ inputFile = $coreCopy; outputFile = $Output; noConfigFile = $true; title = 'cleanup'; version = $ver4 }
    if ($Icon) { $p.iconFile = $Icon }
    Invoke-ps2exe @p | Out-Null
  }
  if (-not (Test-Path -LiteralPath $Output)) { throw 'Build finished but the exe was not created.' }
  $hash = (Get-FileHash -LiteralPath $Output -Algorithm SHA256).Hash.ToLower()
  Write-Host ''
  Write-Host "Built: $Output" -ForegroundColor Green
  Write-Host ("Size:  {0:N0} KB   SHA-256: {1}" -f ((Get-Item -LiteralPath $Output).Length / 1KB), $hash)
  Write-Host 'Try:   cleanup.exe -DryRun'
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
