Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

<#
.SYNOPSIS
    AgentWebhookServer provides a local HTTP listener for remote and local AI agents.
.DESCRIPTION
    Listens on 127.0.0.1:5998 (configurable) via a lightweight compiled C# HttpListener
    helper for incoming HTTP POST notifications from agents operating on Linux VPS or local
    environments (e.g. training completed, dataset ready, file generated). Persists
    notifications safely to agent-notifications.jsonl without keeping a dedicated
    PowerShell Runspace resident.
#>

$script:AgentWebhookPort = 5998
$script:AgentWebhookRunning = $false
$script:AgentWebhookExternalDaemon = $false

$script:AgentWebhookListenerCSharp = @'
using System;
using System.IO;
using System.Net;
using System.Text;
using System.Threading;

namespace NSCloudDrive.Services
{
    public sealed class AgentWebhookListener
    {
        private static readonly object InstanceLock = new object();
        private static AgentWebhookListener _current;

        private readonly object _stateLock = new object();
        private readonly object _fileLock = new object();
        private HttpListener _listener;
        private Thread _thread;
        private volatile bool _running;
        private volatile bool _ownsListener;
        private volatile bool _externalDaemon;
        private int _port;
        private string _logPath;

        private AgentWebhookListener() { }

        public static AgentWebhookListener Instance
        {
            get
            {
                lock (InstanceLock)
                {
                    if (_current == null)
                    {
                        _current = new AgentWebhookListener();
                    }
                    return _current;
                }
            }
        }

        public bool IsRunning
        {
            get
            {
                if (_externalDaemon) return true;
                if (!_running) return false;
                HttpListener l = _listener;
                return l != null && l.IsListening;
            }
        }

        public bool OwnsListener { get { return _ownsListener; } }
        public bool IsExternalDaemon { get { return _externalDaemon; } }
        public int Port { get { return _port; } }

        public bool Start(int port, string logPath)
        {
            lock (_stateLock)
            {
                if (_running && _ownsListener && _port == port && _listener != null && _listener.IsListening)
                {
                    _logPath = logPath;
                    return true;
                }

                StopInternal();

                _port = port;
                _logPath = logPath;
                _externalDaemon = false;
                _ownsListener = false;
                _running = false;

                HttpListener listener = new HttpListener();
                listener.Prefixes.Add("http://127.0.0.1:" + port + "/");
                try
                {
                    listener.Start();
                }
                catch
                {
                    try { listener.Close(); } catch { }
                    if (ProbeExternalHealth(port))
                    {
                        _externalDaemon = true;
                        _ownsListener = false;
                        _running = true;
                        return true;
                    }
                    return false;
                }

                _listener = listener;
                _ownsListener = true;
                _running = true;

                Thread thread = new Thread(ListenLoop);
                thread.IsBackground = true;
                thread.Name = "NSCloudDrive.AgentWebhook";
                _thread = thread;
                thread.Start();
                return true;
            }
        }

        public void Stop()
        {
            lock (_stateLock)
            {
                StopInternal();
            }
        }

        private void StopInternal()
        {
            bool wasExternal = _externalDaemon;
            _running = false;
            _externalDaemon = false;
            _ownsListener = false;

            if (wasExternal)
            {
                _listener = null;
                _thread = null;
                return;
            }

            HttpListener listener = _listener;
            _listener = null;
            if (listener != null)
            {
                try { listener.Stop(); } catch { }
                try { listener.Close(); } catch { }
            }

            Thread thread = _thread;
            _thread = null;
            if (thread != null && thread.IsAlive && Thread.CurrentThread != thread)
            {
                try { thread.Join(1500); } catch { }
            }
        }

        private static bool ProbeExternalHealth(int port)
        {
            try
            {
                HttpWebRequest req = (HttpWebRequest)WebRequest.Create("http://127.0.0.1:" + port + "/health");
                req.Method = "GET";
                req.Timeout = 400;
                req.ReadWriteTimeout = 400;
                using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                {
                    if ((int)resp.StatusCode != 200) return false;
                    Stream stream = resp.GetResponseStream();
                    if (stream == null) return false;
                    using (StreamReader sr = new StreamReader(stream, Encoding.UTF8))
                    {
                        string body = sr.ReadToEnd();
                        return body.IndexOf("online", StringComparison.OrdinalIgnoreCase) >= 0
                            || body.IndexOf("NSCloudDrive", StringComparison.OrdinalIgnoreCase) >= 0;
                    }
                }
            }
            catch
            {
                return false;
            }
        }

