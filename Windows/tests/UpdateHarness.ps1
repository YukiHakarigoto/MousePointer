# Exercise the packaged helper without starting WinUI, registering file types or touching user data.
param([Parameter(Mandatory)][string]$Helper)
$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) ('Pointer-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $root | Out-Null
try {
    Copy-Item $Helper "$root\MousePointer.Update.exe"
    @'
using System;
using System.IO;
using System.Diagnostics;
using System.Threading;
class Harness {
    static int Main(string[] args) {
        var here = AppDomain.CurrentDomain.BaseDirectory;
        if (args.Length == 1) {
            var worker = Path.GetFullPath(Path.Combine(here, @"..\MousePointer.Update.exe"));
            using (var ready = new EventWaitHandle(false, EventResetMode.ManualReset, "MousePointer-Prepared-" + args[0])) {
                var start = new ProcessStartInfo(worker, Process.GetCurrentProcess().Id + " " + args[0]);
                start.UseShellExecute = false;
                start.WorkingDirectory = Path.GetDirectoryName(worker);
                var helper = Process.Start(start);
                File.WriteAllText(Path.Combine(start.WorkingDirectory, "worker.pid"), helper.Id.ToString());
                return ready.WaitOne(30000) ? 0 : 1;
            }
        }
        var scenario = File.ReadAllText(Path.Combine(here,"case.txt"));
        if (Environment.GetEnvironmentVariable("MOUSEPOINTER_UPDATE_FAILED") == "1") {
            File.WriteAllText(Path.Combine(here, "..", "rollback.txt"), scenario);
            return 0;
        }
        if (scenario == "exit") return 4;
        if (scenario == "hang") { Thread.Sleep(60000); return 0; }
        var id = Environment.GetEnvironmentVariable("MOUSEPOINTER_UPDATE_START");
        using (var ev = EventWaitHandle.OpenExisting("MousePointer-Started-" + id)) ev.Set();
        Thread.Sleep(500);
        return 0;
    }
}
'@ | Set-Content "$root\Harness.cs" -Encoding ascii
    & "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe "/out:$root\MousePointer.exe" "$root\Harness.cs"
    if ($LASTEXITCODE) { throw 'Fixture compilation failed' }
    foreach ($case in 'success','exit','hang') {
        $id = [guid]::NewGuid().ToString('N')
        $target = "$root\$case"
        foreach ($folder in $target,"$target.new-$id") {
            New-Item -ItemType Directory $folder | Out-Null
            Copy-Item "$root\MousePointer.exe" $folder
            [IO.File]::WriteAllText("$folder\case.txt", $(if ($folder -eq $target) { 'original' } else { $case }))
            [IO.File]::WriteAllLines("$folder\MousePointer.files", [string[]]@('MousePointer.exe','case.txt'))
        }
        Remove-Item "$root\rollback.txt" -ErrorAction SilentlyContinue
        $proc = Start-Process "$target\MousePointer.exe" -ArgumentList $id -WorkingDirectory $root -PassThru
        if (!$proc.WaitForExit(40000) -or $proc.ExitCode -ne 0) { throw "Parent handshake failed: $case" }
        $worker = Get-Process -Id ([int](Get-Content "$root\worker.pid")) -ErrorAction SilentlyContinue
        if ($worker -and !$worker.WaitForExit(75000)) { throw "Worker stuck: $case" }
        Start-Sleep -Seconds 2
        $result = Get-Content "$target\case.txt"
        if ($case -eq 'success') {
            if ($result -ne 'success' -or !(Test-Path "$target.previous-$id\case.txt")) { throw 'Not installed' }
        } elseif ($result -ne 'original' -or (Get-Content "$root\rollback.txt") -ne 'original') {
            throw "Rollback failed: $case"
        }
        Write-Host "$case passed"
    }
} finally {
    Remove-Item -LiteralPath $root -Recurse -Force
}
