# Test-AgentWebhookServer.ps1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) {
        Write-Output "  [FAIL] $Message"
        throw $Message
    }
    Write-Output "  [PASS] $Message"
}

Write-Output 'Testing Agent Webhook Server...'

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$webhookScript = Join-Path $repoRoot 'src\services\AgentWebhookServer.ps1'

Assert-True (Test-Path -LiteralPath $webhookScript) 'AgentWebhookServer.ps1 exists'

. $webhookScript

$testPort = 5997

try {
    # 1. Start server (compiled C# helper, no PowerShell runspace)
    $status = Start-AgentWebhookServer -Port $testPort
    Assert-True $status.IsRunning "Agent Webhook Server is running on port $testPort"
    Assert-True ([bool]('NSCloudDrive.Services.AgentWebhookListener' -as [type])) "Compiled C# AgentWebhookListener type is loaded"
    Assert-True ($null -eq (Get-Variable -Name 'AgentWebhookRunspace' -Scope Script -ErrorAction SilentlyContinue)) "No dedicated PowerShell Runspace is allocated"

    # 2. Test /health and /status endpoints
    $healthResp = Invoke-RestMethod -Uri "http://127.0.0.1:$testPort/health" -Method Get -TimeoutSec 5
    Assert-True ($healthResp.status -eq 'online') "Health endpoint returned online status"
    $statusResp = Invoke-RestMethod -Uri "http://127.0.0.1:$testPort/status" -Method Get -TimeoutSec 5
    Assert-True ($statusResp.status -eq 'online') "Status endpoint returned online status"

    # 3. Test /agent-notify endpoint
    $postBody = @{
        event = 'training_complete'
        title = 'Model Checkpoint Ready'
        message = 'Agent finished training epoch 100.'
        file = '/workspace/models/checkpoint.bin'
        autoDownload = $true
    } | ConvertTo-Json

    $notifyResp = Invoke-RestMethod -Uri "http://127.0.0.1:$testPort/agent-notify" -Method Post -Body $postBody -ContentType 'application/json' -TimeoutSec 5
    Assert-True ($notifyResp.success -eq $true) "Notify endpoint accepted payload and returned success"

    $latest = Get-LatestAgentNotifications -Limit 5
    Assert-True ($latest.Count -gt 0) "Get-LatestAgentNotifications retrieved recorded notification"
    Assert-True ($latest[0].event -eq 'training_complete') "Event type correctly parsed in notification log"
    Assert-True ($latest[0].file -eq '/workspace/models/checkpoint.bin') "File path correctly parsed in notification log"

    # 4. Stop server
    $stopStatus = Stop-AgentWebhookServer
    Assert-True (-not $stopStatus.IsRunning) "Agent Webhook Server stopped cleanly"

    # 5. Graceful handling when an external daemon already owns the port
    $externalPort = 5996
    $extStubType = @'
using System;
using System.Net;
using System.Text;
using System.Threading;

public sealed class MockExternalWebhookDaemon : IDisposable {
    private readonly HttpListener _listener = new HttpListener();
    private readonly Thread _thread;
    private volatile bool _running = true;

    public bool IsListening { get { return _running && _listener.IsListening; } }

    public MockExternalWebhookDaemon(int port) {
        _listener.Prefixes.Add("http://127.0.0.1:" + port + "/");
        _listener.Start();
        _thread = new Thread(Run) { IsBackground = true };
        _thread.Start();
    }

    private void Run() {
        byte[] payload = Encoding.UTF8.GetBytes("{\"status\":\"online\",\"service\":\"NSCloudDrive External Daemon\",\"success\":true}");
        while (_running && _listener.IsListening) {
            try {
                HttpListenerContext ctx = _listener.GetContext();
                ctx.Response.ContentType = "application/json";
                ctx.Response.ContentLength64 = payload.Length;
                ctx.Response.StatusCode = 200;
                ctx.Response.OutputStream.Write(payload, 0, payload.Length);
                ctx.Response.Close();
            } catch {
                break;
            }
        }
    }

    public void Dispose() {
        _running = false;
        try { _listener.Stop(); } catch { }
        try { _listener.Close(); } catch { }
        try { if (_thread.IsAlive) _thread.Join(1000); } catch { }
    }
}
'@
    if (-not ('MockExternalWebhookDaemon' -as [type])) {
        Add-Type -TypeDefinition $extStubType -Language CSharp -ErrorAction Stop
    }
    $extDaemon = [MockExternalWebhookDaemon]::new($externalPort)
    try {
        $extStatus = Start-AgentWebhookServer -Port $externalPort
        Assert-True ($extStatus.IsRunning -and $extStatus.ExternalDaemon) "Gracefully detected external daemon owning port $externalPort"
        $stopExt = Stop-AgentWebhookServer
        Assert-True (-not $stopExt.IsRunning) "Stop-AgentWebhookServer cleared local state without terminating external daemon"
        Assert-True ($extDaemon.IsListening) "External daemon listener remained active after Stop-AgentWebhookServer"
    } finally {
        $extDaemon.Dispose()
    }

    # 6. Graceful handling on unrelated port conflict (no crash)
    $tcpConflict = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    $tcpConflict.Start()
    $conflictPort = ([System.Net.IPEndPoint]$tcpConflict.LocalEndpoint).Port
    try {
        $conflictStatus = Start-AgentWebhookServer -Port $conflictPort
        Assert-True (-not $conflictStatus.IsRunning) "Gracefully handled unrelated port conflict on port $conflictPort without throwing"
    } finally {
        try { $tcpConflict.Stop() } catch { }
    }

    Write-Output 'Agent Webhook Server tests passed successfully.'
} finally {
    try { Stop-AgentWebhookServer } catch { }
}