        private void ListenLoop()
        {
            while (_running)
            {
                HttpListener listener = _listener;
                if (listener == null || !listener.IsListening) break;

                HttpListenerContext context;
                try
                {
                    context = listener.GetContext();
                }
                catch
                {
                    break;
                }

                try
                {
                    HandleContext(context, listener);
                }
                catch
                {
                    try { context.Response.Close(); } catch { }
                }
            }
            _running = false;
        }

        private void HandleContext(HttpListenerContext context, HttpListener listener)
        {
            HttpListenerRequest req = context.Request;
            HttpListenerResponse resp = context.Response;
            string path = (req.Url != null ? req.Url.AbsolutePath : "/").ToLowerInvariant();
            string method = (req.HttpMethod ?? "GET").ToUpperInvariant();

            resp.Headers.Add("Access-Control-Allow-Origin", "*");
            resp.Headers.Add("Access-Control-Allow-Methods", "GET, POST, OPTIONS");
            resp.Headers.Add("Access-Control-Allow-Headers", "Content-Type");

            if (method == "OPTIONS")
            {
                resp.StatusCode = 200;
                resp.Close();
                return;
            }

            if (path == "/health" || path == "/status")
            {
                WriteJsonResponse(resp, 200, "{\"status\":\"online\",\"service\":\"NSCloudDrive Agent Webhook Server\",\"success\":true}");
                return;
            }

            if (path == "/shutdown")
            {
                WriteJsonResponse(resp, 200, "{\"status\":\"shutting_down\",\"success\":true}");
                _running = false;
                try { listener.Stop(); } catch { }
                return;
            }

            if (path == "/agent-notify")
            {
                string bodyText = string.Empty;
                if (req.HasEntityBody)
                {
                    Encoding enc = req.ContentEncoding ?? Encoding.UTF8;
                    using (StreamReader reader = new StreamReader(req.InputStream, enc))
                    {
                        bodyText = reader.ReadToEnd();
                    }
                }

                if (!string.IsNullOrWhiteSpace(bodyText))
                {
                    AppendNotificationLine(bodyText);
                }

                WriteJsonResponse(resp, 200, "{\"status\":\"received\",\"success\":true}");
                return;
            }

            resp.StatusCode = 404;
            resp.KeepAlive = false;
            resp.Close();
        }

        private static void WriteJsonResponse(HttpListenerResponse resp, int statusCode, string payload)
        {
            byte[] bytes = Encoding.UTF8.GetBytes(payload);
            resp.ContentType = "application/json";
            resp.ContentLength64 = bytes.Length;
            resp.KeepAlive = false;
            resp.StatusCode = statusCode;
            resp.OutputStream.Write(bytes, 0, bytes.Length);
            resp.Close();
        }

        private void AppendNotificationLine(string bodyText)
        {
            string targetLog = _logPath;
            if (string.IsNullOrWhiteSpace(targetLog)) return;

            string normalized = NormalizeSingleLine(bodyText);
            if (string.IsNullOrWhiteSpace(normalized)) return;

            try
            {
                lock (_fileLock)
                {
                    string parentDir = Path.GetDirectoryName(targetLog);
                    if (!string.IsNullOrEmpty(parentDir) && !Directory.Exists(parentDir))
                    {
                        Directory.CreateDirectory(parentDir);
                    }
                    File.AppendAllText(targetLog, normalized + "\r\n", new UTF8Encoding(false));
                }
            }
            catch { }
        }

