using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Net;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using System.Management.Automation;
using System.Management.Automation.Runspaces;

namespace NSCloudDrive.Launcher
{
    static class Program
    {
        [DllImport("user32.dll", EntryPoint = "FindWindowW", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr FindWindow(string lpClassName, string lpWindowName);

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool SetForegroundWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool ShowWindowAsync(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool IsIconic(IntPtr hWnd);

        [DllImport("shell32.dll", SetLastError = true)]
        private static extern void SetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] string AppID);

        [DllImport("psapi.dll")]
        internal static extern int EmptyWorkingSet(IntPtr hwProc);

        private const int SW_RESTORE = 9;
        private const int SW_SHOW = 5;
        private const string AppUserModelId = "NSCloud.NSCloudDrive";
        internal const string LegacyAppMutexName = "Local\\NSCloudDrive_AppMutex";
        internal const string DaemonMutexName = "Local\\NSCloudDrive_DaemonMutex";
        internal const string UiMutexName = "Local\\NSCloudDrive_UiMutex";
        internal const string RestoreEventName = "Local\\NSCloudDrive_RestoreWindow_Event";
        internal const string DaemonOpenUiEventName = "Local\\NSCloudDrive_DaemonOpenUi_Event";
        internal const string DaemonReadyEventName = "Local\\NSCloudDrive_DaemonReady_Event";
        internal const string DaemonExitEventName = "Local\\NSCloudDrive_DaemonExit_Event";
        internal const string WindowTitle = "NS Cloud Drive - Developed by NABORAJ SARKAR";

        static Program()
        {
            AppDomain.CurrentDomain.AssemblyResolve += (sender, args) =>
            {
                try
                {
                    string asmName = new AssemblyName(args.Name).Name;
                    string simpleName = asmName + ".dll";
                    string psDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "System32\\WindowsPowerShell\\v1.0");
                    string candidate = Path.Combine(psDir, simpleName);
                    if (File.Exists(candidate))
                    {
                        return Assembly.LoadFrom(candidate);
                    }

                    string gacBase = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "Microsoft.NET\\assembly\\GAC_MSIL", asmName);
                    if (Directory.Exists(gacBase))
                    {
                        string[] files = Directory.GetFiles(gacBase, "*.dll", SearchOption.AllDirectories);
                        if (files.Length > 0)
                        {
                            return Assembly.LoadFrom(files[0]);
                        }
                    }
                }
                catch { }
                return null;
            };
        }

        [STAThread]
        static int Main(string[] args)
        {
            try
            {
                SetCurrentProcessExplicitAppUserModelID(AppUserModelId);
            }
            catch { }

            string baseDir = AppDomain.CurrentDomain.BaseDirectory;
            string scriptPath = ResolveMainScriptPath(baseDir);

            bool modeDaemon = HasFlag(args, "--daemon");
            bool modeUi = HasFlag(args, "--ui");
            bool modeBootstrapMinimized = HasFlag(args, "--bootstrap-minimized");
            bool modeRecoverMounts = HasFlag(args, "--recover-mounts");
            bool modeStopMounts = HasFlag(args, "--stop-mounts");
            bool isMinimized = HasFlag(args, "-Minimized") || HasFlag(args, "/Minimized") || HasFlag(args, "--minimized");

            // Headless mount recovery invoked by daemon watchdog
            if (modeRecoverMounts)
            {
                return PowerShellHost.RunRecoverMounts(baseDir);
            }

            // Headless unmount/cleanup invoked on daemon exit
            if (modeStopMounts)
            {
                return PowerShellHost.RunStopMounts(baseDir);
            }

            // Headless / minimized startup mount bootstrap
            if (modeBootstrapMinimized && !modeDaemon)
            {
                if (string.IsNullOrEmpty(scriptPath))
                {
                    return 1;
                }
                return PowerShellHost.RunUi(scriptPath, baseDir, new[] { "-Minimized", "-DaemonControlled" });
            }

            // On-demand WPF/PowerShell UI mode (spawned by daemon or explicit --ui)
            if (modeUi)
            {
                if (string.IsNullOrEmpty(scriptPath))
                {
                    ShowMissingScriptError(baseDir);
                    return 1;
                }
                int uiExitCode = RunSingleUiInstance(scriptPath, baseDir, args);
                Environment.Exit(uiExitCode);
                return uiExitCode;
            }

            // Pure C# 24/7 Tray + Watchdog + Webhook Daemon mode
            if (modeDaemon)
            {
                bool openUiOnStart = HasFlag(args, "--open-ui");
                bool bootstrapOnStart = modeBootstrapMinimized;
                bool enableWebhook = !HasFlag(args, "--no-webhook");
                bool enableWatchdog = !HasFlag(args, "--no-watchdog");
                return DaemonHost.Run(baseDir, openUiOnStart, bootstrapOnStart, enableWebhook, enableWatchdog);
            }

            // Standard user entry point:
            // 1. If a standalone PowerShell instance holds LegacyAppMutex without DaemonMutex, activate it.
            // 2. If DaemonMutex is already held, signal daemon to open/focus UI (unless -Minimized).
            // 3. Otherwise, start background --daemon (--open-ui or --bootstrap-minimized) and exit.
            if (IsMutexHeld(DaemonMutexName))
            {
                if (!isMinimized)
                {
                    SignalDaemonOpenUi();
                }
                return 0;
            }

            if (IsMutexHeld(LegacyAppMutexName))
            {
                if (!isMinimized)
                {
                    ActivateExistingWindow();
                }
                return 0;
            }

            if (StartDetachedDaemon(isMinimized))
            {
                return 0;
            }

            // Fallback: if spawning --daemon fails, run in-process/out-of-process directly
            if (string.IsNullOrEmpty(scriptPath))
            {
                ShowMissingScriptError(baseDir);
                return 1;
            }
            return RunLegacyFallback(scriptPath, baseDir, args);
        }

        private static bool HasFlag(string[] args, string flag)
        {
            if (args == null) return false;
            for (int i = 0; i < args.Length; i++)
            {
                if (string.Equals(args[i], flag, StringComparison.OrdinalIgnoreCase))
                {
                    return true;
                }
            }
            return false;
        }

        internal static string GetLocalAppDataRoot()
        {
            string envLocal = Environment.GetEnvironmentVariable("LOCALAPPDATA");
            if (!string.IsNullOrWhiteSpace(envLocal))
            {
                return envLocal;
            }
            return Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        }

        internal static string ResolveMainScriptPath(string baseDir)
        {
            string scriptPath = Path.Combine(baseDir, "src", "NSCloudDrive.ps1");
            if (File.Exists(scriptPath))
            {
                return scriptPath;
            }
            string fallback = Path.Combine(baseDir, "NSCloudDrive.ps1");
            if (File.Exists(fallback))
            {
                return fallback;
            }
            return null;
        }

        private static void ShowMissingScriptError(string baseDir)
        {
            string expected = Path.Combine(baseDir, "src", "NSCloudDrive.ps1");
            MessageBox.Show(
                string.Format("Could not find application script at:\n{0}\n\nPlease ensure the application files are intact.", expected),
                "NS Cloud Drive - Error",
                MessageBoxButtons.OK,
                MessageBoxIcon.Error);
        }

        internal static bool IsMutexHeld(string mutexName)
        {
            try
            {
                Mutex existing;
                if (Mutex.TryOpenExisting(mutexName, out existing))
                {
                    existing.Close();
                    return true;
                }
            }
            catch { }
            return false;
        }

        private static bool StartDetachedDaemon(bool minimized)
        {
            try
            {
                string exePath = Process.GetCurrentProcess().MainModule.FileName;
                if (string.IsNullOrEmpty(exePath) || !File.Exists(exePath))
                {
                    return false;
                }

                EventWaitHandle readyEvent = null;
                try
                {
                    readyEvent = new EventWaitHandle(false, EventResetMode.ManualReset, DaemonReadyEventName);
                    readyEvent.Reset();
                }
                catch { }

                try
                {
                    ProcessStartInfo psi = new ProcessStartInfo();
                    psi.FileName = exePath;
                    psi.Arguments = minimized ? "--daemon --bootstrap-minimized" : "--daemon --open-ui";
                    psi.WorkingDirectory = AppDomain.CurrentDomain.BaseDirectory;
                    psi.UseShellExecute = false;
                    psi.CreateNoWindow = true;
                    psi.WindowStyle = ProcessWindowStyle.Hidden;

                    Process proc = Process.Start(psi);
                    if (proc == null)
                    {
                        return false;
                    }

                    if (readyEvent != null)
                    {
                        readyEvent.WaitOne(3500);
                    }
                    else
                    {
                        Thread.Sleep(300);
                    }
                    return true;
                }
                finally
                {
                    if (readyEvent != null)
                    {
                        try { readyEvent.Close(); } catch { }
                    }
                }
            }
            catch (Exception ex)
            {
                AppendLauncherLog("StartDetachedDaemon Exception: " + ex.ToString());
                return false;
            }
        }

        private static void SignalDaemonOpenUi()
        {
            try
            {
                using (EventWaitHandle openEvent = EventWaitHandle.OpenExisting(DaemonOpenUiEventName))
                {
                    openEvent.Set();
                }
            }
            catch
            {
                ActivateExistingWindow();
            }
        }

        private static int RunSingleUiInstance(string scriptPath, string baseDir, string[] rawArgs)
        {
            bool createdNew = false;
            Mutex uiMutex = null;
            try
            {
                uiMutex = new Mutex(true, UiMutexName, out createdNew);
            }
            catch (AbandonedMutexException)
            {
                createdNew = true;
            }
            catch
            {
                createdNew = true;
            }

            if (!createdNew)
            {
                ActivateExistingWindow();
                if (uiMutex != null)
                {
                    try { uiMutex.Close(); } catch { }
                }
                return 0;
            }

            try
            {
                List<string> uiArgs = new List<string>();
                if (rawArgs != null)
                {
                    for (int i = 0; i < rawArgs.Length; i++)
                    {
                        string a = rawArgs[i];
                        if (string.Equals(a, "--ui", StringComparison.OrdinalIgnoreCase)) continue;
                        uiArgs.Add(a);
                    }
                }
                if (!HasFlag(uiArgs.ToArray(), "-DaemonControlled"))
                {
                    uiArgs.Add("-DaemonControlled");
                }
                return PowerShellHost.RunUi(scriptPath, baseDir, uiArgs.ToArray());
            }
            finally
            {
                if (uiMutex != null)
                {
                    try { uiMutex.ReleaseMutex(); } catch { }
                    try { uiMutex.Close(); } catch { }
                }
            }
        }

        private static int RunLegacyFallback(string scriptPath, string baseDir, string[] args)
        {
            bool createdNew = false;
            Mutex appMutex = null;
            try
            {
                appMutex = new Mutex(true, LegacyAppMutexName, out createdNew);
            }
            catch (AbandonedMutexException)
            {
                createdNew = true;
            }
            catch
            {
                createdNew = true;
            }

            if (!createdNew)
            {
                ActivateExistingWindow();
                if (appMutex != null) appMutex.Close();
                return 0;
            }

            try
            {
                return PowerShellHost.RunUi(scriptPath, baseDir, args);
            }
            catch (Exception ex)
            {
                AppendLauncherLog("Fallback InProcess Exception: " + ex.ToString());
                if (appMutex != null)
                {
                    try { appMutex.ReleaseMutex(); } catch { }
                    appMutex.Close();
                    appMutex = null;
                }
                return RunOutOfProcess(scriptPath, baseDir, args);
            }
            finally
            {
                if (appMutex != null)
                {
                    try { appMutex.ReleaseMutex(); } catch { }
                    appMutex.Close();
                }
            }
        }

        internal static int RunOutOfProcess(string scriptPath, string baseDir, string[] args)
        {
            string systemRoot = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
            string psExe = Path.Combine(systemRoot, "System32", "WindowsPowerShell", "v1.0", "powershell.exe");
            if (!File.Exists(psExe)) psExe = "powershell.exe";

            StringBuilder argBuilder = new StringBuilder();
            argBuilder.Append("-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File \"");
            argBuilder.Append(scriptPath);
            argBuilder.Append("\" -FromLauncher");

            if (args != null && args.Length > 0)
            {
                for (int i = 0; i < args.Length; i++)
                {
                    string a = args[i];
                    if (!string.IsNullOrEmpty(a))
                    {
                        argBuilder.Append(" ");
                        if (a.Contains(" ") || a.Contains("\""))
                        {
                            argBuilder.Append("\"");
                            argBuilder.Append(a.Replace("\"", "\\\""));
                            argBuilder.Append("\"");
                        }
                        else
                        {
                            argBuilder.Append(a);
                        }
                    }
                }
            }

            ProcessStartInfo psi = new ProcessStartInfo();
            psi.FileName = psExe;
            psi.Arguments = argBuilder.ToString();
            psi.WorkingDirectory = baseDir;
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.WindowStyle = ProcessWindowStyle.Hidden;

            using (Process childProcess = Process.Start(psi))
            {
                if (childProcess == null) return 1;
                try { EmptyWorkingSet(Process.GetCurrentProcess().Handle); } catch { }
                childProcess.WaitForExit();
                return childProcess.ExitCode;
            }
        }

        internal static void ActivateExistingWindow()
        {
            TryActivateExistingWindow(8);
        }

        internal static bool TryActivateExistingWindow(int maxWindowWaitAttempts)
        {
            bool restoreSignaled = false;
            try
            {
                using (EventWaitHandle restoreEvent = EventWaitHandle.OpenExisting(RestoreEventName))
                {
                    restoreEvent.Set();
                    restoreSignaled = true;
                }
            }
            catch { }

            IntPtr hWnd = IntPtr.Zero;
            try
            {
                int currentPid = Process.GetCurrentProcess().Id;
                int attempts = Math.Max(1, maxWindowWaitAttempts);

                for (int attempt = 0; attempt < attempts; attempt++)
                {
                    hWnd = FindWindow(null, WindowTitle);
                    if (hWnd != IntPtr.Zero) break;

                    Process[] procs = Process.GetProcessesByName("NSCloudDrive");
                    foreach (Process p in procs)
                    {
                        try
                        {
                            if (p.Id != currentPid && p.MainWindowHandle != IntPtr.Zero)
                            {
                                hWnd = p.MainWindowHandle;
                                break;
                            }
                        }
                        finally
                        {
                            p.Dispose();
                        }
                    }
                    if (hWnd != IntPtr.Zero) break;
                    Thread.Sleep(100);
                }

                if (hWnd != IntPtr.Zero)
                {
                    if (IsIconic(hWnd))
                    {
                        ShowWindowAsync(hWnd, SW_RESTORE);
                    }
                    else
                    {
                        ShowWindowAsync(hWnd, SW_SHOW);
                    }
                    SetForegroundWindow(hWnd);
                }
            }
            catch { }

            return restoreSignaled || hWnd != IntPtr.Zero;
        }