        private static string NormalizeSingleLine(string raw)
        {
            if (string.IsNullOrWhiteSpace(raw)) return string.Empty;
            string trimmed = raw.Trim();
            if (!trimmed.StartsWith("{") && !trimmed.StartsWith("["))
            {
                return trimmed.Replace("\r", " ").Replace("\n", " ").Trim();
            }

            StringBuilder sb = new StringBuilder(trimmed.Length);
            bool inString = false;
            bool escape = false;
            for (int i = 0; i < trimmed.Length; i++)
            {
                char c = trimmed[i];
                if (inString)
                {
                    if (escape)
                    {
                        sb.Append(c);
                        escape = false;
                    }
                    else if (c == '\\')
                    {
                        sb.Append(c);
                        escape = true;
                    }
                    else if (c == '"')
                    {
                        sb.Append(c);
                        inString = false;
                    }
                    else if (c == '\r' || c == '\n')
                    {
                        sb.Append(' ');
                    }
                    else
                    {
                        sb.Append(c);
                    }
                }
                else
                {
                    if (c == '"')
                    {
                        sb.Append(c);
                        inString = true;
                    }
                    else if (c == '\r' || c == '\n' || c == '\t' || c == ' ')
                    {
                        continue;
                    }
                    else
                    {
                        sb.Append(c);
                    }
                }
            }
            return sb.ToString();
        }
    }
}
'@

function Ensure-AgentWebhookListenerType {
    if (-not ('NSCloudDrive.Services.AgentWebhookListener' -as [type])) {
        Add-Type -TypeDefinition $script:AgentWebhookListenerCSharp -Language CSharp -ErrorAction Stop
    }
    return [NSCloudDrive.Services.AgentWebhookListener]::Instance
}

function Get-AgentNotificationLogPath {
    return (Join-Path $env:LOCALAPPDATA 'NSCloudDrive\state\agent-notifications.jsonl')
}

function Get-AgentWebhookStatus {
    [CmdletBinding()]
    param()

    $isRunning = $false
    $externalDaemon = $false
    $port = $script:AgentWebhookPort

    if ('NSCloudDrive.Services.AgentWebhookListener' -as [type]) {
        $instance = [NSCloudDrive.Services.AgentWebhookListener]::Instance
        $isRunning = [bool]$instance.IsRunning
        $externalDaemon = [bool]$instance.IsExternalDaemon
        if ($instance.Port -gt 0) { $port = [int]$instance.Port }
    }

    $script:AgentWebhookRunning = $isRunning
    $script:AgentWebhookExternalDaemon = $externalDaemon

    return [ordered]@{
        IsRunning = $isRunning
        Port = $port
        Endpoint = "http://127.0.0.1:$port/agent-notify"
        HealthEndpoint = "http://127.0.0.1:$port/health"
        ExternalDaemon = $externalDaemon
    }
}

function Get-LatestAgentNotifications {
    [CmdletBinding()]
    param([int]$Limit = 20)

    $logPath = Get-AgentNotificationLogPath
    if (-not (Test-Path -LiteralPath $logPath)) {
        return @()
    }

    $results = @()
    try {
        $lines = [System.IO.File]::ReadAllLines($logPath)
        for ($i = $lines.Length - 1; $i -ge 0 -and $results.Count -lt $Limit; $i--) {
            $line = $lines[$i].Trim()
            if ($line) {
                try {
                    $results += ($line | ConvertFrom-Json)
                } catch { }
            }
        }
    } catch { }

    return ,@($results)
}

function Start-AgentWebhookServer {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [int]$Port = 5998
    )

    $script:AgentWebhookPort = $Port
    $logFile = Get-AgentNotificationLogPath
    $listener = Ensure-AgentWebhookListenerType
    $started = [bool]$listener.Start($Port, $logFile)
    $script:AgentWebhookRunning = $started
    $script:AgentWebhookExternalDaemon = [bool]$listener.IsExternalDaemon

    return (Get-AgentWebhookStatus)
}

function Stop-AgentWebhookServer {
    [CmdletBinding()]
    param()

    $script:AgentWebhookRunning = $false
    $script:AgentWebhookExternalDaemon = $false

    if ('NSCloudDrive.Services.AgentWebhookListener' -as [type]) {
        try {
            [NSCloudDrive.Services.AgentWebhookListener]::Instance.Stop()
        } catch { }
    }

    return (Get-AgentWebhookStatus)
}