        internal static void AppendLauncherLog(string message)
        {
            try
            {
                string logDir = Path.Combine(GetLocalAppDataRoot(), "NSCloudDrive", "logs");
                if (!Directory.Exists(logDir)) Directory.CreateDirectory(logDir);
                File.AppendAllText(
                    Path.Combine(logDir, "launcher-error.log"),
                    DateTime.UtcNow.ToString("o") + " " + message + Environment.NewLine,
                    Encoding.UTF8);
            }
            catch { }
        }
    }

    // Isolated PowerShell runtime host: NEVER touched by the 24/7 daemon process so
    // System.Management.Automation.dll is never loaded into the daemon's memory space.
    internal static class PowerShellHost
    {
        public static int RunUi(string scriptPath, string baseDir, string[] args)
        {
            try
            {
                return RunUiInProcess(scriptPath, args);
            }
            catch (Exception ex)
            {
                Program.AppendLauncherLog("[UI InProcess Exception]: " + ex.ToString());
                return Program.RunOutOfProcess(scriptPath, baseDir, args);
            }
        }

        private static void DisposeRunspaceWithTimeout(PowerShell ps, Runspace rs, int timeoutMs)
        {
            if (ps == null && rs == null) return;
            Thread cleanupThread = new Thread(() =>
            {
                if (ps != null)
                {
                    try { ps.Dispose(); } catch { }
                }
                if (rs != null)
                {
                    try { rs.Close(); } catch { }
                    try { rs.Dispose(); } catch { }
                }
            })
            {
                IsBackground = true,
                Name = "NSCloudDrive.RunspaceCleanup"
            };
            cleanupThread.Start();
            cleanupThread.Join(timeoutMs);
        }

        private static int RunUiInProcess(string scriptPath, string[] args)
        {
            InitialSessionState initial = InitialSessionState.CreateDefault();
            initial.ApartmentState = ApartmentState.STA;
            initial.ThreadOptions = PSThreadOptions.ReuseThread;
            initial.ExecutionPolicy = Microsoft.PowerShell.ExecutionPolicy.Bypass;

            Runspace rs = null;
            PowerShell ps = null;
            try
            {
                rs = RunspaceFactory.CreateRunspace(initial);
                rs.Open();
                ps = PowerShell.Create();
                ps.Runspace = rs;
                ps.AddCommand(scriptPath);
                ps.AddParameter("FromLauncher", true);

                if (args != null && args.Length > 0)
                {
                    for (int i = 0; i < args.Length; i++)
                    {
                        string a = args[i];
                        if (string.IsNullOrWhiteSpace(a)) continue;
                        if (string.Equals(a, "-FromLauncher", StringComparison.OrdinalIgnoreCase)) continue;
                        if (string.Equals(a, "-Minimized", StringComparison.OrdinalIgnoreCase) ||
                            string.Equals(a, "/Minimized", StringComparison.OrdinalIgnoreCase))
                        {
                            ps.AddParameter("Minimized", true);
                        }
                        else if (string.Equals(a, "-DaemonControlled", StringComparison.OrdinalIgnoreCase))
                        {
                            ps.AddParameter("DaemonControlled", true);
                        }
                        else if (a.StartsWith("-") || a.StartsWith("/"))
                        {
                            string paramName = a.TrimStart('-', '/');
                            if (i + 1 < args.Length && !args[i + 1].StartsWith("-"))
                            {
                                ps.AddParameter(paramName, args[i + 1]);
                                i++;
                            }
                            else
                            {
                                ps.AddParameter(paramName, true);
                            }
                        }
                        else
                        {
                            ps.AddArgument(a);
                        }
                    }
                }

                ps.Invoke();

                if (ps.HadErrors && ps.Streams.Error.Count > 0)
                {
                    StringBuilder sb = new StringBuilder();
                    foreach (var err in ps.Streams.Error)
                    {
                        sb.AppendLine(err.ToString());
                    }
                    Program.AppendLauncherLog("[UI PowerShell Errors]: " + sb.ToString());
                    throw new InvalidOperationException("In-process PowerShell script execution reported errors: " + sb.ToString());
                }

                return 0;
            }
            finally
            {
                DisposeRunspaceWithTimeout(ps, rs, 1500);
            }
        }

        public static int RunRecoverMounts(string baseDir)
        {
            try
            {
                InitialSessionState initial = InitialSessionState.CreateDefault();
                initial.ApartmentState = ApartmentState.MTA;
                initial.ThreadOptions = PSThreadOptions.ReuseThread;
                initial.ExecutionPolicy = Microsoft.PowerShell.ExecutionPolicy.Bypass;

                using (Runspace rs = RunspaceFactory.CreateRunspace(initial))
                {
                    rs.Open();
                    using (PowerShell ps = PowerShell.Create())
                    {
                        ps.Runspace = rs;
                        ps.AddScript(@"
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$srcDir = Join-Path $RootDir 'src'
. (Join-Path $srcDir 'models\ConnectionState.ps1')
. (Join-Path $srcDir 'services\SettingsManager.ps1')
. (Join-Path $srcDir 'providers\ProviderContract.ps1')
. (Join-Path $srcDir 'providers\GoogleDriveProvider.ps1')
. (Join-Path $srcDir 'providers\TeraBoxProvider.ps1')
. (Join-Path $srcDir 'providers\VpsProvider.ps1')
. (Join-Path $srcDir 'providers\ProtonDriveProvider.ps1')
. (Join-Path $srcDir 'providers\MegaProvider.ps1')
. (Join-Path $srcDir 'providers\S3Provider.ps1')
. (Join-Path $srcDir 'services\TeraBoxBridgeManager.ps1')
. (Join-Path $srcDir 'services\VirtualDriveManager.ps1')

$preSess = Get-SharedRcdSessionState -IncludeStopped
$preMounts = if ($preSess -and $preSess.ContainsKey('Mounts') -and $preSess['Mounts'] -is [System.Collections.IDictionary]) { $preSess['Mounts'] } else { @{} }

$res = Restore-VirtualDriveSharedDaemonMounts -TimeoutSeconds 90

# Ensure TeraBox bridge tenants are alive if TeraBox mounts exist (even if rcd stayed alive)
foreach ($mk in @($preMounts.Keys)) {
    $m = $preMounts[$mk]
    if (-not ($m -is [System.Collections.IDictionary])) { continue }
    $provId = ([string]$m['ProviderId']).ToLowerInvariant()
    $accId = [string]$m['AccountId']
    if ($provId -eq 'terabox') {
        try {
            $tbStatus = Get-TeraBoxBridgeStatus -AccountId $accId
            if (-not ($tbStatus -is [System.Collections.IDictionary] -and [bool]$tbStatus['Success'])) {
                [void](Start-TeraBoxBridge -AccountId $accId)
            }
        } catch { }
    }
}

# Retry any non-gdrive mounts if Restore-VirtualDriveSharedDaemonMounts lacked provider env vars
if ($res -and [int]$res.FailedCount -gt 0) {
    foreach ($fail in @($res.FailedMounts)) {
        $fKey = [string]$fail.MountKey
        if (-not $preMounts.ContainsKey($fKey)) { continue }
        $spec = $preMounts[$fKey]
        $provId = ([string]$spec['ProviderId']).ToLowerInvariant()
        $accId = [string]$spec['AccountId']
        $remName = if ($spec['RemoteName']) { [string]$spec['RemoteName'] } else { $fKey }
        $dl = [string]$spec['DriveLetter']
        $vol = [string]$spec['VolumeLabel']
        $cacheDir = [string]$spec['CacheDirectory']
        $ro = [bool]$spec['ReadOnly']
        $maxGb = if ($spec['CacheMaxGigabytes']) { [int]$spec['CacheMaxGigabytes'] } else { 20 }
        $bw = [string]$spec['InitialBwLimit']
        $envVars = @{}
        if ($provId -eq 'terabox') {
            $envVars = Get-TeraBoxRcloneEnvironment -AccountId $accId
        } elseif ($provId -in @('vps', 'proton', 'mega', 's3')) {
            $envVars = Get-CloudProviderRcloneEnvironment -ProviderId $provId -AccountId $accId -RemoteName $remName
        }
        if ($envVars.Count -gt 0 -or $provId -eq 'terabox') {
            try {
                [void](Start-VirtualDriveMount -RemoteName $remName -ProviderId $provId -AccountId $accId -DriveLetter $dl -VolumeLabel $vol -CacheDirectory $cacheDir -EnvironmentVariables $envVars -ReadOnly:$ro -CacheMaxGigabytes $maxGb -InitialBwLimit $bw -TimeoutSeconds 90)
            } catch { }
        }
    }
}
");
                        ps.AddParameter("RootDir", baseDir);
                        ps.Invoke();
                        return ps.HadErrors ? 1 : 0;
                    }
                }
            }
            catch (Exception ex)
            {
                Program.AppendLauncherLog("[RecoverMounts Exception]: " + ex.ToString());
                return 1;
            }
        }

        public static int RunStopMounts(string baseDir)
        {
            RcdSessionState preSession = DaemonHost.ReadRcdSessionState();
            int preBridgePid = DaemonHost.GetTeraBoxBridgeDaemonPid();
            Runspace rs = null;
            PowerShell ps = null;
            try
            {
                InitialSessionState initial = InitialSessionState.CreateDefault();
                initial.ApartmentState = ApartmentState.MTA;
                initial.ThreadOptions = PSThreadOptions.ReuseThread;
                initial.ExecutionPolicy = Microsoft.PowerShell.ExecutionPolicy.Bypass;

                rs = RunspaceFactory.CreateRunspace(initial);
                rs.Open();
                ps = PowerShell.Create();
                ps.Runspace = rs;
                ps.AddScript(@"
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'SilentlyContinue'
$srcDir = Join-Path $RootDir 'src'
. (Join-Path $srcDir 'models\ConnectionState.ps1')
. (Join-Path $srcDir 'services\SettingsManager.ps1')
. (Join-Path $srcDir 'services\TeraBoxBridgeManager.ps1')
. (Join-Path $srcDir 'services\VirtualDriveManager.ps1')
. (Join-Path $srcDir 'services\ExplorerIntegration.ps1')
$cacheMgrPath = Join-Path $srcDir 'services\CacheManager.ps1'
if (Test-Path -LiteralPath $cacheMgrPath -PathType Leaf) {
    . $cacheMgrPath
}
try {
    foreach ($acc in @(Get-CloudAccounts)) {
        $l = ([string]$acc.DriveLetter).ToUpperInvariant().TrimEnd(':', '\')
        if ($l.Length -eq 1) {
            $reg = Get-NSCloudDriveExplorerIconRegistration $l
            if ($reg.IsOwned -and $reg.IconPath) {
                $raw = ([string]$reg.IconPath) -replace ',0$', ''
                Remove-NSCloudDriveExplorerIcon -DriveLetter $l -ExpectedIconPath $raw | Out-Null
            }
        }
    }
} catch { }
try { Stop-VirtualDriveMount | Out-Null } catch { }
try {
    if (Get-Command Invoke-ShutdownCacheCleanup -ErrorAction SilentlyContinue) {
        $null = Invoke-ShutdownCacheCleanup
    }
} catch { }
");
                ps.AddParameter("RootDir", baseDir);
                IAsyncResult ar = ps.BeginInvoke();
                if (ar.AsyncWaitHandle.WaitOne(7000))
                {
                    try { ps.EndInvoke(ar); } catch { }
                }
                else
                {
                    try { ps.Stop(); } catch { }
                }
                return 0;
            }
            catch (Exception ex)
            {
                Program.AppendLauncherLog("[StopMounts Exception]: " + ex.ToString());
                return 1;
            }
            finally
            {
                DisposeRunspaceWithTimeout(ps, rs, 1500);
                DaemonHost.EnsureOwnedMountsAndBridgeStopped(preSession, preBridgePid);
            }
        }
    }

    internal sealed class RcdMountEntry
    {
        public string MountKey;
        public string ProviderId;
        public string AccountId;
        public string DriveLetter;
        public string DriveRoot;
        public string Fs;
    }

    internal sealed class RcdSessionState
    {
        public int Pid;
        public int Port;
        public string User;
        public string Pass;
        public readonly List<RcdMountEntry> Mounts = new List<RcdMountEntry>();
    }

    internal static class DaemonHost
    {
        private static readonly byte[] RcdSessionEntropy = Encoding.UTF8.GetBytes("NSCloudDrive.RcdSession.v1");
        private static readonly byte[] BridgeEntropy = Encoding.UTF8.GetBytes("CloudPlayX.v1.secret");

        private static string _baseDir;
        private static string _exePath;
        private static NotifyIcon _trayIcon;
        private static ToolStripMenuItem _statusMenuItem;
        private static SynchronizationContext _uiSyncContext;
        private static readonly object _uiProcLock = new object();
        private static Process _uiProcess;
        private static volatile bool _stopping;
        private static ManualResetEvent _stopSignal;
        private static DaemonWebhookServer _webhookServer;

        private static string _lastStatusSummary = "Ready (Idle)";
        private static DateTime _lastActiveTransferUtc = DateTime.UtcNow;
        private static DateTime _lastTrimUtc = DateTime.MinValue;
        private static DateTime _lastRecoveryAttemptUtc = DateTime.MinValue;
        private static DateTime _lastCloudKeepAliveUtc = DateTime.MinValue;
        private static DateTime _lastGdriveRefreshUtc = DateTime.MinValue;
        private static int _keepAliveInFlight;
        private static int _consecutiveRecoveryFailures;

        public static int Run(string baseDir, bool openUiOnStart, bool bootstrapOnStart, bool enableWebhook, bool enableWatchdog)
        {
            _baseDir = baseDir;
            _exePath = Process.GetCurrentProcess().MainModule.FileName;

            bool createdDaemonMutex = false;
            Mutex daemonMutex = null;
            Mutex legacyMutex = null;

            try
            {
                daemonMutex = new Mutex(true, Program.DaemonMutexName, out createdDaemonMutex);
            }
            catch (AbandonedMutexException)
            {
                createdDaemonMutex = true;
            }
            catch
            {
                createdDaemonMutex = false;
            }

            if (!createdDaemonMutex)
            {
                if (openUiOnStart)
                {
                    try
                    {
                        using (EventWaitHandle openEvt = EventWaitHandle.OpenExisting(Program.DaemonOpenUiEventName))
                        {
                            openEvt.Set();
                        }
                    }
                    catch { }
                }
                if (daemonMutex != null) { try { daemonMutex.Close(); } catch { } }
                return 0;
            }

            try
            {
                bool legacyOwned = false;
                legacyMutex = new Mutex(true, Program.LegacyAppMutexName, out legacyOwned);
            }
            catch { }

            EventWaitHandle openUiEvent = null;
            EventWaitHandle exitEvent = null;
            EventWaitHandle readyEvent = null;
            RegisteredWaitHandle openUiWait = null;
            RegisteredWaitHandle exitWait = null;
            Thread watchdogThread = null;

            try
            {
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);

                _stopSignal = new ManualResetEvent(false);
                using (Form hiddenContextForm = new Form())
                {
                    // Ensure SynchronizationContext is initialized on the STA WinForms message loop thread
                    IntPtr ensureHandle = hiddenContextForm.Handle;
                    _uiSyncContext = SynchronizationContext.Current ?? new WindowsFormsSynchronizationContext();
                    SynchronizationContext.SetSynchronizationContext(_uiSyncContext);

                    CreateTrayIcon(baseDir);

                    openUiEvent = new EventWaitHandle(false, EventResetMode.AutoReset, Program.DaemonOpenUiEventName);
                    exitEvent = new EventWaitHandle(false, EventResetMode.AutoReset, Program.DaemonExitEventName);
                    readyEvent = new EventWaitHandle(false, EventResetMode.ManualReset, Program.DaemonReadyEventName);

                    openUiWait = ThreadPool.RegisterWaitForSingleObject(openUiEvent, (state, timedOut) =>
                    {
                        if (!timedOut && !_stopping)
                        {
                            OpenOrFocusUi(false);
                        }
                    }, null, -1, false);

                    exitWait = ThreadPool.RegisterWaitForSingleObject(exitEvent, (state, timedOut) =>
                    {
                        if (!timedOut && !_stopping)
                        {
                            RequestDaemonShutdown(false);
                        }
                    }, null, -1, false);

                    if (enableWebhook)
                    {
                        _webhookServer = new DaemonWebhookServer(5998, Path.Combine(Program.GetLocalAppDataRoot(), "NSCloudDrive", "state", "agent-notifications.jsonl"));
                        _webhookServer.Start(OnWebhookNotification);
                    }

                    if (enableWatchdog)
                    {
                        watchdogThread = new Thread(WatchdogLoop)
                        {
                            IsBackground = true,
                            Name = "NSCloudDrive.Watchdog"
                        };
                        watchdogThread.Start();
                    }

                    // Privacy-first anonymous usage heartbeat (opt-out via AnonymousTelemetry=false,
                    // NSCD_NO_TELEMETRY=1, or DO_NOT_TRACK=1; at most once per 24h; zero PII).
                    Thread telemetryThread = new Thread(() =>
                    {
                        while (!_stopping)
                        {
                            try { UsageTelemetryClient.SendIfDue(); } catch { }
                            try
                            {
                                if (_stopSignal == null || _stopSignal.WaitOne(TimeSpan.FromHours(24))) break;
                            }
                            catch (ObjectDisposedException)
                            {
                                break;
                            }
                        }
                    })
                    {
                        IsBackground = true,
                        Priority = ThreadPriority.BelowNormal,
                        Name = "NSCloudDrive.UsageTelemetry"
                    };
                    telemetryThread.Start();

                    // GitHub Releases background update checker (opt-out via AutoCheckUpdates=false
                    // or NSCD_NO_UPDATE_CHECK=1; checks after 10s then every 12h; one balloon per version).
                    Thread updateThread = new Thread(() =>
                    {
                        try
                        {
                            if (_stopSignal == null || _stopSignal.WaitOne(TimeSpan.FromSeconds(10))) return;
                        }
                        catch (ObjectDisposedException)
                        {
                            return;
                        }
                        while (!_stopping)
                        {
                            try
                            {
                                string newVer = UpdateCheckerClient.CheckIfDue();
                                if (!string.IsNullOrEmpty(newVer))
                                {
                                    ShowBalloon(
                                        "NS Cloud Drive Update Available",
                                        "Version v" + newVer + " is ready. Click to open NS Cloud Drive and update.",
                                        ToolTipIcon.Info,
                                        6000);
                                }
                            }
                            catch { }
                            try
                            {
                                if (_stopSignal == null || _stopSignal.WaitOne(TimeSpan.FromHours(12))) break;
                            }
                            catch (ObjectDisposedException)
                            {
                                break;
                            }
                        }
                    })
                    {
                        IsBackground = true,
                        Priority = ThreadPriority.BelowNormal,
                        Name = "NSCloudDrive.UpdateChecker"
                    };
                    updateThread.Start();

                    readyEvent.Set();

                    if (openUiOnStart)
                    {
                        OpenOrFocusUi(false);
                    }
                    else if (bootstrapOnStart)
                    {
                        OpenOrFocusUi(true);
                    }

                    // Trim initial daemon working set once startup completes
                    ThreadPool.QueueUserWorkItem(_ =>
                    {
                        Thread.Sleep(2500);
                        TrimProcessWorkingSet(Process.GetCurrentProcess());
                    });

                    Application.Run();
                }
            }
            catch (Exception ex)
            {
                Program.AppendLauncherLog("[DaemonHost Exception]: " + ex.ToString());
                return 1;
            }
            finally
            {
                _stopping = true;
                if (_stopSignal != null) { try { _stopSignal.Set(); } catch { } }
                if (openUiWait != null) { try { openUiWait.Unregister(null); } catch { } }
                if (exitWait != null) { try { exitWait.Unregister(null); } catch { } }
                if (_webhookServer != null) { try { _webhookServer.Stop(); } catch { } }
                if (watchdogThread != null && watchdogThread.IsAlive) { try { watchdogThread.Join(1500); } catch { } }
                DisposeTrayIcon();
                if (readyEvent != null) { try { readyEvent.Reset(); readyEvent.Close(); } catch { } }
                if (openUiEvent != null) { try { openUiEvent.Close(); } catch { } }
                if (exitEvent != null) { try { exitEvent.Close(); } catch { } }
                if (_stopSignal != null) { try { _stopSignal.Close(); } catch { } }
                if (legacyMutex != null) { try { legacyMutex.ReleaseMutex(); } catch { } try { legacyMutex.Close(); } catch { } }
                if (daemonMutex != null) { try { daemonMutex.ReleaseMutex(); } catch { } try { daemonMutex.Close(); } catch { } }
            }

            return 0;
        }

        private static void CreateTrayIcon(string baseDir)
        {
            Icon icon = null;
            try
            {
                string icoPath = Path.Combine(baseDir, "assets", "logos", "clouddrive.ico");
                if (File.Exists(icoPath))
                {
                    icon = new Icon(icoPath);
                }
                else if (!string.IsNullOrEmpty(_exePath) && File.Exists(_exePath))
                {
                    icon = Icon.ExtractAssociatedIcon(_exePath);
                }
            }
            catch { }
            if (icon == null) icon = SystemIcons.Application;

            ContextMenuStrip menu = new ContextMenuStrip();

            ToolStripMenuItem openItem = new ToolStripMenuItem("Open NS Cloud Drive");
            openItem.Font = new Font(openItem.Font, FontStyle.Bold);
            openItem.Click += (s, e) => OpenOrFocusUi(false);
            menu.Items.Add(openItem);

            _statusMenuItem = new ToolStripMenuItem("Status: Ready (Idle)");
            _statusMenuItem.Click += (s, e) =>
            {
                ShowBalloon("NS Cloud Drive - Status", _lastStatusSummary, ToolTipIcon.Info, 3000);
            };
            menu.Items.Add(_statusMenuItem);

            ToolStripMenuItem checkUpdateItem = new ToolStripMenuItem("Check for Updates");
            checkUpdateItem.Click += (s, e) =>
            {
                ThreadPool.QueueUserWorkItem(_ =>
                {
                    try
                    {
                        string status;
                        string foundVer = UpdateCheckerClient.CheckNow(out status);
                        if (status == "update_available" && !string.IsNullOrEmpty(foundVer))
                        {
                            ShowBalloon("NS Cloud Drive Update Available", "Version v" + foundVer + " is ready. Click to open NS Cloud Drive and update.", ToolTipIcon.Info, 6000);
                        }
                        else if (status == "up_to_date")
                        {
                            ShowBalloon("NS Cloud Drive", "You are on the latest version (v" + UpdateCheckerClient.GetAppVersion() + ").", ToolTipIcon.Info, 3500);
                        }
                        else
                        {
                            ShowBalloon("NS Cloud Drive", "Could not check for updates right now. Please try again later.", ToolTipIcon.Warning, 3500);
                        }
                    }
                    catch
                    {
                        ShowBalloon("NS Cloud Drive", "Could not check for updates right now. Please try again later.", ToolTipIcon.Warning, 3500);
                    }
                });
            };
            menu.Items.Add(checkUpdateItem);

            ToolStripMenuItem starItem = new ToolStripMenuItem("Star on GitHub");
            starItem.Click += (s, e) =>
            {
                try { Process.Start(new ProcessStartInfo("https://github.com/naborajs/CloudDrive") { UseShellExecute = true }); } catch { }
            };
            menu.Items.Add(starItem);

            menu.Items.Add(new ToolStripSeparator());

            ToolStripMenuItem exitItem = new ToolStripMenuItem("Exit NS Cloud Drive");
            exitItem.Click += (s, e) => RequestDaemonShutdown(true);
            menu.Items.Add(exitItem);

            menu.Opening += (s, e) =>
            {
                if (_statusMenuItem != null)
                {
                    _statusMenuItem.Text = "Status: " + _lastStatusSummary;
                }
            };

            _trayIcon = new NotifyIcon();
            _trayIcon.Icon = icon;
            _trayIcon.Text = "NS Cloud Drive";
            _trayIcon.ContextMenuStrip = menu;
            _trayIcon.DoubleClick += (s, e) => OpenOrFocusUi(false);
            _trayIcon.BalloonTipClicked += (s, e) => OpenOrFocusUi(false);
            _trayIcon.Visible = true;
        }

        private static void DisposeTrayIcon()
        {
            if (_trayIcon != null)
            {
                try
                {
                    _trayIcon.Visible = false;
                    if (_trayIcon.ContextMenuStrip != null)
                    {
                        _trayIcon.ContextMenuStrip.Dispose();
                    }
                    _trayIcon.Dispose();
                }
                catch { }
                _trayIcon = null;
            }
        }

        private static void ShowBalloon(string title, string text, ToolTipIcon icon, int timeoutMs)
        {
            SynchronizationContext ctx = _uiSyncContext;
            if (ctx == null || _trayIcon == null || _stopping) return;
            ctx.Post(_ =>
            {
                try
                {
                    if (_trayIcon != null && !_stopping)
                    {
                        _trayIcon.ShowBalloonTip(timeoutMs, title, text, icon);
                    }
                }
                catch { }
            }, null);
        }

        private static void UpdateTrayStatus(string summary)
        {
            _lastStatusSummary = summary;
            SynchronizationContext ctx = _uiSyncContext;
            if (ctx == null || _trayIcon == null || _stopping) return;
            ctx.Post(_ =>
            {
                try
                {
                    if (_trayIcon != null && !_stopping)
                    {
                        string tooltip = "NS Cloud Drive - " + summary;
                        if (tooltip.Length > 63) tooltip = tooltip.Substring(0, 60) + "...";
                        _trayIcon.Text = tooltip;
                    }
                }
                catch { }
            }, null);
        }

        private static void OnWebhookNotification(string summaryText)
        {
            if (string.IsNullOrWhiteSpace(summaryText)) return;
            ShowBalloon("NS Cloud Drive - Agent Notification", summaryText, ToolTipIcon.Info, 4000);
        }

        private static bool IsUiOpen()
        {
            lock (_uiProcLock)
            {
                if (_uiProcess == null) return false;
                try
                {
                    if (_uiProcess.HasExited)
                    {
                        _uiProcess.Dispose();
                        _uiProcess = null;
                        return false;
                    }
                    return true;
                }
                catch
                {
                    _uiProcess = null;
                    return false;
                }
            }
        }

        private static void OpenOrFocusUi(bool minimized)
        {
            lock (_uiProcLock)
            {
                if (_uiProcess != null)
                {
                    bool exited = false;
                    try
                    {
                        exited = _uiProcess.HasExited;
                    }
                    catch
                    {
                        exited = true;
                    }

                    if (!exited)
                    {
                        if (!minimized)
                        {
                            bool activated = Program.TryActivateExistingWindow(3);
                            if (!activated)
                            {
                                bool finishedExiting = false;
                                try { finishedExiting = _uiProcess.WaitForExit(1500); } catch { finishedExiting = true; }
                                if (finishedExiting)
                                {
                                    try { _uiProcess.Dispose(); } catch { }
                                    _uiProcess = null;
                                }
                                else
                                {
                                    Program.TryActivateExistingWindow(4);
                                    return;
                                }
                            }
                            else
                            {
                                return;
                            }
                        }
                        else
                        {
                            return;
                        }
                    }
                    else
                    {
                        try { _uiProcess.Dispose(); } catch { }
                        _uiProcess = null;
                    }
                }

                try
                {
                    ProcessStartInfo psi = new ProcessStartInfo();
                    psi.FileName = _exePath;
                    psi.Arguments = minimized ? "--ui -Minimized -DaemonControlled" : "--ui -DaemonControlled";
                    psi.WorkingDirectory = _baseDir;
                    psi.UseShellExecute = false;
                    psi.CreateNoWindow = true;
                    psi.WindowStyle = ProcessWindowStyle.Hidden;

                    _uiProcess = Process.Start(psi);
                }
                catch (Exception ex)
                {
                    Program.AppendLauncherLog("[OpenOrFocusUi Exception]: " + ex.ToString());
                }
            }
        }

        private static void RequestDaemonShutdown(bool stopMounts)
        {
            if (_stopping) return;
            _stopping = true;
            if (_stopSignal != null) { try { _stopSignal.Set(); } catch { } }

            ThreadPool.QueueUserWorkItem(_ =>
            {
                try
                {
                    lock (_uiProcLock)
                    {
                        if (_uiProcess != null && !_uiProcess.HasExited)
                        {
                            bool closedGracefully = false;
                            try { closedGracefully = _uiProcess.CloseMainWindow(); } catch { }
                            int waitMs = closedGracefully ? 2000 : 500;
                            if (!_uiProcess.WaitForExit(waitMs))
                            {
                                try { _uiProcess.Kill(); } catch { }
                            }
                        }
                    }

                    if (stopMounts)
                    {
                        RcdSessionState preSession = ReadRcdSessionState();
                        int preBridgePid = GetTeraBoxBridgeDaemonPid();
                        RunChildLauncherAndWait("--stop-mounts", 11000);
                        EnsureOwnedMountsAndBridgeStopped(preSession, preBridgePid);
                    }
                }
                catch { }
                finally
                {
                    SynchronizationContext ctx = _uiSyncContext;
                    if (ctx != null)
                    {
                        ctx.Post(__ => { try { Application.ExitThread(); } catch { } }, null);
                    }
                    else
                    {
                        try { Application.Exit(); } catch { }
                    }
                }
            });
        }

        private static void WatchdogLoop()
        {
            int idleBackoffLevel = 0;

            while (!_stopping)
            {
                int nextPollMs = 30000;
                try
                {
                    bool uiOpen = IsUiOpen();
                    bool transfersActive = false;
                    RcdSessionState session = ReadRcdSessionState();

                    if (session == null || session.Mounts.Count == 0)
                    {
                        UpdateTrayStatus(uiOpen ? "UI open (No mounts)" : "Ready (No mounts)");
                        nextPollMs = uiOpen ? 1500 : GetIdleBackoffMs(ref idleBackoffLevel);
                    }
                    else
                    {
                        bool rcdAlive = IsRcloneProcessAlive(session.Pid);
                        bool rcResponsive = false;
                        if (rcdAlive && session.Port > 0)
                        {
                            rcResponsive = ProbeRcdActivity(session, out transfersActive);
                        }

                        bool hasTeraBox = false;
                        bool missingDrive = false;
                        foreach (RcdMountEntry m in session.Mounts)
                        {
                            if (string.Equals(m.ProviderId, "terabox", StringComparison.OrdinalIgnoreCase))
                            {
                                hasTeraBox = true;
                            }
                            if (!string.IsNullOrWhiteSpace(m.DriveRoot) && rcdAlive && rcResponsive)
                            {
                                try
                                {
                                    if (!Directory.Exists(m.DriveRoot))
                                    {
                                        missingDrive = true;
                                    }
                                }
                                catch
                                {
                                    missingDrive = true;
                                }
                            }
                        }

                        bool teraBoxHealthy = !hasTeraBox || IsTeraBoxBridgeHealthy();
                        bool unhealthy = !rcdAlive || !rcResponsive || !teraBoxHealthy || missingDrive;

                        if (unhealthy)
                        {
                            UpdateTrayStatus("Recovering virtual drives...");
                            AttemptMountRecovery(session.Mounts.Count);
                            ResetKeepAliveSchedule();
                            idleBackoffLevel = 0;
                            nextPollMs = 3000;
                        }
                        else
                        {
                            _consecutiveRecoveryFailures = 0;
                            KeepAliveCloudConnections(session);
                            if (transfersActive)
                            {
                                _lastActiveTransferUtc = DateTime.UtcNow;
                                idleBackoffLevel = 0;
                                UpdateTrayStatus(string.Format("{0} drive(s) mounted (Transferring)", session.Mounts.Count));
                                nextPollMs = 1500;
                            }
                            else
                            {
                                UpdateTrayStatus(string.Format("{0} drive(s) mounted (Idle)", session.Mounts.Count));
                                nextPollMs = uiOpen ? 1500 : GetIdleBackoffMs(ref idleBackoffLevel);
                                int keepAliveCapMs = GetKeepAlivePollCapMs(session);
                                if (keepAliveCapMs > 0 && nextPollMs > keepAliveCapMs)
                                {
                                    nextPollMs = keepAliveCapMs;
                                }

                                if ((DateTime.UtcNow - _lastActiveTransferUtc).TotalSeconds >= 120.0 &&
                                    (DateTime.UtcNow - _lastTrimUtc).TotalSeconds >= 120.0)
                                {
                                    _lastTrimUtc = DateTime.UtcNow;
                                    TrimIdleProcesses(session.Pid, hasTeraBox);
                                }
                            }
                        }
                    }
                }
                catch (Exception ex)
                {
                    Program.AppendLauncherLog("[Watchdog Exception]: " + ex.Message);
                    nextPollMs = 15000;
                }

                if (_stopSignal.WaitOne(nextPollMs))
                {
                    break;
                }
            }
        }

        private static int GetIdleBackoffMs(ref int level)
        {
            // Smooth backoff: 5s -> 15s -> 30s -> 60s
            int[] steps = { 5000, 15000, 30000, 60000 };
            int idx = Math.Min(level, steps.Length - 1);
            if (level < steps.Length - 1) level++;
            return steps[idx];
        }

        private static void AttemptMountRecovery(int expectedCount)
        {
            double minCooldownSec = Math.Min(120.0, 15.0 * Math.Pow(2, Math.Min(_consecutiveRecoveryFailures, 3)));
            if ((DateTime.UtcNow - _lastRecoveryAttemptUtc).TotalSeconds < minCooldownSec)
            {
                return;
            }
            _lastRecoveryAttemptUtc = DateTime.UtcNow;

            ShowBalloon("NS Cloud Drive", "Cloud drive backend exited unexpectedly. Restoring virtual drives...", ToolTipIcon.Warning, 3500);
            int code = RunChildLauncherAndWait("--recover-mounts", 95000);
            if (code == 0)
            {
                _consecutiveRecoveryFailures = 0;
                _lastActiveTransferUtc = DateTime.UtcNow;
                ShowBalloon("NS Cloud Drive", string.Format("Restored {0} virtual cloud drive(s) online.", expectedCount), ToolTipIcon.Info, 3000);
            }
            else
            {
                _consecutiveRecoveryFailures++;
                ShowBalloon("NS Cloud Drive - Recovery Warning", "Could not automatically restore all cloud drives. Open NS Cloud Drive to inspect.", ToolTipIcon.Warning, 4500);
            }
        }

        private static int RunChildLauncherAndWait(string arguments, int timeoutMs)
        {
            try
            {
                ProcessStartInfo psi = new ProcessStartInfo();
                psi.FileName = _exePath;
                psi.Arguments = arguments;
                psi.WorkingDirectory = _baseDir;
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                psi.WindowStyle = ProcessWindowStyle.Hidden;

                using (Process proc = Process.Start(psi))
                {
                    if (proc == null) return 1;
                    if (!proc.WaitForExit(timeoutMs))
                    {
                        try { proc.Kill(); } catch { }
                        return 1;
                    }
                    return proc.ExitCode;
                }
            }
            catch (Exception ex)
            {
                Program.AppendLauncherLog("[ChildLauncher Exception]: " + ex.Message);
                return 1;
            }
        }

        internal static RcdSessionState ReadRcdSessionState()
        {
            try
            {
                string keyPath = Path.Combine(Program.GetLocalAppDataRoot(), "NSCloudDrive", "runtime", "rcd-session.key");
                if (!File.Exists(keyPath)) return null;

                byte[] encrypted = File.ReadAllBytes(keyPath);
                if (encrypted.Length == 0) return null;

                byte[] plain = ProtectedData.Unprotect(encrypted, RcdSessionEntropy, DataProtectionScope.CurrentUser);
                string json = Encoding.UTF8.GetString(plain);

                JavaScriptSerializer serializer = new JavaScriptSerializer();
                Dictionary<string, object> dict = serializer.Deserialize<Dictionary<string, object>>(json);
                if (dict == null) return null;

                RcdSessionState state = new RcdSessionState();
                state.Pid = GetInt(dict, "Pid");
                state.Port = GetInt(dict, "Port");
                state.User = GetString(dict, "User");
                state.Pass = GetString(dict, "Pass");

                object mountsObj;
                if (dict.TryGetValue("Mounts", out mountsObj) && mountsObj is IDictionary)
                {
                    IDictionary mountsDict = (IDictionary)mountsObj;
                    foreach (DictionaryEntry entry in mountsDict)
                    {
                        IDictionary mDict = entry.Value as IDictionary;
                        if (mDict == null) continue;
                        RcdMountEntry m = new RcdMountEntry();
                        m.MountKey = GetString(mDict, "MountKey");
                        if (string.IsNullOrEmpty(m.MountKey)) m.MountKey = Convert.ToString(entry.Key);
                        m.ProviderId = GetString(mDict, "ProviderId");
                        m.AccountId = GetString(mDict, "AccountId");
                        m.DriveLetter = GetString(mDict, "DriveLetter");
                        m.DriveRoot = GetString(mDict, "DriveRoot");
                        m.Fs = GetString(mDict, "Fs");
                        state.Mounts.Add(m);
                    }
                }
                return state;
            }
            catch
            {
                return null;
            }
        }

        private static bool IsRcloneProcessAlive(int pid)
        {
            if (pid <= 0) return false;
            try
            {
                using (Process p = Process.GetProcessById(pid))
                {
                    if (p.HasExited) return false;
                    return p.ProcessName.StartsWith("rclone", StringComparison.OrdinalIgnoreCase);
                }
            }
            catch
            {
                return false;
            }
        }

        internal static int GetTeraBoxBridgeDaemonPid()
        {
            try
            {
                string daemonDir = Path.Combine(Program.GetLocalAppDataRoot(), "NSCloudDrive", "terabox-bridge", "_daemon");
                string portFile = Path.Combine(daemonDir, "daemon.port");
                string keyFile = Path.Combine(daemonDir, "daemon.key");
                if (File.Exists(portFile) && File.Exists(keyFile))
                {
                    int port;
                    if (int.TryParse(File.ReadAllText(portFile).Trim(), out port) && port > 0 && port <= 65535)
                    {
                        byte[] enc = File.ReadAllBytes(keyFile);
                        string secret = Encoding.UTF8.GetString(ProtectedData.Unprotect(enc, BridgeEntropy, DataProtectionScope.CurrentUser));
                        HttpWebRequest req = (HttpWebRequest)WebRequest.Create("http://127.0.0.1:" + port + "/.cloudplayx/daemon/health");
                        req.Method = "GET";
                        req.Timeout = 1000;
                        req.ReadWriteTimeout = 1000;
                        string auth = Convert.ToBase64String(Encoding.ASCII.GetBytes("cpx:" + secret));
                        req.Headers["Authorization"] = "Basic " + auth;
                        using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                        using (Stream rs = resp.GetResponseStream())
                        using (StreamReader reader = new StreamReader(rs, Encoding.UTF8))
                        {
                            string json = reader.ReadToEnd();
                            JavaScriptSerializer serializer = new JavaScriptSerializer();
                            Dictionary<string, object> dict = serializer.Deserialize<Dictionary<string, object>>(json);
                            return GetInt(dict, "pid");
                        }
                    }
                }
            }
            catch { }
            return 0;
        }

        internal static void EnsureOwnedMountsAndBridgeStopped(RcdSessionState preSession, int preBridgePid)
        {
            if (preSession != null && preSession.Pid > 0)
            {
                try
                {
                    if (IsRcloneProcessAlive(preSession.Pid))
                    {
                        if (preSession.Port > 0)
                        {
                            string authHeader = null;
                            if (!string.IsNullOrEmpty(preSession.User) || !string.IsNullOrEmpty(preSession.Pass))
                            {
                                authHeader = "Basic " + Convert.ToBase64String(Encoding.ASCII.GetBytes((preSession.User ?? "") + ":" + (preSession.Pass ?? "")));
                            }
                            try { PostRcJson(preSession.Port, "mount/unmountall", authHeader, 1500); } catch { }
                            try { PostRcJson(preSession.Port, "core/quit", authHeader, 1000); } catch { }
                        }

                        using (Process rp = Process.GetProcessById(preSession.Pid))
                        {
                            if (!rp.HasExited && rp.ProcessName.StartsWith("rclone", StringComparison.OrdinalIgnoreCase))
                            {
                                if (!rp.WaitForExit(1500))
                                {
                                    try { rp.Kill(); rp.WaitForExit(1000); } catch { }
                                }
                            }
                        }
                    }

                    RcdSessionState current = ReadRcdSessionState();
                    if (current != null && current.Pid == preSession.Pid)
                    {
                        string keyPath = Path.Combine(Program.GetLocalAppDataRoot(), "NSCloudDrive", "runtime", "rcd-session.key");
                        if (File.Exists(keyPath))
                        {
                            try { File.Delete(keyPath); } catch { }
                        }
                    }
                }
                catch { }
            }

            List<int> bridgePids = new List<int>();
            if (preBridgePid > 0) bridgePids.Add(preBridgePid);
            int liveBridgePid = GetTeraBoxBridgeDaemonPid();
            if (liveBridgePid > 0 && !bridgePids.Contains(liveBridgePid)) bridgePids.Add(liveBridgePid);

            foreach (int bPid in bridgePids)
            {
                try
                {
                    using (Process bp = Process.GetProcessById(bPid))
                    {
                        if (!bp.HasExited &&
                            (bp.ProcessName.Equals("NSCloudDrive.TeraBoxBridge", StringComparison.OrdinalIgnoreCase) ||
                             bp.ProcessName.Equals("cpx", StringComparison.OrdinalIgnoreCase)))
                        {
                            if (!bp.WaitForExit(500))
                            {
                                try { bp.Kill(); bp.WaitForExit(1000); } catch { }
                            }
                        }
                    }
                }
                catch { }
            }
        }

        private static bool IsTeraBoxBridgeHealthy()
        {
            try
            {
                // Probe authenticated daemon health endpoint first when daemon.port/daemon.key exist
                // so a hung bridge listener is detected rather than masked by process presence.
                string daemonDir = Path.Combine(Program.GetLocalAppDataRoot(), "NSCloudDrive", "terabox-bridge", "_daemon");
                string portFile = Path.Combine(daemonDir, "daemon.port");
                string keyFile = Path.Combine(daemonDir, "daemon.key");
                if (File.Exists(portFile) && File.Exists(keyFile))
                {
                    try
                    {
                        int port;
                        if (int.TryParse(File.ReadAllText(portFile).Trim(), out port) && port > 0 && port <= 65535)
                        {
                            byte[] enc = File.ReadAllBytes(keyFile);
                            string secret = Encoding.UTF8.GetString(ProtectedData.Unprotect(enc, BridgeEntropy, DataProtectionScope.CurrentUser));
                            HttpWebRequest req = (HttpWebRequest)WebRequest.Create("http://127.0.0.1:" + port + "/.cloudplayx/daemon/health");
                            req.Method = "GET";
                            req.Timeout = 1500;
                            req.ReadWriteTimeout = 1500;
                            string auth = Convert.ToBase64String(Encoding.ASCII.GetBytes("cpx:" + secret));
                            req.Headers["Authorization"] = "Basic " + auth;
                            using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                            {
                                return resp.StatusCode == HttpStatusCode.OK;
                            }
                        }
                    }
                    catch
                    {
                        return false;
                    }
                }

                // Fallback: single-tenant bridge / external cpx.exe when daemon control files are absent
                Process[] bridgeProcs = Process.GetProcessesByName("NSCloudDrive.TeraBoxBridge");
                if (bridgeProcs.Length > 0)
                {
                    foreach (Process p in bridgeProcs) { p.Dispose(); }
                    return true;
                }
                Process[] cpxProcs = Process.GetProcessesByName("cpx");
                if (cpxProcs.Length > 0)
                {
                    foreach (Process p in cpxProcs) { p.Dispose(); }
                    return true;
                }
            }
            catch { }
            return false;
        }

        private static bool ProbeRcdActivity(RcdSessionState session, out bool transfersActive)
        {
            transfersActive = false;
            try
            {
                string authHeader = null;
                if (!string.IsNullOrEmpty(session.User) || !string.IsNullOrEmpty(session.Pass))
                {
                    authHeader = "Basic " + Convert.ToBase64String(Encoding.ASCII.GetBytes((session.User ?? "") + ":" + (session.Pass ?? "")));
                }

                string statsJson = PostRcJson(session.Port, "core/stats", authHeader, 2500);
                if (statsJson == null) return false;

                JavaScriptSerializer serializer = new JavaScriptSerializer();
                Dictionary<string, object> stats = serializer.Deserialize<Dictionary<string, object>>(statsJson);
                if (stats != null)
                {
                    object transferringObj;
                    if (stats.TryGetValue("transferring", out transferringObj) && transferringObj is ICollection)
                    {
                        if (((ICollection)transferringObj).Count > 0)
                        {
                            transfersActive = true;
                        }
                    }
                }

                if (!transfersActive)
                {
                    foreach (RcdMountEntry mount in session.Mounts)
                    {
                        if (string.IsNullOrWhiteSpace(mount.Fs)) continue;
                        string qBody = "{\"fs\":\"" + mount.Fs.Replace("\\", "\\\\").Replace("\"", "\\\"") + "\"}";
                        string queueJson = PostRcJson(session.Port, "vfs/queue", authHeader, 2000, qBody);
                        if (!string.IsNullOrEmpty(queueJson))
                        {
                            Dictionary<string, object> qDict = serializer.Deserialize<Dictionary<string, object>>(queueJson);
                            object qObj;
                            if (qDict != null && qDict.TryGetValue("queue", out qObj) && qObj is ICollection && ((ICollection)qObj).Count > 0)
                            {
                                transfersActive = true;
                                break;
                            }
                        }
                    }
                }

                return true;
            }
            catch
            {
                return false;
            }
        }

        private static void ResetKeepAliveSchedule()
        {
            _lastCloudKeepAliveUtc = DateTime.MinValue;
            _lastGdriveRefreshUtc = DateTime.MinValue;
        }

        private static int GetKeepAlivePollCapMs(RcdSessionState session)
        {
            if (session == null) return 0;
            foreach (RcdMountEntry m in session.Mounts)
            {
                if (string.Equals(m.ProviderId, "gdrive", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(m.ProviderId, "vps", StringComparison.OrdinalIgnoreCase))
                {
                    return 45000;
                }
            }
            return 0;
        }

        private static void KeepAliveCloudConnections(RcdSessionState session)
        {
            if (session == null || session.Port <= 0 || session.Mounts.Count == 0) return;
            DateTime now = DateTime.UtcNow;
            bool needAboutPing = (now - _lastCloudKeepAliveUtc).TotalSeconds >= 45.0;
            bool needGdriveRefresh = (now - _lastGdriveRefreshUtc).TotalSeconds >= 900.0;
            if (!needAboutPing && !needGdriveRefresh) return;
            if (Interlocked.CompareExchange(ref _keepAliveInFlight, 1, 0) != 0) return;

            RcdSessionState snapshot = new RcdSessionState
            {
                Pid = session.Pid,
                Port = session.Port,
                User = session.User,
                Pass = session.Pass
            };
            foreach (RcdMountEntry m in session.Mounts)
            {
                if (string.IsNullOrWhiteSpace(m.Fs)) continue;
                if (string.Equals(m.ProviderId, "gdrive", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(m.ProviderId, "vps", StringComparison.OrdinalIgnoreCase))
                {
                    snapshot.Mounts.Add(m);
                }
            }

            if (snapshot.Mounts.Count == 0)
            {
                Interlocked.Exchange(ref _keepAliveInFlight, 0);
                return;
            }

            if (needAboutPing) _lastCloudKeepAliveUtc = now;
            if (needGdriveRefresh) _lastGdriveRefreshUtc = now;

            ThreadPool.QueueUserWorkItem(_ =>
            {
                try
                {
                    string authHeader = null;
                    if (!string.IsNullOrEmpty(snapshot.User) || !string.IsNullOrEmpty(snapshot.Pass))
                    {
                        authHeader = "Basic " + Convert.ToBase64String(Encoding.ASCII.GetBytes((snapshot.User ?? "") + ":" + (snapshot.Pass ?? "")));
                    }

                    foreach (RcdMountEntry m in snapshot.Mounts)
                    {
                        if (_stopping) break;
                        string escapedFs = m.Fs.Replace("\\", "\\\\").Replace("\"", "\\\"");
                        if (needAboutPing)
                        {
                            try
                            {
                                PostRcJson(snapshot.Port, "operations/about", authHeader, 10000, "{\"fs\":\"" + escapedFs + "\"}");
                            }
                            catch { }
                        }
                        if (needGdriveRefresh && string.Equals(m.ProviderId, "gdrive", StringComparison.OrdinalIgnoreCase))
                        {
                            try
                            {
                                PostRcJson(snapshot.Port, "vfs/refresh", authHeader, 4000, "{\"fs\":\"" + escapedFs + "\",\"recursive\":\"true\",\"_async\":\"true\"}");
                            }
                            catch { }
                        }
                    }
                }
                catch { }
                finally
                {
                    Interlocked.Exchange(ref _keepAliveInFlight, 0);
                }
            });
        }

        private static string PostRcJson(int port, string method, string authHeader, int timeoutMs, string body = "{}")
        {
            HttpWebRequest req = (HttpWebRequest)WebRequest.Create("http://127.0.0.1:" + port + "/" + method.TrimStart('/'));
            req.Method = "POST";
            req.ContentType = "application/json";
            req.Timeout = timeoutMs;
            req.ReadWriteTimeout = timeoutMs;
            if (!string.IsNullOrEmpty(authHeader))
            {
                req.Headers["Authorization"] = authHeader;
            }
            byte[] data = Encoding.UTF8.GetBytes(body ?? "{}");
            req.ContentLength = data.Length;
            using (Stream s = req.GetRequestStream())
            {
                s.Write(data, 0, data.Length);
            }
            using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
            using (Stream rs = resp.GetResponseStream())
            using (StreamReader reader = new StreamReader(rs, Encoding.UTF8))
            {
                return reader.ReadToEnd();
            }
        }

        private static void TrimIdleProcesses(int rclonePid, bool hasTeraBox)
        {
            try
            {
                GC.Collect(2, GCCollectionMode.Optimized, true, true);
                GC.WaitForPendingFinalizers();
                TrimProcessWorkingSet(Process.GetCurrentProcess());
            }
            catch { }

            if (rclonePid > 0)
            {
                try
                {
                    using (Process rp = Process.GetProcessById(rclonePid))
                    {
                        if (!rp.HasExited && rp.ProcessName.StartsWith("rclone", StringComparison.OrdinalIgnoreCase))
                        {
                            TrimProcessWorkingSet(rp);
                        }
                    }
                }
                catch { }
            }

            if (hasTeraBox)
            {
                try
                {
                    foreach (Process bp in Process.GetProcessesByName("NSCloudDrive.TeraBoxBridge"))
                    {
                        try { TrimProcessWorkingSet(bp); } finally { bp.Dispose(); }
                    }
                }
                catch { }
            }
        }

        private static void TrimProcessWorkingSet(Process p)
        {
            if (p == null) return;
            try
            {
                if (!p.HasExited)
                {
                    Program.EmptyWorkingSet(p.Handle);
                }
            }
            catch { }
        }

        private static int GetInt(IDictionary dict, string key)
        {
            if (dict == null || !dict.Contains(key) || dict[key] == null) return 0;
            int val;
            if (int.TryParse(Convert.ToString(dict[key]), out val)) return val;
            return 0;
        }

        private static string GetString(IDictionary dict, string key)
        {
            if (dict == null || !dict.Contains(key) || dict[key] == null) return string.Empty;
            return Convert.ToString(dict[key]) ?? string.Empty;
        }
    }

    internal static class UsageTelemetryClient
    {
        private const string EndpointUrl = "https://api.naborajs.me/functions/v1/clouddrive-ping";
        private static readonly TimeSpan MinInterval = TimeSpan.FromHours(24);

        private static bool IsDisabledByEnv()
        {
            string[] names = new[] { "NSCD_NO_TELEMETRY", "DO_NOT_TRACK" };
            foreach (string name in names)
            {
                string val = Environment.GetEnvironmentVariable(name);
                if (string.IsNullOrWhiteSpace(val)) continue;
                string norm = val.Trim().ToLowerInvariant();
                if (norm == "1" || norm == "true" || norm == "yes") return true;
            }
            return false;
        }

        private static bool IsEnabledInSettings()
        {
            string overrideDir = Environment.GetEnvironmentVariable("NS_CLOUD_DRIVE_CONFIG_DIR");
            string configDir = (!string.IsNullOrWhiteSpace(overrideDir) && Directory.Exists(overrideDir))
                ? overrideDir
                : Path.Combine(Program.GetLocalAppDataRoot(), "NSCloudDrive", "config");
            string settingsPath = Path.Combine(configDir, "settings.json");
            if (!File.Exists(settingsPath)) return true;

            try
            {
                string raw = File.ReadAllText(settingsPath, Encoding.UTF8);
                var ser = new JavaScriptSerializer();
                var dict = ser.Deserialize<Dictionary<string, object>>(raw);
                if (dict != null && dict.ContainsKey("AnonymousTelemetry") && dict["AnonymousTelemetry"] != null)
                {
                    if (dict["AnonymousTelemetry"] is bool) return (bool)dict["AnonymousTelemetry"];
                    bool parsed;
                    if (bool.TryParse(Convert.ToString(dict["AnonymousTelemetry"]), out parsed)) return parsed;
                }
                return true;
            }
            catch
            {
                // Fail closed when a settings file exists but cannot be read or parsed.
                return false;
            }
        }

        private static string GetAppVersion()
        {
            try
            {
                var attrs = Assembly.GetExecutingAssembly().GetCustomAttributes(typeof(AssemblyInformationalVersionAttribute), false);
                if (attrs != null && attrs.Length > 0)
                {
                    var info = (AssemblyInformationalVersionAttribute)attrs[0];
                    if (!string.IsNullOrWhiteSpace(info.InformationalVersion))
                    {
                        return info.InformationalVersion.Trim();
                    }
                }
            }
            catch { }
            return "unknown";
        }

        private static string ComputeSha256Hex(string input)
        {
            using (var sha = SHA256.Create())
            {
                byte[] hash = sha.ComputeHash(Encoding.UTF8.GetBytes(input));
                var sb = new StringBuilder(hash.Length * 2);
                foreach (byte b in hash) sb.Append(b.ToString("x2"));
                return sb.ToString();
            }
        }

        public static void SendIfDue()
        {
            if (IsDisabledByEnv() || !IsEnabledInSettings()) return;

            string stateDir = Path.Combine(Program.GetLocalAppDataRoot(), "NSCloudDrive", "state");
            string statePath = Path.Combine(stateDir, "telemetry-state.json");
            var ser = new JavaScriptSerializer();

            string installId = null;
            DateTime lastPingUtc = DateTime.MinValue;
            try
            {
                if (File.Exists(statePath))
                {
                    var st = ser.Deserialize<Dictionary<string, object>>(File.ReadAllText(statePath, Encoding.UTF8));
                    if (st != null)
                    {
                        if (st.ContainsKey("InstallId") && st["InstallId"] != null)
                        {
                            installId = Convert.ToString(st["InstallId"]);
                        }
                        if (st.ContainsKey("LastPingUtc") && st["LastPingUtc"] != null)
                        {
                            DateTime parsed;
                            if (DateTime.TryParse(Convert.ToString(st["LastPingUtc"]), System.Globalization.CultureInfo.InvariantCulture, System.Globalization.DateTimeStyles.AdjustToUniversal | System.Globalization.DateTimeStyles.AssumeUniversal, out parsed))
                            {
                                lastPingUtc = parsed;
                            }
                        }
                    }
                }
            }
            catch { }

            if (string.IsNullOrWhiteSpace(installId))
            {
                installId = Guid.NewGuid().ToString("D");
            }

            if (lastPingUtc > DateTime.MinValue && (DateTime.UtcNow - lastPingUtc) < MinInterval)
            {
                return;
            }

            string payloadHash = ComputeSha256Hex("nscd-install:" + installId.Trim());
            var payload = new Dictionary<string, string>
            {
                { "hash", payloadHash },
                { "version", GetAppVersion() },
                { "platform", "windows" }
            };
            byte[] bodyBytes = Encoding.UTF8.GetBytes(ser.Serialize(payload));

            bool sentOk = false;
            for (int attempt = 1; attempt <= 2; attempt++)
            {
                try
                {
                    ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
                    var req = (HttpWebRequest)WebRequest.Create(EndpointUrl);
                    req.Method = "POST";
                    req.ContentType = "application/json; charset=utf-8";
                    req.Timeout = 6000;
                    req.ReadWriteTimeout = 6000;
                    req.KeepAlive = false;
                    req.ContentLength = bodyBytes.Length;
                    req.UserAgent = "NSCloudDrive/" + payload["version"];
                    using (Stream reqStream = req.GetRequestStream())
                    {
                        reqStream.Write(bodyBytes, 0, bodyBytes.Length);
                    }
                    using (var resp = (HttpWebResponse)req.GetResponse())
                    {
                        int code = (int)resp.StatusCode;
                        if (code >= 200 && code < 300)
                        {
                            sentOk = true;
                            break;
                        }
                    }
                }
                catch
                {
                    if (attempt < 2) Thread.Sleep(400);
                }
            }
            if (!sentOk) return;

            try
            {
                if (!Directory.Exists(stateDir)) Directory.CreateDirectory(stateDir);
                var nextState = new Dictionary<string, string>
                {
                    { "InstallId", installId },
                    { "LastPingUtc", DateTime.UtcNow.ToString("o") }
                };
                string tmp = statePath + ".tmp";
                File.WriteAllText(tmp, ser.Serialize(nextState), new UTF8Encoding(false));
                if (File.Exists(statePath))
                {
                    File.Replace(tmp, statePath, null);
                }
                else
                {
                    File.Move(tmp, statePath);
                }
            }
            catch { }
        }
    }

    internal static class UpdateCheckerClient
    {
        private const string LatestApiUrl = "https://api.github.com/repos/naborajs/CloudDrive/releases/latest";
        private const string DefaultReleaseUrl = "https://github.com/naborajs/CloudDrive/releases/latest";
        private static readonly TimeSpan MinInterval = TimeSpan.FromHours(12);
        private static readonly HashSet<string> AllowedHosts = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "api.github.com",
            "github.com",
            "objects.githubusercontent.com",
            "release-assets.githubusercontent.com"
        };

        private static bool IsDisabledByEnv()
        {
            string val = Environment.GetEnvironmentVariable("NSCD_NO_UPDATE_CHECK");
            if (string.IsNullOrWhiteSpace(val)) return false;
            string norm = val.Trim().ToLowerInvariant();
            return norm == "1" || norm == "true" || norm == "yes";
        }

        private static bool IsEnabledInSettings()
        {
            string overrideDir = Environment.GetEnvironmentVariable("NS_CLOUD_DRIVE_CONFIG_DIR");
            string configDir = (!string.IsNullOrWhiteSpace(overrideDir) && Directory.Exists(overrideDir))
                ? overrideDir
                : Path.Combine(Program.GetLocalAppDataRoot(), "NSCloudDrive", "config");
            string settingsPath = Path.Combine(configDir, "settings.json");
            if (!File.Exists(settingsPath)) return true;

            try
            {
                string raw = File.ReadAllText(settingsPath, Encoding.UTF8);
                var ser = new JavaScriptSerializer();
                var dict = ser.Deserialize<Dictionary<string, object>>(raw);
                if (dict != null && dict.ContainsKey("AutoCheckUpdates") && dict["AutoCheckUpdates"] != null)
                {
                    if (dict["AutoCheckUpdates"] is bool) return (bool)dict["AutoCheckUpdates"];
                    bool parsed;
                    if (bool.TryParse(Convert.ToString(dict["AutoCheckUpdates"]), out parsed)) return parsed;
                }
                return true;
            }
            catch
            {
                // Fail closed when settings exist but cannot be read or parsed.
                return false;
            }
        }

        internal static string GetAppVersion()
        {
            try
            {
                var attrs = Assembly.GetExecutingAssembly().GetCustomAttributes(typeof(AssemblyInformationalVersionAttribute), false);
                if (attrs != null && attrs.Length > 0)
                {
                    var info = (AssemblyInformationalVersionAttribute)attrs[0];
                    if (!string.IsNullOrWhiteSpace(info.InformationalVersion))
                    {
                        return info.InformationalVersion.Trim().TrimStart('v', 'V');
                    }
                }
            }
            catch { }
            return "2.2.0";
        }

        private static bool IsTrustedUrl(string url)
        {
            if (string.IsNullOrWhiteSpace(url)) return false;
            Uri uri;
            if (!Uri.TryCreate(url.Trim(), UriKind.Absolute, out uri)) return false;
            return string.Equals(uri.Scheme, "https", StringComparison.OrdinalIgnoreCase) && AllowedHosts.Contains(uri.Host);
        }

        private static int CompareVersions(string candidate, string current)
        {
            string preA, preB;
            int[] a = ParseNumericVersion(candidate, out preA);
            int[] b = ParseNumericVersion(current, out preB);
            if (a == null || b == null) return 0;
            for (int i = 0; i < 4; i++)
            {
                if (a[i] > b[i]) return 1;
                if (a[i] < b[i]) return -1;
            }
            if (string.IsNullOrEmpty(preA) && !string.IsNullOrEmpty(preB)) return 1;
            if (!string.IsNullOrEmpty(preA) && string.IsNullOrEmpty(preB)) return -1;
            return string.Compare(preA, preB, StringComparison.OrdinalIgnoreCase);
        }

        private static int[] ParseNumericVersion(string text, out string preRelease)
        {
            preRelease = string.Empty;
            if (string.IsNullOrWhiteSpace(text)) return null;
            string clean = text.Trim().TrimStart('v', 'V');
            int plusIdx = clean.IndexOf('+');
            if (plusIdx >= 0) clean = clean.Substring(0, plusIdx);
            int dashIdx = clean.IndexOf('-');
            if (dashIdx >= 0)
            {
                preRelease = clean.Substring(dashIdx + 1);
                clean = clean.Substring(0, dashIdx);
            }
            string[] parts = clean.Split('.');
            if (parts.Length < 2 || parts.Length > 4) return null;
            int[] nums = new int[4];
            for (int i = 0; i < parts.Length; i++)
            {
                int v;
                if (!int.TryParse(parts[i], out v) || v < 0) return null;
                nums[i] = v;
            }
            return nums;
        }

        private static string FetchTrustedJson(string url, string userAgent)
        {
            string currentUrl = url;
            for (int hop = 0; hop <= 5; hop++)
            {
                if (!IsTrustedUrl(currentUrl)) return null;
                var req = (HttpWebRequest)WebRequest.Create(currentUrl);
                req.Method = "GET";
                req.AllowAutoRedirect = false;
                req.Accept = "application/vnd.github+json";
                req.UserAgent = userAgent;
                req.Timeout = 6000;
                req.ReadWriteTimeout = 6000;
                try
                {
                    using (var resp = (HttpWebResponse)req.GetResponse())
                    {
                        int code = (int)resp.StatusCode;
                        if (code == 301 || code == 302 || code == 303 || code == 307 || code == 308)
                        {
                            string loc = resp.Headers["Location"];
                            if (string.IsNullOrWhiteSpace(loc)) return null;
                            currentUrl = new Uri(new Uri(currentUrl), loc).AbsoluteUri;
                            continue;
                        }
                        if (code < 200 || code >= 300) return null;
                        using (var sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
                        {
                            return sr.ReadToEnd();
                        }
                    }
                }
                catch (WebException wex)
                {
                    var errResp = wex.Response as HttpWebResponse;
                    if (errResp != null)
                    {
                        int code = (int)errResp.StatusCode;
                        if (code == 301 || code == 302 || code == 303 || code == 307 || code == 308)
                        {
                            string loc = errResp.Headers["Location"];
                            string resolved = !string.IsNullOrWhiteSpace(loc) ? new Uri(new Uri(currentUrl), loc).AbsoluteUri : null;
                            errResp.Close();
                            if (string.IsNullOrWhiteSpace(resolved)) return null;
                            currentUrl = resolved;
                            continue;
                        }
                        errResp.Close();
                    }
                    return null;
                }
            }
            return null;
        }

        public static string CheckIfDue()
        {
            if (IsDisabledByEnv() || !IsEnabledInSettings()) return null;
            string status;
            return CheckInternal(false, out status);
        }

        public static string CheckNow(out string status)
        {
            return CheckInternal(true, out status);
        }

        private static string CheckInternal(bool force, out string status)
        {
            status = "error";
            string stateDir = Path.Combine(Program.GetLocalAppDataRoot(), "NSCloudDrive", "state");
            string statePath = Path.Combine(stateDir, "update-state.json");
            var ser = new JavaScriptSerializer();

            string lastNotified = string.Empty;
            DateTime lastCheckUtc = DateTime.MinValue;
            try
            {
                if (File.Exists(statePath))
                {
                    var st = ser.Deserialize<Dictionary<string, object>>(File.ReadAllText(statePath, Encoding.UTF8));
                    if (st != null)
                    {
                        if (st.ContainsKey("LastNotifiedVersion") && st["LastNotifiedVersion"] != null)
                            lastNotified = Convert.ToString(st["LastNotifiedVersion"]) ?? string.Empty;
                        if (st.ContainsKey("LastCheckUtc") && st["LastCheckUtc"] != null)
                        {
                            DateTime parsed;
                            if (DateTime.TryParse(Convert.ToString(st["LastCheckUtc"]), System.Globalization.CultureInfo.InvariantCulture, System.Globalization.DateTimeStyles.AdjustToUniversal | System.Globalization.DateTimeStyles.AssumeUniversal, out parsed))
                                lastCheckUtc = parsed;
                        }
                    }
                }
            }
            catch { }

            if (!force && lastCheckUtc > DateTime.MinValue && (DateTime.UtcNow - lastCheckUtc) < MinInterval)
            {
                status = "cooldown";
                return null;
            }

            string currentVer = GetAppVersion();
            ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
            string jsonRaw = FetchTrustedJson(LatestApiUrl, "NSCloudDrive/" + currentVer);
            if (string.IsNullOrWhiteSpace(jsonRaw))
            {
                status = "error";
                return null;
            }

            Dictionary<string, object> rel;
            try
            {
                rel = ser.Deserialize<Dictionary<string, object>>(jsonRaw);
            }
            catch
            {
                status = "error";
                return null;
            }
            if (rel == null || !rel.ContainsKey("tag_name") || rel["tag_name"] == null)
            {
                status = "error";
                return null;
            }
            if (rel.ContainsKey("draft") && rel["draft"] is bool && (bool)rel["draft"])
            {
                status = "skipped_prerelease";
                return null;
            }
            if (rel.ContainsKey("prerelease") && rel["prerelease"] is bool && (bool)rel["prerelease"])
            {
                status = "skipped_prerelease";
                return null;
            }

            string latestTag = Convert.ToString(rel["tag_name"]).Trim().TrimStart('v', 'V');
            string preIgnored;
            if (ParseNumericVersion(latestTag, out preIgnored) == null)
            {
                status = "error";
                return null;
            }

            string relUrl = DefaultReleaseUrl;
            if (rel.ContainsKey("html_url") && rel["html_url"] != null)
            {
                string cand = Convert.ToString(rel["html_url"]);
                if (IsTrustedUrl(cand)) relUrl = cand;
            }

            string assetName = string.Empty;
            string assetUrl = string.Empty;
            string shaUrl = string.Empty;
            if (rel.ContainsKey("assets") && rel["assets"] is ArrayList)
            {
                var arr = (ArrayList)rel["assets"];
                foreach (object item in arr)
                {
                    var d = item as Dictionary<string, object>;
                    if (d == null || !d.ContainsKey("name") || !d.ContainsKey("browser_download_url")) continue;
                    string n = Convert.ToString(d["name"]) ?? string.Empty;
                    string u = Convert.ToString(d["browser_download_url"]) ?? string.Empty;
                    if (n.EndsWith("Windows-x64.zip", StringComparison.OrdinalIgnoreCase) && IsTrustedUrl(u))
                    {
                        assetName = n;
                        assetUrl = u;
                        break;
                    }
                }
                if (!string.IsNullOrEmpty(assetName))
                {
                    string expectedShaName = assetName + ".sha256";
                    foreach (object item in arr)
                    {
                        var d = item as Dictionary<string, object>;
                        if (d == null || !d.ContainsKey("name") || !d.ContainsKey("browser_download_url")) continue;
                        string n = Convert.ToString(d["name"]) ?? string.Empty;
                        string u = Convert.ToString(d["browser_download_url"]) ?? string.Empty;
                        if (string.Equals(n, expectedShaName, StringComparison.OrdinalIgnoreCase) && IsTrustedUrl(u))
                        {
                            shaUrl = u;
                            break;
                        }
                    }
                }
            }

            string notes = string.Empty;
            if (rel.ContainsKey("body") && rel["body"] != null)
            {
                notes = (Convert.ToString(rel["body"]) ?? string.Empty).Replace("\r\n", "\n").Trim();
                if (notes.Length > 500) notes = notes.Substring(0, 500) + "...";
            }

            bool isNewer = CompareVersions(latestTag, currentVer) > 0;
            bool shouldNotify = isNewer && (force || !string.Equals(lastNotified, latestTag, StringComparison.OrdinalIgnoreCase));

            string tmp = statePath + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try
            {
                if (!Directory.Exists(stateDir)) Directory.CreateDirectory(stateDir);
                var next = new Dictionary<string, string>
                {
                    { "LatestVersion", latestTag },
                    { "ReleaseUrl", relUrl },
                    { "AssetName", assetName },
                    { "AssetUrl", assetUrl },
                    { "Sha256Url", shaUrl },
                    { "LastCheckUtc", DateTime.UtcNow.ToString("o") },
                    { "LastNotifiedVersion", shouldNotify ? latestTag : lastNotified },
                    { "NotesPreview", notes }
                };
                File.WriteAllText(tmp, ser.Serialize(next), new UTF8Encoding(false));
                if (File.Exists(statePath)) File.Replace(tmp, statePath, null);
                else File.Move(tmp, statePath);
            }
            catch
            {
                try { if (File.Exists(tmp)) File.Delete(tmp); } catch { }
            }

            status = isNewer ? "update_available" : "up_to_date";
            return shouldNotify ? latestTag : null;
        }
    }

    internal sealed class DaemonWebhookServer
    {
        private readonly int _port;
        private readonly string _logPath;
        private readonly object _fileLock = new object();
        private HttpListener _listener;
        private Thread _thread;
        private volatile bool _running;
        private Action<string> _onNotify;

        public DaemonWebhookServer(int port, string logPath)
        {
            _port = port;
            _logPath = logPath;
        }

        public void Start(Action<string> onNotify)
        {
            if (_running) return;
            _onNotify = onNotify;
            try
            {
                _listener = new HttpListener();
                _listener.Prefixes.Add("http://127.0.0.1:" + _port + "/");
                _listener.Start();
            }
            catch
            {
                // Port already in use or unavailable: degrade gracefully without blocking daemon
                try { if (_listener != null) _listener.Close(); } catch { }
                _listener = null;
                return;
            }

            _running = true;
            _thread = new Thread(ListenLoop)
            {
                IsBackground = true,
                Name = "NSCloudDrive.AgentWebhook"
            };
            _thread.Start();
        }

        public void Stop()
        {
            _running = false;
            if (_listener != null)
            {
                try { _listener.Stop(); } catch { }
                try { _listener.Close(); } catch { }
                _listener = null;
            }
            if (_thread != null && _thread.IsAlive)
            {
                try { _thread.Join(1000); } catch { }
            }
        }

        private void ListenLoop()
        {
            JavaScriptSerializer serializer = new JavaScriptSerializer();
            while (_running && _listener != null && _listener.IsListening)
            {
                HttpListenerContext ctx = null;
                try
                {
                    ctx = _listener.GetContext();
                }
                catch
                {
                    break;
                }

                try
                {
                    HttpListenerRequest req = ctx.Request;
                    HttpListenerResponse resp = ctx.Response;
                    string path = (req.Url != null ? req.Url.AbsolutePath : string.Empty).ToLowerInvariant();
                    string method = (req.HttpMethod ?? "GET").ToUpperInvariant();

                    resp.Headers.Add("Access-Control-Allow-Origin", "*");
                    resp.Headers.Add("Access-Control-Allow-Methods", "GET, POST, OPTIONS");
                    resp.Headers.Add("Access-Control-Allow-Headers", "Content-Type");

                    if (method == "OPTIONS")
                    {
                        resp.StatusCode = 200;
                        resp.Close();
                        continue;
                    }

                    if (path == "/health" || path == "/status")
                    {
                        WriteJson(resp, 200, "{\"status\":\"online\",\"service\":\"NSCloudDrive Agent Webhook Server\",\"success\":true}");
                        continue;
                    }

                    if (path == "/shutdown")
                    {
                        WriteJson(resp, 200, "{\"status\":\"shutting_down\",\"success\":true}");
                        _running = false;
                        try { _listener.Stop(); } catch { }
                        break;
                    }

                    if (path == "/agent-notify")
                    {
                        string bodyText = string.Empty;
                        if (req.HasEntityBody)
                        {
                            using (StreamReader reader = new StreamReader(req.InputStream, req.ContentEncoding ?? Encoding.UTF8))
                            {
                                bodyText = reader.ReadToEnd();
                            }
                        }

                        if (!string.IsNullOrWhiteSpace(bodyText))
                        {
                            string normalized = NormalizeJsonLine(serializer, bodyText);
                            AppendLogLine(normalized);

                            if (_onNotify != null)
                            {
                                string summary = ExtractSummary(serializer, bodyText);
                                if (!string.IsNullOrEmpty(summary))
                                {
                                    _onNotify(summary);
                                }
                            }
                        }

                        WriteJson(resp, 200, "{\"status\":\"received\",\"success\":true}");
                        continue;
                    }

                    resp.StatusCode = 404;
                    resp.KeepAlive = false;
                    resp.Close();
                }
                catch
                {
                    try { if (ctx != null && ctx.Response != null) { ctx.Response.Close(); } } catch { }
                }
            }
        }

        private string NormalizeJsonLine(JavaScriptSerializer serializer, string raw)
        {
            try
            {
                object obj = serializer.DeserializeObject(raw);
                if (obj != null)
                {
                    return serializer.Serialize(obj);
                }
            }
            catch { }
            return raw.Replace("\r", " ").Replace("\n", " ").Trim();
        }

        private string ExtractSummary(JavaScriptSerializer serializer, string raw)
        {
            try
            {
                Dictionary<string, object> d = serializer.Deserialize<Dictionary<string, object>>(raw);
                if (d != null)
                {
                    object msg;
                    if (d.TryGetValue("message", out msg) && msg != null) return Convert.ToString(msg);
                    if (d.TryGetValue("title", out msg) && msg != null) return Convert.ToString(msg);
                    if (d.TryGetValue("event", out msg) && msg != null) return Convert.ToString(msg);
                }
            }
            catch { }
            return string.Empty;
        }

        private void AppendLogLine(string line)
        {
            if (string.IsNullOrWhiteSpace(line)) return;
            lock (_fileLock)
            {
                try
                {
                    string dir = Path.GetDirectoryName(_logPath);
                    if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir))
                    {
                        Directory.CreateDirectory(dir);
                    }
                    File.AppendAllText(_logPath, line + Environment.NewLine, Encoding.UTF8);
                }
                catch { }
            }
        }

        private static void WriteJson(HttpListenerResponse resp, int statusCode, string payload)
        {
            byte[] bytes = Encoding.UTF8.GetBytes(payload);
            resp.ContentType = "application/json";
            resp.ContentLength64 = bytes.Length;
            resp.KeepAlive = false;
            resp.StatusCode = statusCode;
            resp.OutputStream.Write(bytes, 0, bytes.Length);
            resp.Close();
        }
    }
}
